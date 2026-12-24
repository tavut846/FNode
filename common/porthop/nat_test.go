package porthop

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"strings"
	"testing"
)

// fakeHost simulates iptables/ip6tables NAT PREROUTING chains and an nft
// ruleset, and records every mutating command.
type fakeHost struct {
	rules   map[string][]string // tool -> "-A PREROUTING ..." lines
	missing map[string]bool     // tool -> not installed / unusable
	nft     map[string]string   // chain -> rule text
	cmds    []string
}

func newFakeHost() *fakeHost {
	return &fakeHost{rules: map[string][]string{}, missing: map[string]bool{}, nft: map[string]string{}}
}

func (h *fakeHost) run(_ context.Context, name string, args ...string) (string, error) {
	if h.missing[name] {
		return "", errors.New("not available")
	}
	switch name {
	case "iptables", "ip6tables":
		var a []string
		for _, x := range args {
			if x != "-w" {
				a = append(a, x)
			}
		}
		a = a[2:] // -t nat
		switch a[0] {
		case "-S":
			return "-P PREROUTING ACCEPT\n" + strings.Join(h.rules[name], "\n") + "\n", nil
		case "-A":
			h.cmds = append(h.cmds, name+" "+strings.Join(a, " "))
			h.rules[name] = append(h.rules[name], strings.Join(a, " "))
			return "", nil
		case "-D":
			h.cmds = append(h.cmds, name+" "+strings.Join(a, " "))
			want := "-A " + strings.Join(a[1:], " ")
			for i, r := range h.rules[name] {
				if r == want {
					h.rules[name] = append(h.rules[name][:i], h.rules[name][i+1:]...)
					return "", nil
				}
			}
			return "", errors.New("no such rule")
		}
	case "nft":
		switch args[0] {
		case "list":
			if args[1] == "ruleset" {
				var b strings.Builder
				for _, r := range h.nft {
					b.WriteString("\t\t" + r + "\n")
				}
				return b.String(), nil
			}
			if r, ok := h.nft[args[4]]; ok {
				return r + "\n", nil
			}
			return "", errors.New("no such chain")
		case "flush":
			h.cmds = append(h.cmds, "nft "+strings.Join(args, " "))
			delete(h.nft, args[4])
		case "add":
			h.cmds = append(h.cmds, "nft "+strings.Join(args, " "))
			if args[1] == "rule" {
				h.nft[args[4]] = args[5]
			}
		}
		return "", nil
	}
	return "", errors.New("unexpected command " + name)
}

func withFake(t *testing.T, h *fakeHost) {
	old := run
	run = h.run
	t.Cleanup(func() { run = old })
}

func (h *fakeHost) added() int {
	n := 0
	for _, c := range h.cmds {
		if strings.Contains(c, " -A ") {
			n++
		}
	}
	return n
}

func TestEnsureAddsOnceThenExists(t *testing.T) {
	h := newFakeHost()
	withFake(t, h)
	res, err := Ensure(context.Background(), 10000, 20000, 443)
	if err != nil || res.Action != "added" || res.Backend != "iptables" || res.V6Err != nil {
		t.Fatalf("first: %+v %v", res, err)
	}
	if len(h.rules["iptables"]) != 1 || len(h.rules["ip6tables"]) != 1 {
		t.Fatalf("rules: %v", h.rules)
	}
	want := "-A PREROUTING -p udp -m udp --dport 10000:20000 -m comment --comment FNode-porthop-443 -j REDIRECT --to-ports 443"
	if h.rules["iptables"][0] != want {
		t.Fatalf("rule %q, want %q", h.rules["iptables"][0], want)
	}
	res, err = Ensure(context.Background(), 10000, 20000, 443)
	if err != nil || res.Action != "exists" {
		t.Fatalf("second: %+v %v", res, err)
	}
	if h.added() != 2 { // one v4 + one v6, none on the second call
		t.Fatalf("expected 2 adds in total, got %d: %v", h.added(), h.cmds)
	}
}

func TestEnsureExistingRuleCovers(t *testing.T) {
	h := newFakeHost()
	h.rules["iptables"] = []string{"-A PREROUTING -p udp -m udp --dport 10000:20000 -j REDIRECT --to-ports 443"}
	withFake(t, h)
	// the same range, and a sub-range, of someone else's untagged rule
	for _, r := range [][2]int{{10000, 20000}, {12000, 13000}} {
		res, err := Ensure(context.Background(), r[0], r[1], 443)
		if err != nil || res.Action != "exists" {
			t.Fatalf("%v: %+v %v", r, res, err)
		}
	}
	if len(h.cmds) != 0 {
		t.Fatalf("must not touch the host: %v", h.cmds)
	}
	// an nft rule counts too
	h2 := newFakeHost()
	h2.nft["x"] = "udp dport 10000-20000 redirect to :443"
	withFake(t, h2)
	if res, err := Ensure(context.Background(), 11000, 12000, 443); err != nil || res.Action != "exists" || res.Backend != "nft" {
		t.Fatalf("nft: %+v %v", res, err)
	}
	if len(h2.cmds) != 0 {
		t.Fatalf("must not touch the host: %v", h2.cmds)
	}
}

