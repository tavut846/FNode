# FNode-script Logic and Installation Guide

This document explains the internal logic of the `FNode-script` and provides the necessary commands to install the service on a VPS.

## Core Components

The FNode deployment system consists of three main parts:
1.  **`install.sh`**: The initialization script that handles environment preparation and binary installation.
2.  **`FNode.sh`**: The management tool installed to `/usr/bin/FNode`, used for day-to-day operations.
3.  **`FNode.service`**: The systemd service unit that ensures FNode runs as a background daemon.

## Script Logic Breakdown

### 1. Installation Logic (`install.sh`)
-   **Environment Detection**: Automatically identifies the Linux distribution (CentOS, Debian, Ubuntu, Arch, Alpine) and CPU architecture (amd64, arm64).
-   **Dependency Management**: Installs only the missing tools (`curl`, `wget`, `unzip`, `tar`, `jq`, `cron`, `ca-certificates`), skipping the package manager when nothing is missing.
-   **Binary Deployment**:
    -   Fetches the latest version of the FNode backend from GitHub.
    -   Installs the binary to `/usr/local/FNode/`.
    -   Unzips only what FNode needs (no `geoip.dat`/`geosite.dat`).
-   **Service Setup**: Generates and registers a systemd unit (or OpenRC init script for Alpine) to enable auto-start on boot.
-   **Management Link**: Downloads the management script and creates a symlink at `/usr/bin/fnode` for easy access.

### 2. Management Logic (`FNode.sh` & `initconfig.sh`)
-   **Service Control**: Wraps `systemctl` commands to provide a user-friendly menu for starting, stopping, and restarting the service.
-   **Configuration Generator**: Contains a built-in wizard to generate `config.json` specifically for the **sing-box** core. It prunes non-essential options to ensure a streamlined setup. Supports TLS modes: `http`, `dns`, `self`, and `file`.
-   **Caddy & Reverse Proxy Integration**:
    -   Option to install Caddy with the Cloudflare DNS module (`caddy-dns/cloudflare`).
    -   Automated multi-domain configuration of `/etc/caddy/Caddyfile` with reverse proxy camouflage and Cloudflare DNS-01 ACME certificate issuance. `FNode caddy-port` changes the Caddy HTTPS port afterwards (see "Reality self-steal with Caddy").
    -   Camouflage (reverse-proxy) site menu in the Caddy wizard. Connected to Sim Page (see "Camouflage hosts from Sim Page"): every host it returns (title, URL, id), fetched live, then a custom URL; Enter picks one of them at random. Not connected, or no list to be had: `1) simulate-news` (`https://simulate-news.316293.xyz`), `2) simulate-hub` (`https://simulate-hub.316293.xyz`), `3) custom`, Enter = random between the two. Custom URLs get `https://` when the scheme is missing, lose a trailing `/`, and only `http(s)://host[:port]` is accepted; empty or invalid input asks again. With several domains the wizard first asks whether they share one host (default) or get one each. The `Host` header sent upstream is taken from the chosen URL. Scripts set `CADDY_PROXY_DEST=<URL|news|hub|random|site id>` (one value for all domains); unset with no terminal input means random. A word without a dot or scheme is a site id, so write `http://name` for a bare host name. An invalid value aborts before anything is written.
    -   `FNode caddy-host [domain] [URL|news|hub|random|site id]` changes the host of a configured domain without the wizard or the Cloudflare token.
    -   Read-only "Caddy 域名与证书" view (menu 19, `FNode caddy-domains`): the Caddyfile sites with their reverse-proxy target and HTTPS port, and every certificate in Caddy's store (domain, CA, expiry date, days left, valid / expiring in under 14 days / expired). It marks sites that have no certificate yet and certificates of domains no longer in the Caddyfile, degrades when `openssl` or the Caddyfile is missing, never prints the Cloudflare token and changes nothing.
    -   The wizard keeps a custom Caddy HTTPS port: overwriting the Caddyfile re-adds the old `https_port` global block. Before restarting it checks the port; if another program (FNode Reality node, nginx) holds it, Caddy is moved to 8443 (DNS-01 certificates need no 443). A failed start with `address already in use` names the program holding the port. The Cloudflare token prompt shows one `*` per typed character (backspace works); the token is cleaned (whitespace, CR, quotes, braces, a pasted `CLOUDFLARE_API_TOKEN=` prefix removed) and checked before any file is touched: the old format `^[A-Za-z0-9_-]{35,50}$` or Cloudflare's new one `^cf(ut|at)_[A-Za-z0-9_-]{32,256}$` (`cfut_` user / `cfat_` account tokens, 53 characters). The new format needs the `caddy-dns/cloudflare` module v0.2.4+, so with such a token the wizard asks the installed Caddy to validate a made-up one and replaces a Caddy that refuses it (a running Caddy is started again afterwards); the error shows its length and the number of illegal characters, never the token. The prompt text is on its own line and the input line under it is redrawn on every key or pasted character as first 5 + `****` + last 5 characters and the length (12 characters or fewer: stars only); that line is short, so it never wraps on a narrow terminal. When the saved token is reused the wizard prints it in the same masked form. `/etc/caddy/caddy.env` is backed up and restored when `caddy validate` fails, so a bad token cannot overwrite the saved good one. A domain typed with a scheme or `:port` is reduced to the bare host (the HTTPS port is set with `FNode caddy-port`).
    -   Alpine: `/etc/init.d/caddy` loads `/etc/caddy/caddy.env` in `start_pre`, so every start and restart uses the saved token (`KEY=value` data, never run as shell code; upper-case names only; a missing file is fine). Service files written up to 2026.12.23 did not, and Caddy exited right after starting. The wizard (`FNode caddy`) replaces such a file; a hand-edited one is left alone with a message. The restart check watches the service for 5 seconds, because OpenRC reports "started" before Caddy is ready. Tests: `conf/caddy_openrc_test.go`.
    -   Auto-detection of individual Caddy certificates under `/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/<domain>/` for seamless binding across multiple nodes in FNode with `CertMode: "file"`.
