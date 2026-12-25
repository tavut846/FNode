# FNode Comprehensive Project Guide & Architecture

## 1. Executive Summary

**FNode** (`github.com/tavut846/FNode`) is a high-performance Go-based backend proxy node agent. It acts as the bridge between a centralized management panel (**Xboard**) and the **sing-box** proxy engine. 

FNode was derived from [V2bX](https://github.com/wyx2685/V2bX) and [V2bX-script](https://github.com/wyx2685/V2bX-script). Unlike V2bX, FNode is **sing-box only** — obsolete Xray and standalone Hysteria cores have been eliminated in favor of a lean, unified, and highly optimized sing-box implementation.

```
                    ┌─────────────────────────────────────────┐
                    │            Xboard Dashboard             │
                    │        (Centralized Panel / API)        │
                    └────────────────────┬────────────────────┘
                                         │  REST API (UniProxy)
                                         ▼
                    ┌─────────────────────────────────────────┐
                    │               FNode Node                │
                    │  ├── api/panel/   (API Client)          │
                    │  ├── conf/        (JSON5 Config & Watch)│
                    │  ├── node/        (Node & Cert Control) │
                    │  ├── limiter/     (Speed & Device Limit)│
                    │  └── core/sing/   (Singbox Core Adapter)│
                    └────────────────────┬────────────────────┘
                                         │  Go API / In-Memory
                                         ▼
                    ┌─────────────────────────────────────────┐
                    │             sing-box Core               │
                    │  ├── Inbound Traffic (VLESS/VMess/etc.) │
                    │  ├── HookServer (Connection Tracker)    │
                    │  └── Outbound Network Routing           │
                    └─────────────────────────────────────────┘
```

---

## 2. Component Roles & Ecosystem

### 2.1 Xboard (`SupportProject/Xboard`)
- The main web panel written in PHP/Laravel.
- Provides RESTful UniProxy endpoints:
  - `GET  /api/v1/server/UniProxy/config`: Node server configuration, port, security settings, transport settings (supports ETag caching).
  - `GET  /api/v1/server/UniProxy/user`: User credentials (UUIDs, passwords), speed limits, device limits (supports ETag caching, MsgPack & JSON streaming).
  - `GET  /api/v1/server/UniProxy/alivelist`: Cluster-wide online IP count per user for device limit enforcement.
  - `POST /api/v1/server/UniProxy/push`: Periodic user traffic upload/download consumption report.
  - `POST /api/v1/server/UniProxy/alive`: Report currently online client IPs associated with user IDs.
- **Authentication**: Every request includes `node_type`, `node_id`, and `token` query parameters.

### 2.2 sing-box (`SupportProject/sing-box`)
- The modern, universal proxy core engine.
- **Server-Side Core (FNode)**:
  FNode does not generate or invoke external sing-box CLI processes or static configuration files. Instead, it drives sing-box **programmatically** via its Go library interface:
  - Inbounds are added dynamically using `box.Router().AddInbound(...)`.
  - Inbounds are deleted via `box.Router().DeleteInbound(tag)`.
  - Users are added/removed on the fly using `core.AddUsers(...)` / `core.DelUsers(...)`.
  - **User Debugging & Tag Formatting**: When users are registered in sing-box inbound options (VLESS, VMess, Shadowsocks, Trojan, TUIC, Hysteria, Hysteria2, AnyTLS), their `Name` field is formatted as `email: [inbound_tag]|uuid` (e.g., `email: [https://domain.com]-shadowsocks:296|11c9573c-abcd-...`), matching the familiar V2bX debugging format. Sing-box logs every inbound connection and packet with this tag, allowing administrators to grep their own token/UUID directly (`grep <token> /var/log/...`) to trace connection events, rate limiting, and rule rejections.
  - Connection interception and byte counting are achieved via `HookServer` (`adapter.ConnectionTracker`), which extracts clean UUIDs (`format.ExtractUUID`) for accurate traffic tracking and tagUUIDs (`format.ExtractTagUUID`) for speed/device rate limit lookups.
- **Client-Side Core (Ecosystem)**:
  Beside serving as the backbone server core for FNode, sing-box is also a preeminent client core powering next-generation cross-platform proxy clients:
  - **Official sing-box Client**: Multiplatform GUI/CLI (iOS, Android, macOS, Windows, Linux).
  - **Karing**: Modern cross-platform proxy utility utilizing sing-box core.
  - **Hiddify**: Universal multi-platform client built on top of the sing-box core engine.
  - **NekoBox**: Feature-rich client on Android and desktop leveraging sing-box core.

### 2.3 Mihomo (Clash.Meta) Client Core (`SupportProject/mihomo-Meta`)
- [Mihomo](https://github.com/MetaCubeX/mihomo.git) (formerly Clash.Meta) is an open-source, rule-based proxy kernel written in Go:
  - **Dominant Client Core**: Mihomo is the primary client core used by the modern Clash ecosystem across Windows, macOS, Linux, and Android.
  - **Client Applications**: Powers applications such as **Clash Verge** / **Clash Verge Rev**, **Clash Mi**, **Clash Nyanpasu**, **Flclash**, and **Mihomo Party**. Most client applications embed Mihomo with customized GUI wrappers, rule converters, and client-specific UX enhancements.
  - **Panel & Node Interoperability**: Xboard provides tailored subscription outputs (`ClashMeta` format) that map nodes directly into Mihomo's extended protocol capabilities (VLESS Reality, Shadowsocks 2022, Hysteria 2, TUIC v5), which FNode terminates and proxies on the server side.

### 2.4 FNode-script (branch `FNode-script`)
- **Lives on its own orphan branch `FNode-script`** (files at the branch root: `install.sh`, `FNode.sh`, `initconfig.sh`, `FNode.service`, `LOGIC.md`, `delete_drafts.py`), not in the `master`/`dev` tree. A script change is pushed to that branch only, so it does not trigger the `Build and Release` workflow (which runs on `master`/`stable`/`dev`) and users get it from `https://raw.githubusercontent.com/tavut846/FNode/FNode-script/<file>` without a new FNode binary. Work on it in a sibling checkout: `git clone -b FNode-script git@github.com:tavut846/FNode.git ../FNode-script`. The `conf/*_test.go` script tests read the scripts via `readScript` (`conf/script_path_test.go`) from `$FNODE_SCRIPT_DIR` or `../../FNode-script` (the sibling checkout next to this repo) and skip when neither exists.
- Contains installation and administration scripts for Linux servers:
  - `install.sh`: Downloads prebuilt binaries, sets up systemd/openrc services, sets file permissions, and initializes `/etc/FNode/`. The systemd service is explicitly configured with `LimitNOFILE=1048576` and `LimitNPROC=512000` to prevent socket descriptor and process exhaustion during high-concurrency proxy traffic. Supports interactive version selection (Latest Release, Pre-release, or Specific Version) as well as direct CLI arguments (`bash install.sh latest`, `bash install.sh pre`, or `bash install.sh <version>`). Supports `FNODE_BRANCH` environment variable (defaults to `FNode-script`, the branch the scripts are fetched from; `FNODE_RAW` is `https://raw.githubusercontent.com/tavut846/FNode/${FNODE_BRANCH}` and the files sit at the branch root) for testing branch scripts. Non-interactive mode (works piped, `curl -fsSL …/install.sh | sudo bash -s -- …`, with no TTY and no prompts): `--mode machine --panel URL --token MACHINE_TOKEN --machine-id ID` or `--mode node --panel URL --token SERVER_TOKEN --node-id ID [--type TYPE]`, plus `--version x.y.z|latest|pre`, `--branch NAME`, `--cert-mode`, `--cert-domain`, An existing `/etc/FNode/config.json` no longer wins over the dashboard flags: it is backed up (`config.json.bak.<time>`) and its `Nodes` block is replaced with the flag entry (`jq`, installed by `install_base`, keeps `Log`/`Cores`; a FNode `Log.Level` of `error`/`fatal`/`panic` is raised to `info` so the panel connection shows in the journal). Without `jq`, or for a JSON5 config, the whole file is rewritten from defaults. `--keep-config` leaves an existing config untouched (the flags are then ignored), `--force` is still accepted from older dashboard commands and does nothing extra, `--print-config` is a dry run and `--print-config --existing PATH` prints PATH merged with the flags. The default FNode log level of a generated config is `info`. `install.sh uninstall --yes` removes FNode without prompts. Small-VPS behaviour (see 6.3.1): only missing packages are installed (`wget curl unzip tar jq`, `cron`, `ca-certificates`; no `socat`, no `apt-get update` when nothing is missing, `--no-install-recommends`), the install stops with a clear message when less than 120 MB of disk is free, only the files FNode needs are unzipped (`geoip.dat`/`geosite.dat` are skipped and no longer copied to `/etc/FNode/`). Every step is checked and the installer stops with what failed and "Nothing was changed" instead of printing success: after the package install it needs a downloader (`wget` or `curl`) and an extractor (`unzip`, else `bsdtar`, `python3` or `busybox unzip`, via `extract_zip`) and retries the package install once with the package manager's output visible; the zip is downloaded (`download_file`, wget then curl, HTTP errors fail, files under 1 MB are rejected) and unpacked into `/usr/local/FNode.new`, the binary must exist and `FNode version --short` must run (wrong architecture, noexec mount), and only then is `/usr/local/FNode` replaced (the old install is kept until the new one is in place, so a failed update leaves the working install). **Version lookup** (`resolve_version`, `resolve_explicit`): `latest` is the newest stable release and `pre` the newest release of any kind (a pre-release channel never falls behind a newer stable release), skipping drafts, `draft-*` tags and releases without `FNode-linux-<arch>.zip`. The GitHub API list is read with `jq` or, without it, an awk JSON walker that does not depend on key order or line breaks; when the API fails (the unauthenticated limit is 60 requests/hour per IP, reported as such; `GITHUB_TOKEN` raises it) the lookup falls back to the `releases/latest` redirect, the `releases.atom` feed and `git ls-remote`, checking each candidate's zip exists. An explicit version (`0.0.22-pre`, `v0.0.22`) is tried with and without the `v`. `FNODE_GH_API`, `FNODE_GH_WEB` and `FNODE_RAW` override the endpoints. **An update never changes the user's files**: `FNode update <version>` (a version and no panel flags) replaces only the binary tree `/usr/local/FNode` and the service unit and restarts; `/etc/FNode/config.json`, `sing_origin.json`, certificates and `generated/` are not written (only missing example JSONs are added), the config is checksummed before and restored if anything changed it, and `FNode.sh` refuses an empty or non-script `install.sh` download instead of reporting success. Only a dashboard install (`--mode ...`) rewrites the `Nodes` block, after a backup. The systemd unit has `ConditionPathIsExecutable=/usr/local/FNode/FNode` (openrc: `start_pre`), so a missing binary no longer restarts every 10 seconds forever. "Restart succeeded" is only printed when the service is really running; a dashboard install whose service does not start prints the last journal lines and exits non-zero. and the systemd unit gets `Environment=GOMEMLIMIT=<70% of RAM>` (RAM under 2 GB) and `MemoryMax=<85% of RAM>` (RAM under 1.5 GB); an openrc service exports the same `GOMEMLIMIT`. A swapfile command is printed when RAM is under 1 GB and there is no swap.
  - `FNode.sh`: Comprehensive management menu (`FNode` CLI command) supporting service control, log inspection, log cleanup, config generation, BBR installation, Caddy installation, and Cloudflare reverse proxy configuration. Includes an enhanced update function (Menu option `2` or `FNode update [latest|pre|<version>]`) providing interactive selection between latest stable releases, rolling pre-releases, and custom pinned versions (options `1`, `2`, `3`). Uses `FNODE_BRANCH` (defaults to `master`) for dynamic script self-upgrades and installer downloads. `FNode install <flags>` forwards flags to `install.sh`, `FNode uninstall --yes` skips the confirmation, `FNode config show [--node] [--summary]` runs the binary's effective-config viewer, and `FNode status` ends with `FNode config status` (panel, masked token, node tags). The script has its own version, `FNODE_SCRIPT_VERSION` (release date, raise it with every pushed change), shown in the menu header and by `FNode script-version`; `FNode update_shell` (menu 14) checks the download before replacing the script and prints old → new. Tests: `conf/script_version_test.go`.
  - `initconfig.sh`: Interactive CLI wizard for creating `/etc/FNode/config.json`. Defaults `DisableIPv6: true` across core and node configurations to eliminate outbound AAAA DNS lookup delays, routing stalls, and transient socket reset errors, while automatically binding inbounds to `[::]` on dual-stack hosts.

### 2.5 Caddy Integration & Reverse Proxy
- Caddy serves as a front-facing reverse proxy and automated SSL certificate manager.
- Supports Cloudflare DNS-01 ACME challenges (`tls { dns cloudflare {env.CLOUDFLARE_API_TOKEN} }`).
- Stores generated certificates in `/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/<domain>/`.
- FNode seamlessly ingests Caddy certificates using `CertMode: "file"`.
- `FNode caddy` (menu 18) keeps Caddy on 443 with no global options block. For Reality self-steal (`dest` = the Caddy site) the separate `FNode caddy-port [port]` (menu 20, `CADDY_HTTPS_PORT` for scripts) moves Caddy to another port (default 8443): it backs up the Caddyfile (`Caddyfile.bak.<timestamp>`), edits only `https_port` in the single global block (creating it at the top if missing, removing it for 443), validates with `caddy validate` (restoring the backup on failure), restarts Caddy and prints the panel fields. Helpers `caddy_*` in `FNode.sh` (branch `FNode-script`), tests in `conf/caddy_port_test.go` and `conf/caddy_setport_test.go`; walk-through in `LOGIC.md` (branch `FNode-script`).
- `FNode sni-split` (menu 22) shares public 443 between the Caddy site, Reality and an AnyTLS node (panel connection port 443, server port 8444): an nginx `stream` block with `ssl_preread` routes by SNI (`/etc/nginx/fnode-stream.conf`, one `include` line in `nginx.conf`, `nginx -t` with rollback, optional removal of a `443 -> 8444` iptables REDIRECT). Without Reality the default backend is the Caddy `https_port`; with Reality (`--reality`) it is the Reality port (8445), which forwards non-Reality visitors to its dest. Details in `LOGIC.md`; code in `FNode.sh` (`sni_split_*`), both on branch `FNode-script`, tests `conf/sni_split_test.go`. AnyTLS clients appear as 127.0.0.1 to FNode.

### 2.6 End-to-End Communication Flow Logic
For an exhaustive analysis with diagrams, payloads, and sequence charts, see [docs/COMMUNICATION_FLOW_LOGIC.md](docs/COMMUNICATION_FLOW_LOGIC.md). The system operates on 6 primary information flows:
1. **FNode → Manager Dashboard**: Heartbeats (`touchNode`), user traffic upload/download bytes (`POST /push`), active device IPs (`POST /alive`).
2. **FNode → Client**: TLS/Reality handshakes, decrypted internet response streaming, token-bucket bandwidth rate limiting, and instant IPv6 blocking (`DisableIPv6`).
3. **Manager Dashboard → FNode**: Dynamic inbound configuration (`GET /config`), user lists with UUIDs, speed and device limits (`GET /user`), cluster-wide online counts (`GET /alivelist`).
4. **Manager Dashboard → Client**: Subscription delivery (`/api/v1/client/subscribe`), node connection profiles (Clash/Sing-box/Shadowrocket), account quotas & expiry headers (`Subscription-Userinfo`).
5. **Client → FNode**: Cryptographic identity handshakes (UUID/password), encapsulated target requests (`host:port`), and upstream client data.
6. **Client → Manager Dashboard**: Web portal account login, subscription updates, plan purchases, payments, and support ticket submissions.

---

## 3. Directory Layout

```
FNode/
├── api/panel/            # Xboard REST API client implementation
│   ├── panel.go          # Client initialization, query parameters, timeouts
│   ├── node.go           # NodeInfo parser, ETag & response hash validation
│   ├── user.go           # User list streaming (MsgPack/JSON), traffic reporting
│   └── utils.go          # Response validation and HTTP error checking
├── build_assets/         # Compiled binaries and release assets
├── cmd/                  # CLI commands powered by Cobra (server, version, etc.)
│   ├── cmd.go            # Root command definition
│   └── server.go         # 'server' command running the node controllers
├── common/               # Shared utility packages
│   ├── counter/          # Atomic traffic counters
│   ├── crypt/            # Cryptographic helpers
│   ├── file/             # File existence and I/O helpers
│   ├── format/           # Tag and string formatting
│   ├── json5/            # JSON5 decoding support
│   ├── rate/             # Token bucket rate limiting
│   ├── systime/          # System timing helpers
│   └── task/             # Periodic task scheduler
├── conf/                 # Configuration structures and file loader
│   ├── cert.go           # CertConfig structure
│   ├── conf.go           # Top-level Conf parser (Log, Cores, Nodes)
│   ├── node.go           # NodeConfig, ApiConfig, Options
│   ├── sing.go           # SingConfig, SingOptions
│   └── watch.go          # Hot-reload file watcher using fsnotify
├── core/                 # Proxy core abstraction layer
│   ├── interface.go      # vCore.Core interface definition
│   ├── selector.go       # Core registry and factory
│   └── sing/             # sing-box implementation
│       ├── sing.go       # Sing struct, lifecycle (Start/Close)
│       ├── node.go       # Node translation (NodeInfo -> option.Inbound)
│       ├── user.go       # User injection and removal
│       └── hook.go       # HookServer (ConnectionTracker, limiter enforcement)
├── docs/                 # Documentation and architecture references
├── example/              # Example configuration files (config.json)
├── limiter/              # Speed limiter, device limiter, and rule audit
│   ├── limiter.go        # Main rate & device limiter (CheckLimit)
│   ├── rule.go           # Protocol & domain rule blocking
│   └── dynamic.go        # Dynamic speed limit calculator
├── main.go               # Program entrypoint (calls cmd.Execute())
├── go.mod / go.sum       # Module dependencies (requires GOEXPERIMENT=jsonv2)
└── SupportProject/       # Upstream references and core sources
    ├── sing-box/         # sing-box source tree
    ├── V2bX/             # Original V2bX upstream reference
    ├── V2bX-script/      # Original V2bX-script reference
    ├── Xboard/           # Xboard panel source
    └── Xboard-Node/      # Native Xboard node implementation
```

---

## 4. Configuration Reference (`/etc/FNode/config.json`)

FNode configuration is JSON5 compatible (permits comments and trailing commas).

```json5
{
  "Log": {
    "Level": "info",       // debug, info (default), warn, error
    "Output": ""          // Path to log file, or empty for stdout
  },
  "Cores": [
    {
      "Type": "sing",     // Only "sing" is supported
      "Log": {
        "Level": "info",
        "Timestamp": true
      },
      "DisableIPv6": true, // Defaults to true: rejects outbound IPv6 immediately to prevent hangs and AAAA lookup delays
      "DomainStrategy": "prefer_ipv4",
      "ConnectTimeout": 5, // Outbound dial timeout in seconds
      "NTP": {
        "Enable": false,
        "Server": "time.apple.com",
        "ServerPort": 0
      },
      "OriginalPath": "/etc/FNode/sing_origin.json" // Optional sing-box base config
    }
  ],
  "Nodes": [
    {
      "Core": "sing",
      "ApiHost": "https://xboard.example.com",
      "ApiKey": "secret_token_from_xboard",
      "NodeID": 1,
      "NodeType": "vless", // vmess, vless, trojan, shadowsocks, hysteria, hysteria2, tuic, anytls
      "Timeout": 30,
      "ListenIP": "0.0.0.0",
      "SendIP": "0.0.0.0",
      "DeviceOnlineMinTraffic": 200, // KB minimum traffic before counting device online
      "TCPKeepAlive": 30,            // seconds idle before the first TCP keepalive probe on every TCP inbound (0 = 30, -1 = off)
      "TCPKeepAliveInterval": 15,    // seconds between probes (0 = 15)
      "MinReportTraffic": 0,
      "TCPFastOpen": false,
      "EnableSniff": true,
      "CertConfig": {
        "CertMode": "file", // file, http, dns, self, none
        "RejectUnknownSni": false,
        "CertDomain": "node1.example.com",
        "CertFile": "/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/node1.example.com/node1.example.com.crt",
        "KeyFile": "/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/node1.example.com/node1.example.com.key",
        "Provider": "cloudflare",
        "Email": "admin@example.com",
        "DNSEnv": {
          "CF_DNS_API_TOKEN": "your_token"
        }
      }
    }
  ]
}
```

### 4.2 Base Configuration (`sing_origin.json`) & Route Rules Persistence

When `OriginalPath` points to a base sing-box config (e.g. `/etc/FNode/sing_origin.json`), FNode seamlessly combines panel-managed controls with native sing-box capabilities:
- **Default origin** (`core/sing/default_origin.json`, embedded as `sing.DefaultOrigin`): outbounds `direct` (`prefer_ipv4`), `direct6` (`prefer_ipv6`) and `block`, `route.auto_detect_interface: true`, and the rules private IPs → block, `bittorrent` → block, TCP 25/465/587 → block, the abuse `domain_regex` list → block, then tcp/udp → direct. `install.sh`, `initconfig.sh` and `FNode.sh` write this exact file. FNode uses it when `OriginalPath` is empty, the file is missing (warning) or the file is invalid (error, until fixed), so a broken origin never stops the core and takes the node offline.
- **Custom Outbounds**: Custom protocol outbounds (`shadowsocks`, `vless`, `vmess`, `trojan`, `hysteria2`, `hysteria`, `tuic`, `anytls`, `ssh`, `socks`, `http`, `shadowtls`, `selector`, `urltest`, etc.) declared in `sing_origin.json` or `CustomOutbounds` are loaded into the core. Complete templates for all protocols are provided in `example/custom_outbound.json`, while `example/sing_origin.json` retains the default configuration generated by FNode install scripts. AnyTLS traffic obfuscation padding schemes can be generated using [`example/anytls_padding_generator.py`](../example/anytls_padding_generator.py).
- **Persistent Routing & Rule Sets**: FNode preserves all base `route.rules` and `route.rule_set` (including remote binary `.srs` rule sets) across dynamic node sync events (`AddNode`/`DelNode`).
- **Node Protection & Anti-Abuse Rules**: The default `sing_origin.json` generated by `initconfig.sh` and `FNode.sh` incorporates multi-layered protection designed for shared nodes:
  - **BitTorrent Protocol Filter**: Matches wire protocol `bittorrent` directly to drop P2P/uTP traffic at packet level and prevent DMCA copyright strikes.
  - **SMTP Anti-Spam Filter**: Blocks outbound TCP traffic on ports 25, 465, and 587 to prevent mail spam abuse and VPS provider account suspension.
  - **SSRF Mitigation**: Rejects private IP ranges (`ip_is_private: true`).
  - **Modernized Domain Regex**: Blocks categorized threat domains without catastrophic backtracking or syntax leaks (using robust character class `[.]`):
    - Torrent trackers, portals, and download clients (`thepiratebay`, `1337x`, `nyaa`, `opentrackr`, `qBittorrent`, `xunlei`)
    - Cryptojacking & mining pools (`ethermine`, `supportxmr`, `nanopool`, `nicehash`, `stratum`)
    - Disposable mail services & spamboxes (`guerrillamail`, `temp-mail`, `10minutemail`, `mailinator`)
    - Carding, credit card validation & DDoS stressers (`bincheck`, `mrchecker`, `ipstresser`, `booter`)
    - Public speedtest scrapers and probe bots (`miaoko`, `flows.pages.dev`)
    - Antivirus honeypots & telemetry reporting (`360`, `guanjia.qq.com`, `rising`, `kingsoft`, `umeng`)
    - Cyber police & reporting portals (`12377`, `12321`, `12315`, `cyberpolice`, `110.qq`)
- **Rule Precedence Chain** (first match wins; same order as xboard-node). Rules 2, 3 and 6 come from each node's panel config and get `inbound: [<node tag>]`, so on a machine running several nodes a node's routes only apply to its own users (rules with their own `inbound`, and `logical` rules, are kept as sent):
  1. Local `CustomRouteRules` from `config.json`
  2. Panel `custom_route_rules` (structured rules, when the panel sends them)
  3. Panel `custom_routes` (raw sing-box rules; `geosite`/`geoip`/`source_geoip` fields are dropped, `geoip: private` becomes `ip_is_private`)
  4. Anti-SSRF Protection (private IPv4 & IPv6 CIDRs blocked)
  5. IPv6 Blocking (when `DisableIPv6: true`)
  6. Panel `routes` from the node's route groups (`block`, `direct`, `proxy`/`route` → `action_value` outbound tag; `dns` routes are not router rules), sorted by route id (the dashboard order: CustomNode's move up/down swaps route ids), since the panel sends them in database row order. `custom_route_rules` and `custom_routes` keep their array order.
  7. Base `sing_origin.json` route rules (custom outbound detours, domain suffixes, rule-sets, regex, protocol blocks)
  8. Fallback final outbound (`direct`)

  A panel rule that targets an outbound tag that does not exist is dropped with a warning instead of failing at connection time with `router: outbound not found`, and the tag is reported to the panel (§4.9) so the CustomNode plugin can add that outbound to the node. Rules to `direct`/`block` are never dropped. Panel route items `geosite:*`/`geoip:*` are skipped with a warning (sing-box 1.12+ removed those databases; `geoip:private` becomes `ip_is_private`). Rules are decoded one by one and, when the router rejects one (`parse rule[i]: ...`), that rule is dropped and the rest applied, so a single bad panel rule no longer leaves the previous routing running.

This eliminates the need to bloat `config.json` with duplicated rules, allowing complex routing and remote rule sets to be maintained cleanly in `sing_origin.json`.

### 4.3 Automatic Hot-Reload & Related Files Monitoring
FNode includes an intelligent filesystem watcher ([`conf/watch.go`](file:///c:/Users/Keanghour/Documents/GitHub/FNode/FNode/conf/watch.go)) active by default (`-w` flag on `FNode server`):
- **Atomic Save Resilience**: Watches parent directories (`filepath.Dir(absPath)`) so inotify watches survive inode replacements caused by `vim`, `nano`, `sed -i`, and file move operations.
- **Related Assets Tracking**: In addition to `/etc/FNode/config.json`, the watcher automatically discovers and monitors `OriginalPath` (`/etc/FNode/sing_origin.json`), `CertFile`, and `KeyFile`. Any modification triggers an automated reload.
- **Safe Validation**: Validates the syntax of the new configuration and existence of declared files before applying; invalid JSON syntax logs an error and safely preserves the currently running configuration without crashing or interrupting active proxies.
- **Timer Debounce**: A 1-second debounce consolidates burst filesystem notifications into a single seamless reload cycle.

### 4.4 Dynamic VPS IP & Network Interface Auto-Detection
To ensure high availability on cloud VPS providers with dynamic or reassigned IP addresses (e.g., Lightsail, AWS, GCP, DHCP lease renewals):
- **Interface & Gateway Monitoring**: `AutoDetectInterface` defaults to `true` across `SingConfig` and sing-box route options. sing-box actively tracks kernel link and default gateway transitions via `InterfaceMonitor` (rtnetlink on Linux), ensuring outbound `direct` dials and DNS resolvers adapt immediately without entering connection timeout loops.
- **Wildcard Socket Binding**: Nodes bind inbounds to `0.0.0.0` (or `::` on dual-stack) and outbounds use `SendIP: "0.0.0.0"`, avoiding hardcoded IP addresses.

### 4.5 Hysteria 2 Transport & Multi-Port Architecture
To maximize throughput and resist ISP UDP QoS throttling without requiring subscription resets or panel variable churn:
- **UDP socket (`Hysteria2Config.ReuseAddr`, default off)**: the inbound's UDP socket is closed (`Inbound.Remove`) before a rebuilt inbound binds. `SO_REUSEADDR` used to be forced on; with it an old socket that lingers after a rebuild can keep receiving datagrams for the port (clients then time out) instead of the new bind failing loudly, and FNode is a single process, so it is opt-in now.
- **Idle behaviour is fixed by the library**: sing-quic's server and client both use `MaxIdleTimeout 30s` and `KeepAlivePeriod 10s` and sing-box does not expose them, so there is nothing to tune in FNode. What FNode controls is not dropping the QUIC connections by rebuilding the inbound (see 4.6.1).
- **Congestion control and "my provider flags UDP floods"** (`core/sing/hysteria2_cc.go`): sing-quic chooses per client. If the client's auth request declares a receive rate (Rx > 0) the server sends with **Brutal** (fixed rate, ignores loss) at `min(Rx, UpMbps)`, and with no limit at all when `UpMbps` is 0; otherwise (or with `IgnoreClientBandwidth` and `DownMbps` 0) it uses **BBR**. Xboard's node config carries only `up_mbps`/`down_mbps` (0 when the dashboard fields are empty) and never `ignore_client_bandwidth`, so an unlimited node plus a client declaring a rate far above its real link (say 1000 Mbps on a 20 Mbps or lossy path) made the VPS send UDP at that fixed rate: upload well above what arrives, heavy loss and resends, which looks like an attack to a provider. FNode now:
  - caps the Brutal rate at `Hysteria2Config.MaxBrutalMbps` (default **100**) when the panel's `up_mbps` is 0, and logs `Hysteria2 Brutal rate limited: ...` at info when the inbound is created (sing-quic gives no per-client hook, so the capped clients themselves are not logged; `BrutalDebug` logs ack rate and loss). `0` or `-1` = no cap; a positive value also lowers a larger panel `up_mbps`; a panel `up_mbps` > 0 is otherwise kept;
  - offers `Hysteria2Config.IgnoreClientBandwidth: true` (local config) to use BBR for every client. FNode then passes `DownMbps` 0, which BBR-for-all requires (with `DownMbps` > 0 a client that declares no rate is rejected as masquerade); the panel's own `ignore_client_bandwidth`, if a panel sends one, is passed through unchanged;
  - the real fix is also available without FNode: set realistic Up/Down in the dashboard node form, which lowers the Brutal cap per node.
  - Tradeoff: Brutal holds its rate through loss, which is why it can be faster on a lossy link, and why it floods when the declared rate is wrong; BBR backs off on loss, so it is gentler and usually slower on a link with random loss (mobile, long-haul).
- **Flexible Masquerade Fallback**: Supports `file://`, `http://`/`https://` reverse proxies, and string/HTML content fallback.
- **UDP Fragmentation & Timeouts**: Configurable via node config or local `Hysteria2Config` (`UDPFragment`, `UDPTimeout`, `BrutalDebug`).
- **Multi-Port Port Hopping**:
  - **Xboard Separation**: Xboard manages `server_port` (backend daemon port, e.g. `443`) and `port` (client port or hopping range, e.g. `10000-20000`).
  - **Linux Host Forwarding**: PREROUTING NAT redirection routes the client range to FNode's daemon port:
    ```bash
    iptables -t nat -A PREROUTING -p udp --dport 10000:20000 -j REDIRECT --to-ports 443
    ```
  - **Automation Script**: Managed via `FNode` maintenance CLI menu option `21` or `FNode porthop` (`FNode.sh` on branch `FNode-script`). `FNode porthop add 10000-20000 443` adds the redirect and saves it in `/etc/FNode/porthop.conf`; `FNode-porthop.service` (OpenRC service on Alpine) restores it at boot, before FNode, and on systemd at every FNode start. Up to script version `2026.12.23` the rule was only written to `/etc/iptables/rules.v4`, which nothing loads without `iptables-persistent`, so it was lost on reboot. Test: `conf/porthop_script_test.go`.
  - **Range detection and NAT redirect** (`common/porthop`, `node/controller.go:logPortHop`): the panel's UniProxy `/config` sends only `server_port`, never the client hop range, so FNode cannot learn the range from Xboard and reads the host instead. When a `hysteria`/`hysteria2` node is added (start and every config reload) it runs in the background (10 s timeout) and never fails the node:
    - **`Hysteria2Config.PortHopping` not set**: it only reports. It reads `iptables -t nat -S`, `ip6tables -t nat -S` and `nft list ruleset`, collects the UDP destination-port ranges that `REDIRECT` (or `DNAT` to this host) to the node's `server_port` (including `multiport --dports` lists and nft sets), merges overlaps, and logs `Port hopping: UDP 10000-20000 -> 443 (iptables)`, or at info `No UDP port hopping range redirects to port 443; ...`. A tool that is missing or unreadable is skipped (reason at debug).
    - **`Hysteria2Config.PortHopping` set** (e.g. `"10000-20000"`, the panel's `port` column; hysteria2 only): FNode makes sure the host redirects that range and **adds the NAT rule when it is missing**. If any existing rule (iptables, ip6tables or nft, tagged or not) already covers the range nothing is added. Otherwise it appends `iptables -t nat -A PREROUTING -p udp -m udp --dport A:B -m comment --comment FNode-porthop-<server_port> -j REDIRECT --to-ports <server_port>` (and the same with `ip6tables`, best effort), or, when iptables cannot be used, an nft rule in FNode's own table `inet fnode_porthop` (chain `prerouting_<server_port>`). Changing the range removes FNode's own tagged rule for the old range (only rules carrying the `FNode-porthop-<server_port>` comment are ever deleted; other rules are never touched). It needs root; on failure it logs an error with the exact `iptables` command to run by hand. Rules are not persistent across a reboot, FNode adds them again at its next start. They are left in place when FNode stops, so hopping keeps working across restarts.
    - **`Hysteria2Config.PortHoppingNoNAT: true`**: check only. A missing redirect is logged as a warning with the manual command and nothing is changed (for hosts whose firewall is managed elsewhere).

### 4.6 Panel Outbounds, Routes & Real-Time WebSocket Sync
Route changes made in the Xboard dashboard reach every FNode server without per-server edits:
- **Panel outbounds** (`core/sing/outbound.go`, `core/sing/apply.go`): the UniProxy config's `custom_outbounds` (`{tag, protocol, settings, proxy_tag}`, as written by the CustomNode plugin; a raw sing-box outbound is accepted too) are converted to sing-box outbounds (`{type: protocol, tag, ...settings}`, `proxy_tag` → `detour`). `custom_routes` (raw sing-box rules), `custom_route_rules` and the node's `routes` are kept on `NodeInfo`.
- **Merge order** (in memory only): `sing_origin.json` outbounds → local `CustomOutbounds` → panel `custom_outbounds` of every node (sorted by node tag). A later source wins on a duplicate tag and a warning is logged. Builtin `direct`/`block` are added only when `sing_origin.json` has no outbounds.
- **Applying**: every `AddNode` and routing change reconciles the outbound set through sing-box's `OutboundManager` using a per-tag hash: new or changed outbounds are created (dependencies first), outbounds that detour through a changed one are recreated too, and outbounds no longer wanted are removed. The router rules are then replaced. A config change that only touches `routes`/`custom_outbounds`/`custom_routes`/`custom_route_rules` (same inbound hash) is applied in place without recreating the inbound or re-adding users. One line is logged per apply: `applied N outbounds (origin a, local b, panel c, builtin d), M rules`.
- **Never written**: FNode never writes `sing_origin.json` or `config.json`. Both are watched (§4.3), so writing them would cause a reload loop and mix generated data into hand-written files.
- **WebSocket push** (`api/panel/ws.go`, `node/ws.go`): on start each node calls `POST /api/v2/server/handshake`. When `websocket.enabled` is true and `ws_url` starts with `ws://`/`wss://`, the node connects to `ws_url?token=…&node_id=…` (one connection per node, state kept per controller), answers `ping` with `pong`, and reconnects with exponential backoff (1s → 60s, with jitter). Events: `sync.config` (same shape as the HTTP config), `sync.users`, `sync.user.delta` (`add`/`remove` by id) and `sync.devices` (uid → IPs, used as the alive list). While the node's WS is connected the HTTP poll still runs every pull interval: `GET /config` and `GET /user`, both ETag-cached (a 304 when unchanged), so changes the panel did not push (hidden nodes, a missed Redis event, a missed user delta) still arrive. `GET /user` is also Xboard's heartbeat: it is the call that refreshes the node's `SERVER_<TYPE>_LAST_CHECK_AT` cache (300s TTL), so skipping it made WS-connected nodes show "Not Running" after 5 minutes and trigger a false offline alert after 30. Devices (alive list) come only from the WS; when it drops, `GET /alivelist` resumes. A reload that fails half way (`failReload`) sets `rebuild`, which forces a full config fetch and rebuild on the next check instead of a panic. A malformed `ws_url` is logged as an error and the node keeps polling. Traffic and alive reports stay on HTTP.
- **Generated files** (`core/sing/effective.go`): after every successful apply FNode atomically writes, per node, `<GeneratedDir>/<node>.effective.json` (the merged sing-box config: inbound without users, outbounds, route rules and rule sets, plus an `_fnode` block listing each outbound's source) and `<node>.panel.json` (the raw panel `routes`, `custom_outbounds`, `custom_routes`, `custom_route_rules`). `GeneratedDir` (in the sing core config) defaults to `generated/` next to `config.json` and is not watched. `<node>` is the node tag with unsafe characters replaced by `_`. Files of removed nodes are deleted. The files are mode 0600 and may contain outbound passwords and keys.
- **CLI**: `FNode config show [-c config.json] [--node <tag|file|part of tag>] [--summary] [--dir <dir>]` prints a per-node summary (outbound tag, type, source, contributing node) followed by the effective JSON.
- **CLI**: `FNode config status [-c config.json] [--dir <dir>]` (`cmd/config_status.go`) prints, per `Nodes` entry, `Panel:` (ApiHost and `machine N, from dashboard` or `node N`), `Token:` (first and last 5 characters; tokens of 10 characters or fewer show only the first) and `Node:` (the running tags read from the effective files; machine-assigned nodes end in `--Panel`, a node entry's tag is shown alone). Node entries claim their tags before a machine entry on the same panel.

### 4.6.3 Route name in the connection log

Every routed connection logs one line at **info** level from `core/sing/hook.go` (`logRoute`), through the core's own sing-box logger (so it follows the core `Log.Level` and the log capture/shipping; it is not shown at `error`/`warn`, set the core log level to `info`). It follows sing-box's `inbound/<type>[<tag>]: inbound connection to <dest>` line:

```
route <name> -> <outbound tag> for <host:port>
route AI Domain - IPv6 (#9) -> direct6 for ab.chatgpt.com:443
```

A missing line means the running binary predates this feature, or the log level is above info. `<name>` is `<remarks> (#<id>)` (the panel route's `remarks` or `name`) when the panel sends one, else `route#<id>`; custom rules use their `name` (else `custom-rule#<i>`), raw `custom_routes` an optional `name`/`remarks` (else `custom-route#<i>`); built-ins are `anti-ssrf` and `ipv6-block`; `default` means no rule matched (final outbound) and `other` a rule FNode did not compile (e.g. `sing_origin.json`). Names with spaces are quoted. Xboard core's `/config` currently selects only `id,match,action,action_value` for routes (`ServerService::getRoutes`), so `route#<id>` is shown until the panel adds `remarks`.

The built-in `direct6` outbound (resolve IPv6 first, `core/sing/route.go:withBuiltinDirect6`) is always provided like `direct`/`block` unless `sing_origin.json`, a local `CustomOutbounds` or the panel defines a `direct6`, so a `sing_origin.json` written before `direct6` existed does not make panel routes to `direct6` get dropped. A panel route to a tag FNode does not have is skipped with the warning `route "<name>" (node [..]) references unknown outbound "<tag>", skipped: ...` and the tag is requested from the panel (`reportMissingOutbounds`).

### 4.6.4 Sniffing (domain recovery for IP destinations)

sing-box 1.13+ ignores the inbound `sniff`/`sniff_override_destination` options; sniffing is the `sniff` rule action. FNode therefore emits, per node with `EnableSniff` (default true), a first router rule `{"action":"sniff","inbound":[<node tag>],"override_destination":<SniffOverrideDestination, default true>}` (`compileScopedRules`, `sniffSettings`), ahead of every route rule. A client that resolves DNS itself and sends an IP (Hiddify with TUN, fakeip-less setups) still gets its TLS/HTTP/QUIC domain recovered, so `domain`/`domain_suffix` panel routes match and `direct6` can resolve IPv6 first. `override_destination` is an FNode patch to the vendored sing-box (`RouteActionSniff.OverrideDestination`, the `FNode-sing` fork, `option/rule_action.go`). Traffic that is not TLS/HTTP/QUIC (or is encrypted SNI/ECH) cannot be sniffed and keeps the IP. Set `EnableSniff: false` on a node to turn it off. The config key is `EnableSniff` (earlier examples wrongly showed `SniffEnabled`).

### 4.6.0 Multiplex (smux) from the Panel

Xboard's node form (VLESS, VMess, Trojan) has a multiplex block that the subscription also hands to clients: `multiplex.enabled`, `.padding`, `.brutal.{enabled,up_mbps,down_mbps}` and the client-only `.protocol`, `.max_connections`, `.min_streams`, `.max_streams`. A client that turns multiplex on talks smux to the server, so the server inbound must have multiplex on too, or the connection fails or hangs. FNode used to read multiplex only from the local `config.json` (`SingOptions.Multiplex`), so a dashboard setting did nothing. Now (`api/panel/multiplex.go`, `core/sing/multiplex.go`):
- The panel's `multiplex` is parsed leniently (booleans and numbers as `0/1`, strings or numbers; `null`, `[]`, `{}` and non-objects mean "the panel did not decide") into `CommonNode.Multiplex`.
- **The panel wins when it sends an `enabled` value** (true or false); padding and Brutal then come from the panel exactly (padding defaults to off when the panel omits it). When the panel sends none, the local `SingOptions.Multiplex` is the fallback, as before. `protocol`, `max_connections`, `min_streams` and `max_streams` are parsed but unused (client options).
- It is applied to vless, vmess, trojan and shadowsocks inbounds, with or without Reality and with any flow (the server wraps the inbound the same way for XTLS Vision).
- `multiplex` is inbound config (not a routing key), so a change in the dashboard rebuilds the inbound.
- One info line per node build: `Multiplex is on` (`source` panel or local config, `padding`, `brutal`) or `Multiplex is off`.
- Brutal needs up and down of at least 1 Mbps (otherwise sing-box refuses to create the inbound and the node would not start): without them FNode runs multiplex without Brutal and warns. With Brutal on it warns that TCP Brutal needs the `brutal` kernel module on the server (`lsmod | grep brutal`).

### 4.6.2 Network Recovery (public IP changed, outbound lookups fail)

Symptom: after the provider changes or re-points the public IP, clients still connect but every outbound lookup fails at once with `lookup <host>: read udp 10.x.x.x:...->1.1.1.1:53: use of closed network connection` (later `file already closed`), after waiting up to ~30 s. sing-box keeps one UDP socket per DNS server; behind the new NAT mapping its replies never arrive, nothing resets the transport, and sing-box's interface monitor only reacts to a default-interface change, not to a changed address on the same interface. `Router.ResetNetwork()` closes those sockets and clears the DNS cache, and the next lookup dials a new socket. FNode now calls it (`core/sing/netrecovery.go`, default on, `Cores[].NetworkRecovery`: `"reset"` default, `"restart"`, `"off"`):
- **Address watcher**: every 10 s the interface name and local IPv4 address of the default route are read (a UDP dial that sends no packet; no third party is contacted). A change is confirmed once 3 s later, logged at WARN (`Network address changed ... old/new`) and followed by a reset. IPv6 is left out because privacy addresses rotate daily.
- **DNS failure watchdog** (the only signal when the public IP changed behind a NAT and the local address did not, as on most clouds): the sing-box log lines of failed lookups (`lookup ...: use of closed network connection`, `file already closed`, `i/o timeout`, `context deadline exceeded`, `network is unreachable`; "no such host" is not counted) are counted; 20 within 10 s reset the network once (WARN), with a 30 s cooldown. It needs the core `Log.Level` to be `error` or more verbose (the default); with `panic`/`fatal` no lines arrive.
- **If resets do not help** (failures again within 2 minutes of the second reset) FNode stops resetting and logs one ERROR (at most every 5 minutes) pointing at the DNS server in `sing_origin.json` (`dns.servers`), UDP 53 egress and the VPS network settings. With `"restart"` it also restarts the core through the config-reload path (`cmd/server.go` `reload`, serialised with file-change reloads), the first time after 5 minutes since the last restart, then 10, 20, 40 and at most 60 minutes while the network stays broken; 10 quiet minutes start over. It cannot loop: an hour of non-stop failures is at most two resets and a handful of restarts.
- `"off"` disables both. Manual workaround at any time: `systemctl restart FNode`.
- Limits: this is recovery built from the symptom's logs; FNode cannot tell that the public IP changed, only that lookups started to fail, and a reset cannot fix a DNS server that is really unreachable.

### 4.6.1 Inbound Stability & TCP Keepalive (idle clients that stop working)

Symptom: after a long idle time the next use of an AnyTLS or Hysteria2 proxy fails until the client reconnects.

What FNode does about it:
- **TCP keepalive on every TCP inbound** (`core/sing/keepalive.go`): the server probes an idle connection after `Options.TCPKeepAlive` seconds (default 30) and then every `Options.TCPKeepAliveInterval` (default 15); `TCPKeepAlive: -1` turns it off. sing-box's own defaults are 300 and 75 seconds, far slower than the 30-120 s after which a home router, CGNAT or firewall forgets an idle mapping. A mapping that is kept alive and a dead peer that is found sooner are all this can do. It does not apply to UDP (Hysteria2, TUIC).
- **No needless inbound rebuilds** (a rebuild drops every live connection and the client only notices after its own idle timeout): the panel's HTTP `/config` adds `base_config` (the push/pull intervals) while the full `sync.config` it pushes on every WebSocket connect does not, so the same config used to look changed and the inbound was recreated right after start-up (the double "tcp server started" in the journal) and again after a panel-side change. `base_config` is now excluded from `InboundHash` (`notInboundKeys` in `api/panel/node.go`), intervals are applied without a rebuild (`Controller.applyIntervals`), a pushed config without intervals keeps the known ones, and a config whose inbound and routing hashes are unchanged is a no-op. Routing-only changes never rebuild the inbound; user changes are applied in place for every protocol including AnyTLS (the sing-box fork's inbound implements `UpdateUsers`).
- **Every rebuild is logged at info** with the reason: `Node changed, recreating its inbound (live connections are dropped)` with `reason` (`inbound config changed`, `the previous reload failed`) and the old and new hash, `Inbound created` for a new inbound, and `Recreating inbound (live connections are dropped)` for the (unlikely) in-place user update failure. A pending certificate (`cert_config` file missing) keeps the running inbound and re-fetches the config; it rebuilds once, when the file appears.
- `recreateInbound` no longer takes the users lock it already holds.

What FNode cannot fix: the sing-anytls client keeps idle sessions in a pool and reuses one without checking it (the library has no active keepalive), so a session dropped by a middlebox only fails on first use. On the client set a short `idle_session_check_interval`/`idle_session_timeout` (about 30 s) and `min_idle_session: 0` so stale sessions are not kept. Hysteria2's QUIC idle timeout (30 s) and keepalive (10 s) are fixed in the library on both sides.

### 4.7 Machine Mode (Per-Server Token)
An Xboard *machine* groups nodes under one token (`MachineController`, `ServerV2` middleware). A `Nodes` entry whose `ApiConfig` has `MachineID > 0` runs in machine mode (`node/machine.go`):
- **Config**: `ApiHost`, `MachineID`, and the machine token in `MachineToken` (falls back to `ApiKey`). `NodeID`/`NodeType` are ignored; `Options` is the template for every node of the machine (`Name` gets `-<node id>` appended).
- **Discovery**: `POST /api/v2/server/machine/nodes` (`machine_id` + `token`) returns `[{id, type, name}]` and `base_config` intervals (pull < 30s and push < 10s fall back to 60s). One `Controller` per supported node uses `/api/v2/server/{config,user,push,alive,alivelist}` with `machine_id`, `token` and `node_id`; the node type is read from the config's `protocol` (`hysteria` + `version: 2` → `hysteria2`). Unsupported types are skipped with one warning. A node that fails to start is retried on the next discovery.
- **Node set changes**: the machine WebSocket (`ws_url?token=..&machine_id=..`) multiplexes all nodes; node events carry `node_id` and are routed to that controller, `sync.nodes` starts/stops controllers. The node list is also re-polled every pull interval.
- **Status**: every push interval `POST /api/v2/server/machine/status` with `cpu`, `mem{total,used}`, `swap`, `disk`, `net{in_speed,out_speed}` (sampled from `/proc` and `statfs` by `common/sysinfo`) plus `"client":"fnode","version":"<ver>"`.
- **Server token without `NodeType`**: a plain node entry (`ApiKey` + `NodeID`) without `NodeType` also uses the v2 endpoints and detects the type. With `NodeType` set, the v1 UniProxy behaviour is unchanged, except that when the v1 config request fails at start (e.g. `NodeType` does not match the panel node) FNode retries through the v2 API with the panel's type and logs a warning.
- **Local entries vs dashboard machine**: when a standalone entry and a machine entry in `config.json` name the same panel node (same `ApiHost` and node id), the standalone entry runs it and the machine skips it (one warning), so the two never fight over the same inbound tag and port. A node listed twice as standalone entries runs once.

### 4.7.1 Start-up Resilience
`node.Node.Start` never gives up on an entry: a machine or node that fails to start (panel unreachable at boot, `the panel has no users for this node yet`, a certificate error...) is logged and retried in the background (10s doubling to 2 min) until it starts or FNode stops; the other entries start normally. A reload that fails after the old inbound was removed no longer panics the process: the node is marked for rebuild and the next config check fetches the full config (`ResetConfigCache`) and recreates it. The machine's log shipper starts before the first panel request, so start-up errors reach the dashboard once the panel is reachable.

### 4.8 REALITY Mapping, Probe Logging & Dependency Tracking
- **Panel mapping** (`core/sing/node.go`, `core/sing/reality.go`): Xboard sends `tls: 2` and `reality_settings` as `tls_settings` (`server_name`, `server_port` as a string, `private_key`, `short_id` as one string or null, `public_key` for clients only) plus the top-level `flow`. FNode builds `tls.server_name`, a handshake destination `server_name:server_port` (or `dest[:port]`, default 443), the base64url `private_key` (standard base64 and `=` padding are normalised), and `short_id` as a list (comma-separated allowed; empty or null means the empty id, which sing-box accepts when the list is empty). Short ids that are odd-length, non-hex or longer than 8 bytes fail the node with a message naming `short_id`. sing-box supports one server name per inbound; `max_time_difference` is not sent by Xboard and stays unset.
- **Tests**: `core/sing/reality_test.go` starts a vless+reality server from a panel-style config, a local TLS 1.3 camouflage site, and a sing-box vless+reality client (needs `-tags with_utls`, the test skips otherwise): `xtls-rprx-vision` and plain, with a short id, a list, a short one and an empty one all connect; a client with a wrong public key is rejected and forwarded to the destination.
- **Rejected connections** (`core/sing/logcapture.go`, `core/sing/rejectlog.go`): sing-box writes its log to a pipe that FNode forwards to the configured `Log.Output` and `Log.Level`. `TLS handshake: REALITY: processed invalid connection` is the only thing sing-box says about a client that fails REALITY (wrong public key, short id, server name (SNI) or clock, TLS below 1.3, or a scanner); the utls library explains why only at **trace** level (`Log.Level: trace` prints `hs.c.ClientShortId`, `forwarded SNI`, ...), so FNode cannot name the exact reason below that. The raw line stays at debug; FNode counts it per inbound and logs **one WARN per inbound and reason per minute** (the first reject at once, then the count of the rest with the top source addresses): `Reality rejected N connection(s) on inbound/vless[<tag>] from <ip> xN: no valid Reality handshake ...`. The WARN carries the `tag` field, so it lands in that node's panel log at warn/info. Two more reasons get the same treatment: `flow mismatch: expected X, but got Y` (VLESS client flow differs from the node's; sing-box does not say which user, only the source address) and `REALITY: failed to dial dest: ...` (the handshake destination is unreachable from this server, so every client of the node fails). A busy public node that scanners keep probing therefore logs one WARN a minute.
- **Inbound start-up lines** (`core/sing/inboundlog.go`): every inbound logs one info line `Inbound created` with `node_id`, `tag`, `type`, `listen` (ip:port), `multiplex` and, for REALITY, `reality`, `server_name`, `dest` (host:port), `short_ids` (a count) and `flow`; keys, short ids and users are never printed. An inbound that cannot be built (bad private key, short id, missing dest) logs `Inbound cannot be built: ...` and one that cannot listen logs `Inbound failed to start: ...` (with a hint for a port already in use or a permission error), both at ERROR with `node_id`, `tag`, `type`, `port`. 10 minutes after an inbound is created without a single connection reaching the router (`HookServer.Accepted`), FNode warns once: `No client has connected to vless:<port> in 10m - check the firewall / cloud security list for this port, the DNS name of the node host, and the client's config` (plus `(this node has 0 users)` when it has none). Connections that fail the REALITY handshake do not count as connected.
- **Dependency**: REALITY comes from `github.com/xtls/reality` via the sing-box fork. `.github/dependabot.yml` opens a separate weekly PR for it; newer releases may require a newer Go toolchain than the `go` line in `go.mod`.

### 4.9 Log Shipping to the Panel
`common/logship` ships FNode and sing-box logs to the CustomNode plugin (`POST /api/v2/custom-node/logs`, `api/panel/logs.go`). A `Shipper` (one per machine, or one per standalone node) owns a 2000-entry ring buffer, filters by the panel's `log_mode` (default `info` until the panel answers), and flushes every `flush_interval` seconds (response field, default 10), at 200 entries, in batches of at most 500 with messages capped at 4096 bytes. Each push also carries `client: "fnode"`, `version`, `dropped` (entries lost to the full buffer since the last push) and `missing_outbounds` (`{"<node id>": ["tag", ...]}`, outbound tags the node's routes use but FNode does not have; a change is pushed at once). The response may carry `node_modes` (`{"<node id>": "debug"}`, the per-node modes chosen inside a machine), which replaces the per-node overrides. A failed push keeps the entries, logs one local warning (`logship` field, never shipped) and backs off (5s doubling to 2 min); HTTP 404 backs off 10 minutes; mode `off` clears the buffer and only polls with `entries: []` every 60s. **Standby** (CustomNode 1.13): the push response may carry `ship` (bool, absent = true) and `retain_seconds` (default 300), and `custom_node.log_mode` events may carry the same fields (absent = unchanged; per-node events carry no `ship`). With `ship: false` the shipper keeps collecting at the real `log_mode` level, trims the ring to entries newer than `retain_seconds` and at most 5000, sends no entries, but still sends an empty poll every `flush_interval` so the panel's connection status stays current and a change of `ship` is noticed over plain HTTP. When `ship` turns true (response or WS event) the flusher wakes and sends the backlog at once, oldest first, in batches of 500, keeping each entry's original `time`. `ship` never changes the mode: `off` stays the user's explicit off (and drops the ring); lowering the mode filters the ring as before. `custom_node.log_mode` WS events set the machine-wide mode (`node_id` null, which also clears per-node overrides) or one node's mode. The `Hub` routes entries from two sources: a logrus hook (`InstallLogrus` in `cmd/server.go`, which also wraps the formatter so the console keeps the configured level while the logger level is raised for the panel) and the sing-box log capture (`core/sing/logcapture.go`), attributing entries to nodes through the controller tag (`inbound/vless[<tag>]`). Shipper diagnostics carry the `logship` field and are never re-shipped.

### sing-box core version & the patched fork (v1.15.0-alpha.13)

`go.mod` requires `github.com/sagernet/sing-box v1.15.0-alpha.13` and replaces it with `github.com/tavut846/FNode-sing v1.15.0-alpha.13-fnode.4` (public repo, so no GOPRIVATE, deploy key or vendoring is needed; the fork keeps the module path `github.com/sagernet/sing-box`). The old vendored `third_party/sing-box` is gone. **1.15.0-alpha.13 is an alpha**: the latest stable upstream is v1.14.4, and the fork keeps a stable base too (branch `fnode-1.14`, tag `v1.14.4-fnode.2`, which also carries the xhttp transport (patch 5); to use it set both lines in `go.mod` to v1.14.4 / `v1.14.4-fnode.2` and run `go mod tidy`). Branches: `main`/`fnode` = upstream v1.15.0-alpha.13 + patches. The fork has one commit per patch on top of the upstream tag (the `fnode.2` tag is on branch `xhttp`, which is `fnode` plus the 5th patch; the `fnode.3` tag adds the 6th and `fnode.4` the 7th):

1. `InboundManager.Remove(tag)` / `OutboundManager.Remove(tag)` and start-after-boot: `Create` replaces a same-tag entry and, once the box is started, starts the new inbound/outbound in its own lifecycle scope; `Remove` closes that scope, so the port is released. An outbound that another outbound depends on cannot be removed.
2. `Router.UpdateRules(rules, ruleSets)` (live route swap, used by `core/sing/apply.go`).
3. `UpdateUsers` / `UpdateUsersByOptions` on the user-based inbounds (vless, vmess, trojan, tuic, hysteria2, anytls, naive, shadowsocks, socks; not `http` on 1.15, whose authenticator moved into sing's HTTP server and which FNode does not use), so user deltas do not drop connections.
4. `override_destination` on the `sniff` rule action (section 4.6.4).
5. Server-side `xhttp` v2ray transport (Xray SplitHTTP) for vless, vmess and trojan inbounds: `transport/v2rayxhttp/` (ported from Xray-core v1.260327.0, MPL-2.0 headers and `LICENSE.MPL-2.0` kept), options in `option/v2ray_xhttp.go`. Added in tag `v1.15.0-alpha.13-fnode.2`.
6. Shadowsocks AEAD (pre-2022 ciphers such as `aes-128-gcm`) multi-user inbound: remembers which user key last matched each UDP source address (`protocol/shadowsocks/service_multi_aead.go`). Such a packet does not name its user, so upstream tries every user key for every UDP packet (about 1 ms of CPU per packet with 1000 users, enough for one UDP stream to fill a 1-core VPS). The first packet of a new source and packets that match no user are still searched; TCP and the 2022 ciphers are unchanged. Added in tag `v1.15.0-alpha.13-fnode.3`; not in the stable `v1.14.4-fnode.2`.
7. UDP over TCP (always used by AnyTLS): the magic address `sp.v2.udp-over-tcp.arpa` is no longer kept as the connection's domain (`common/uot/router.go`), and `override_destination` only uses a domain found in the traffic (`route/route.go`). Before, with `SniffOverrideDestination` on (the default), STUN, DNS, NTP and DTLS over AnyTLS were sent to the magic address and failed (`lookup sp.v2.udp-over-tcp.arpa: NXDOMAIN`), and domain rules, block rules included, did not see the requested domain of that UDP traffic. Added in tag `v1.15.0-alpha.13-fnode.4`; not in the stable `v1.14.4-fnode.2`.

#### XHTTP (Xray SplitHTTP) transport

Panel nodes of network `xhttp` (alias `splithttp`, for vless, vmess and trojan) use the `xhttp` v2ray transport added to the fork in patch 5 (since tag `v1.15.0-alpha.13-fnode.2`). `core/sing/xhttp.go` (`xhttpTransportOptions`) builds the transport from the panel's `network_settings`; there is no longer a guard that rejects xhttp nodes. A core without the transport (plain upstream sing-box, or the stable `fnode-1.14` fork base, which has no xhttp) fails such a node at start with sing-box's `unknown transport type: xhttp`; it is never mapped to `httpupgrade` (an Xray/Mihomo XHTTP client cannot talk to that). Nodes with an unknown network still fall back to plain TCP (existing behaviour).

- **Panel mapping** (`core/sing/node.go`, `core/sing/reality.go`): Xboard sends `tls: 2` and `reality_settings` as `tls_settings` (`server_name`, `server_port` as a string, `private_key`, `short_id` as one string or null, `public_key` for clients only) plus the top-level `flow`. FNode builds `tls.server_name`, a handshake destination `server_name:server_port` (or `dest[:port]`, default 443), the base64url `private_key` (standard base64 and `=` padding are normalised), and `short_id` as a list (comma-separated allowed; empty or null means the empty id, which sing-box accepts when the list is empty). Short ids that are odd-length, non-hex or longer than 8 bytes fail the node with a message naming `short_id`. sing-box supports one server name per inbound; `max_time_difference` is not sent by Xboard and stays unset.
- **Tests**: `core/sing/reality_test.go` starts a vless+reality server from a panel-style config, a local TLS 1.3 camouflage site, and a sing-box vless+reality client (needs `-tags with_utls`, the test skips otherwise): `xtls-rprx-vision` and plain, with a short id, a list, a short one and an empty one all connect; a client with a wrong public key is rejected and forwarded to the destination.
- **Rejected connections** (`core/sing/logcapture.go`, `core/sing/rejectlog.go`): sing-box writes its log to a pipe that FNode forwards to the configured `Log.Output` and `Log.Level`. `TLS handshake: REALITY: processed invalid connection` is the only thing sing-box says about a client that fails REALITY (wrong public key, short id, server name (SNI) or clock, TLS below 1.3, or a scanner); the utls library explains why only at **trace** level (`Log.Level: trace` prints `hs.c.ClientShortId`, `forwarded SNI`, ...), so FNode cannot name the exact reason below that. The raw line stays at debug; FNode counts it per inbound and logs **one WARN per inbound and reason per minute** (the first reject at once, then the count of the rest with the top source addresses): `Reality rejected N connection(s) on inbound/vless[<tag>] from <ip> xN: no valid Reality handshake ...`. The WARN carries the `tag` field, so it lands in that node's panel log at warn/info. Two more reasons get the same treatment: `flow mismatch: expected X, but got Y` (VLESS client flow differs from the node's; sing-box does not say which user, only the source address) and `REALITY: failed to dial dest: ...` (the handshake destination is unreachable from this server, so every client of the node fails). A busy public node that scanners keep probing therefore logs one WARN a minute.
- **Inbound start-up lines** (`core/sing/inboundlog.go`): every inbound logs one info line `Inbound created` with `node_id`, `tag`, `type`, `listen` (ip:port), `multiplex` and, for REALITY, `reality`, `server_name`, `dest` (host:port), `short_ids` (a count) and `flow`; keys, short ids and users are never printed. An inbound that cannot be built (bad private key, short id, missing dest) logs `Inbound cannot be built: ...` and one that cannot listen logs `Inbound failed to start: ...` (with a hint for a port already in use or a permission error), both at ERROR with `node_id`, `tag`, `type`, `port`. 10 minutes after an inbound is created without a single connection reaching the router (`HookServer.Accepted`), FNode warns once: `No client has connected to vless:<port> in 10m - check the firewall / cloud security list for this port, the DNS name of the node host, and the client's config` (plus `(this node has 0 users)` when it has none). Connections that fail the REALITY handshake do not count as connected.
- **Dependency**: REALITY comes from `github.com/xtls/reality` via the sing-box fork. `.github/dependabot.yml` opens a separate weekly PR for it; newer releases may require a newer Go toolchain than the `go` line in `go.mod`.

### 4.9 Log Shipping to the Panel
`common/logship` ships FNode and sing-box logs to the CustomNode plugin (`POST /api/v2/custom-node/logs`, `api/panel/logs.go`). A `Shipper` (one per machine, or one per standalone node) owns a 2000-entry ring buffer, filters by the panel's `log_mode` (default `info` until the panel answers), and flushes every `flush_interval` seconds (response field, default 10), at 200 entries, in batches of at most 500 with messages capped at 4096 bytes. Each push also carries `client: "fnode"`, `version`, `dropped` (entries lost to the full buffer since the last push) and `missing_outbounds` (`{"<node id>": ["tag", ...]}`, outbound tags the node's routes use but FNode does not have; a change is pushed at once). The response may carry `node_modes` (`{"<node id>": "debug"}`, the per-node modes chosen inside a machine), which replaces the per-node overrides. A failed push keeps the entries, logs one local warning (`logship` field, never shipped) and backs off (5s doubling to 2 min); HTTP 404 backs off 10 minutes; mode `off` clears the buffer and only polls with `entries: []` every 60s. **Standby** (CustomNode 1.13): the push response may carry `ship` (bool, absent = true) and `retain_seconds` (default 300), and `custom_node.log_mode` events may carry the same fields (absent = unchanged; per-node events carry no `ship`). With `ship: false` the shipper keeps collecting at the real `log_mode` level, trims the ring to entries newer than `retain_seconds` and at most 5000, sends no entries, but still sends an empty poll every `flush_interval` so the panel's connection status stays current and a change of `ship` is noticed over plain HTTP. When `ship` turns true (response or WS event) the flusher wakes and sends the backlog at once, oldest first, in batches of 500, keeping each entry's original `time`. `ship` never changes the mode: `off` stays the user's explicit off (and drops the ring); lowering the mode filters the ring as before. `custom_node.log_mode` WS events set the machine-wide mode (`node_id` null, which also clears per-node overrides) or one node's mode. The `Hub` routes entries from two sources: a logrus hook (`InstallLogrus` in `cmd/server.go`, which also wraps the formatter so the console keeps the configured level while the logger level is raised for the panel) and the sing-box log capture (`core/sing/logcapture.go`), attributing entries to nodes through the controller tag (`inbound/vless[<tag>]`). Shipper diagnostics carry the `logship` field and are never re-shipped.

### sing-box core version & the patched fork (v1.15.0-alpha.13)

`go.mod` requires `github.com/sagernet/sing-box v1.15.0-alpha.13` and replaces it with `github.com/tavut846/FNode-sing v1.15.0-alpha.13-fnode.4` (public repo, so no GOPRIVATE, deploy key or vendoring is needed; the fork keeps the module path `github.com/sagernet/sing-box`). The old vendored `third_party/sing-box` is gone. **1.15.0-alpha.13 is an alpha**: the latest stable upstream is v1.14.4, and the fork keeps a stable base too (branch `fnode-1.14`, tag `v1.14.4-fnode.2`, which also carries the xhttp transport (patch 5); to use it set both lines in `go.mod` to v1.14.4 / `v1.14.4-fnode.2` and run `go mod tidy`). Branches: `main`/`fnode` = upstream v1.15.0-alpha.13 + patches. The fork has one commit per patch on top of the upstream tag (the `fnode.2` tag is on branch `xhttp`, which is `fnode` plus the 5th patch; the `fnode.3` tag adds the 6th and `fnode.4` the 7th):

1. `InboundManager.Remove(tag)` / `OutboundManager.Remove(tag)` and start-after-boot: `Create` replaces a same-tag entry and, once the box is started, starts the new inbound/outbound in its own lifecycle scope; `Remove` closes that scope, so the port is released. An outbound that another outbound depends on cannot be removed.
2. `Router.UpdateRules(rules, ruleSets)` (live route swap, used by `core/sing/apply.go`).
3. `UpdateUsers` / `UpdateUsersByOptions` on the user-based inbounds (vless, vmess, trojan, tuic, hysteria2, anytls, naive, shadowsocks, socks; not `http` on 1.15, whose authenticator moved into sing's HTTP server and which FNode does not use), so user deltas do not drop connections.
4. `override_destination` on the `sniff` rule action (section 4.6.4).
5. Server-side `xhttp` v2ray transport (Xray SplitHTTP) for vless, vmess and trojan inbounds: `transport/v2rayxhttp/` (ported from Xray-core v1.260327.0, MPL-2.0 headers and `LICENSE.MPL-2.0` kept), options in `option/v2ray_xhttp.go`. Added in tag `v1.15.0-alpha.13-fnode.2`.
6. Shadowsocks AEAD (pre-2022 ciphers such as `aes-128-gcm`) multi-user inbound: remembers which user key last matched each UDP source address (`protocol/shadowsocks/service_multi_aead.go`). Such a packet does not name its user, so upstream tries every user key for every UDP packet (about 1 ms of CPU per packet with 1000 users, enough for one UDP stream to fill a 1-core VPS). The first packet of a new source and packets that match no user are still searched; TCP and the 2022 ciphers are unchanged. Added in tag `v1.15.0-alpha.13-fnode.3`; not in the stable `v1.14.4-fnode.2`.
7. UDP over TCP (always used by AnyTLS): the magic address `sp.v2.udp-over-tcp.arpa` is no longer kept as the connection's domain (`common/uot/router.go`), and `override_destination` only uses a domain found in the traffic (`route/route.go`). Before, with `SniffOverrideDestination` on (the default), STUN, DNS, NTP and DTLS over AnyTLS were sent to the magic address and failed (`lookup sp.v2.udp-over-tcp.arpa: NXDOMAIN`), and domain rules, block rules included, did not see the requested domain of that UDP traffic. Added in tag `v1.15.0-alpha.13-fnode.4`; not in the stable `v1.14.4-fnode.2`.

#### XHTTP (Xray SplitHTTP) transport

Panel nodes of network `xhttp` (alias `splithttp`, for vless, vmess and trojan) need a sing-box core that carries an `xhttp` v2ray transport. Upstream sing-box has none, and `v1.15.0-alpha.13-fnode.1` (the tag in `go.mod`) has none either, so FNode **rejects** such a node with `network "xhttp" is not supported: this FNode build's sing-box core has no XHTTP transport` (`core/sing/xhttp.go`, `errXHTTPUnsupported`). It used to map `xhttp` to `httpupgrade`, which an Xray/Mihomo XHTTP client cannot talk to, so the node looked healthy in the panel and never carried traffic. Nodes with an unknown network still fall back to plain TCP (existing behaviour).

Source status: a server-side (inbound) XHTTP transport is implemented in a local branch `xhttp` of the fork (`transport/v2rayxhttp/`, ported from Xray-core v1.260327.0 `transport/internet/splithttp`, MPL-2.0 headers and `LICENSE.MPL-2.0` kept; options in `option/v2ray_xhttp.go`, type `xhttp` in the v2ray transport registry). It is not pushed or tagged. Once a fork tag containing it is referenced from `go.mod`, `xhttpTransportOptions` builds the transport with no further FNode change.

- **Panel mapping**: the panel's `network_settings` object is Xray's SplitHTTP JSON (`path`, `host`, `mode`, `extra`, `xPaddingBytes`, ...), the same object v2node unmarshals into Xray's `SplitHTTPSettings`. FNode passes it unchanged to the core as `{"type":"xhttp", ...}`; the core accepts all Xray field names (client-only ones such as `xmux`, `downloadSettings`, `headers` are parsed and ignored), validates them like Xray's `Build()`, and applies `extra` the same way (everything but `host`/`path`/`mode` is replaced by `extra`).
- **Scope (server only)**: `packet-up`, `stream-up` and `stream-one` over HTTP/1.1, h2 (with TLS) and h2c; x-padding (repeat-x, tokenish, header/cookie/query/queryInHeader), session/seq placement, uplink data in body/header/cookie. Not implemented: HTTP/3 (QUIC) XHTTP, UNIX-socket listeners, xmux, the browser dialer, `downloadSettings` (split up/down paths), and the whole client side (an `xhttp` outbound errors). Reality over XHTTP is not covered by any test.
- **Cookie/header uplink**: such POSTs must stay below the server's header limit (`serverMaxHeaderBytes`, default 8192); set `scMaxEachPostBytes` low (e.g. 4000) on both client and server, as with Xray itself.
- **Verification**: `core/sing/xhttp_interop_test.go` runs a real Xray client (binary given by `XRAY_BIN`, e.g. `go build github.com/xtls/xray-core/main`) against an FNode inbound built from a panel-style config and sends 20-300 kB through it; the test skips itself when `XRAY_BIN` is unset. Run with a real Xray 26.3.27 client (built from the module cache) against fork tag `fnode.2`: all 11 cases passed. Covered: packet-up, stream-up, stream-one, auto, host and multi-segment path, TLS h2 for all three modes, obfs tokenish x-padding with session/seq in headers (via `extra`), uplink data in cookie and header. Unit tests: `option/v2ray_xhttp_test.go`, `transport/v2rayxhttp/server_test.go` in the fork. Not tested: vmess/trojan carrying real XHTTP traffic (only their inbound options), Mihomo/Clash Meta, Hiddify, v2rayN or any other client, long-running soak or load.

Updating the core: in the fork, rebase the patch commits onto the new upstream tag (fix API changes), build and vet it with the FNode tags, tag it `<upstream tag>-fnode.N`, push, then change the `require` and `replace` lines in FNode's `go.mod`, run `go mod tidy` and the tests (`TestLiveBox_AddDelReAddNodeAndUsers` proves add/delete/re-add on a started box). 1.15 adaptations in the fork: sing-anytls moved to `github.com/sagernet/sing-anytls` with a `MultiService[string].UpdateUsers(names, passwords)` signature, the `adapter.Router` test mocks need `UpdateRules`. FNode itself needed no source change for 1.15.0-alpha.13 (earlier 1.14 adaptations: `box.Context` takes the `CertificateProviderRegistry`, `HookServer` implements `RoutedFlow`, the log factory buffers until `Start()`). Licence: the fork is GPL-3.0-or-later with sing-box's extra no-name term (see its LICENSE and README); FNode release binaries correspond to the fork source at the tag in `go.mod`.

### Config migration (schema version 2)

`cmd/migrate.go` runs `common/migrate` at every start, before the config is loaded (so also after a panel/`FNode update` restart). Config without `"SchemaVersion"` (or below 2) is migrated once: the files are converted, a `<file>.bak-YYYYMMDD-HHMMSS` backup is written next to every changed file, one `Config migration (...)` log line per change is written, and `"SchemaVersion": 2` is inserted into `config.json` as text (comments stay). Idempotent: a migrated config reports no change and writes no backup. Rules (`common/migrate/rules.go`), applied to each `Cores[].OriginalPath` (sing_origin.json):

| Old | New |
|---|---|
| `dns.servers[].address` (`udp://`, `tcp://`, `tls://`, `https://`, `h3://`, `quic://`, bare IP, `local`, `dhcp`) | typed server (`type`, `server`, `server_port`, `path`, `tls`); `address_resolver`/`address_strategy` -> `domain_resolver {server, strategy}`; `fakeip`/`rcode` are reported, convert by hand |
| `route.geoip`, `route.geosite` sections | removed |
| rule `geoip: ["private"]` | `ip_is_private: true` |
| rule with any other `geoip`/`geosite`/`source_geoip` | rule removed (dropping only the field would widen it) |
| remote rule-set `download_detour: X` | `http_client: {detour: X}` |
| `dns.independent_cache`, `experimental.cache_file.store_rdrc` | removed |
| 2+ DNS servers and no `route.default_domain_resolver` | set to the `local`-type server, else `dns.final`, else the first |

After writing, `sing.CheckConfig` validates with sing-box itself (strict parse + `box.New`, nothing started or bound). On failure every changed file is restored from memory and the error is `ErrRolledBack`. If the running binary was installed by a remote update (marker `<exe>.updating`, written by `selfupdate.Apply`), `selfupdate.Rollback` also puts `<exe>.old` back, stores the reason in `<exe>.rollback-reason` and restarts; the next start logs it once at error level (`ReportRollback`), which ships to the panel logs when that binary has log shipping. Otherwise the config is kept as it was and FNode falls back to its default origin for a rejected file. The marker is cleared (`Confirm`) once the check passes. Release versions: `VERSION_FLOOR` (repo root) raises the next release number (0.1.0 for this change; delete or raise it for later bumps); `release.yml` takes the higher of floor and last-tag+1.

### Landing-node lockout guard (IgnorePanelOutbounds)

A landing VPS must not route through a dashboard-synced outbound that points back at itself. Three layers (all off or harmless by default):

1. **`IgnorePanelOutbounds`** (top-level `config.json` key, or per sing core) drops every panel `custom_outbounds` entry on this machine, **`IgnorePanelOutboundTags`** (`["tag", ...]`) only the listed ones. Panel outbounds that detour through a dropped one are dropped too, route rules that use them are skipped (traffic falls back to the default route) and FNode does not ask the panel to re-add them. One warning line lists what was ignored.
2. **Self-loop guard** (always on, `core/sing/selfguard.go`): a panel outbound whose `server` is an IP of this machine (any interface address) or loopback (`127.0.0.0/8`, `::1`) is skipped with a warning, together with outbounds chained through it. A local/origin outbound is skipped only when it targets one of this node's own inbound ports, so a legitimate `127.0.0.1:<other port>` helper (WARP/socks) keeps working. Domains are not resolved, so a hostname that resolves to this VPS is not caught. The node always starts.
3. **SSH emergency command / menu entry 23**: `FNode ignore-panel-outbounds on|off|status` (menu 23 offers on / off / status) edits `/etc/FNode/config.json` (override with `FNODE_CONFIG`; comments and file mode kept, timestamped `.bak-` copy). Any existing value form of the key is replaced; a missing key is inserted after the first non-comment `{`. The installed binary is asked what it will really use (`FNode config ignore-panel-outbounds -c <file>` prints `on`, `off` or `tags a,b`); if it prints nothing (binary too old for the option, or config unparsable) the command says so, does not restart and exits 1. If the binary reads a state different from the one requested, the backup is restored. Otherwise FNode restarts and a verification block prints the state, whether the service is active, and the log hint (`journalctl -u FNode -e`, or `FNode log` on Alpine).

### Remote update (CustomNode 1.15)

The panel can update a machine's FNode: the CustomNode plugin pushes the machine WebSocket event `custom_node.update` with `{"version":"<release tag>"}` (`api/panel/ws.go`, handled in `Machine.handleWSEvent`, which runs `selfupdate.Run` in a goroutine). `common/selfupdate` accepts only a tag matching `^v?N.N.N(-suffix)?$` (one URL path segment), builds the URL itself from the fixed repository `github.com/tavut846/FNode/releases/download/<tag>/FNode-<linux-64|linux-arm64-v8a|...>.zip`, downloads the zip and its `.dgst`, compares the SHA-256, extracts the `FNode` entry next to the running binary, runs `<new> version --short` as a smoke test, renames the running binary to `<exe>.old` (rollback: `mv FNode.old FNode` and restart) and moves the new one in place, then `systemctl restart --no-block FNode` (without systemd it only logs to restart by hand). The same version, a second concurrent update, a non-Linux OS and `"DisableRemoteUpdate": true` (top-level config key) are refused; all steps log with the `Update:` prefix, so they ship to the panel's FNode logs card. The checksum comes from the same release, so it detects a corrupt or partial download, not a tampered release.

**Update progress (CustomNode 1.19, machine mode).** While an update runs FNode reports where it is so the panel can show a progress bar. Stages: `downloading` (the only one with a real percentage: bytes read of the HTTP `Content-Length`, `percent` is omitted when the size is unknown), `verifying` (checksum file + SHA-256), `extracting` (unzip + run the new binary once), `installing` (swap, old binary kept), `restarting` (systemd restart requested, cannot be measured; sent and flushed before the restart), `failed` (with the error text, the current binary keeps running; also sent for `DisableRemoteUpdate`) and `rolled_back` (the new binary failed its start-up check; the old one reports the stored reason once after it starts, `selfupdate.TakeRollbackReason`). The route is the existing log push, `POST /api/v2/custom-node/logs` (`api/panel/logs.go: SendUpdateProgress`), with the same credentials (`machine_id` + machine token), an empty `entries` list and an extra object `"update": {"version","stage","percent"?,"bytes"?,"total"?,"message"?}`; no new auth path. Reports are best effort: `selfupdate.Publisher` posts in a background goroutine and keeps only the newest pending report, download reports are throttled to at most one per second (and only when the percentage moved; the 100% report is never held back), a failed post is logged at debug level and never delays or fails the update, and the shipper's `ship`/`retain` log hints do not apply. An older plugin ignores the `update` field, so nothing changes for it; node mode (no machine) never reports.

---

## 5. Certificate Management & Caddy Integration

### 5.1 Supported Certificate Modes
| Mode | Description | Automated Renewal |
|------|-------------|-------------------|
| `file` | Reads existing `.crt` and `.key` files from filesystem (e.g. Caddy). If `CertFile`/`KeyFile` are omitted or not found, FNode automatically locates Caddy's certificates for `CertDomain`. | Managed externally (by Caddy) |
| `http` | Automatically requests Let's Encrypt cert via port 80 HTTP-01 challenge using Lego. | Automated by FNode Lego task |
| `dns` | Automatically requests Let's Encrypt cert via DNS-01 challenge using DNS provider API (e.g. Cloudflare). The default build links 22 providers (`alidns bunny cloudflare desec digitalocean dnspod duckdns dynu gandi gandiv5 godaddy hetzner hurricane ionos namecheap namesilo netcup ovh porkbun rfc2136 tencentcloud vultr`, `node/lego_dns_lite.go`); any other lego provider needs a build with the `with_all_dns` tag (`node/lego_dns_all.go`). A missing provider is reported with that hint; `file` mode with Caddy needs none of this. | Automated by FNode Lego task |
| `self` | Generates a local self-signed RSA-2048 certificate. | Valid for 30 years |
| `none` | Disables TLS configuration (e.g. for plain Shadowsocks or VLESS-Reality). | N/A |

### 5.1.1 Dashboard cert_config (per node)

Xboard sends a per-node `cert_config` in the node config (HTTP `/config` and WebSocket `sync.config`), xboard-node shape: `{cert_mode, domain, cert_file, key_file, email, dns_provider, dns_env, http_port, cert_content, key_content}`; older data uses `mode` for `cert_mode`. `api/panel/cert.go` parses it leniently (PHP `[]`, numbers as strings, a non-object is ignored) into `CommonNode.CertConfig`; `NodeInfo.PanelCert()` returns it when the mode is not `none`.

When present it replaces the local `Options.CertConfig` for that TLS node (`node/panel_cert.go`), so TLS nodes need no local `CertConfig`:
- Mapping: `cert_mode`→`CertMode`, `domain`→`CertDomain` (falls back to the node's `server_name`), `cert_file`/`key_file`, `email` (falls back to the local `Email`), `dns_provider`→`Provider`, `dns_env`→`DNSEnv`, `http_port`→`HTTPPort` (HTTP-01 port, default 80). `RejectUnknownSni` stays local.
- `content` mode writes `cert_content`/`key_content` to `/etc/FNode/panel_cert/node-<id>.crt|.key` (rewritten only when changed) and runs as `file`. `self`/`http`/`dns` without paths use the same `node-<id>` files. `file` keeps the Caddy auto-detect fallback.
- The local `CertConfig` is kept in `Controller.localCert`; the effective one is set on `Options.CertConfig` only after the cert is ready (the core reads TLS paths from there). Without a panel `cert_config` the local behaviour is unchanged.
- A missing cert/key is logged at error level (so it ships to the dashboard log card) as `node <id>: dashboard cert_config (<mode> mode): cert file not found: <path>`. The running inbound is kept; on a config update the client forgets the config ETag/hash (`Client.ResetConfigCache`) and the next check (which runs with or without the WebSocket) re-fetches it, so the node rebuilds once the file appears. A machine node whose first start fails is retried on every machine sync.
- `cert_config` is not a routing key, so a change changes `InboundHash` and rebuilds the inbound.

### 5.2 Caddy Reverse Proxy & Multi-Domain Setup

**Install and start checks (`FNode caddy`, `FNode install_caddy`)**: "Caddy is ready" means `caddy list-modules` shows `dns.providers.cloudflare`, not just that a binary exists. A standard Caddy is replaced (old binary kept as `/usr/bin/caddy.bak-<time>`). The module build is fetched with retries from `CADDY_CF_BIN` (local file), `CADDY_CF_URL`, the official download API (twice), then `xcaddy`/`go` if installed, and finally a prompt for a URL or path; every candidate must contain the module before it is installed. If none works the script stops and does **not** fall back to the standard Caddy. After writing the Caddyfile it runs `caddy validate --adapter caddyfile` (rolling the Caddyfile back from its `.bak-<time>` copy on error), restarts the service and requires `systemctl is-active caddy`; on failure it prints the error and `journalctl -u caddy -n 30` (token masked), exits non-zero and prints no success banner. The unit runs `caddy run --config ...` without `--environ` (that flag dumped the Cloudflare token into the journal); an old unit is fixed automatically and the user is told to rotate the token. Cloudflare tokens are accepted in the old format (35-50 characters) and the new one (`cfut_` / `cfat_`, 53 characters); the new one needs the `caddy-dns/cloudflare` module v0.2.4+, so an installed Caddy that refuses it is replaced before the Caddyfile is written. Tests: `conf/caddy_token_test.go`, `conf/caddy_install_test.go` (fake `caddy`/`systemctl` binaries).
**Camouflage site menu**: when FNode is connected to Sim Page the wizard lists every host it returns, fetched live, plus a custom URL (scheme `https://` added when missing, trailing `/` dropped, only `http(s)://host[:port]` accepted, empty/invalid input re-prompts); Enter = random pick among them. If the list cannot be read it says why and uses the last good list, then the built-in `https://simulate-news.316293.xyz` / `https://simulate-hub.316293.xyz`. Several domains can share one host or get one each. `CADDY_PROXY_DEST=<URL|news|hub|random|site id>` skips the menu for scripts; unset with no terminal input also picks randomly; an invalid value aborts before the Caddyfile is touched. `FNode caddy-host [domain] [choice]` changes the host of a configured domain without the wizard. The sample Caddyfiles below show the news site only as an example. Tests: `conf/caddy_proxy_target_test.go`, `conf/simpage_test.go`.
**Sim Page connection (`FNode simpage`, menu 24)**: `set` / `show` / `test` / `remove` manage the address and read-only token (`/etc/FNode/simpage.conf`, mode 600; scripts use `SIMPAGE_URL` + `SIMPAGE_TOKEN` or `--url` + `--token-file`). A dashboard install does the same with `install.sh … --simpage-url URL --simpage-token TOKEN` (added to the copied command by the Xboard CustomNode plugin 1.20.0+): saved untested when Sim Page does not answer, and never a reason for the install to fail. FNode remembers which site id each domain uses (`/etc/FNode/simpage-sites.tsv`); `FNode simpage sync` rewrites only the target and `Host` header of domains whose site moved (validate, backup, reload, roll back on failure), and `FNode simpage auto on` runs it every 15 minutes (opt-in). An unreachable, failing or empty API changes nothing; hand-edited blocks and custom targets are left alone. API data is untrusted: URLs pass the strict normaliser and must be public hosts, titles lose control characters. Node side needs `curl` and `jq`. Details: `LOGIC.md` on branch `FNode-script`. Tests: `conf/simpage_test.go` (stub server, fake `caddy`/`systemctl`; **skipped when `jq` is not installed**).
**Domains and certificates view (read-only)**: `FNode caddy-domains` or menu `19` lists the site addresses of `/etc/caddy/Caddyfile` (several sites, comma-separated addresses, scheme/port stripped; global block and snippets skipped) with each site's `reverse_proxy` target and the Caddy HTTPS port, and scans Caddy's certificate store (`$CADDY_DATA_DIR`, else `$XDG_DATA_HOME/caddy`, the home of the systemd `User=` when it is not root, `/root/.local/share/caddy`, `/var/lib/caddy/.local/share/caddy`; every issuer directory such as `acme-v02.api.letsencrypt.org-directory` or `acme.zerossl.com-v2-dv90`). Per certificate it shows domain, CA (from `openssl x509 -issuer`), expiry date, days left and status (valid / expiring in under 14 days / expired, decided with `openssl x509 -checkend`). Sites without a certificate are marked "no certificate yet" with a hint (`FNode caddy`, Caddy logs); certificates of domains no longer in the Caddyfile are marked; a wildcard certificate (`wildcard_.example.com`) covers its subdomains. Without `openssl` it says so and still lists domains and certificate files. It never prints the Cloudflare token (only "saved" / "not saved"), changes no config and restarts nothing. Tests: `conf/caddy_domains_test.go`.
Caddy can be configured using `FNode caddy` or option `18` in `FNode.sh`. The wizard supports configuring multiple domains (comma- or space-separated, e.g. `domain1.com, domain2.com`) and generates independent site blocks directing incoming traffic through a camouflage reverse proxy target while obtaining SSL certificates using Cloudflare DNS-01 validation:

```caddy
domain1.com {
    encode gzip

    tls {
        dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        protocols tls1.2 tls1.3
    }

    reverse_proxy https://simulate-news.316293.xyz {
        header_up Host simulate-news.316293.xyz
        header_up X-Real-IP {http.request.remote}
        header_up X-Forwarded-Proto https
        header_up Cache-Control "no-cache, no-store, must-revalidate"
        header_up Pragma "no-cache"
        header_up Expires "0"

        header_down Cache-Control "no-cache, no-store, must-revalidate"
        header_down Pragma "no-cache"
        header_down Expires "0"
    }
}

domain2.com {
    encode gzip

    tls {
        dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        protocols tls1.2 tls1.3
    }

    reverse_proxy https://simulate-news.316293.xyz {
        header_up Host simulate-news.316293.xyz
        header_up X-Real-IP {http.request.remote}
        header_up X-Forwarded-Proto https
        header_up Cache-Control "no-cache, no-store, must-revalidate"
        header_up Pragma "no-cache"
        header_up Expires "0"

        header_down Cache-Control "no-cache, no-store, must-revalidate"
        header_down Pragma "no-cache"
        header_down Expires "0"
    }
}
```

When Caddy runs, individual certificates for each domain are stored in:
- `/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/<domain1>/<domain1>.crt`
- `/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/<domain1>/<domain1>.key`
- `/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/<domain2>/<domain2>.crt`
- `/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/<domain2>/<domain2>.key`

Both `initconfig.sh` and FNode's `node/cert.go` (`findCaddyCertificate`) automatically inspect and resolve these paths when `CertMode: "file"` is selected for any configured node.

### 5.3 REALITY Configuration & Camouflage Handshake (VLESS & Trojan)
REALITY eliminates traditional server-side TLS certificates by impersonating existing TLS 1.3 servers (e.g. Apple, Microsoft, Cloudflare). FNode implements full native REALITY support for VLESS and Trojan nodes using sing-box:

1. **SNI & ServerName Alignment (`tls.server_name`)**:
   - In sing-box (`common/tls/reality_server.go`), inbound SNI validation is governed by `tlsConfig.ServerNames = map[string]bool{options.ServerName: true}`.
   - FNode automatically extracts `server_name` from the panel's `tls_settings` (with fallback to `dest` host or common `server_name`) and binds it to `tls.ServerName`. This ensures incoming TLS ClientHello SNI matches the expected camouflage domain rather than falling through to probe fallbacks.

2. **Handshake Target & Destination Splitting (`dest:port`)**:
   - Camouflage servers can be supplied via `dest` (e.g. `gateway.icloud.com:443`) or `server_name` with optional `server_port`.
   - FNode robustly splits `host:port` pairs, preventing invalid `:port:port` concatenation in sing-box dialers.
   - If destination port is omitted or zero, it automatically defaults to `443`.

3. **Panel JSON Compatibility**:
   - Xboard sends `tls_settings.server_port` as a numeric integer (e.g. `443`) and `xver` as an integer. FNode's `TlsSettings.UnmarshalJSON` accepts both integer and string variants seamlessly.
   - `short_id` flexibly accepts single strings, comma-separated strings, or JSON arrays of hexadecimal strings.

4. **Engine Build Requirement**:
   - REALITY is powered by sing-box's uTLS stack. All compilation and tests must include the `-tags "with_utls"` build tag (`-tags "sing with_quic with_grpc with_utls with_wireguard with_acme with_gvisor"`).

### 5.4 Device Limiting, Client IP Migration & Speed Limit Lifecycle

1. **Client IP Handover & Network Migration (`WiFi ↔ Cellular`)**:
   - In standard deployments, mobile clients frequently switch network interfaces (e.g., leaving home WiFi for 4G/5G, or dynamic IP reallocation).
   - FNode tracks each active IP with an individual `LastSeen` timestamp. When a client changes IP, FNode detects that the new IP originates from the same node and migrates the session by pruning the older inactive IP rather than locking out the client with a false device limit rejection.
   - Distinct active devices across other cluster nodes are properly evaluated against `deviceLimit` without false positives.

2. **Immediate Offline Device Synchronization**:
   - When users disconnect or their active IP times out (>60s inactivity), FNode explicitly reports `{ "UID": [] }` to Xboard's `/api/v1/server/UniProxy/alive` endpoint.
   - This triggers Xboard's `DeviceStateService::removeNodeDevices()` immediately, eliminating 5-minute Redis TTL ghost device deadlocks.

3. **Dynamic Speed Limit Expiration Safety**:
   - When dynamic speed limits expire, FNode resets `DynamicSpeedLimit = 0` and `ExpireTime = 0`, restoring normal plan speed (`SpeedLimit`) without deleting `UserLimitInfo`. This permanently prevents the "limited by ip or conn until restart" failure mode.

4. **Resilient Node Reloading (`nodeInfoMonitor`)**:
   - When node configuration changes in Xboard, TLS certificates are verified/renewed *before* deleting the running inbound. If cert validation fails, the active inbound continues proxying traffic safely.
   - Limiter configurations are updated seamlessly across reloads regardless of whether custom node `Name` overrides are used.
   - Periodic user traffic and online device reporting strictly adheres to `PushInterval`.

### 5.5 Automated Log Management & 7-Day Cleanup Cycle

To prevent VPS disk saturation on nodes operating continuously over months or years, FNode incorporates automated multi-tiered log rotation and vacuuming every 7 days:

1. **System Cron Task (`/etc/cron.d/FNode-cleanlog`)**:
   - On installation (`install.sh`), a scheduled cron entry is automatically registered at `/etc/cron.d/FNode-cleanlog` (or `/etc/periodic/weekly/fnode-cleanlog` on Alpine Linux):
     ```cron
     0 3 */7 * * root /usr/bin/FNode clearlog >/dev/null 2>&1
     ```
   - Automatically cleans systemd journal logs (`journalctl --vacuum-time=1s --unit=FNode.service` and `caddy.service`, size limited to 20MB).
   - Truncates custom log paths configured in `/etc/FNode/config.json` (`Log.Output`, `Cores[].Log.Output`) as well as standalone logs (`/var/log/FNode.log`, `/usr/local/FNode/box.log`, `/etc/FNode/box.log`, `/var/log/caddy/*.log`).
   - Prunes archived log rotation files older than 7 days (`find /var/log/ -name "*fnode*.log*" -mtime +7 -delete`).
   - Cleanly uninstalled when invoking `uninstall()` via `FNode.sh`.

2. **Internal Go Daemon Auto-Cleaner (`cmd/logcleaner.go`)**:
   - For environments running `FNode server` directly or in containerized systems where cron is inactive, `cmd/server.go` launches a background routine `startAutoLogCleaner(7*24*time.Hour, c.LogConfig.Output)`.
   - Fires every 7 days (`time.Hour * 24 * 7`) to execute `CleanLogs()`, truncating active file logs and vacuuming system journal logs without interrupting running inbounds or proxy services.

---

## 6. Build & Test Instructions

### 6.1 Prerequisites
- **Go Version**: 1.25 or higher
- **GOEXPERIMENT**: Must be set to `jsonv2` for `encoding/json/v2` and `encoding/json/jsontext` packages.

### 6.2 Running Tests
```bash
# In PowerShell:
$env:GOEXPERIMENT="jsonv2"; go test ./...

# In Bash:
GOEXPERIMENT=jsonv2 go test ./...
```

### 6.3 Building the Release Binary
```bash
# In PowerShell:
$env:GOEXPERIMENT="jsonv2"
go build -v -o build_assets/FNode.exe `
  -tags "sing with_quic with_grpc with_utls with_wireguard with_acme with_gvisor" `
  -trimpath `
  -ldflags "-X 'github.com/tavut846/FNode/cmd.version=v1.0.0' -s -w -buildid=" .

# In Linux / Bash:
GOEXPERIMENT=jsonv2 go build -v -o build_assets/FNode \
  -tags "sing with_quic with_grpc with_utls with_wireguard with_acme with_gvisor" \
  -trimpath \
  -ldflags "-X 'github.com/tavut846/FNode/cmd.version=v1.0.0' -s -w -buildid=" .
```

### 6.3.1 Binary Size & Small VPS (1 vCPU / under 1 GB RAM)

Measured on `linux/amd64`, tags `sing with_quic with_grpc with_utls with_wireguard with_acme with_gvisor`, `-s -w`:

| Build | Binary size |
|-------|-------------|
| all lego DNS providers (`with_all_dns`, the old default) | 87.5 MB |
| default (22 DNS providers) | 46.8 MB |
| DNS provider `cloudflare` only (experiment) | 41.7 MB |

Dropping `with_gvisor` saves about 4 MB, `with_wireguard` 0.6 MB, `with_acme` 1 MB and `with_grpc` 0.1 MB, so those tags stay. The 32 MB `crypto/internal/fips140/drbg.memory` symbol is zero-initialised memory (`.noptrbss`): no file bytes, and only touched pages count as RSS. UPX is not used: it needs the whole binary decompressed in RAM (no shared file-backed pages). Idle with no nodes the process had a working set of about 37 MB (Windows, measured with `Nodes: []`); with nodes the heap grows with users and traffic, which is what `GOMEMLIMIT` bounds.

The release zip no longer contains `geoip.dat`/`geosite.dat` (28 MB uncompressed, read by nothing since sing-box 1.12). To keep every lego DNS provider, build with `-tags "... with_all_dns"`.

### 6.4 Automated CI/CD & Version Tagging Strategy

FNode uses GitHub Actions (`.github/workflows/release.yml`) for automated multi-platform builds and releases. Targets are Linux (amd64, 386, arm5/6/7, arm64, riscv64, mips*, ppc64*, s390x) and Windows (amd64, 386); darwin, FreeBSD and Android were removed because sing-tun's darwin code does not compile against the gVisor version in `go.mod` (`header.IsExtensionHeader` undefined). Asset names are unchanged:
- **Continuous Commit Releases**:
  - Each new commit build automatically fetches all existing tags (`git fetch --tags --force`) and increments the patch version (+1, e.g. `0.0.13` -> `0.0.14` -> `0.0.15`).
  - Automatically checks and verifies against existing git tags to prevent tag collisions, ensuring each commit creates a brand new GitHub Release instead of overwriting/replacing existing release assets.
- **`master` / `main` Branches** (the old `stable` branch was renamed `old_v2bx` and no longer builds or releases):
  - Increments the stable patch version and publishes a full GitHub Release marked as **Latest** (`make_latest: true`, `prerelease: false`).
  - **Pre-Release Auto-Deletion**: Automatically detects, deletes, and cleans up obsolete pre-releases (e.g. `<version>-pre-<N>`, N = 1, 2, 3 ...) and remote git tags when an official version comes out, ensuring the GitHub releases list remains pristine.
- **`dev` / `dev_new` Branches**:
  - Automatically formats the tag in rolling pre-release form: `<upgraded_version>-pre-<N>` (e.g. `0.0.22-pre-1`, `0.0.22-pre-2`; N is the highest existing N for that version + 1, so each push is a new pre-release and the highest N is the newest; the old `0.0.22-pre` counts as 0 and the old `-pre-prevN` spelling is read as N, never produced. Tag regex `^v?[0-9]+\.[0-9]+\.[0-9]+-pre(-[0-9]+)?$`; order `0.0.22` < `0.0.23-pre` < `0.0.23-pre-1` < `0.0.23-pre-9` < `0.0.23-pre-10` < `0.0.23` < `0.0.24-pre-1`; `install.sh`, the cleanup and `selfupdate.Compare` all use it).
  - Publishes and continuously updates the GitHub Release marked as **Pre-release** (`prerelease: true`, `make_latest: false`), updating the git tag and overwriting release binaries on each push to `dev` without cluttering the releases page with multiple versions.
- **Draft Releases Auto-Cleanup**:
  - The release workflow automatically sweeps and deletes all orphaned or stale draft releases before publishing new release artifacts.
  - Dedicated on-demand cleanup workflow [`.github/workflows/clean-drafts.yml`](../.github/workflows/clean-drafts.yml) provides 1-click bulk deletion of all draft releases via GitHub Actions `workflow_dispatch`.
  - Local CLI tool `delete_drafts.py` (branch `FNode-script`, <https://github.com/tavut846/FNode/blob/FNode-script/delete_drafts.py>) allows repository administrators to purge draft releases directly via GitHub REST API.
- **Verification Gate**:
  - Every release workflow automatically runs the complete test suite (`GOEXPERIMENT=jsonv2 go test -v -tags "with_utls" ./...`) before any release artifact is built or published.

### 6.5 Dependabot & Dependency Management
FNode uses Dependabot (`.github/dependabot.yml`) paired with automated GitHub Actions (`.github/workflows/dependabot.yml`):
- **Grouped Updates**: Go module updates and GitHub Actions are grouped into weekly bundles (`groups.dependencies` and `groups.actions`) to prevent multiple conflicting PRs and excessive CI runs.
- **Automated Non-Major Merging**: Safe minor and patch updates can be automatically tested and merged, keeping core libraries secure with minimal manual intervention.

---

## 7. Guidelines for AI Assistants & Contributors

1. **Always preserve sing-box core exclusivity**: Never reintroduce Xray, Hy1-standalone, or legacy V2bX dependencies.
2. **Preserve Query Param Auth**: In `api/panel/panel.go`, query parameter keys (`node_type`, `node_id`, `token`) are strictly expected by Xboard.
3. **Be vigilant about network nil guards**: All HTTP responses in `api/panel/` must check `if err != nil` and `if r == nil` before dereferencing `r.StatusCode()` or `r.Body()`.
4. **Maintain Hot-Reload Integrity**: Config changes are watched by `conf/watch.go`. Test watchers must never block with an unescaped `select {}`.
5. **Keep tests decoupled from live ACME endpoints**: Never make live ACME challenge calls in unit tests without verifying explicit environment credentials.
6. **Mandatory Testing Before Reporting Done**: After making ANY code or configuration change, AI assistants (Antigravity, Gemini, Claude, Cursor, Copilot, etc.) must write and run tests verifying that the change actually works before reporting done (`$env:GOEXPERIMENT="jsonv2"; go test -v -tags "with_utls" ./...`).