func TestEnsureReplacesOwnStaleRuleOnly(t *testing.T) {
	h := newFakeHost()
	h.rules["iptables"] = []string{
		"-A PREROUTING -p udp -m udp --dport 10000:20000 -m comment --comment FNode-porthop-443 -j REDIRECT --to-ports 443",
		"-A PREROUTING -p udp -m udp --dport 5000:6000 -j REDIRECT --to-ports 443",                                          // not ours
		"-A PREROUTING -p udp -m udp --dport 7000:8000 -m comment --comment FNode-porthop-8443 -j REDIRECT --to-ports 8443", // other node
	}
	withFake(t, h)
	res, err := Ensure(context.Background(), 30000, 31000, 443)
	if err != nil || res.Action != "added" || res.Removed != 1 {
		t.Fatalf("%+v %v", res, err)
	}
	got := strings.Join(h.rules["iptables"], "\n")
	if strings.Contains(got, "10000:20000") {
		t.Fatalf("stale rule still there:\n%s", got)
	}
	for _, keep := range []string{"5000:6000", "7000:8000", "30000:31000"} {
		if !strings.Contains(got, keep) {
			t.Fatalf("%s missing:\n%s", keep, got)
		}
	}
}

func TestEnsureFallsBackToNft(t *testing.T) {
	h := newFakeHost()
	h.missing["iptables"], h.missing["ip6tables"] = true, true
	withFake(t, h)
	res, err := Ensure(context.Background(), 10000, 20000, 443)
	if err != nil || res.Action != "added" || res.Backend != "nft" {
		t.Fatalf("%+v %v", res, err)
	}
	if h.nft["prerouting_443"] != "udp dport 10000-20000 redirect to :443" {
		t.Fatalf("nft: %v", h.nft)
	}
	res, err = Ensure(context.Background(), 10000, 20000, 443)
	if err != nil || res.Action != "exists" {
		t.Fatalf("again: %+v %v", res, err)
	}
	// a changed range replaces the chain's rule instead of stacking
	if res, err = Ensure(context.Background(), 30000, 31000, 443); err != nil || res.Action != "added" {
		t.Fatalf("changed: %+v %v", res, err)
	}
	if h.nft["prerouting_443"] != "udp dport 30000-31000 redirect to :443" {
		t.Fatalf("nft: %v", h.nft)
	}
}

func TestEnsureIPv6Optional(t *testing.T) {
	h := newFakeHost()
	h.missing["ip6tables"] = true
	withFake(t, h)
	res, err := Ensure(context.Background(), 10000, 20000, 443)
	if err != nil || res.Action != "added" || res.V6Err == nil {
		t.Fatalf("%+v %v", res, err)
	}
}

func TestEnsureErrors(t *testing.T) {
	withFake(t, newFakeHost())
	for _, c := range [][3]int{{0, 10, 443}, {20000, 10000, 443}, {10, 70000, 443}, {10, 20, 0}} {
		if _, err := Ensure(context.Background(), c[0], c[1], c[2]); err == nil {
			t.Errorf("%v should be rejected", c)
		}
	}
	h := newFakeHost()
	h.missing["iptables"], h.missing["ip6tables"], h.missing["nft"] = true, true, true
	withFake(t, h)
	if _, err := Ensure(context.Background(), 10000, 20000, 443); err == nil {
		t.Fatal("expected an error when no tool works")
	}
}

// TestLiveNAT drives the real host firewall (add, detect, replace, remove) on an
// unused port. It is skipped unless FNODE_LIVE_NAT=1 and needs root.
func TestLiveNAT(t *testing.T) {
	if os.Getenv("FNODE_LIVE_NAT") != "1" {
		t.Skip("set FNODE_LIVE_NAT=1 to modify the host's NAT table")
	}
	const port = 40443
	clean := func() {
		for _, rg := range []string{"45000:45010", "46000:46010"} {
			for _, tool := range []string{"iptables", "ip6tables"} {
				_ = exec.Command(tool, append([]string{"-w", "-t", "nat", "-D", "PREROUTING"}, redirectArgs(atoi(rg[:5]), atoi(rg[6:]), port)...)...).Run()
			}
		}
	}
	clean()
	t.Cleanup(clean)
	ctx := context.Background()

	res, err := Ensure(ctx, 45000, 45010, port)
	if err != nil || res.Action != "added" {
		t.Fatalf("add: %+v %v", res, err)
	}
	t.Logf("add: %+v", res)
	got, err := Detect(ctx, port)
	if err != nil || Format(got) != "45000-45010" {
		t.Fatalf("detect: %v %v", got, err)
	}
	if res, err = Ensure(ctx, 45000, 45010, port); err != nil || res.Action != "exists" {
		t.Fatalf("again: %+v %v", res, err)
	}
	if res, err = Ensure(ctx, 46000, 46010, port); err != nil || res.Action != "added" || res.Removed < 1 {
		t.Fatalf("replace: %+v %v", res, err)
	}
	if got, err = Detect(ctx, port); err != nil || Format(got) != "46000-46010" {
		t.Fatalf("detect after replace: %v %v", got, err)
	}
}

func atoi(s string) int {
	n := 0
	for _, c := range s {
		n = n*10 + int(c-'0')
	}
	return n
}