-   **Log Management & Cleanup**:
    -   View real-time logs via `journalctl -u FNode.service -e --no-pager -f`.
    -   Log cleanup utility (`FNode clearlog` or menu option 9) to rotate and vacuum systemd journal logs (`--vacuum-time=1s` and `--vacuum-size=20M`), truncate file logs (`/var/log/FNode.log`, `box.log`, Caddy logs), and delete archived log files older than 7 days.
    -   **Automatic 7-day Log Cleanup**: An automated cron job is provisioned (`/etc/cron.d/FNode-cleanlog` or `/etc/periodic/weekly/fnode-cleanlog`) running every 7 days (`0 3 */7 * *`). Additionally, the Go daemon (`cmd/server.go`) runs a background ticker every 7 days to automatically clean and truncate logs.
-   **Update Mechanism**: Allows one-click updates to the latest backend version without losing configuration.
-   **Script Version**: `FNODE_SCRIPT_VERSION` in `FNode.sh` is the version of the management script, separate from the FNode program. It is the release date (`2026.12.24`, then `2026.12.24.2` for a second release that day): **raise it with every pushed change to `FNode.sh`**. It is shown in the menu header and by `FNode script-version`. Menu 14 / `FNode update_shell` downloads the new script to a temporary file, checks it (`#!`, `bash -n`), swaps it in and prints old → new; a failed download leaves the installed script untouched.

### Hysteria 2 port hopping (`FNode porthop`, menu 21)
Redirects a client UDP range to FNode's port, e.g. 10000-20000 to 443, with an iptables (and, best effort, ip6tables) `REDIRECT` rule. iptables rules are held in memory only, so the script also saves the range and restores it.

| Command | What it does |
|---|---|
| `FNode porthop add 10000-20000 [443]` | Adds the redirect (default port 443), saves it and enables the restore service. The same range with another port replaces the old redirect. Fails with an error when `iptables` is missing. |
| `FNode porthop show` | Saved ranges and the live PREROUTING rules. |
| `FNode porthop apply` | Puts every saved redirect back, without duplicates. This is what the service runs. |

-   **Saved ranges**: `/etc/FNode/porthop.conf`, one `10000:20000 443` per line.
-   **Restore service**: `FNode-porthop.service` (a oneshot unit) runs at boot, after the firewall services and before FNode, and again at every FNode start. On Alpine it is the OpenRC service `FNode-porthop`, at boot only.
-   Menu 16 (open all ports) flushes the nat table and then puts the saved redirects back. Menu 21 option 3 and `FNode uninstall` remove the ranges, the rules and the service.
-   Rules added by a script older than `2026.12.24`, or by hand, are not in the file: add them once more with the command above.

### Camouflage hosts from Sim Page (`FNode simpage`, menu 24)
Sim Page is the separate project that serves the camouflage sites. With a read-only token FNode reads the current list from `GET <address>/api/v1/hosts`, so hosts are no longer fixed in the script and nodes follow a site when its URL changes. Needs `curl` and `jq` (older nodes: `apt install jq`); without `jq` the menus say so and fall back.

