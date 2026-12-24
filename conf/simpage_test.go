package conf

import (
	"bytes"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

const (
	simToken = "simp_Abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLM"
	simEsc   = "\x1b"
)

// simStub is a small Sim Page: it answers /api/v1/hosts with the status and body it is
// told to, checks the token, and records the requests.
type simStub struct {
	*httptest.Server
	mu     sync.Mutex
	status int
	body   string
	etag   string
	header map[string]string
	seen   []*http.Request
}

func simHosts(rows ...string) string {
	var out []string
	for _, r := range rows {
		p := strings.Split(r, "|") // id|title|url
		out = append(out, fmt.Sprintf(`{"id":%q,"title":%q,"url":%q,"host":%q}`, p[0], p[1], p[2], p[2][strings.Index(p[2], "//")+2:]))
	}
	return `{"version":1,"hosts":[` + strings.Join(out, ",") + `]}`
}

var simDefault = simHosts("econtech|EconTech Pulse|https://news.example.com", "hk-forum|HK Forum|https://forum.example.org:8443")

func newSimStub(t *testing.T) *simStub {
	s := &simStub{status: 200, body: simDefault}
	s.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.mu.Lock()
		defer s.mu.Unlock()
		s.seen = append(s.seen, r)
		if r.URL.Path != "/api/v1/hosts" || r.Method != http.MethodGet {
			w.WriteHeader(404)
			return
		}
		if r.Header.Get("Authorization") != "Bearer "+simToken {
			w.WriteHeader(401)
			fmt.Fprint(w, `{"error":"Invalid or missing API token."}`)
			return
		}
		for k, v := range s.header {
			w.Header().Set(k, v)
		}
		if s.etag != "" {
			w.Header().Set("ETag", s.etag)
			if r.Header.Get("If-None-Match") == s.etag {
				w.WriteHeader(304)
				return
			}
		}
		w.WriteHeader(s.status)
		fmt.Fprint(w, s.body)
	}))
	t.Cleanup(s.Close)
	return s
}

func (s *simStub) set(status int, body string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.status, s.body = status, body
}

func (s *simStub) requests() []*http.Request {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]*http.Request(nil), s.seen...)
}

// simBox is one VPS in a temp folder: every path FNode.sh would touch is inside dir,
// caddy, systemctl and crontab are fakes that log their calls.
type simBox struct {
	t   *testing.T
	dir string
	lib string
	env []string
}

