package porthop

import (
	"context"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// Tag returns the iptables comment (and nft chain suffix) that marks the rules
// FNode manages for a server port. Only rules carrying it are ever removed.
func Tag(serverPort int) string { return "FNode-porthop-" + strconv.Itoa(serverPort) }

// Result says what Ensure found or did.
type Result struct {
	// Action is "exists" (already redirected, nothing changed) or "added".
	Action string
	// Backend is the tool that holds the rule: iptables, ip6tables or nft.
	Backend string
	// Removed counts stale FNode-managed rules (an older range) deleted.
	Removed int
	// V6Err is set when the IPv4 rule is in place but the IPv6 one could not be
	// added (many hosts have no ip6tables NAT); it is not fatal.
	V6Err error
}

func covers(rs []Range, start, end int) (Range, bool) {
	for _, r := range rs {
		if r.Start <= start && r.End >= end {
			return r, true
		}
	}
	return Range{}, false
}

// Covered reports whether one of rs contains the whole range start-end.
func Covered(rs []Range, start, end int) bool {
	_, ok := covers(rs, start, end)
	return ok
}

func redirectArgs(start, end, serverPort int) []string {
	return []string{
		"-p", "udp", "-m", "udp", "--dport", fmt.Sprintf("%d:%d", start, end),
		"-m", "comment", "--comment", Tag(serverPort),
		"-j", "REDIRECT", "--to-ports", strconv.Itoa(serverPort),
	}
}

// pruneIptables deletes this FNode's own tagged rules for serverPort whose range
// differs from start-end, so a changed PortHopping does not leave the old range
// redirected. It returns how many were removed.
func pruneIptables(ctx context.Context, tool, listing string, start, end, serverPort int) int {
	removed := 0
	tag := Tag(serverPort)
	for _, line := range strings.Split(listing, "\n") {
		if !strings.HasPrefix(line, "-A PREROUTING ") || !strings.Contains(line, tag) {
			continue
		}
		rs := ParseIptables(line, serverPort, tool)
		if len(rs) == 0 || (rs[0].Start == start && rs[0].End == end) {
			continue
		}
		fields := strings.Fields(strings.ReplaceAll(line, `"`, ""))
		fields[0] = "-D"
		if _, err := run(ctx, tool, append([]string{"-w", "-t", "nat"}, fields...)...); err == nil {
			removed++
		}
	}
	return removed
}

// ensureIptables makes sure one iptables-family tool redirects start-end.
func ensureIptables(ctx context.Context, tool string, start, end, serverPort int) (res Result, err error) {
	res.Backend = tool
	listing, err := run(ctx, tool, "-w", "-t", "nat", "-S", "PREROUTING")
	if err != nil {
		return res, fmt.Errorf("%s: %w", tool, err)
	}
	if _, ok := covers(ParseIptables(listing, serverPort, tool), start, end); ok {
		res.Action = "exists"
		return res, nil
	}
	args := append([]string{"-w", "-t", "nat", "-A", "PREROUTING"}, redirectArgs(start, end, serverPort)...)
	if _, err = run(ctx, tool, args...); err != nil {
		return res, fmt.Errorf("%s add rule: %w", tool, err)
	}
	res.Action = "added"
	return res, nil
}

const nftTable = "fnode_porthop"

// ensureNft installs the redirect with nftables in FNode's own table, one chain
// per server port, replacing the chain's rule so a changed range is not stacked.
func ensureNft(ctx context.Context, start, end, serverPort int) (Result, error) {
	res := Result{Backend: "nft"}
	chain := "prerouting_" + strconv.Itoa(serverPort)
	rule := fmt.Sprintf("udp dport %d-%d redirect to :%d", start, end, serverPort)
	if out, err := run(ctx, "nft", "list", "chain", "inet", nftTable, chain); err == nil {
		if rs := ParseNft(out, serverPort); len(rs) == 1 && rs[0].Start == start && rs[0].End == end {
			res.Action = "exists"
			return res, nil
		}
	}
	steps := [][]string{
		{"add", "table", "inet", nftTable},
		{"add", "chain", "inet", nftTable, chain, "{ type nat hook prerouting priority dstnat ; }"},
		{"flush", "chain", "inet", nftTable, chain},
		{"add", "rule", "inet", nftTable, chain, rule},
	}
	for _, a := range steps {
		if _, err := run(ctx, "nft", a...); err != nil {
			return res, fmt.Errorf("nft %s: %w", strings.Join(a[:2], " "), err)
		}
	}
	res.Action = "added"
	return res, nil
}

// Ensure makes the host redirect UDP start-end to serverPort, adding the NAT
// rule only when no existing rule (from any tool or any author) already covers
// the range. It prefers iptables (and best-effort ip6tables) and falls back to
// nftables when iptables cannot be used. Rules are not persistent across a
// reboot; FNode calls Ensure on every start. Needs root.
func Ensure(ctx context.Context, start, end, serverPort int) (Result, error) {
	if serverPort <= 0 || serverPort > 65535 || start < 1 || end > 65535 || start >= end {
		return Result{}, fmt.Errorf("invalid hop range %d-%d for port %d", start, end, serverPort)
	}
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()

	// Drop this FNode's own rules for an older range first, so changing
	// PortHopping does not leave the previous range redirected.
	removed := 0
	for _, tool := range []string{"iptables", "ip6tables"} {
		if listing, err := run(ctx, tool, "-w", "-t", "nat", "-S", "PREROUTING"); err == nil {
			removed += pruneIptables(ctx, tool, listing, start, end, serverPort)
		}
	}

	// A rule from any source (nft, someone's own iptables) that already covers
	// the range is enough; do not stack a second one.
	if all, err := Detect(ctx, serverPort); err == nil {
		if r, ok := covers(all, start, end); ok {
			return Result{Action: "exists", Backend: r.Source, Removed: removed}, nil
		}
	}

	res, err := ensureIptables(ctx, "iptables", start, end, serverPort)
	if err != nil {
		nres, nerr := ensureNft(ctx, start, end, serverPort)
		if nerr != nil {
			return res, fmt.Errorf("%v; %v", err, nerr)
		}
		nres.Removed = removed
		return nres, nil
	}
	res.Removed = removed
	if _, v6 := ensureIptables(ctx, "ip6tables", start, end, serverPort); v6 != nil {
		res.V6Err = v6
	}
	return res, nil
}
