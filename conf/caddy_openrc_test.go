package conf

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// oldOpenRCUnit is the Alpine service file FNode.sh wrote up to 2026.12.23: it never
// loaded caddy.env. DIR stands for the redirected /etc.
const oldOpenRCUnit = `#!/sbin/openrc-run

name="caddy"
description="Caddy web server"

command="/usr/bin/caddy"
command_args="run --config DIR/caddy/Caddyfile"
command_user="root"
pidfile="/run/caddy.pid"
command_background="yes"

depend() {
    need net
}
`

// newOpenRCBox has a Caddy with the Cloudflare module and the given service file.
func newOpenRCBox(t *testing.T, unit string) (dir, path string) {
	t.Helper()
	dir = t.TempDir()
	path = filepath.Join(dir, "init.d", "caddy")
	for _, d := range []string{"init.d", "caddy"} {
		if err := os.MkdirAll(filepath.Join(dir, d), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if unit != "" {
		if err := os.WriteFile(path, []byte(strings.ReplaceAll(unit, "DIR", filepath.ToSlash(dir))), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	fakeBin(t, dir, "caddy", `[ "$1" = list-modules ] && echo dns.providers.cloudflare; exit 0`)
	return dir, path
}

// startEnv runs start_pre of a service file the way OpenRC does (sh, same shell as the
// start) and returns the variables the service sees and what the file printed.
func startEnv(t *testing.T, unit string) (env map[string]string, out string) {
	t.Helper()
	sh, err := exec.LookPath("sh")
	if err != nil {
		t.Skip("sh not available")
	}
	cmd := exec.Command(sh, "-c", `. "$1"; start_pre || exit 9; echo "SERVICE $command $pidfile"; env`, "sh", unit)
	cmd.Dir = t.TempDir()
	raw, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("start_pre failed: %v\n%s", err, raw)
	}
	out = string(raw)
	if left, _ := os.ReadDir(cmd.Dir); len(left) > 0 {
		t.Errorf("the env file ran as shell code: %v", left)
	}
	env = map[string]string{}
	for _, l := range strings.Split(out, "\n") {
		if k, v, ok := strings.Cut(l, "="); ok {
			env[k] = v
		}
	}
	return env, out
}

func TestCaddyOpenRC_ServiceLoadsTheEnvFile(t *testing.T) {
	dir, path := newOpenRCBox(t, "")
	if out, err := bashRun(t, caddyInstallScript(t, dir, `caddy_openrc_unit > "$U"`), []string{"U=" + path}, ""); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	envFile := filepath.Join(dir, "caddy", "caddy.env")

	env, _ := startEnv(t, path) // no file: still starts
	if _, ok := env["CLOUDFLARE_API_TOKEN"]; ok {
		t.Error("token without a file")
	}
	for _, token := range []string{legacyToken, newUserToken} { // read again at every start
		os.WriteFile(envFile, []byte("CLOUDFLARE_API_TOKEN="+token+"\n"), 0o600)
		env, out := startEnv(t, path)
		if env["CLOUDFLARE_API_TOKEN"] != token {
			t.Errorf("token = %q, want %q", env["CLOUDFLARE_API_TOKEN"], token)
		}
		if strings.Count(out, token) != 1 {
			t.Errorf("the token must only be in the environment:\n%s", out)
		}
	}

	os.WriteFile(envFile, []byte("# note\n\nCLOUDFLARE_API_TOKEN="+legacyToken+"\nA=$(touch pwned)\nB=`touch pwned`\ntouch pwned\nC;touch pwned=1\n"+
		"command=/bin/evil\npidfile=/x\nPATH=/nowhere\nRC_SVCNAME=x\n1X=1\n=1\nLAST=a=b c= "), 0o600) // no newline at the end
	env, out := startEnv(t, path)
	for k, want := range map[string]string{"CLOUDFLARE_API_TOKEN": legacyToken, "A": "$(touch pwned)", "B": "`touch pwned`", "LAST": "a=b c= ", "RC_SVCNAME": ""} {
		if env[k] != want {
			t.Errorf("%s = %q, want %q", k, env[k], want)
		}
	}
	if env["PATH"] == "/nowhere" || !strings.Contains(out, "SERVICE /usr/bin/caddy /run/caddy.pid\n") {
		t.Errorf("the env file changed the service itself:\n%s", out)
	}
}

func TestCaddyOpenRC_RepairsTheOldServiceFile(t *testing.T) {
	dir, path := newOpenRCBox(t, oldOpenRCUnit)
	os.WriteFile(filepath.Join(dir, "caddy", "caddy.env"), []byte("CLOUDFLARE_API_TOKEN="+legacyToken+"\n"), 0o600)
	// caddy_ensure is what the wizard calls; the second call finds nothing to do
	out, err := bashRun(t, caddyInstallScript(t, dir, "release=alpine\ncaddy_ensure && echo READY\ncaddy_ensure && echo READY"), nil, "")
	if err != nil || strings.Count(out, "已修复") != 1 || strings.Count(out, "READY") != 2 {
		t.Fatalf("one repair expected: %v %q", err, out)
	}
	if env, _ := startEnv(t, path); env["CLOUDFLARE_API_TOKEN"] != legacyToken {
		t.Error("the repaired service does not load the token")
	}
	raw, _ := os.ReadFile(path)
	if !strings.HasPrefix(string(raw), strings.ReplaceAll(oldOpenRCUnit, "DIR", filepath.ToSlash(dir))) {
		t.Errorf("the rest of the service changed:\n%s", raw)
	}
	if st, err := os.Stat(path); err != nil || st.Mode()&0o100 == 0 {
		t.Errorf("must stay executable: %v %v", st, err)
	}
}

func TestCaddyOpenRC_LeavesOtherServiceFilesAlone(t *testing.T) {
	for _, c := range []struct {
		name, unit string
		warn       bool
	}{
		{"edited", strings.Replace(oldOpenRCUnit, "need net", "need net\n    after firewall", 1), true},
		{"other package", "#!/sbin/openrc-run\nsupervisor=supervise-daemon\ncommand=/usr/sbin/caddy\n", true},
		{"edited, loads the file itself", oldOpenRCUnit + "\n. DIR/caddy/caddy.env\n", false},
	} {
		dir, path := newOpenRCBox(t, c.unit)
		before, _ := os.ReadFile(path)
		out, err := bashRun(t, caddyInstallScript(t, dir, "release=alpine\ncaddy_ensure && echo READY"), nil, "")
		if err != nil || !strings.Contains(out, "READY") || strings.Contains(out, "没有改动") != c.warn {
			t.Errorf("%s: %v %q", c.name, err, out)
		}
		if after, _ := os.ReadFile(path); string(after) != string(before) {
			t.Errorf("%s: the file was changed:\n%s", c.name, after)
		}
	}
	// systemd systems never touch it
	dir, path := newOpenRCBox(t, oldOpenRCUnit)
	before, _ := os.ReadFile(path)
	bashRun(t, caddyInstallScript(t, dir, "caddy_ensure"), nil, "")
	if after, _ := os.ReadFile(path); string(after) != string(before) {
		t.Error("changed on a systemd system")
	}
}

// OpenRC says "started" right away: a Caddy that exits seconds later must be noticed.
func TestCaddyRestartChecked_AlpineCaddyThatExits(t *testing.T) {
	for _, c := range []struct {
		okChecks string
		want     string
	}{{"0", "FAILED"}, {"3", "FAILED"}, {"99", "OK"}} {
		dir := t.TempDir()
		fakeBin(t, dir, "sleep", "exit 0")
		fakeBin(t, dir, "service", `echo "$2" >> "$D/calls"
[ "$2" = status ] || exit 0
[ "$(grep -c status "$D/calls")" -le "$OK_CHECKS" ]`)
		out, err := bashRun(t, caddyInstallScript(t, dir, "release=alpine\ncaddy_restart_checked && echo OK || echo FAILED"),
			[]string{"D=" + filepath.ToSlash(dir), "OK_CHECKS=" + c.okChecks}, "")
		if err != nil || !strings.Contains(out, c.want+"\n") || strings.Contains(out, "未运行") != (c.want == "FAILED") {
			t.Errorf("running for %s checks: %v %q, want %s", c.okChecks, err, out, c.want)
		}
	}
}