func newSimBox(t *testing.T) *simBox {
	t.Helper()
	raw, err := readScript(t, "FNode.sh")
	if err != nil {
		t.Fatal(err)
	}
	for _, tool := range []string{"jq", "curl"} {
		if _, err := exec.LookPath(tool); err != nil {
			t.Skip(tool + " not available (install it to run the Sim Page tests)")
		}
	}
	src := string(bytes.ReplaceAll(raw, []byte("\r\n"), []byte("\n")))
	cut := func(start, end string) string {
		a := strings.Index(src, start)
		b := strings.Index(src, end)
		if a < 0 || b < a {
			t.Fatalf("%q ... %q not found in FNode.sh", start, end)
		}
		return src[a:b] + "\n"
	}
	b := &simBox{t: t, dir: filepath.ToSlash(t.TempDir())}
	lib := cut("# ---- caddy install helpers", "# ---- end caddy install helpers") +
		cut("# ---- caddy https_port helpers", "# 修改 Caddy 的 HTTPS 端口")
	for _, p := range []string{"/etc/caddy", "/etc/FNode", "/etc/cron.d", "/etc/periodic", "/etc/systemd", "/etc/init.d"} {
		lib = strings.ReplaceAll(lib, p, b.dir+p)
	}
	b.lib = "green=''; red=''; yellow=''; plain=''; release=\"${TEST_RELEASE:-debian}\"\nPATH=\"" + b.dir + "/bin:$PATH\"\n" + lib +
		"before_show_menu() { :; }\ncaddy_ensure() { return 0; }\ncaddy_ensure_token_support() { return 0; }\ncaddy_port_conflict() { :; }\n"
	for _, d := range []string{"etc/caddy", "etc/cron.d"} {
		if err := os.MkdirAll(filepath.Join(b.dir, d), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	d := b.dir
	fakeBin(t, d, "caddy", `echo "caddy $1" >> `+d+`/calls
[ "$1" = validate ] && [ -f `+d+`/fail-validate ] && { echo "Error: bad config"; exit 1; }
[ "$1" = reload ] && [ -f `+d+`/fail-reload ] && { echo "Error: reload refused"; exit 1; }
exit 0`)
	fakeBin(t, d, "systemctl", `echo "systemctl $1" >> `+d+`/calls
case "$1" in
  reload) [ ! -f `+d+`/fail-reload ] ;;
  is-active) [ ! -f `+d+`/stopped ] ;;
esac`)
	fakeBin(t, d, "crontab", `f=`+d+`/crontab
if [ "$1" = -l ]; then cat "$f" 2>/dev/null; else cat > "$f.new"; mv "$f.new" "$f"; fi`)
	fakeBin(t, d, "sleep", "exit 0")
	return b
}

func (b *simBox) path(p string) string { return filepath.Join(b.dir, p) }

func (b *simBox) read(p string) string {
	raw, _ := os.ReadFile(b.path(p))
	return string(raw)
}

func (b *simBox) write(p, content string) {
	b.t.Helper()
	if err := os.MkdirAll(filepath.Dir(b.path(p)), 0o755); err != nil {
		b.t.Fatal(err)
	}
	if err := os.WriteFile(b.path(p), []byte(content), 0o600); err != nil {
		b.t.Fatal(err)
	}
}

// run executes cmd and returns its output and exit code
func (b *simBox) run(cmd, stdin string, env ...string) (string, int) {
	b.t.Helper()
	out, err := bashRun(b.t, b.lib+"\n"+cmd, append(append([]string{}, b.env...), env...), stdin)
	if strings.Contains(out, simToken) {
		b.t.Errorf("the full token was printed by %q:\n%s", cmd, out)
	}
	if err == nil {
		return out, 0
	}
	if e, ok := err.(*exec.ExitError); ok {
		return out, e.ExitCode()
	}
	b.t.Fatal(err)
	return "", 1
}

func (b *simBox) must(want int, cmd, stdin string, env ...string) string {
	b.t.Helper()
	out, rc := b.run(cmd, stdin, env...)
	if rc != want {
		b.t.Fatalf("%s: rc=%d, want %d\n%s", cmd, rc, want, out)
	}
	return out
}

func (b *simBox) connect(s *simStub) {
	b.write("etc/FNode/simpage.conf", "SIMPAGE_URL="+s.URL+"\nSIMPAGE_TOKEN="+simToken+"\n")
}

func (b *simBox) calls() string { return b.read("calls") }

// noLeftovers: no temp file stays next to the Caddyfile or the state files
func (b *simBox) noLeftovers() {
	b.t.Helper()
	for _, g := range []string{"etc/caddy/.Caddyfile*", "etc/caddy/.caddy.env*", "etc/FNode/.simpage.??????"} {
		if left, _ := filepath.Glob(b.path(g)); len(left) > 0 {
			b.t.Errorf("temporary files left: %v", left)
		}
	}
}

func simBlock(domain, url string) string {
	return domain + ` {
    encode gzip

    tls {
        dns cloudflare {env.CLOUDFLARE_API_TOKEN}
    }

    reverse_proxy ` + url + ` {
        header_up Host ` + url[strings.Index(url, "//")+2:] + `
        header_up X-Real-IP {http.request.remote}
        header_down Expires "0"
    }
}

`
}

func want(t *testing.T, out string, parts ...string) {
	t.Helper()
	for _, p := range parts {
		if !strings.Contains(out, p) {
			t.Errorf("missing %q in:\n%s", p, out)
		}
	}
}

func wantNot(t *testing.T, out string, parts ...string) {
	t.Helper()
	for _, p := range parts {
		if strings.Contains(out, p) {
			t.Errorf("unexpected %q in:\n%s", p, out)
		}
	}
}

func TestSimpageSet_SavesRootOnlyAndHidesTheToken(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)
	// curl is wrapped: its command line and the mode of its token file are recorded
	curl, _ := exec.LookPath("curl")
	fakeBin(t, b.dir, "curl", `printf '%s\n' "$@" >> `+b.dir+`/curl-args
prev=""; for a in "$@"; do [ "$prev" = -K ] && stat -c '%a' "$a" >> `+b.dir+`/curl-mode; prev="$a"; done
exec `+curl+` "$@"`)

	out := b.must(0, "simpage_run set", s.URL+"/\n"+simToken+"\n")
	want(t, out, "已连接 Sim Page: "+s.URL, "simp_****IJKLM", "EconTech Pulse", "https://news.example.com", "[hk-forum]")
	if got := b.read("etc/FNode/simpage.conf"); got != "SIMPAGE_URL="+s.URL+"\nSIMPAGE_TOKEN="+simToken+"\n" {
		t.Errorf("saved connection: %q", got)
	}
	for _, f := range []string{"simpage.conf", "simpage-hosts.tsv"} {
		if st, err := os.Stat(b.path("etc/FNode/" + f)); err != nil || st.Mode().Perm() != 0o600 {
			t.Errorf("%s must be mode 600: %v %v", f, st, err)
		}
	}
	args := b.read("curl-args")
	want(t, args, "/api/v1/hosts", "-K")
	wantNot(t, args, simToken, "Bearer")
	if m := strings.TrimSpace(b.read("curl-mode")); m != "600" {
		t.Errorf("curl's token file has mode %q", m)
	}
	if r := s.requests(); len(r) != 1 || r[0].Header.Get("Authorization") != "Bearer "+simToken {
		t.Errorf("requests: %+v", r)
	}
	out = b.must(0, "simpage_run show", "")
	want(t, out, s.URL, "simp_****IJKLM", "2 个站点", "未启用")
	b.noLeftovers()
}

func TestSimpageSet_NonInteractive(t *testing.T) {
	t.Parallel()
	s := newSimStub(t)
	for name, c := range map[string]struct {
		cmd, stdin string
		env        []string
	}{
		"environment": {"simpage_run set", "", []string{"SIMPAGE_URL=" + s.URL, "SIMPAGE_TOKEN=" + simToken}},
		"token file":  {"simpage_run set --url " + s.URL + " --token-file \"$TOKFILE\"", "", nil},
		"stdin":       {"simpage_run set --url " + s.URL + " --token-file -", simToken + "\n", nil},
	} {
		b := newSimBox(t)
		b.write("tok", simToken+"\n")
		b.must(0, c.cmd, c.stdin, append(c.env, "TOKFILE="+b.path("tok"))...)
		if !strings.Contains(b.read("etc/FNode/simpage.conf"), simToken) {
			t.Errorf("%s: not saved", name)
		}
	}
	b := newSimBox(t)
	out := b.must(1, "simpage_run set --url "+s.URL+" --token simp_x", "")
	want(t, out, "进程列表")
}

func TestSimpageSet_AddressRules(t *testing.T) {
	t.Parallel()
	b := newSimBox(t)
	for in, want := range map[string]string{
		"https://sim.example.com/":     "https://sim.example.com",
		"sim.example.com":              "https://sim.example.com",
		"https://sim.example.com:8443": "https://sim.example.com:8443",
		"http://127.0.0.1:4000":        "http://127.0.0.1:4000",
		"http://localhost:4000/":       "http://localhost:4000",
		"http://[::1]:4000/":           "http://[::1]:4000",
		"http://sim.example.com":       "",
		"http://127.0.0.1.evil.com":    "",
		"http://localhost.evil.com":    "",
		"https://u:p@sim.example.com":  "",
		"https://sim.example.com/x":    "",
		"ftp://sim.example.com":        "",
		"https://a.com\nX: y":          "",
		"":                             "",
	} {
		out, rc := b.run(`simpage_check_url "$U" 2>/dev/null`, "", "U="+in)
		if out != want || (rc == 0) != (want != "") {
			t.Errorf("%q: got %q rc=%d, want %q", in, out, rc, want)
		}
	}
}

// A failed connection saves nothing and keeps the earlier one; the reason is shown.
func TestSimpageSet_ErrorsSaveNothing(t *testing.T) {
	t.Parallel()
	for name, c := range map[string]struct {
		status int
		body   string
		header map[string]string
		token  string
		want   string
	}{
		"bad format":     {200, simDefault, nil, "simp_short", "Token 格式不对"},
		"unknown token":  {200, simDefault, nil, strings.Replace(simToken, "Abc", "Xyz", 1), "HTTP 401"},
		"rate limited":   {429, `{"error":"x"}`, map[string]string{"Retry-After": "37"}, simToken, "37 秒后再试"},
		"hostile retry":  {429, "", map[string]string{"Retry-After": `\033[31m`}, simToken, "请稍后再试"},
		"server error":   {500, "oops", nil, simToken, "HTTP 500"},
		"redirect":       {302, "", map[string]string{"Location": "https://evil.example.com/"}, simToken, "跳转"},
		"html page":      {200, "<html>login</html>", nil, simToken, "不是有效的 Sim Page v1 列表"},
		"other version":  {200, `{"version":2,"hosts":[]}`, nil, simToken, "不是有效的 Sim Page v1 列表"},
		"hosts missing":  {200, `{"version":1}`, nil, simToken, "不是有效的 Sim Page v1 列表"},
		"array":          {200, `[1,2]`, nil, simToken, "不是有效的 Sim Page v1 列表"},
		"two documents":  {200, simDefault + simDefault, nil, simToken, "不是有效的 Sim Page v1 列表"},
		"empty body":     {200, "", nil, simToken, "不是有效的 Sim Page v1 列表"},
		"too large":      {200, strings.Repeat(" ", 2<<20) + simDefault, nil, simToken, "连接失败"},
		"only bad hosts": {200, simHosts("x|X|javascript://alert"), nil, simToken, "1 个站点都无效"},
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			s, b := newSimStub(t), newSimBox(t)
			s.set(c.status, c.body)
			s.header = c.header
			const old = "SIMPAGE_URL=https://old.example.com\nSIMPAGE_TOKEN=old\n"
			b.write("etc/FNode/simpage.conf", old)
			out := b.must(1, "simpage_run set", "", "SIMPAGE_URL="+s.URL, "SIMPAGE_TOKEN="+c.token)
			want(t, out, c.want)
			wantNot(t, out, simEsc)
			if got := b.read("etc/FNode/simpage.conf"); got != old {
				t.Errorf("the saved connection changed: %q", got)
			}
			b.noLeftovers()
		})
	}
}

