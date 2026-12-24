package conf

import (
	"path/filepath"

	"github.com/sagernet/sing-box/option"
)

type SingConfig struct {
	LogConfig           SingLogConfig     `json:"Log"`
	NtpConfig           SingNtpConfig     `json:"NTP"`
	OriginalPath        string            `json:"OriginalPath"`
	ConnectTimeout      int               `json:"ConnectTimeout"`      // dial timeout in seconds, default 5s
	DomainStrategy      string            `json:"DomainStrategy"`      // "prefer_ipv4", "ipv4_only", "prefer_ipv6", "ipv6_only"
	DisableIPv6         bool              `json:"DisableIPv6"`         // block ipv6 traffic immediately to avoid timeouts on IPv4-only hosts
	AutoDetectInterface *bool             `json:"AutoDetectInterface"` // automatically track default network interface and gateway changes (defaults to true)
	CustomOutbounds     []map[string]any  `json:"CustomOutbounds"`
	CustomRouteRules    []CustomRouteRule `json:"CustomRouteRules"`
	// IgnorePanelOutbounds drops every custom outbound the panel syncs to this
	// machine (and the route rules that use them), so a landing node cannot
	// loop through an outbound that points back at itself. The top-level
	// config.json key of the same name sets it for all cores
	// (FNode ignore-panel-outbounds on|off).
	IgnorePanelOutbounds bool `json:"IgnorePanelOutbounds"`
	// IgnorePanelOutboundTags drops only the panel outbounds with these tags.
	IgnorePanelOutboundTags []string `json:"IgnorePanelOutboundTags"`
	// GeneratedDir receives the generated <node>.effective.json and
	// <node>.panel.json debug files. Defaults to "generated" next to the
	// main config file. It is never watched for reloads.
	GeneratedDir string `json:"GeneratedDir"`
	// NetworkRecovery says what FNode does when the VPS network changes (the
	// provider moves the public IP) and outbound DNS lookups start failing:
	// "reset" (default) resets sing-box's DNS sockets and cache, "restart"
	// also restarts the core when resets do not help (at most once per 5
	// minutes), "off" does nothing.
	NetworkRecovery string `json:"NetworkRecovery"`
}

// DefaultGeneratedDir returns the generated-files directory for a config file.
func DefaultGeneratedDir(configPath string) string {
	if abs, err := filepath.Abs(configPath); err == nil {
		configPath = abs
	}
	return filepath.Join(filepath.Dir(configPath), "generated")
}

// SetGeneratedDirs fills an empty GeneratedDir of every sing core with the
// default for configPath.
func (p *Conf) SetGeneratedDirs(configPath string) {
	for i := range p.CoresConfig {
		sc := p.CoresConfig[i].SingConfig
		if sc == nil {
			continue
		}
		if sc.GeneratedDir == "" {
			sc.GeneratedDir = DefaultGeneratedDir(configPath)
		}
		// machine-wide switches from the top level of config.json
		sc.IgnorePanelOutbounds = sc.IgnorePanelOutbounds || p.IgnorePanelOutbounds
		for _, tag := range p.IgnorePanelOutboundTags {
			has := false
			for _, have := range sc.IgnorePanelOutboundTags {
				has = has || have == tag
			}
			if !has {
				sc.IgnorePanelOutboundTags = append(sc.IgnorePanelOutboundTags, tag)
			}
		}
	}
}

// GeneratedDir returns the generated-files directory of the first sing core,
// or the default for configPath.
func (p *Conf) GeneratedDir(configPath string) string {
	for _, c := range p.CoresConfig {
		if c.SingConfig != nil && c.SingConfig.GeneratedDir != "" {
			return c.SingConfig.GeneratedDir
		}
	}
	return DefaultGeneratedDir(configPath)
}

type CustomRouteRule struct {
	Name     string            `json:"name,omitempty"`
	Disabled bool              `json:"disabled,omitempty"`
	Match    CustomRouteMatch  `json:"match"`
	Action   CustomRouteAction `json:"action"`
}

type CustomRouteMatch struct {
	Domains        []string `json:"domains,omitempty"`
	DomainSuffixes []string `json:"domain_suffixes,omitempty"`
	IPCIDRs        []string `json:"ip_cidrs,omitempty"`
	Ports          []string `json:"ports,omitempty"`
	Networks       []string `json:"networks,omitempty"`
	SourceCIDRs    []string `json:"source_cidrs,omitempty"`
	SourcePorts    []string `json:"source_ports,omitempty"`
}

type CustomRouteAction struct {
	Type   string `json:"type"`             // "direct", "block", "route"
	Target string `json:"target,omitempty"` // outbound tag when type is "route"
}