| Command | What it does |
|---|---|
| `FNode simpage set` | Asks for the address and the token (hidden, shown as first 5 + `****` + last 5), tests them, then saves. A failed test saves nothing. Scripts: `SIMPAGE_URL=… SIMPAGE_TOKEN=… FNode simpage set`, or `--url URL --token-file FILE` (`-` = stdin; also `SIMPAGE_TOKEN_FILE`); `--no-check` skips the test. A token as an argument is refused. |
| `install.sh … --simpage-url URL --simpage-token TOKEN` | The same connection made at the end of an install; the Xboard CustomNode plugin adds both to the copied command. Replaces a saved connection. When the test fails they are saved untested (check with `FNode simpage test`); wrong values are reported and skipped. The install never fails because of Sim Page. |
| `FNode simpage show` | Address, masked token, tracked domains, last sync results. No request is made. |
| `FNode simpage test` | Asks Sim Page now and lists the sites. |
| `FNode simpage sync` | Updates the domains whose site moved (below). |
| `FNode simpage auto on\|off\|status` | The optional job that runs the sync every 15 minutes: `/etc/cron.d/FNode-simpage-sync`, on Alpine `/etc/periodic/15min/fnode-simpage-sync`, else the crontab. Off by default. |
| `FNode simpage remove [--yes]` | Deletes address, token, cached list and job. Domains keep their targets. |