func TestSimpageParse_HostileEntriesAreDropped(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)
	b.connect(s)
	bad := []string{
		`{"id":"path","title":"x","url":"https://a.example.com/x"}`,
		`{"id":"brace","title":"x","url":"https://a.example.com{"}`,
		`{"id":"nl","title":"x","url":"https://a.example.com\n}\nevil.com {"}`,
		`{"id":"tab","title":"x","url":"https://a.example.com\thttps://b.example.com"}`,
		`{"id":"trail","title":"x","url":"https://a.example.com\n"}`,
		`{"id":"user","title":"x","url":"https://u@a.example.com"}`,
		`{"id":"file","title":"x","url":"file:///etc/passwd"}`,
		`{"id":"sub","title":"x","url":"https://$(id).example.com"}`,
		`{"id":"uni","title":"x","url":"https://аpple.com"}`,
		`{"id":"admin","title":"x","url":"http://127.0.0.1:2019"}`,
		`{"id":"short","title":"x","url":"http://127.1:2019"}`,
		`{"id":"hex","title":"x","url":"http://0x7f.0.0.1:2019"}`,
		`{"id":"dec","title":"x","url":"http://2130706433:2019"}`,
		`{"id":"oct","title":"x","url":"http://0177.0.0.1"}`,
		`{"id":"name","title":"x","url":"http://localhost:2019"}`,
		`{"id":"sublocal","title":"x","url":"http://a.localhost:2019"}`,
		`{"id":"meta","title":"x","url":"http://169.254.169.254"}`,
		`{"id":"lan","title":"x","url":"http://10.0.0.5"}`,
		`{"id":"port","title":"x","url":"https://a.example.com:70000"}`,
		`{"id":"Bad_Id","title":"x","url":"https://a.example.com"}`,
		`{"id":"../../x","title":"x","url":"https://a.example.com"}`,
		`{"id":"a\u0000b","title":"x","url":"https://a.example.com"}`,
		`{"id":"-","title":"x","url":"https://a.example.com"}`,
		`{"id":7,"title":"x","url":"https://a.example.com"}`,
		`{"id":"nourl","title":"x"}`,
		`{"id":"objurl","title":"x","url":{"a":1}}`,
		`"text"`, `null`, `[]`,
		`{"id":"good","title":"again","url":"https://dup.example.com"}`,
	}
	good := []string{
		`{"id":"good","title":"\u001b[31mRed\u0007\u009b\u202eTitle\nline\tX \\033[0m $(id)","url":"https://good.example.com","extra":1}`,
		`{"id":"slash","url":"https://slash.example.com/"}`,
		`{"id":"ip","title":["x"],"url":"http://203.0.113.5:4001"}`,
		`{"id":"long","title":"` + strings.Repeat("长", 500) + `","url":"https://long.example.com"}`,
	}
	s.set(200, `{"version":1,"hosts":[`+strings.Join(append(append([]string{}, good...), bad...), ",")+`]}`)
	out := b.must(0, `simpage_fetch; echo "rc=$? skipped=$SIMPAGE_SKIPPED"; printf '%s\n' "$SIMPAGE_HOSTS"`, "")
	wantOut := fmt.Sprintf("rc=0 skipped=%d\n", len(bad)) +
		"good\thttps://good.example.com\t[31mRedTitlelineX \\033[0m $(id)\n" +
		"slash\thttps://slash.example.com\tslash\n" +
		"ip\thttp://203.0.113.5:4001\tip\n" +
		"long\thttps://long.example.com\t" + strings.Repeat("长", 60) + "\n"
	if out != wantOut {
		t.Errorf("got\n%q\nwant\n%q", out, wantOut)
	}
	// printed as text: the literal \033 in a title never becomes an escape
	for _, cmd := range []string{"simpage_run test", "caddy_choose_proxy_dest"} {
		o := b.must(0, cmd, "1\n")
		want(t, o, `\033[0m $(id)`)
		wantNot(t, o, simEsc, "\a", "uid=")
	}
}

