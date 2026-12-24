package conf

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// portHopHelpers returns the helper block of FNode.sh with its files moved to dir.
func portHopHelpers(t *testing.T, dir string) string {
	t.Helper()
	raw, err := readScript(t, "FNode.sh")
	if err != nil {
		t.Fatal(err)
	}
	src := strings.ReplaceAll(string(raw), "\r\n", "\n")
	a, b := strings.Index(src, "# ---- port hopping helpers"), strings.Index(src, "# ---- end port hopping helpers ----")
	if a < 0 || b < a {
		t.Fatal("port hopping helpers not found")
	}
	d := filepath.ToSlash(dir)
	block := strings.NewReplacer("/etc/FNode/", d+"/", "/etc/systemd/system/", d+"/", "/etc/init.d/", d+"/").Replace(src[a:b])
	return portHopFakes + "\nRULES='" + d + "/rules'\n" + block + "\n"
}

// The fake iptables keeps its rules in $RULES.<tool>, one file per boot.
const portHopFakes = `green=''; red=''; yellow=''; plain=''; release=debian
fake_ipt() {
    local f="$RULES.$1" op="$5" rule spec; shift 6; spec="$*"
    touch "$f"
    rule="-A PREROUTING -p udp -m udp ${spec#-p udp }"
    case "$op" in
        -S) cat "$f" ;;
        -C) grep -qxF -- "$rule" "$f" ;;
        -A) echo "$rule" >> "$f" ;;
        -D) grep -qxF -- "$rule" "$f" && { grep -vxF -- "$rule" "$f" > "$f.n"; mv "$f.n" "$f"; } ;;
    esac
}
iptables() { fake_ipt iptables "$@"; }
ip6tables() { fake_ipt ip6tables "$@"; }
netfilter-persistent() { :; }
systemctl() { echo "systemctl $*" >> "$RULES.systemctl"; }
`

func portHopRules(t *testing.T, dir, tool string) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(dir, "rules."+tool))
	if err != nil && !os.IsNotExist(err) {
		t.Fatal(err)
	}
	return string(b)
}

func TestPortHopScript_RangeSurvivesReboot(t *testing.T) {
	dir := t.TempDir()
	lib := portHopHelpers(t, dir)
	run := func(cmd string) string {
		t.Helper()
		out, err := bashRun(t, lib+cmd, nil, "")
		if err != nil {
			t.Fatalf("%s: %v\n%s", cmd, err, out)
		}
		return out
	}
	const (
		first  = "-A PREROUTING -p udp -m udp --dport 10000:20000 -j REDIRECT --to-ports 443\n"
		moved  = "-A PREROUTING -p udp -m udp --dport 10000:20000 -j REDIRECT --to-ports 8443\n"
		second = "-A PREROUTING -p udp -m udp --dport 30000:31000 -j REDIRECT --to-ports 443\n"
	)
	check := func(step, want string) {
		t.Helper()
		for _, tool := range []string{"iptables", "ip6tables"} {
			if got := portHopRules(t, dir, tool); got != want {
				t.Errorf("%s: %s rules = %q, want %q", step, tool, got, want)
			}
		}
	}
	reboot := func() {
		os.Remove(filepath.Join(dir, "rules.iptables"))
		os.Remove(filepath.Join(dir, "rules.ip6tables"))
	}

	run("porthop_run add 10000-20000; porthop_run add 30000:31000 443")
	check("add", first+second)

	unit, err := os.ReadFile(filepath.Join(dir, "FNode-porthop.service"))
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"ExecStart=/usr/bin/FNode porthop apply\n", "Before=FNode.service\n", "WantedBy=multi-user.target FNode.service\n"} {
		if !strings.Contains(string(unit), want) {
			t.Errorf("unit lacks %q:\n%s", want, unit)
		}
	}
	if calls := portHopRules(t, dir, "systemctl"); !strings.Contains(calls, "systemctl enable FNode-porthop.service") {
		t.Errorf("the boot service was not enabled: %q", calls)
	}

	reboot()
	run("porthop_run apply")
	check("after a reboot", first+second)
	run("porthop_run apply")
	check("second apply must not stack rules", first+second)

	run("porthop_run add 10000:20000 8443")
	check("same range to another port", second+moved)
	reboot()
	run("porthop_run apply")
	check("reboot after the change", second+moved)

	run("porthop_forget")
	check("forget", "")
	for _, f := range []string{"porthop.conf", "FNode-porthop.service"} {
		if _, err := os.Stat(filepath.Join(dir, f)); !os.IsNotExist(err) {
			t.Errorf("%s must be gone: %v", f, err)
		}
	}
	run("porthop_run apply")
	check("apply with nothing saved", "")
}

func TestPortHopScript_RejectsBadInput(t *testing.T) {
	for _, args := range []string{"20000-10000", "10000", "1-99999", "0-100", "'1000-2000 -j DROP'", "1000-2000 0", "1000-2000 70000", "1000-2000 abc"} {
		dir := t.TempDir()
		out, err := bashRun(t, portHopHelpers(t, dir)+"porthop_run add "+args, nil, "")
		if err == nil || !strings.Contains(out, "无效") {
			t.Errorf("add %s: err=%v out=%q, want a refusal", args, err, out)
		}
		if _, err := os.Stat(filepath.Join(dir, "porthop.conf")); !os.IsNotExist(err) || portHopRules(t, dir, "iptables") != "" {
			t.Errorf("add %s must change nothing", args)
		}
	}
}

func TestPortHopScript_FailedRuleIsNotReportedAsSuccess(t *testing.T) {
	dir := t.TempDir()
	out, err := bashRun(t, portHopHelpers(t, dir)+"iptables() { return 1; }\nporthop_run add 10000-20000", nil, "")
	if err == nil || strings.Contains(out, "成功") {
		t.Errorf("err=%v out=%q", err, out)
	}
	if _, err := os.Stat(filepath.Join(dir, "porthop.conf")); !os.IsNotExist(err) {
		t.Error("a redirect that could not be added must not be saved")
	}
}