type SingLogConfig struct {
	Disabled  bool   `json:"Disable"`
	Level     string `json:"Level"`
	Output    string `json:"Output"`
	Timestamp bool   `json:"Timestamp"`
}

func NewSingConfig() *SingConfig {
	autoDetect := true
	return &SingConfig{
		LogConfig: SingLogConfig{
			Level:     "error",
			Timestamp: true,
		},
		NtpConfig: SingNtpConfig{
			Enable:     true,
			Server:     "time.apple.com",
			ServerPort: 0,
		},
		ConnectTimeout:      5,
		DomainStrategy:      "prefer_ipv4",
		DisableIPv6:         true,
		AutoDetectInterface: &autoDetect,
	}
}

type SingOptions struct {
	TCPFastOpen              bool                   `json:"EnableTFO"`
	SniffEnabled             bool                   `json:"EnableSniff"`
	SniffOverrideDestination bool                   `json:"SniffOverrideDestination"`
	EnableDNS                bool                   `json:"EnableDNS"`
	DomainStrategy           option.DomainStrategy  `json:"DomainStrategy"`
	FallBackConfigs          *FallBackConfigForSing `json:"FallBackConfigs"`
	Multiplex                *MultiplexConfig       `json:"MultiplexConfig"`
	DisableIPv6              bool                   `json:"DisableIPv6"`
	ConnectTimeout           int                    `json:"ConnectTimeout"`
	Hysteria2Config          *Hysteria2Config       `json:"Hysteria2Config,omitempty"`
}

type Hysteria2Config struct {
	UDPFragment *bool  `json:"UDPFragment,omitempty"` // enable or disable UDP packet fragmentation
	UDPTimeout  string `json:"UDPTimeout,omitempty"`  // custom UDP session timeout, e.g. "60s"
	BrutalDebug bool   `json:"BrutalDebug,omitempty"` // enable sing-box Brutal CC internal debug logs
	// ReuseAddr sets SO_REUSEADDR on the UDP socket. Off by default: FNode is
	// one process, and with it an old socket that lingers after a rebuild can
	// keep receiving datagrams for the port (clients then time out) instead of
	// the new bind failing loudly.
	ReuseAddr bool `json:"ReuseAddr,omitempty"`
	// IgnoreClientBandwidth makes the server use BBR for every client instead
	// of Brutal at the rate the client declares (DownMbps is then forced to 0,
	// otherwise sing-quic rejects clients that declare no rate). BBR backs off
	// on loss, so it is the safe choice behind a provider that flags UDP floods.
	IgnoreClientBandwidth bool `json:"IgnoreClientBandwidth,omitempty"`
	// MaxBrutalMbps caps the server's Brutal send rate in Mbps. Unset = 100,
	// used only when the panel's up_mbps is 0; 0 or -1 = no cap; a positive
	// value also lowers a larger panel up_mbps.
	MaxBrutalMbps *int `json:"MaxBrutalMbps,omitempty"`
	// PortHopping is the client-facing UDP hop range of this node, e.g.
	// "10000-20000" (the panel's `port` column; Xboard never sends it to the
	// node). When set, FNode checks the host for a NAT rule redirecting that
	// range to the node's server_port and adds one if it is missing.
	PortHopping string `json:"PortHopping,omitempty"`
	// PortHoppingNoNAT only checks and logs a missing redirect instead of
	// adding it (for hosts where the firewall is managed elsewhere).
	PortHoppingNoNAT bool `json:"PortHoppingNoNAT,omitempty"`
}

type SingNtpConfig struct {
	Enable     bool   `json:"Enable"`
	Server     string `json:"Server"`
	ServerPort uint16 `json:"ServerPort"`
}

type FallBackConfigForSing struct {
	// sing-box
	FallBack        FallBack            `json:"FallBack"`
	FallBackForALPN map[string]FallBack `json:"FallBackForALPN"`
}

type FallBack struct {
	Server     string `json:"Server"`
	ServerPort string `json:"ServerPort"`
}

type MultiplexConfig struct {
	Enabled bool          `json:"Enable"`
	Padding bool          `json:"Padding"`
	Brutal  BrutalOptions `json:"Brutal"`
}

type BrutalOptions struct {
	Enabled  bool `json:"Enable"`
	UpMbps   int  `json:"UpMbps"`
	DownMbps int  `json:"DownMbps"`
}

func NewSingOptions() *SingOptions {
	return &SingOptions{
		EnableDNS:                false,
		TCPFastOpen:              false,
		SniffEnabled:             true,
		SniffOverrideDestination: true,
		FallBackConfigs:          &FallBackConfigForSing{},
		Multiplex:                &MultiplexConfig{},
	}
}