func TestSimpageFetch_ETag(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)
	s.etag = `"abc_DEF-123"`
	b.connect(s)
	const cmd = `simpage_fetch; echo "rc=$?"; printf '%s\n' "$SIMPAGE_HOSTS"`
	first := b.must(0, cmd, "")
	second := b.must(0, cmd, "")
	if first != second || !strings.Contains(first, "rc=0\necontech\thttps://news.example.com") {
		t.Errorf("first %q second %q", first, second)
	}
	r := s.requests()
	if len(r) != 2 || r[0].Header.Get("If-None-Match") != "" || r[1].Header.Get("If-None-Match") != s.etag {
		t.Errorf("If-None-Match not sent as expected")
	}
	// another address must not use this list or its ETag
	s2 := newSimStub(t)
	s2.etag = s.etag
	s2.set(200, simHosts("other|Other|https://other.example.com"))
	b.connect(s2)
	want(t, b.must(0, cmd, ""), "rc=0\nother\t")
	// a list with dropped entries is not remembered by ETag: the 304 would hide them
	s2.set(200, simHosts("other|Other|https://other.example.com", "bad|Bad|http://127.0.0.1"))
	s2.etag = `"v2"`
	b.must(0, cmd, "")
	b.must(0, cmd, "")
	if r := s2.requests(); r[len(r)-1].Header.Get("If-None-Match") != "" {
		t.Error("an incomplete list was cached with its ETag")
	}
}

const showChoice = `caddy_choose_proxy_dest; echo "rc=$? DEST=[$proxy_dest] $proxy_mode/$proxy_site_id"`

func TestSimpageChoice_LiveMenu(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)
	b.connect(s)
	for _, c := range []struct{ stdin, env, want string }{
		{"1\n", "", "rc=0 DEST=[https://news.example.com] site/econtech"},
		{"02\n", "", "rc=0 DEST=[https://forum.example.org:8443] site/hk-forum"},
		{"9\nx\n2\n", "", "rc=0 DEST=[https://forum.example.org:8443] site/hk-forum"},
		{"3\nbad url\nmy.example.net\n", "", "rc=0 DEST=[https://my.example.net] custom/-"},
		{"", "hk-forum", "rc=0 DEST=[https://forum.example.org:8443] site/hk-forum"},
		{"", "news", "rc=0 DEST=[" + proxyNews + "] custom/-"},
		{"", "hub", "rc=0 DEST=[" + proxyHub + "] custom/-"},
		{"", "https://decoy.example.com", "rc=0 DEST=[https://decoy.example.com] custom/-"},
		{"", "nope", "rc=1 DEST=[] custom/-"},
	} {
		out := b.must(0, showChoice, c.stdin, "CADDY_PROXY_DEST="+c.env)
		want(t, out, c.want)
		if c.env == "" {
			want(t, out, "1) EconTech Pulse  (https://news.example.com)  [econtech]", "2) HK Forum", "3) 自定义", "直接回车 =")
			wantNot(t, out, "simulate-news")
		}
	}
	// random, by Enter and by keyword: every listed host comes out, nothing else
	for _, env := range []string{"", "random"} {
		for n, w := range []string{"https://news.example.com] random/econtech", "https://forum.example.org:8443] random/hk-forum"} {
			out := b.must(0, fmt.Sprintf("caddy_rand_n() { [ \"$1\" = 2 ] && echo %d; }\n", n)+showChoice, "\n", "CADDY_PROXY_DEST="+env)
			want(t, out, "DEST=["+w, "已随机选择伪装目标")
		}
	}
	out := b.must(0, "SIMPAGE_LOADED=''; simpage_load_hosts; for i in $(seq 60); do caddy_pick_random_proxy; echo \"$proxy_site_id\"; done | sort -u | tr '\\n' ' '", "")
	if out != "econtech hk-forum " {
		t.Errorf("random picks: %q", out)
	}
}

