package conf

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const (
	legacyToken  = "aaaaaaaaaabbbbbbbbbbccccccccccdddddddddd"
	newUserToken = "cfut_aaaaaaaaaabbbbbbbbbbccccccccccdddddddddd12345678"
	newAcctToken = "cfat_aaaaaaaaaabbbbbbbbbbccccccccccdddddddddd12345678"
)

// fakeCaddy answers `validate` like the caddy-dns/cloudflare module: before
// v0.2.4 (old) it refuses cfut_/cfat_ tokens.
func fakeCaddy(old bool) string {
	if old {
		return `[ "$1" = validate ] && { echo "API token 'cfut_x' appears invalid; ensure it's correctly entered" >&2; exit 1; }; exit 0`
	}
	return `[ "$1" = validate ] && echo "Valid configuration"; exit 0`
}

func TestCaddyTokenOK_AcceptsOldAndNewFormats(t *testing.T) {
	cases := []struct {
		name, token string
		ok          bool
	}{
		{"legacy 40", legacyToken, true},
		{"new user token, 53", newUserToken, true},
		{"new account token, 53", newAcctToken, true},
		{"unknown prefix, 53", "xxxx_" + newUserToken[5:], false},
		{"new global API key", "cfk_" + newUserToken[5:], false},
		{"legacy too short", legacyToken[:30], false},
		{"new token cut short", newUserToken[:20], false},
		{"illegal character", newUserToken[:52] + ".", false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			out, err := bashRun(t, caddyInstallScript(t, t.TempDir(), `caddy_token_ok "$TOK" && echo ACCEPTED || echo REJECTED`), []string{"TOK=" + c.token}, "")
			if err != nil || strings.Contains(out, "ACCEPTED") != c.ok {
				t.Fatalf("accepted should be %v: %q %v", c.ok, out, err)
			}
			if strings.Contains(out, c.token) {
				t.Errorf("token leaked: %q", out)
			}
		})
	}
}

func TestCaddyEnsureTokenSupport(t *testing.T) {
	// install_caddy is replaced: it logs the call and swaps in the "downloaded" caddy
	const run = `install_caddy() { echo INSTALL_CALLED; [ -f "$D/bin/caddy.new" ] || return 1; cp "$D/bin/caddy.new" "$D/bin/caddy"; }
caddy_restart_checked() { echo RESTARTED; }
caddy_ensure_token_support "$TOK" && echo READY || echo STOPPED`
	cases := []struct {
		name, token, caddy, download string
		active                       bool
		want, wantNot                []string
	}{
		{"legacy token keeps the old caddy", legacyToken, fakeCaddy(true), fakeCaddy(false), true,
			[]string{"READY"}, []string{"INSTALL_CALLED", "RESTARTED"}},
		{"new token, current caddy", newUserToken, fakeCaddy(false), "", true,
			[]string{"READY"}, []string{"INSTALL_CALLED", "RESTARTED"}},
		{"new token, old running caddy is replaced and started again", newUserToken, fakeCaddy(true), fakeCaddy(false), true,
			[]string{"INSTALL_CALLED", "RESTARTED", "READY"}, nil},
		{"new token, old stopped caddy is replaced and stays stopped", newAcctToken, fakeCaddy(true), fakeCaddy(false), false,
			[]string{"INSTALL_CALLED", "READY"}, []string{"RESTARTED"}},
		{"failed download stops", newUserToken, fakeCaddy(true), "", true,
			[]string{"INSTALL_CALLED", "STOPPED"}, []string{"READY", "RESTARTED"}},
		{"downloaded caddy is old too", newUserToken, fakeCaddy(true), fakeCaddy(true), true,
			[]string{"INSTALL_CALLED", "STOPPED"}, []string{"READY"}},
		{"another validate error is not a refusal", newUserToken, `echo "some other error" >&2; exit 1`, "", true,
			[]string{"READY"}, []string{"INSTALL_CALLED"}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			dir := t.TempDir()
			fakeBin(t, dir, "caddy", c.caddy)
			if c.download != "" {
				fakeBin(t, dir, "caddy.new", c.download)
			}
			if c.active {
				fakeBin(t, dir, "systemctl", `exit 0`)
			} else {
				fakeBin(t, dir, "systemctl", `[ "$1" = is-active ] && exit 3; exit 0`)
			}
			out, err := bashRun(t, caddyInstallScript(t, dir, run), []string{"TOK=" + c.token, "D=" + filepath.ToSlash(dir)}, "")
			if err != nil {
				t.Fatalf("%v: %s", err, out)
			}
			for _, w := range c.want {
				if !strings.Contains(out, w) {
					t.Errorf("missing %q in %q", w, out)
				}
			}
			for _, w := range c.wantNot {
				if strings.Contains(out, w) {
					t.Errorf("unexpected %q in %q", w, out)
				}
			}
		})
	}
}

