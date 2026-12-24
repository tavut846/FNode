// Package porthop detects Hysteria port hopping ranges on the host.
//
// Xboard's UniProxy config gives FNode only the daemon's own server_port; the
// client-facing hop range (for example 10000-20000) is kept in the panel's
// `port` column and never reaches the node. The range is realised on the host
// by a NAT rule that redirects the whole UDP range to the daemon port (see
// docs/PROJECT_GUIDE.md section 4.5 and `FNode porthop`), so the node's view of
// it is whatever the host's firewall says. Detect reads that and reports the
// ranges that end up at a given server port.
package porthop

import (
	"context"
	"fmt"
	"os/exec"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Range is a contiguous UDP port range (inclusive) redirected to the server port.
type Range struct {
	Start, End int
	// Source names where the rule was found: iptables, ip6tables or nft.
	Source string
}

func (r Range) String() string {
	return fmt.Sprintf("%d-%d", r.Start, r.End)
}

// Contains reports whether port is inside the range.
func (r Range) Contains(port int) bool { return port >= r.Start && port <= r.End }

// Format joins ranges as "10000-20000, 30000-31000".
func Format(rs []Range) string {
	parts := make([]string, len(rs))
	for i, r := range rs {
		parts[i] = r.String()
	}
	return strings.Join(parts, ", ")
}

// ParseRange parses "10000-20000" or "10000:20000" (spaces allowed). A single
// port is not a range and is rejected.
func ParseRange(s string) (start, end int, err error) {
	s = strings.TrimSpace(s)
	sep := strings.IndexAny(s, "-:")
	if sep <= 0 {
		return 0, 0, fmt.Errorf("%q is not a port range", s)
	}
	start, err = strconv.Atoi(strings.TrimSpace(s[:sep]))
	if err != nil {
		return 0, 0, fmt.Errorf("bad range start in %q", s)
	}
	end, err = strconv.Atoi(strings.TrimSpace(s[sep+1:]))
	if err != nil {
		return 0, 0, fmt.Errorf("bad range end in %q", s)
	}
	if start < 1 || end > 65535 || start >= end {
		return 0, 0, fmt.Errorf("invalid port range %q", s)
	}
	return start, end, nil
}

// parseRangeList parses "10000:20000,443,30000:31000" and keeps only the real
// ranges.
func parseRangeList(s string) [][2]int {
	var out [][2]int
	for _, item := range strings.Split(s, ",") {
		if start, end, err := ParseRange(item); err == nil {
			out = append(out, [2]int{start, end})
		}
	}
	return out
}

var (
	reDport   = regexp.MustCompile(`--dports?\s+(\S+)`)
	reToPorts = regexp.MustCompile(`--to-ports\s+(\d+)(?:-\d+)?(?:\s|$)`)
	reToDest  = regexp.MustCompile(`--to-destination\s+(\S+)`)
	reNftRule = regexp.MustCompile(`udp\s+dport\s+(?:\{\s*)?([0-9,\-\s]+?)\s*(?:\})?\s+(?:counter\s+(?:packets\s+\d+\s+bytes\s+\d+\s+)?)?(redirect|dnat)\s+(?:ip6?\s+)?to\s+(\S+)`)
)

// localTarget reports whether a NAT target host is this machine (empty host,
// loopback or wildcard); a DNAT to some other address is not our daemon.
func localTarget(host string) bool {
	host = strings.Trim(host, "[]")
	switch host {
	case "", "127.0.0.1", "::1", "0.0.0.0", "::":
		return true
	}
	return false
}

// splitHostPort splits "1.2.3.4:443", ":443", "[::1]:443" or "443".
func splitHostPort(s string) (host string, port int, ok bool) {
	s = strings.TrimSpace(s)
	if i := strings.LastIndex(s, ":"); i >= 0 {
		host, s = s[:i], s[i+1:]
	}
	if i := strings.Index(s, "-"); i >= 0 { // target port range: not a single daemon port
		return "", 0, false
	}
	p, err := strconv.Atoi(s)
	if err != nil {
		return "", 0, false
	}
	return host, p, true
}

// ParseIptables extracts hop ranges from `iptables -t nat -S` output: UDP rules
// whose destination port range is REDIRECTed (or DNATed to this host) to
// serverPort.
func ParseIptables(output string, serverPort int, source string) []Range {
	var out []Range
	for _, line := range strings.Split(output, "\n") {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "-A ") || !strings.Contains(line, "-p udp") {
			continue
		}
		target := -1
		switch {
		case strings.Contains(line, "-j REDIRECT"):
			if m := reToPorts.FindStringSubmatch(line + " "); m != nil {
				target, _ = strconv.Atoi(m[1])
			}
		case strings.Contains(line, "-j DNAT"):
			if m := reToDest.FindStringSubmatch(line); m != nil {
				if host, p, ok := splitHostPort(m[1]); ok && localTarget(host) {
					target = p
				}
			}
		}
		if target != serverPort {
			continue
		}
		m := reDport.FindStringSubmatch(line)
		if m == nil {
			continue
		}
		for _, r := range parseRangeList(strings.ReplaceAll(m[1], "!", "")) {
			out = append(out, Range{Start: r[0], End: r[1], Source: source})
		}
	}
	return out
}