func TestSimpageChoice_Fallback(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)

	out := b.must(0, showChoice, "1\n")
	want(t, out, "尚未连接 Sim Page", "1) simulate-news", "DEST=["+proxyNews+"] custom/-")

	b.connect(s)
	s.set(500, "")
	out = b.must(0, showChoice, "\n") // no earlier list
	want(t, out, "无法读取 Sim Page 列表: HTTP 500", "1) simulate-news", "random/-")

	s.set(200, simDefault)
	b.must(0, "simpage_fetch", "")
	for _, body := range []struct {
		status int
		body   string
	}{{500, ""}, {200, `{"version":1,"hosts":[]}`}, {200, "junk"}} {
		s.set(body.status, body.body)
		out = b.must(0, showChoice, "2\n")
		want(t, out, "无法读取 Sim Page 列表", "改用上次成功读取的列表", "site/hk-forum")
	}
	s.Close() // unreachable
	want(t, b.must(0, showChoice, "", "CADDY_PROXY_DEST=econtech"), "改用上次成功读取的列表", "site/econtech")

	// a tampered cache is checked again before use
	b.write("etc/FNode/simpage-hosts.tsv", "#url="+s.URL+"\n#etag=\nx\thttps://a.com{\tX\ny\thttp://127.0.0.1:2019\tY\n")
	want(t, b.must(0, showChoice, "1\n"), "改用内置站点", "DEST=["+proxyNews+"]")
}

func TestSimpageFetch_MissingJQ(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)
	b.connect(s)
	const noJQ = `command() { [ "$2" != jq ] && builtin command "$@"; }` + "\n"
	want(t, b.must(0, noJQ+showChoice, "2\n"), "缺少 jq", "apt install jq", "DEST=["+proxyHub+"]")
	b.write("etc/caddy/Caddyfile", simBlock("a.example.com", "https://old.example.com"))
	b.write("etc/FNode/simpage-sites.tsv", "a.example.com\tsite\tecontech\thttps://old.example.com\n")
	want(t, b.must(1, noJQ+"simpage_run sync", ""), "未做任何更改", "缺少 jq")
}

func TestCaddyWizard_DifferentHostPerDomain(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)
	b.connect(s)
	b.write("etc/FNode/simpage-sites.tsv", "gone.example.com\tsite\tecontech\thttps://news.example.com\n")
	const wizard = "setup_caddy_reverse_proxy 0"
	// asked per domain: 1st site, custom, random
	out := b.must(0, "caddy_rand_n() { echo 1; }\n"+wizard, "a.example.com, b.example.com c.example.com\n"+legacyToken+"\n2\n1\n3\nhttps://my.example.net\n\n")
	want(t, b.read("etc/caddy/Caddyfile"),
		"a.example.com {", "reverse_proxy https://news.example.com {\n        header_up Host news.example.com\n",
		"reverse_proxy https://my.example.net {\n        header_up Host my.example.net\n",
		"reverse_proxy https://forum.example.org:8443 {\n        header_up Host forum.example.org:8443\n")
	want(t, out, "-- 域名 b.example.com --", "simpage auto on")
	if got, w := b.read("etc/FNode/simpage-sites.tsv"), "a.example.com\tsite\tecontech\thttps://news.example.com\nc.example.com\trandom\thk-forum\thttps://forum.example.org:8443\n"; got != w {
		t.Errorf("tracked sites:\n%q\nwant\n%q", got, w)
	}
	if n := len(s.requests()); n != 1 {
		t.Errorf("the list is fetched once per wizard run, got %d requests", n)
	}
	// one for all (default), appended to the existing file: earlier records stay
	b.must(0, wizard, "d.example.com e.example.com\n\n\n2\n2\n")
	got := b.read("etc/FNode/simpage-sites.tsv")
	want(t, got, "a.example.com\tsite", "c.example.com\trandom", "d.example.com\tsite\thk-forum\t", "e.example.com\tsite\thk-forum\t")
	// a rejected Caddyfile leaves file and records alone
	before := b.read("etc/caddy/Caddyfile")
	b.write("fail-validate", "")
	b.must(1, wizard, "f.example.com\n\n1\n1\n")
	if b.read("etc/caddy/Caddyfile") != before || b.read("etc/FNode/simpage-sites.tsv") != got {
		t.Error("a failed wizard run changed the Caddyfile or the records")
	}
	b.noLeftovers()
}

