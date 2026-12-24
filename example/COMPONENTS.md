# FNode Supported Components & Configuration Reference

This document details all supported components, protocols, features, and configuration parameters in **FNode**.

---

## 1. Core Engines (`Cores[].Type`) & Ecosystem

### 1.1 Server Core Engine
FNode exclusively integrates and embeds the modern **sing-box** core engine for superior memory efficiency, high throughput, and unified protocol routing.

| Core Identifier | Engine | Notes |
| :--- | :--- | :--- |
| `"sing"` | **sing-box** (v1.11+ / v1.14+) | Complete in-memory Go lifecycle control; dynamically injects inbounds, outbounds, rate limiters, and router rules without process restarts. |

### 1.2 Client Core Engines & Client Applications
In the proxy ecosystem, client applications connect to FNode via two primary underlying client core engines:

| Client Core | Repository / Project | Primary Client Applications | Configuration Format | Supported Features / Notes |
| :--- | :--- | :--- | :--- | :--- |
| **Mihomo (Clash.Meta)** | [`MetaCubeX/mihomo`](https://github.com/MetaCubeX/mihomo.git)<br>*(Local: `SupportProject/mihomo-Meta`)* | **Clash Verge** / **Clash Verge Rev**, **Clash Mi**, **Clash Nyanpasu**, **Flclash**, **Mihomo Party** | Clash Meta YAML (`proxies: ...`) | Dominant core for Clash-family apps. Each client application wraps Mihomo with self-modified GUI interfaces, rule processors, or embedded scripts. Supports Shadowsocks 2022, VLESS Reality, TUIC v5, and Hysteria 2. |
| **sing-box** | [`sagernet/sing-box`](https://github.com/sagernet/sing-box)<br>*(Local: `SupportProject/sing-box`)* | **sing-box** (Official iOS/Android/Desktop), **Karing**, **Hiddify**, **NekoBox** | sing-box JSON (`outbounds: ...`) | Besides powering FNode on the server side, sing-box is a universal, first-class client core. Enables modern protocol stacks, rule-sets (`.srs`), Tun mode, and advanced obfuscation natively across platforms. |


---

## 2. Supported Node Types (`Nodes[].NodeType`)

FNode synchronizes configuration and users from the panel for the following node types:

| Node Type | Protocol | Transports & Features |
| :--- | :--- | :--- |
| `"shadowsocks"` | Shadowsocks | AEAD Ciphers, Shadowsocks 2022 (`2022-blake3-aes-128-gcm`, `2022-blake3-aes-256-gcm`, `2022-blake3-chacha20-poly1305`), TCP Fast Open, Multiplex. |
| `"vmess"` | VMess | Transports: `tcp` (HTTP headers), `ws` (WebSocket with early data), `grpc`, `httpupgrade`, `xhttp` (see vless). TLS / self-signed TLS. |
| `"vless"` | VLESS | Transports: `tcp`, `ws`, `grpc`, `httpupgrade`, `xhttp` (Xray SplitHTTP: packet-up, stream-up, stream-one over HTTP/1.1, h2, h2c; server side only, no HTTP/3 or xmux; docs/PROJECT_GUIDE.md, "XHTTP"). Security: Standard TLS and **VLESS-Reality** (dest fallback, short IDs, server names). |
| `"trojan"` | Trojan | Transports: `tcp`, `ws`, `grpc`, `httpupgrade`, `xhttp` (see vless). Multiplex, Fallback & ALPN-based fallback routing (`FallBackConfigs`). |
| `"tuic"` | TUIC v5 | QUIC / HTTP/3 transport, Congestion Control (`bbr`, `cubic`), Zero-RTT handshakes (`ZeroRTTHandshake`). |
| `"anytls"` | AnyTLS | Direct TLS tunneling with customizable padding scheme (`PaddingScheme`) and dynamic per-user authentication. |
| `"hysteria"` | Hysteria 1 | QUIC / UDP-based protocol, bandwidth rate control (`UpMbps`, `DownMbps`), port hopping, obfuscation (`Obfs`). |
| `"hysteria2"` | Hysteria 2 | QUIC / HTTP/3 transport, Salamander obfuscation (`salamander`), masquerade (reverse proxy, static directory, or HTML string fallback), client bandwidth overrides, socket recycling (`ReuseAddr`), UDP fragmentation (`UDPFragment`), custom UDP timeout (`UDPTimeout`), Brutal debug telemetry (`BrutalDebug`), and multi-port port hopping (`iptables` REDIRECT). |

### 2.1 Supported Custom Outbound Protocols (`custom_outbound.json` / `sing_origin.json`)

In addition to panel-managed inbounds, FNode supports custom upstream and relay outbounds (complete templates provided in `example/custom_outbound.json`):

| Outbound Type | Description & Transport Options |
| :--- | :--- |
| `"direct"` | Standard direct internet dialer (supports `domain_strategy`: `prefer_ipv4`, `ipv6_only`, `prefer_ipv6`, interface binding). |
| `"block"` | Drop / blackhole outbound for security blocking and anti-SSRF enforcement. |
| `"shadowsocks"` | Shadowsocks AEAD (`aes-256-gcm`, `chacha20-ietf-poly1305`) and Shadowsocks 2022 (`2022-blake3-aes-128-gcm`, `2022-blake3-aes-256-gcm`). |
| `"vless"` | VLESS outbound with standard TLS or **Reality** (camouflaged SNI, short IDs, public keys, uTLS fingerprints). |
| `"vmess"` | VMess outbound with TCP, WebSocket, gRPC, HTTPUpgrade, TLS. |
| `"trojan"` | Trojan outbound over TLS with optional WebSocket or gRPC transport. |
| `"hysteria2"` | Hysteria 2 outbound over UDP/QUIC with optional Salamander obfuscation (build tag `with_quic`). |
| `"hysteria"` | Hysteria 1 outbound over UDP/QUIC with rate limits and port hopping (build tag `with_quic`). |
| `"tuic"` | TUIC v5 outbound over UDP/QUIC with BBR / Cubic congestion control (build tag `with_quic`). |
| `"anytls"` | AnyTLS direct TLS tunnel with custom padding schemes. |
| `"ssh"` | Native SSH client outbound forwarding traffic through a remote SSH server. |
| `"socks"` | SOCKS5 / SOCKS4 / SOCKS4a upstream proxy outbound. |
| `"http"` | HTTP / HTTPS upstream CONNECT proxy outbound. |
| `"shadowtls"` | ShadowTLS v1/v2/v3 outbound with TLS SNI camouflage proxying. |
| `"selector"` | Outbound group allowing manual switching among multiple child outbounds. |
| `"urltest"` | Outbound group performing automated health checks and lowest-latency failover routing. |
| `"wireguard"` | WireGuard endpoint with Cloudflare WARP support (endpoints block with build tag `with_wireguard`). |

---

## 3. Panel Protocols & APIs

FNode connects with **Xboard** and **V2board** using the UniProxy API standard:

- **Config Synchronization**: `GET /api/v1/server/UniProxy/config` (supports ETag and SHA-256 conditional requests to minimize payload transfer).
- **User Synchronization**: `GET /api/v1/server/UniProxy/user` (pulls active UUIDs, passwords, speed limits, and device thresholds).
- **Traffic Reporting**: `POST /api/v1/server/UniProxy/push` (batch reports uploaded/downloaded bytes per user).
- **Online Device Reporting**: `POST /api/v1/server/UniProxy/alive` (reports active IP addresses and connection counts).

---

## 4. TLS & Certificate Modes (`CertConfig.CertMode`)

FNode provides flexible TLS certificate acquisition and binding options:

| Mode | Identifier | Description |
| :--- | :--- | :--- |
| **File Mode** | `"file"` | Loads certificate from custom files (`CertFile` and `KeyFile`). Automatically integrates with **Caddy** ACME storage (`/root/.local/share/caddy/certificates/...`) if `CertDomain` is provided. |
| **DNS-01 ACME** | `"dns"` | Automatically requests and renews Let's Encrypt certificates via Lego DNS challenges. Supported providers include `cloudflare`, `alidns`, `dnspod`, and any Lego provider via `DNSEnv`. |
| **HTTP-01 ACME** | `"http"` | Requests Let's Encrypt certificate using port 80 HTTP-01 challenge. |
| **Self-Signed** | `"self"` | Automatically creates self-signed certificates on startup for testing and development. |
| **Disabled** | `"none"` | Disables TLS handling in FNode (used when TLS terminates upstream at Caddy/Nginx reverse proxy or when using Reality). |

---

## 5. Routing, Outbounds & Network Optimization

Configured under `Cores[].SingConfig` and `Nodes[].Options`:

- **IPv6 Management**:
  - `DisableIPv6`: Instantly drops IPv6 traffic to prevent connection stalls on IPv4-only servers.
  - `DomainStrategy`: `"prefer_ipv4"`, `"ipv4_only"`, `"prefer_ipv6"`, `"ipv6_only"`.
- **Dialing Timeout**:
  - `ConnectTimeout`: TCP/UDP connection dial timeout in seconds (default: `5s`).
- **Custom Route Rules (`CustomRouteRules`)**:
  - **Match conditions**: `domains`, `domain_suffixes`, `ip_cidrs`, `ports`, `networks`, `source_cidrs`, `source_ports`.
  - **Actions**:
    - `"direct"`: Bypass proxy and connect directly.
    - `"block"`: Drop connection.
    - `"route"`: Route through a specific `Target` outbound tag.
- **Custom Outbounds (`CustomOutbounds`)**: Pass raw sing-box outbound definitions (e.g. Warp, Tor, secondary proxies).
- **Base Template Merging (`OriginalPath`)**: Merge custom JSON configurations (e.g., [`sing_origin.json`](./sing_origin.json)) directly into the active sing-box instance.

### 5.1 Hysteria 2 Performance Tuning & Multi-Port Hopping (`Nodes[].Hysteria2Config`)

To maximize UDP throughput, overcome ISP UDP rate throttling, and ensure rapid reconnection without port collision:

```json
{
  "Core": "sing",
  "NodeType": "hysteria2",
  "NodeID": 35,
  "ListenIP": "0.0.0.0",
  "Hysteria2Config": {
    "UDPFragment": true,
    "UDPTimeout": "60s",
    "BrutalDebug": false,
    "PortHopping": "10000-20000"
  },
  "CertConfig": {
    "CertMode": "file",
    "CertDomain": "hy2.example.com"
  }
}
```

- **Socket Recycling (`listen.reuse_addr`)**: Enabled automatically by default for all Hysteria 2 inbounds. Solves `bind: address already in use` when reloads or restarts occur during active UDP sessions.
- **`UDPFragment`** (`*bool`): Controls whether sing-box enables UDP packet fragmentation (`listen.udp_fragment`). Defaults to `true` on Hysteria 2.
- **`UDPTimeout`** (`string`): Sets custom UDP session NAT expiration timeout (e.g., `"60s"`, `"120s"`, `"5m"`).
- **`BrutalDebug`** (`bool`): Enables verbose TCP/QUIC Brutal congestion control logging and diagnostic telemetry.
- **`PortHopping`** (`string`, e.g. `"10000-20000"`): the client hop range of this node (the panel's `port` column, which Xboard does not send to the node). FNode checks the host for a NAT rule redirecting that UDP range to the node's `server_port` and adds it (iptables, or nftables when iptables is unusable) when it is missing; rules are re-added at every FNode start. Needs root. **`PortHoppingNoNAT`** (`bool`): only warn about a missing redirect, never change the firewall.
- **Masquerade Flexibility**: Supports reverse proxy (`ProxyOptions`), local file serving (`FileOptions`), and custom HTML string responses (`StringOptions`).
- **Multi-Port Port Hopping (`FNode.sh` Option 19)**:
  - FNode/sing-box listens on the single primary backend port (`server_port`, e.g. `443`).
  - Xboard issues client subscription configs with port hopping ranges (e.g. `10000-20000`).
  - The host firewall redirects incoming traffic via `iptables` / `ip6tables`:
    ```bash
    iptables -t nat -A PREROUTING -p udp --dport 10000:20000 -j REDIRECT --to-ports 443
    ```

---

## 6. Traffic, Rate & Connection Limiting (`LimitConfig`)

FNode includes built-in rate-limiting and concurrent device enforcement:

- **Speed Limits**:
  - `SpeedLimit`: Global or per-user rate limit (Bps / Mbps).
- **Device & Connection Limits**:
  - `DeviceLimit`: Maximum concurrent IP addresses allowed per user.
  - `ConnLimit`: Maximum concurrent TCP/UDP streams per user.
- **Dynamic Speed Limiting (`DynamicSpeedLimitConfig`)**:
  - Throttles client bandwidth after exceeding a specific traffic quota within an observation window (`Periodic`, `Traffic`, `SpeedLimit`, `ExpireTime`).
- **Cluster IP Synchronization (`IpRecorderConfig`)**:
  - Synchronizes active IP states across multiple node instances using **Redis** or a centralized **HTTP Webhook Recorder**.

---

## 7. Logging & Diagnostics

### FNode Process Logs (`Log`)
- **Config**: `"Log": { "Level": "info", "Output": "/var/log/FNode.log" }`
- **Supported Levels**: `"debug"`, `"info"`, `"warn"`, `"error"`.

### Sing-box Core Logs (`Cores[].Log`)
- **Config**: `"Log": { "Level": "info", "Timestamp": true }`
- **Supported Levels**: `"trace"`, `"debug"`, `"info"`, `"warn"`, `"error"`, `"fatal"`, `"panic"`.

### Log Maintenance & Cleanup
- **CLI Commands**: `FNode clearlog` (aliases: `cleanlog`, `clean-log`).
- **Script Management Menu**: Option `9. 清理 FNode 日志` in `FNode.sh`.
- **Cleanup Actions**:
  - Rotates and vacuums systemd journal logs (`journalctl --vacuum-time=1s` and limits journal size to `20M`).
  - Vacuums Caddy logs if Caddy service is installed.
  - Automatically truncates custom log file outputs defined in `/etc/FNode/config.json` (`Log.Output`) and standalone logs (`/var/log/FNode.log`, `/usr/local/FNode/box.log`, `/var/log/caddy/*.log`).

---

## 8. Geo IP & Geosite Assets

Located in the [`example/`](./) directory or installed under `/etc/FNode/`:
- **GeoIP Databases**: `geoip.dat`, `geoip.db`
- **GeoSite Rule Lists**: `geosite.dat`, `geosite.db`

---

## 9. AnyTLS Traffic Shaping Utilities

- **Generator Script**: [`example/anytls_padding_generator.py`](./anytls_padding_generator.py)
  - Standalone CLI generator that produces cryptographically random, realistic AnyTLS padding schemes for sing-box and FNode.
  - Generates full padding DSL schemas adhering to `github.com/anytls/sing-anytls/padding` specifications (`stop=N`, auth padding, session handshake, multi-segment TLS ClientHello with `c` CheckMark termination, and congestion window MTU escalation).
  - Supports `--preset universal` (default, balanced), `--preset low-latency` (gaming/VoIP, `stop=7`), and `--preset stealth` (censorship-resistant, `stop=11`).
  - Supports output as sing-box inbound JSON (`--format json`), raw lines (`--format raw`), and self-validation (`--test`).