-   **Connection**: the address must be `https://` (plain `http://` only for `127.x`, `localhost`, `[::1]`). The token goes to curl in a root-only temporary file, never on the command line; redirects are not followed.
-   **Files** in `/etc/FNode/`, all mode 600: `simpage.conf` (address, token), `simpage-hosts.tsv` (last good list and its ETag), `simpage-sites.tsv` (domain, `site`/`random`, site id, URL written), `simpage-sync.log` (last 200 lines).
-   **Fallback**: when the list cannot be read the reason is shown, then the last good list of the same address is used, then news / hub.
-   **Sync** only acts on a live, valid, non-empty answer (200, or 304 for the cached list); anything else changes nothing. Only domains chosen from Sim Page or set to random are tracked. A moved site changes that domain's `reverse_proxy` target and `Host` header and nothing else in the file: a changed copy must pass `caddy validate`, the Caddyfile is backed up to `Caddyfile.bak-<time>`, Caddy is reloaded (not restarted), and a failed reload puts the old file back. A site that was switched off keeps its target with a warning; a random domain gets another site. A domain whose target or `Host` header no longer matches what FNode wrote, or whose block has another shape (several addresses, several proxies, no `Host` line), was edited by hand and is skipped with a warning. Custom URLs, `news` and `hub` are never tracked.
-   **Existing nodes**: domains configured by an older script are not tracked; run `FNode caddy-host <domain>` once for each.
-   **Untrusted data**: ids and URLs from the API are checked with the same strict rules as typed URLs, private, loopback and link-local hosts are refused (`http://127.0.0.1:2019` would publish Caddy's admin API), and control, bidi and zero-width characters are removed from titles. Bad entries are skipped; while there are any, random domains are not moved off a missing site. A public name that resolves to a private address is not detected.

### Reality self-steal with Caddy (FNode on 443, Caddy on 8443)
A VLESS+Reality node can use its own Caddy site as the handshake destination: scanners and probes then get a real site with a valid certificate. FNode listens on 443, so Caddy must move to another port.
1.  DNS: an `A` record for the domain pointing to the VPS, **grey cloud** (DNS only) in Cloudflare, never proxied.
2.  Run the Caddy wizard first (`FNode caddy`, menu option 18). It is unchanged: Caddy on 443, no global options block.
3.  Then run `FNode caddy-port` (menu option 20; `FNode caddy-port 8443` or `CADDY_HTTPS_PORT=8443 FNode caddy-port` for scripts). It needs the Caddyfile and the caddy binary (otherwise it tells you to run the wizard), shows the current port, asks the new one (default 8443, number 1-65535), and warns when another program than caddy already listens on it. It backs up the Caddyfile to `/etc/caddy/Caddyfile.bak.<timestamp>`, writes `https_port <port>` into the Caddyfile's single global block (inserting or replacing only that line, or creating the block at the top; site blocks stay untouched), runs `caddy validate` with `/etc/caddy/caddy.env` loaded (on failure the backup is restored), restarts Caddy (systemd or openrc), waits and shows `ss -ltnp` for the port. A global block it cannot edit safely (for example `{ debug }` on one line) is left alone and the script prints the line to add. Port `443` restores the default: the option is removed, and the global block too when nothing else is in it. Certificates keep using the Cloudflare DNS-01 challenge, so neither 80 nor 443 is needed for them.
4.  Panel (Xboard, VLESS node): security Reality, **Destination Site** = the domain, **port** = the Caddy port (8443), Connection/Server port **443**, flow `xtls-rprx-vision`, multiplex off. The command prints this line at the end. If Caddy was on 443 before, make sure nothing but FNode holds 443 afterwards (`ss -ltnp | grep ':443 '`).
5.  Test: `curl -v https://<domain>:8443/` must return the decoy with a valid certificate; a plain `curl -v https://<domain>/` goes to FNode's Reality inbound on 443.
6.  Hairpin caveat: a VPS that cannot reach its own public IP cannot use the domain as `dest`; `127.0.0.1` would be needed, but FNode uses the dest host as the Reality server name, so the panel form cannot express it. Use a dest on another host in that case.

### Sharing 443: website + Reality + AnyTLS (`FNode sni-split`, menu 22)

FNode has no SNI multiplexer and sing-box AnyTLS cannot fall back to another site, so one VPS cannot serve a website, Reality and an AnyTLS node on the same public port without something in front that routes by SNI. `FNode sni-split` sets up an nginx `stream` block (`ssl_preread on`) on public 443:

```
443 (nginx stream)
 |- SNI <anytls sni>      -> 127.0.0.1:8444   AnyTLS node (panel: connection port 443, server port 8444)
 `- anything else / none  -> 127.0.0.1:8443   Caddy website            (no Reality on this VPS)
                          -> 127.0.0.1:8445   Reality node (Server port 8445, Connection port 443, dest = Caddy 8443); non-Reality visitors are forwarded by Reality to its dest, so they still see the website
```

Run `FNode sni-split` (menu 22 -> 1) and answer: the AnyTLS SNI(s), the AnyTLS listen port (8444) and whether Reality is on the same VPS (8445). Scripts: `FNode sni-split on --sni a.example.com[,b.example.com] [--anytls-port 8444] [--reality[-port] 8445 | --no-reality] [--yes]` (env `SNI_SPLIT_SNI`, `SNI_SPLIT_ANYTLS_PORT`, `SNI_SPLIT_REALITY_PORT`). `FNode sni-split status` shows the table, `FNode sni-split off` removes it.

What it does, in order (nothing is touched until the 443 check passes): Caddy must already be on another port (`FNode caddy-port 8443`); if 443 is held by FNode (a Reality/AnyTLS node with Server port 443), Caddy, openresty/1Panel or a foreign nginx it stops and says what to move; it installs `nginx` plus the stream package (`libnginx-mod-stream` / `nginx-mod-stream`), disables nginx's default site only when port 80 belongs to someone else, writes `/etc/nginx/fnode-stream.conf` and adds one `include` line at the end of `nginx.conf` (never duplicated; backups `*.bak-<timestamp>`), runs `nginx -t` (rolled back on failure), reloads nginx, and offers to delete a blanket `iptables -t nat ... --dport 443 -j REDIRECT --to-ports 8444` rule (it bypasses nginx). It then prints the routing table, the panel fields and verification commands (`openssl s_client -servername`, `curl --connect-to`).

Cost: FNode sees `127.0.0.1` as the client address of AnyTLS connections (per-IP limits and online-IP counts lose the real IP); sing-box AnyTLS does not accept PROXY protocol. Untested on a real VPS; helpers and the orchestration (with stubbed nginx/ss/systemctl/iptables) are tested in `conf/sni_split_test.go`.

## Installation on a VPS

To install FNode on a clean VPS, use the following command. 

> [!IMPORTANT]
> Ensure you have replaced the placeholder URL with your actual GitHub repository path if you have moved the scripts.

### One-Click Installation Command
```bash
wget -N https://raw.githubusercontent.com/tavut846/FNode/FNode-script/install.sh && bash install.sh
```

### Post-Installation Usage
Once installed, you can manage the service by simply typing:
```bash
fnode
```
This will open the management menu where you can generate configurations, install Caddy, configure reverse proxy with Cloudflare TLS, update the core, or check service logs.

## Directory Structure (Standard Installation)
-   **Binary directory**: `/usr/local/FNode/`
-   **Configuration directory**: `/etc/FNode/`
-   **Management script**: `/usr/bin/FNode`
-   **Caddy configuration**: `/etc/caddy/Caddyfile`, `/etc/caddy/caddy.env`
-   **Caddy certificates**: `/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/`