func TestCaddyHost(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)
	b.connect(s)
	orig := "{\n    https_port 8443\n}\n\n" + simBlock("a.example.com", proxyNews) + simBlock("b.example.com", proxyNews) +
		"x.org, y.org {\n    reverse_proxy https://z.org {\n        header_up Host z.org\n    }\n}\n" +
		"api.example.com {\n    reverse_proxy 127.0.0.1:9000\n}\n"
	b.write("etc/caddy/Caddyfile", orig)
	b.write("etc/caddy/caddy.env", "CLOUDFLARE_API_TOKEN="+legacyToken+"\n")

	// arguments: only that domain's two lines change
	out := b.must(0, "caddy_host 0 b.example.com hk-forum", "")
	wantFile := strings.Replace(orig, simBlock("b.example.com", proxyNews), simBlock("b.example.com", "https://forum.example.org:8443"), 1)
	if got := b.read("etc/caddy/Caddyfile"); got != wantFile {
		t.Errorf("Caddyfile:\n%s\nwant\n%s", got, wantFile)
	}
	want(t, out, "已更换 b.example.com", "旧配置备份: "+b.dir+"/etc/caddy/Caddyfile.bak-")
	want(t, b.calls(), "caddy validate", "systemctl reload")
	wantNot(t, b.calls(), "restart")
	want(t, b.read("etc/FNode/simpage-sites.tsv"), "b.example.com\tsite\thk-forum\thttps://forum.example.org:8443\n")
	if bak, _ := filepath.Glob(b.path("etc/caddy/Caddyfile.bak-*")); len(bak) != 1 {
		t.Errorf("one backup expected: %v", bak)
	} else if raw, _ := os.ReadFile(bak[0]); string(raw) != orig {
		t.Error("the backup is not the old file")
	}
	// menu: domain 1, site 1; the custom choice afterwards ends the tracking
	b.must(0, "caddy_host 0", "1\n1\n")
	want(t, b.read("etc/FNode/simpage-sites.tsv"), "a.example.com\tsite\tecontech\t", "b.example.com\tsite\t")
	b.must(0, "caddy_host 0 a.example.com https://my.example.net", "")
	want(t, b.read("etc/caddy/Caddyfile"), "reverse_proxy https://my.example.net {", "header_up Host my.example.net\n")
	wantNot(t, b.read("etc/FNode/simpage-sites.tsv"), "a.example.com")

	// refused, nothing changes
	before := b.read("etc/caddy/Caddyfile")
	for args, why := range map[string]string{
		"nope.example.com econtech":      "不在 Caddyfile 中",
		"x.org econtech":                 "共用一个站点块",
		"api.example.com econtech":       "手动修改过",
		"a.example.com unknown-id":       "没有站点 id",
		"a.example.com 'https://a.b/c{'": "不是有效的网址",
	} {
		want(t, b.must(1, "caddy_host 0 "+args, ""), why)
	}
	b.write("fail-reload", "")
	want(t, b.must(1, "caddy_host 0 a.example.com econtech", ""), "重载失败", "已恢复原 Caddyfile")
	if b.read("etc/caddy/Caddyfile") != before {
		t.Error("the Caddyfile changed")
	}
	wantNot(t, b.read("etc/FNode/simpage-sites.tsv"), "a.example.com")
	b.noLeftovers()
}

// newSyncBox has four domains: a pinned to econtech, r random (hk-forum), c with a
// custom target, h pinned but edited by hand.
func newSyncBox(t *testing.T) (*simStub, *simBox, string) {
	s, b := newSimStub(t), newSimBox(t)
	b.connect(s)
	cf := "# my notes { keep\n" + simBlock("a.example.com", "https://news.example.com") + simBlock("r.example.com", "https://forum.example.org:8443") +
		simBlock("c.example.com", "https://my.example.net") + simBlock("h.example.com", "https://hand.example.net")
	b.write("etc/caddy/Caddyfile", cf)
	b.write("etc/FNode/simpage-sites.tsv", "a.example.com\tsite\tecontech\thttps://news.example.com\n"+
		"r.example.com\trandom\thk-forum\thttps://forum.example.org:8443\n"+
		"h.example.com\tsite\tecontech\thttps://news.example.com\n")
	return s, b, cf
}

func TestSimpageSync_FollowsAMovedSite(t *testing.T) {
	t.Parallel()
	s, b, cf := newSyncBox(t)
	out := b.must(0, "simpage_run sync", "") // nothing moved
	want(t, out, "h.example.com 的目标被手动修改过", "更新 0 个域名")
	if b.read("etc/caddy/Caddyfile") != cf || strings.Contains(b.calls(), "reload") {
		t.Errorf("a sync without changes must not touch Caddy: %s", b.calls())
	}

	s.set(200, simHosts("econtech|E|https://new.example.com", "hk-forum|HK|https://forum.example.org:8443"))
	out = b.must(0, "simpage_run sync", "")
	want(t, out, "已更新 a.example.com: https://news.example.com → https://new.example.com [econtech]", "更新 1 个域名")
	wantFile := strings.Replace(cf, simBlock("a.example.com", "https://news.example.com"), simBlock("a.example.com", "https://new.example.com"), 1)
	if got := b.read("etc/caddy/Caddyfile"); got != wantFile {
		t.Errorf("Caddyfile:\n%s\nwant\n%s", got, wantFile)
	}
	want(t, b.read("etc/FNode/simpage-sites.tsv"), "a.example.com\tsite\tecontech\thttps://new.example.com\n", "h.example.com\tsite\tecontech\thttps://news.example.com\n")
	want(t, b.read("etc/FNode/simpage-sync.log"), "已更新 a.example.com")
	want(t, b.must(0, "simpage_run show", ""), "最近同步记录", "r.example.com  随机/自动  [hk-forum]")

	// the Caddyfile was written but the record was not (killed in between): repaired
	b.write("etc/FNode/simpage-sites.tsv", "a.example.com\tsite\tecontech\thttps://news.example.com\n")
	b.must(0, "simpage_run sync", "")
	want(t, b.read("etc/FNode/simpage-sites.tsv"), "https://new.example.com")
	b.noLeftovers()
}