// ParseNft extracts hop ranges from `nft list ruleset` output, for rules such as
// `udp dport 10000-20000 redirect to :443`.
func ParseNft(output string, serverPort int) []Range {
	var out []Range
	for _, line := range strings.Split(output, "\n") {
		m := reNftRule.FindStringSubmatch(strings.TrimSpace(line))
		if m == nil {
			continue
		}
		host, p, ok := splitHostPort(m[3])
		if !ok || p != serverPort || (m[2] == "dnat" && !localTarget(host)) {
			continue
		}
		for _, item := range strings.Split(m[1], ",") {
			if start, end, err := ParseRange(item); err == nil {
				out = append(out, Range{Start: start, End: end, Source: "nft"})
			}
		}
	}
	return out
}

// Merge sorts ranges, drops duplicates and ranges covered by another, and keeps
// the source of the first one seen.
func Merge(in []Range) []Range {
	rs := append([]Range(nil), in...)
	sort.SliceStable(rs, func(i, j int) bool {
		if rs[i].Start != rs[j].Start {
			return rs[i].Start < rs[j].Start
		}
		return rs[i].End > rs[j].End
	})
	var out []Range
	for _, r := range rs {
		if n := len(out); n > 0 && r.End <= out[n-1].End {
			continue
		}
		out = append(out, r)
	}
	return out
}

// run executes a command; replaced in tests.
var run = func(ctx context.Context, name string, args ...string) (string, error) {
	if _, err := exec.LookPath(name); err != nil {
		return "", err
	}
	b, err := exec.CommandContext(ctx, name, args...).Output()
	return string(b), err
}

// Detect lists the UDP ranges that the host redirects to serverPort. It reads
// iptables and ip6tables (nat table) and nftables; a tool that is missing, or
// that fails (no permission, no kernel support), is skipped. The error is non-nil
// only when no tool could be read at all, so "no ranges" and "could not look"
// stay apart. Non-Linux hosts return no ranges and no error.
func Detect(ctx context.Context, serverPort int) ([]Range, error) {
	if runtime.GOOS != "linux" || serverPort <= 0 {
		return nil, nil
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()

	var found []Range
	var errs []string
	readable := 0
	for _, t := range []struct{ name, source string }{{"iptables", "iptables"}, {"ip6tables", "ip6tables"}} {
		out, err := run(ctx, t.name, "-t", "nat", "-S")
		if err != nil {
			errs = append(errs, t.name+": "+err.Error())
			continue
		}
		readable++
		found = append(found, ParseIptables(out, serverPort, t.source)...)
	}
	if out, err := run(ctx, "nft", "list", "ruleset"); err != nil {
		errs = append(errs, "nft: "+err.Error())
	} else {
		readable++
		found = append(found, ParseNft(out, serverPort)...)
	}
	if readable == 0 {
		return nil, fmt.Errorf("could not read NAT rules (%s)", strings.Join(errs, "; "))
	}
	return Merge(found), nil
}
