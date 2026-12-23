package conf

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func scriptVersionLine(t *testing.T) (src, version string) {
	t.Helper()
	raw, err := readScript(t, "FNode.sh")
	if err != nil {
		t.Fatal(err)
	}
	src = strings.ReplaceAll(string(raw), "\r\n", "\n")
	m := regexp.MustCompile(`(?m)^FNODE_SCRIPT_VERSION="(\d{4}\.\d{2}\.\d{2}(?:\.\d+)?)"$`).FindStringSubmatch(src)
	if m == nil {
		t.Fatal("FNODE_SCRIPT_VERSION must be a date like 2026.12.23 or 2026.12.23.2")
	}
	return src, m[1]
}

func TestScriptVersion_ShownInMenuAndCommand(t *testing.T) {
	src, version := scriptVersionLine(t)
	a, b := strings.Index(src, "show_menu() {\n    fnode_version="), strings.Index(src, "\nif [[ $# > 0 ]]; then\n    case $1 in")
	if a < 0 || b < a {
		t.Fatal("menu or command dispatch not found")
	}
	vars := "green=''; red=''; yellow=''; plain=''\nFNODE_SCRIPT_VERSION=\"" + version + "\"\nshow_status() { :; }\n"
	out, _ := bashRun(t, vars+src[a:b]+"\nshow_menu", nil, "24\n")
	if !strings.Contains(out, "管理脚本版本: "+version) {
		t.Errorf("menu does not show the script version: %q", out)
	}
	out, err := bashRun(t, vars+"set -- script-version\n"+src[b:], nil, "")
	if err != nil || strings.TrimSpace(out) != version {
		t.Errorf("FNode script-version = %q %v, want %q", out, err, version)
	}
}

func TestUpdateShell(t *testing.T) {
	src, _ := scriptVersionLine(t)
	a, endMarker := strings.Index(src, "# ---- script version helpers"), "# ---- end script version helpers ----"
	b := strings.Index(src, endMarker)
	if a < 0 || b < a {
		t.Fatal("script version helpers not found")
	}
	const installed = "#!/bin/bash\nFNODE_SCRIPT_VERSION=\"2026.01.01\"\n"
	for _, c := range []struct {
		name, download, want string
		ok, replaced         bool
	}{
		{"new version", "#!/bin/bash\nFNODE_SCRIPT_VERSION=\"2026.02.02\"\n", "2026.01.01 → 2026.02.02", true, true},
		{"script without a version", "#!/bin/bash\necho hi\n", "2026.01.01 → 未知", true, true},
		{"already the newest", installed, "已是最新版本: 2026.01.01", true, false},
		{"download fails", "", "现有脚本没有改动", false, false},
		{"error page", "<html>404</html>\n", "现有脚本没有改动", false, false},
		{"cut download", "#!/bin/bash\nif true; then\n", "现有脚本没有改动", false, false},
	} {
		t.Run(c.name, func(t *testing.T) {
			dir := t.TempDir()
			d := filepath.ToSlash(dir)
			target := filepath.Join(dir, "FNode")
			os.WriteFile(target, []byte(installed), 0o755)
			if c.download != "" {
				os.WriteFile(filepath.Join(dir, "FNode.sh"), []byte(c.download), 0o644)
			}
			script := "green=''; red=''; plain=''\nFNODE_SCRIPT_VERSION=2026.01.01\nFNODE_RAW='file://" + d + "'\n" +
				strings.ReplaceAll(src[a:b], "/usr/bin/FNode", d+"/FNode") + "\nupdate_shell 0"
			out, err := bashRun(t, script, nil, "")
			if (err == nil) != c.ok || !strings.Contains(out, c.want) {
				t.Errorf("err=%v, want ok=%v and %q in %q", err, c.ok, c.want, out)
			}
			want := installed
			if c.replaced {
				want = c.download
			}
			if got, _ := os.ReadFile(target); string(got) != want {
				t.Errorf("installed script = %q, want %q", got, want)
			}
			if st, err := os.Stat(target); err != nil || st.Mode()&0o100 == 0 {
				t.Errorf("installed script must stay executable: %v %v", st, err)
			}
			if left, _ := filepath.Glob(target + ".*"); len(left) > 1 || (len(left) == 1 && filepath.Base(left[0]) != "FNode.sh") {
				t.Errorf("temporary files left: %v", left)
			}
		})
	}
}