func TestSimpageSync_BadAnswersChangeNothing(t *testing.T) {
	t.Parallel()
	s, b, cf := newSyncBox(t)
	state := b.read("etc/FNode/simpage-sites.tsv")
	for _, c := range []struct {
		status int
		body   string
	}{
		{200, `{"version":1,"hosts":[]}`}, {200, ``}, {200, `junk`}, {200, `{"version":2,"hosts":[{"id":"econtech","url":"https://x.example.com"}]}`},
		{401, `{"error":"expired"}`}, {429, ``}, {500, ``}, {302, ``}, {200, simHosts("econtech|E|https://evil.example.com/{")},
	} {
		s.set(c.status, c.body)
		want(t, b.must(1, "simpage_run sync", ""), "未做任何更改")
	}
	s.Close()
	want(t, b.must(1, "simpage_run sync", ""), "未做任何更改")
	if b.read("etc/caddy/Caddyfile") != cf || b.read("etc/FNode/simpage-sites.tsv") != state || b.calls() != "" {
		t.Errorf("something changed; calls: %q", b.calls())
	}
}

func TestSimpageSync_SwitchedOffSites(t *testing.T) {
	t.Parallel()
	s, b, cf := newSyncBox(t)
	// an unusable entry may be the missing site: the random domain stays too
	s.set(200, simHosts("third|T|https://third.example.com", "hk-forum|HK|http://127.0.0.1:2019"))
	want(t, b.must(0, "simpage_run sync", ""), "已忽略 Sim Page 返回的 1 个无效站点", "r.example.com 的站点 hk-forum 不在有效列表中")
	if b.read("etc/caddy/Caddyfile") != cf {
		t.Fatal("an incomplete list moved a domain")
	}
	// both sites are off: the pinned one stays with a warning, the random one moves
	s.set(200, simHosts("third|T|https://third.example.com"))
	out := b.must(0, "simpage_run sync", "")
	want(t, out, "a.example.com 的站点 econtech 已在 Sim Page 停用或删除，保留当前目标 https://news.example.com",
		"已更新 r.example.com: https://forum.example.org:8443 → https://third.example.com [third]")
	want(t, b.read("etc/FNode/simpage-sites.tsv"), "r.example.com\trandom\tthird\thttps://third.example.com\n", "a.example.com\tsite\tecontech\thttps://news.example.com\n")
	got := b.read("etc/caddy/Caddyfile")
	want(t, got, simBlock("a.example.com", "https://news.example.com"), simBlock("r.example.com", "https://third.example.com"),
		simBlock("c.example.com", "https://my.example.net"), simBlock("h.example.com", "https://hand.example.net"))
}

// Chosen at random while Sim Page was not reachable: the first sync adopts the site
// with the same address, or picks one from the list.
func TestSimpageSync_RandomWithoutSite(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)
	b.connect(s)
	b.write("etc/caddy/Caddyfile", simBlock("a.example.com", proxyNews)+simBlock("b.example.com", proxyHub)+simBlock("c.example.com", proxyHub))
	b.write("etc/FNode/simpage-sites.tsv", "a.example.com\trandom\t-\t"+proxyNews+"\nb.example.com\trandom\t-\t"+proxyHub+"\nc.example.com\trandom\t-\t"+proxyHub+"\n")
	s.set(200, simHosts("one|1|https://one.example.com", "old-news|N|"+proxyNews, "two|2|https://two.example.com"))
	b.must(0, "simpage_run sync", "")
	got := b.read("etc/FNode/simpage-sites.tsv")
	want(t, got, "a.example.com\trandom\told-news\t"+proxyNews+"\n")
	rows := strings.Split(got, "\n")
	if strings.TrimPrefix(rows[1], "b") != strings.TrimPrefix(rows[2], "c") || strings.Contains(rows[1], "\t-\t") {
		t.Errorf("domains that shared a site must keep sharing one:\n%s", got)
	}
}

func TestSimpageSync_RollsBack(t *testing.T) {
	t.Parallel()
	for _, fail := range []string{"fail-validate", "fail-reload"} {
		s, b, cf := newSyncBox(t)
		state := b.read("etc/FNode/simpage-sites.tsv")
		s.set(200, simHosts("econtech|E|https://new.example.com", "hk-forum|HK|https://forum2.example.org"))
		b.write(fail, "")
		out := b.must(1, "simpage_run sync", "")
		want(t, out, "更新失败，保留原目标", map[string]string{"fail-validate": "Error: bad config", "fail-reload": "Error: reload refused"}[fail])
		if b.read("etc/caddy/Caddyfile") != cf || b.read("etc/FNode/simpage-sites.tsv") != state {
			t.Errorf("%s: not rolled back", fail)
		}
		if bak, _ := filepath.Glob(b.path("etc/caddy/Caddyfile.bak-*")); len(bak) != 0 {
			t.Errorf("%s: a repeated failure must not pile up backups: %v", fail, bak)
		}
		if fail == "fail-validate" && strings.Contains(b.calls(), "reload") {
			t.Error("reloaded a rejected Caddyfile")
		}
		b.noLeftovers()
		// it works again as soon as the cause is gone
		os.Remove(b.path(fail))
		want(t, b.must(0, "simpage_run sync", ""), "更新 2 个域名")
	}
}

