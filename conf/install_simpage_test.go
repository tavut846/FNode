package conf

import (
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// installWithSimPage runs a full panel install (--mode machine) in the sandbox with the
// real FNode.sh as the management script, plus the given Sim Page flags.
func installWithSimPage(t *testing.T, s *updateSandbox, args ...string) (string, error) {
	t.Helper()
	src, err := readScript(t, "FNode.sh")
	if err != nil {
		t.Fatal(err)
	}
	r := filepath.ToSlash(s.root)
	s.g.mgmt = []byte(strings.NewReplacer(
		"\r\n", "\n",
		"[[ $EUID -ne 0 ]] && echo", "false && echo",
		"/etc/FNode", r+"/etc/FNode",
		"/etc/cron.d", r+"/etc/cron.d",
		"/etc/periodic", r+"/etc/periodic",
		"/usr/local/FNode", r+"/usr/local/FNode",
		"/usr/bin/FNode", r+"/usr/bin/FNode",
	).Replace(string(src)))
	return s.run("", append([]string{"--mode", "machine", "--panel", "https://panel.example.com",
		"--token", "machine-token", "--machine-id", "27"}, args...)...)
}

func fakeSimPage(t *testing.T, token string) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.URL.Path != "/api/v1/hosts" || r.Header.Get("Authorization") != "Bearer "+token {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"error":"invalid token"}`))
			return
		}
		_, _ = w.Write([]byte(`{"version":1,"hosts":[{"id":"news","title":"News","url":"https://news.example.com","host":"news.example.com"}]}`))
	}))
	t.Cleanup(srv.Close)
	return srv
}

func assertPanelInstalled(t *testing.T, s *updateSandbox, out string, err error) {
	t.Helper()
	if err != nil {
		t.Fatalf("install failed: %v\n%s", err, out)
	}
	raw, err := os.ReadFile(s.path("etc/FNode/config.json"))
	if err != nil || !strings.Contains(string(raw), "machine-token") {
		t.Fatalf("panel config not written: %v\n%s", err, out)
	}
}

func simPageConf(s *updateSandbox) string {
	raw, _ := os.ReadFile(s.path("etc/FNode/simpage.conf"))
	return string(raw)
}

const installSimToken = "simp_" + "Aa1Bb2Cc3Dd4Ee5Ff6Gg7Hh8Ii9Jj0Kk1Ll2Mm3Nn4Oo5Pp6Q"

func TestInstallScript_SimPageFlagsConnect(t *testing.T) {
	if _, err := exec.LookPath("jq"); err != nil {
		t.Skip("jq not available")
	}
	srv := fakeSimPage(t, installSimToken)
	s := newUpdateSandbox(t)
	out, err := installWithSimPage(t, s, "--simpage-url", srv.URL, "--simpage-token", installSimToken)
	assertPanelInstalled(t, s, out, err)
	if want := "SIMPAGE_URL=" + srv.URL + "\nSIMPAGE_TOKEN=" + installSimToken + "\n"; simPageConf(s) != want {
		t.Errorf("simpage.conf = %q, want %q\n%s", simPageConf(s), want, out)
	}
	if fi, err := os.Stat(s.path("etc/FNode/simpage.conf")); err != nil || fi.Mode().Perm() != 0o600 {
		t.Errorf("simpage.conf mode: %v %v", fi, err)
	}
	if !strings.Contains(out, "news.example.com") {
		t.Errorf("host list not shown:\n%s", out)
	}
	if strings.Contains(out, installSimToken) {
		t.Errorf("the token is printed:\n%s", out)
	}
}

// A Sim Page that is down must not stop the install, and nothing has to be retyped later.
// The flags also replace an older saved connection.
func TestInstallScript_SimPageDownIsSavedForLater(t *testing.T) {
	srv := fakeSimPage(t, installSimToken)
	srv.Close()
	s := newUpdateSandbox(t)
	if err := os.WriteFile(s.path("etc/FNode/simpage.conf"), []byte("SIMPAGE_URL=https://old.example.com\nSIMPAGE_TOKEN=old\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	out, err := installWithSimPage(t, s, "--simpage-url="+srv.URL, "--simpage-token="+installSimToken)
	assertPanelInstalled(t, s, out, err)
	if want := "SIMPAGE_URL=" + srv.URL + "\nSIMPAGE_TOKEN=" + installSimToken + "\n"; simPageConf(s) != want {
		t.Errorf("simpage.conf = %q, want %q\n%s", simPageConf(s), want, out)
	}
	if !strings.Contains(out, "saved without a successful test") {
		t.Errorf("no warning:\n%s", out)
	}
}

func TestInstallScript_SimPageBadFlagsDoNotStopInstall(t *testing.T) {
	for name, tc := range map[string]struct {
		args []string
		want string
	}{
		"bad token":     {[]string{"--simpage-url", "https://sim.example.com", "--simpage-token", "simp_short"}, "Sim Page not connected"},
		"plain http":    {[]string{"--simpage-url", "http://sim.example.com", "--simpage-token", installSimToken}, "Sim Page not connected"},
		"token missing": {[]string{"--simpage-url", "https://sim.example.com"}, "both are needed"},
		"no flags":      {nil, ""},
	} {
		t.Run(name, func(t *testing.T) {
			s := newUpdateSandbox(t)
			out, err := installWithSimPage(t, s, tc.args...)
			assertPanelInstalled(t, s, out, err)
			if simPageConf(s) != "" {
				t.Errorf("simpage.conf written: %q", simPageConf(s))
			}
			if !strings.Contains(out, tc.want) {
				t.Errorf("missing %q in:\n%s", tc.want, out)
			}
			if tc.args == nil && strings.Contains(out, "Sim Page") {
				t.Errorf("Sim Page mentioned without its flags:\n%s", out)
			}
		})
	}
}
