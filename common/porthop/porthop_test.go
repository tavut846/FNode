package porthop

import (
	"context"
	"errors"
	"reflect"
	"testing"
)

const iptablesNat = `-P PREROUTING ACCEPT
-P INPUT ACCEPT
-N DOCKER
-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER
-A PREROUTING -p udp -m udp --dport 10000:20000 -j REDIRECT --to-ports 443
-A PREROUTING -p udp -m multiport --dports 30000:31000,40000,50000:50100 -j REDIRECT --to-ports 443
-A PREROUTING -p tcp -m tcp --dport 6000:7000 -j REDIRECT --to-ports 443
-A PREROUTING -p udp -m udp --dport 8000:9000 -j REDIRECT --to-ports 8443
-A PREROUTING -p udp -m udp --dport 60000:61000 -j DNAT --to-destination :443
-A PREROUTING -p udp -m udp --dport 62000:63000 -j DNAT --to-destination 10.1.2.3:443
-A DOCKER -p udp -m udp --dport 443 -j DNAT --to-destination 172.17.0.2:443
`

func TestParseIptables(t *testing.T) {
	got := ParseIptables(iptablesNat, 443, "iptables")
	want := []Range{
		{10000, 20000, "iptables"},
		{30000, 31000, "iptables"},
		{50000, 50100, "iptables"},
		{60000, 61000, "iptables"},
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}
	if got := ParseIptables(iptablesNat, 8443, "iptables"); len(got) != 1 || got[0].String() != "8000-9000" {
		t.Fatalf("8443: got %v", got)
	}
	if got := ParseIptables(iptablesNat, 1234, "iptables"); len(got) != 0 {
		t.Fatalf("unrelated port matched: %v", got)
	}
}

const nftRuleset = `table ip nat {
	chain prerouting {
		type nat hook prerouting priority dstnat; policy accept;
		udp dport 10000-20000 counter packets 3 bytes 120 redirect to :443
		udp dport { 30000-31000, 40000 } redirect to :443
		udp dport 5000-6000 redirect to :8443
		tcp dport 7000-8000 redirect to :443
		udp dport 9000-9500 dnat to 10.0.0.9:443
		udp dport 9600-9700 dnat to :443
	}
}
`

func TestParseNft(t *testing.T) {
	got := ParseNft(nftRuleset, 443)
	want := []Range{
		{10000, 20000, "nft"},
		{30000, 31000, "nft"},
		{9600, 9700, "nft"},
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}
}

func TestParseRange(t *testing.T) {
	for _, s := range []string{"10000-20000", "10000:20000", " 10000 - 20000 "} {
		a, b, err := ParseRange(s)
		if err != nil || a != 10000 || b != 20000 {
			t.Errorf("%q: %d %d %v", s, a, b, err)
		}
	}
	for _, s := range []string{"443", "", "20000-10000", "0-10", "1-70000", "a-b", "-5"} {
		if _, _, err := ParseRange(s); err == nil {
			t.Errorf("%q should be rejected", s)
		}
	}
}

func TestMerge(t *testing.T) {
	got := Merge([]Range{
		{30000, 31000, "nft"}, {10000, 20000, "iptables"}, {10000, 20000, "ip6tables"}, {12000, 13000, "nft"},
	})
	want := []Range{{10000, 20000, "iptables"}, {30000, 31000, "nft"}}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}
	if Format(got) != "10000-20000, 30000-31000" {
		t.Fatalf("format: %q", Format(got))
	}
	if !got[0].Contains(15000) || got[0].Contains(20001) {
		t.Fatal("Contains")
	}
}

func fakeRun(outputs map[string]string, fail map[string]bool) func(context.Context, string, ...string) (string, error) {
	return func(_ context.Context, name string, _ ...string) (string, error) {
		if fail[name] {
			return "", errors.New("boom")
		}
		return outputs[name], nil
	}
}

func TestDetect(t *testing.T) {
	old := run
	defer func() { run = old }()

	run = fakeRun(map[string]string{"iptables": iptablesNat, "ip6tables": iptablesNat, "nft": nftRuleset}, nil)
	got, err := Detect(context.Background(), 443)
	if err != nil {
		t.Fatal(err)
	}
	if Format(got) != "9600-9700, 10000-20000, 30000-31000, 50000-50100, 60000-61000" {
		t.Fatalf("got %s", Format(got))
	}

	// one tool unreadable: the others still count
	run = fakeRun(map[string]string{"nft": nftRuleset}, map[string]bool{"iptables": true, "ip6tables": true})
	if got, err = Detect(context.Background(), 443); err != nil || len(got) != 3 {
		t.Fatalf("nft only: %v %v", got, err)
	}

	// readable but empty: no error, no ranges
	run = fakeRun(nil, nil)
	if got, err = Detect(context.Background(), 443); err != nil || len(got) != 0 {
		t.Fatalf("empty: %v %v", got, err)
	}

	// nothing readable: error, so "could not look" differs from "no range"
	run = fakeRun(nil, map[string]bool{"iptables": true, "ip6tables": true, "nft": true})
	if _, err = Detect(context.Background(), 443); err == nil {
		t.Fatal("expected error when no tool can be read")
	}
}