func TestSimpageSync_HandEditedFiles(t *testing.T) {
	t.Parallel()
	s, b := newSimStub(t), newSimBox(t)
	b.connect(s)
	s.set(200, simHosts("econtech|E|https://new.example.com"))
	const u = "https://news.example.com"
	block := simBlock("a.example.com", u)
	for name, cf := range map[string]string{
		"Host header":    strings.Replace(block, "Host news.example.com", "Host other.example.com", 1),
		"no Host header": strings.Replace(block, "        header_up Host news.example.com\n", "", 1),
		"two targets":    strings.Replace(block, u+" {", u+" https://two.example.com {", 1),
		"second proxy":   strings.Replace(block, "    encode gzip\n", "    reverse_proxy /ws 127.0.0.1:1\n", 1),
		"inside handle":  "a.example.com {\n    handle {\n        reverse_proxy " + u + " {\n            header_up Host news.example.com\n        }\n    }\n}\n",
		"shared block":   strings.Replace(block, "a.example.com {", "a.example.com, b.example.com {", 1),
		"split address":  strings.Replace(block, "a.example.com {", "b.example.com,\na.example.com {", 1),
		"defined twice":  block + block,
	} {
		b.write("etc/caddy/Caddyfile", cf)
		b.write("etc/FNode/simpage-sites.tsv", "a.example.com\tsite\tecontech\t"+u+"\n")
		out := b.must(0, "simpage_run sync", "")
		want(t, out, "跳过", "更新 0 个域名")
		if b.read("etc/caddy/Caddyfile") != cf {
			t.Errorf("%s: the file was changed", name)
		}
	}
	// a removed domain is no longer tracked
	b.write("etc/caddy/Caddyfile", simBlock("z.example.com", u))
	want(t, b.must(0, "simpage_run sync", ""), "不再跟踪")
	if b.read("etc/FNode/simpage-sites.tsv") != "" {
		t.Error("record kept")
	}
	// a stopped Caddy is updated but not started
	b.write("etc/caddy/Caddyfile", block)
	b.write("etc/FNode/simpage-sites.tsv", "a.example.com\tsite\tecontech\t"+u+"\n")
	b.write("stopped", "")
	os.Remove(b.path("calls"))
	want(t, b.must(0, "simpage_run sync", ""), "Caddy 服务没有运行", "更新 1 个域名")
	wantNot(t, b.calls(), "reload", "restart", "start")
}

func TestSimpageAuto_OptInJob(t *testing.T) {
	t.Parallel()
	s := newSimStub(t)
	const cronFile, periodic = "etc/cron.d/FNode-simpage-sync", "etc/periodic/15min/fnode-simpage-sync"
	b := newSimBox(t)
	want(t, b.must(1, "simpage_run auto on", ""), "尚未连接")
	b.must(0, "simpage_run set", "", "SIMPAGE_URL="+s.URL, "SIMPAGE_TOKEN="+simToken)
	if b.read(cronFile) != "" {
		t.Error("the job must be opt-in")
	}
	b.must(0, "simpage_run auto on", "")
	want(t, b.read(cronFile), "-59/15 * * * * root /usr/bin/FNode simpage sync >/dev/null 2>&1\n")
	want(t, b.must(0, "simpage_run auto", ""), "已启用")
	b.must(0, "simpage_run auto off", "")
	want(t, b.must(0, "simpage_run auto status", ""), "未启用")

	// Alpine: busybox crond only runs /etc/periodic
	if err := os.MkdirAll(b.path("etc/periodic/15min"), 0o755); err != nil {
		t.Fatal(err)
	}
	b.must(0, "simpage_run auto on", "", "TEST_RELEASE=alpine")
	want(t, b.read(periodic), "#!/bin/sh\n/usr/bin/FNode simpage sync")
	if st, err := os.Stat(b.path(periodic)); err != nil || st.Mode()&0o100 == 0 || b.read(cronFile) != "" {
		t.Errorf("Alpine job: %v %v", st, err)
	}
	os.RemoveAll(b.path("etc/periodic"))
	os.RemoveAll(b.path("etc/cron.d"))

	// plain crontab: other lines stay, no duplicates
	b.write("crontab", "1 2 * * * other\n")
	b.must(0, "simpage_run auto on; simpage_run auto on", "")
	if c := b.read("crontab"); strings.Count(c, "simpage sync") != 1 || !strings.Contains(c, "1 2 * * * other\n") {
		t.Errorf("crontab: %q", c)
	}

	// remove: address, token, list and job go; targets and records stay
	b.write("etc/FNode/simpage-sites.tsv", "a.example.com\tsite\tecontech\thttps://news.example.com\n")
	b.must(1, "simpage_run remove", "n\n")
	b.must(0, "simpage_run remove", "y\n")
	if b.read("etc/FNode/simpage.conf")+b.read("etc/FNode/simpage-hosts.tsv") != "" || b.read("crontab") != "1 2 * * * other\n" || b.read("etc/FNode/simpage-sites.tsv") == "" {
		t.Error("remove did not clean up as expected")
	}
}

// The command line and the menu reach the new functions.
func TestSimpage_CommandsAndMenu(t *testing.T) {
	raw, err := readScript(t, "FNode.sh")
	if err != nil {
		t.Fatal(err)
	}
	src := strings.ReplaceAll(string(raw), "\r\n", "\n")
	a, b := strings.Index(src, "show_usage() {"), strings.Index(src, "\nif [[ $# > 0 ]]; then\n    case $1 in")
	stubs := "show_status() { :; }\nsimpage_run() { echo \"RUN $*\"; }\nsimpage_menu() { echo MENU; }\ncaddy_host() { echo \"HOST $*\"; return 1; }\n"
	for args, w := range map[string]string{
		"simpage set --url x":             "RUN set --url x\n",
		"caddy-host a.example.com random": "HOST 0 a.example.com random\nrc=1",
	} {
		out, _ := bashRun(t, stubs+"set -- "+args+"\ntrap 'echo rc=$?' EXIT\n"+src[b:], nil, "")
		want(t, out, w)
	}
	out, _ := bashRun(t, src[a:b]+"\n"+stubs+"show_menu; show_usage", nil, "24\n")
	want(t, out, "MENU", "Sim Page 伪装站点", "FNode simpage sync", "FNode caddy-host")
}