// Real binaries, when given: CADDY_OLD_BIN has the cloudflare module v0.2.3 or
// older, CADDY_NEW_BIN v0.2.4 or later.
func TestCaddyRejectsNewToken_RealBinaries(t *testing.T) {
	for env, want := range map[string]string{"CADDY_OLD_BIN": "REFUSES", "CADDY_NEW_BIN": "ACCEPTS"} {
		t.Run(env, func(t *testing.T) {
			bin := os.Getenv(env)
			if bin == "" {
				t.Skip(env + " not set")
			}
			out, err := bashRun(t, caddyInstallScript(t, t.TempDir(), `caddy_rejects_new_token "$BIN" && echo REFUSES || echo ACCEPTS`), []string{"BIN=" + bin}, "")
			if err != nil || !strings.Contains(out, want) {
				t.Fatalf("want %s: %q %v", want, out, err)
			}
		})
	}
}

// The whole wizard with a new-format token and an old running Caddy: Caddy is
// replaced, then the token and the Caddyfile are written. When the update fails,
// the saved token and the Caddyfile stay as they were.
func TestCaddyWizard_NewTokenWithOldCaddy(t *testing.T) {
	raw, err := readScript(t, "FNode.sh")
	if err != nil {
		t.Fatal(err)
	}
	src := strings.ReplaceAll(string(raw), "\r\n", "\n")
	a := strings.Index(src, "setup_caddy_reverse_proxy() {")
	b := strings.Index(src, "# 修改 Caddy 的 HTTPS 端口")
	if a < 0 || b < a {
		t.Fatal("wizard not found")
	}
	for _, updateOK := range []bool{true, false} {
		dir := t.TempDir()
		if err := os.MkdirAll(filepath.Join(dir, "caddy"), 0o755); err != nil {
			t.Fatal(err)
		}
		envFile, caddyfile := filepath.Join(dir, "caddy", "caddy.env"), filepath.Join(dir, "caddy", "Caddyfile")
		os.WriteFile(envFile, []byte("CLOUDFLARE_API_TOKEN="+legacyToken+"\n"), 0o600)
		os.WriteFile(caddyfile, []byte("old.example.com {\n}\n"), 0o644)
		fakeBin(t, dir, "caddy", fakeCaddy(true))
		if updateOK {
			fakeBin(t, dir, "caddy.new", fakeCaddy(false))
		}
		fakeBin(t, dir, "systemctl", `exit 0`)
		wizard := strings.ReplaceAll(src[a:b], "/etc/caddy", filepath.ToSlash(dir)+"/caddy")
		wizard = strings.ReplaceAll(wizard, "/etc/FNode", filepath.ToSlash(dir)+"/FNode")
		extra := proxyHelpers(t) + caddyScript(t, dir) + wizard + `
before_show_menu() { :; }
caddy_ensure() { return 0; }
caddy_restart_checked() { return 0; }
caddy_port_conflict() { :; }
install_caddy() { echo INSTALL_CALLED; [ -f "$D/bin/caddy.new" ] && cp "$D/bin/caddy.new" "$D/bin/caddy"; }
setup_caddy_reverse_proxy 0; echo "rc=$?"`
		out, _ := bashRun(t, caddyInstallScript(t, dir, extra), []string{"D=" + filepath.ToSlash(dir), "CADDY_PROXY_DEST=https://decoy.example.com"},
			"a.example.com\n"+newUserToken+"\n1\n")
		saved, _ := os.ReadFile(envFile)
		cf, _ := os.ReadFile(caddyfile)
		wantToken, wantSite, wantRC := newUserToken, "a.example.com {", "rc=0"
		if !updateOK {
			wantToken, wantSite, wantRC = legacyToken, "old.example.com {", "rc=1"
		}
		if !strings.Contains(out, "INSTALL_CALLED") || !strings.Contains(out, wantRC) ||
			!strings.Contains(string(saved), wantToken) || !strings.Contains(string(cf), wantSite) {
			t.Errorf("updateOK=%v\nout: %s\nenv: %s\nCaddyfile: %s", updateOK, out, saved, cf)
		}
		if strings.Contains(out, newUserToken) {
			t.Errorf("token leaked: %q", out)
		}
	}
}
