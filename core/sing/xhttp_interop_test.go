package sing

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"encoding/pem"
	"fmt"
	"io"
	"math/big"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/sagernet/sing-box/option"

	"github.com/tavut846/FNode/api/panel"
	"github.com/tavut846/FNode/conf"
)

const xhttpTestUUID = "11111111-1111-1111-1111-111111111111"

// selfSignedCert writes a self-signed certificate for 127.0.0.1/localhost and
// returns the PEM paths and the leaf's SHA-256 (hex) for Xray's
// pinnedPeerCertSha256 (Xray 26.x no longer has allowInsecure).
func selfSignedCert(t *testing.T) (certPath, keyPath, pin string) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	tpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: "xhttp.test"},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		DNSNames:     []string{"xhttp.test", "localhost"},
		IPAddresses:  []net.IP{net.ParseIP("127.0.0.1")},
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, tpl, tpl, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	keyDER, err := x509.MarshalECPrivateKey(key)
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	certPath = filepath.Join(dir, "cert.pem")
	keyPath = filepath.Join(dir, "key.pem")
	if err = os.WriteFile(certPath, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}), 0o600); err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(keyPath, pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: keyDER}), 0o600); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256(der)
	return certPath, keyPath, hex.EncodeToString(sum[:])
}

func waitPort(t *testing.T, addr string) {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		if c, err := net.DialTimeout("tcp", addr, 200*time.Millisecond); err == nil {
			c.Close()
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatalf("%s did not open", addr)
}

// TestXHTTP_XrayClientInterop proves wire compatibility: a real Xray client
// (XHTTP transport) talks to the FNode inbound built from a panel-style
// network_settings object, in every upload mode, over plain HTTP and TLS (h2).
//
// It needs the Xray binary: set XRAY_BIN to a built xray (the module cache has
// github.com/xtls/xray-core, `go build github.com/xtls/xray-core/main`), and
// run against a sing-box core that carries the XHTTP transport (FNode-sing);
// otherwise the test is skipped.
func TestXHTTP_XrayClientInterop(t *testing.T) {
	xray := os.Getenv("XRAY_BIN")
	if xray == "" {
		t.Skip("XRAY_BIN not set")
	}
	if _, err := xhttpTransportOptions(nil); err != nil {
		t.Skipf("sing-box core without XHTTP: %v", err)
	}

	echo, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer echo.Close()
	go func() {
		for {
			c, err := echo.Accept()
			if err != nil {
				return
			}
			go func() { defer c.Close(); _, _ = io.Copy(c, c) }()
		}
	}()
	certPath, keyPath, certPin := selfSignedCert(t)

	cases := []struct {
		name      string
		tls       bool
		serverNet string // panel network_settings (server)
		clientNet string // Xray xhttpSettings (client)
		payload   int
	}{
		{"packet-up", false, `{"path":"/xh","mode":"auto"}`, `{"path":"/xh","mode":"packet-up"}`, 300000},
		{"stream-up", false, `{"path":"/xh","mode":"auto"}`, `{"path":"/xh","mode":"stream-up"}`, 300000},
		{"stream-one", false, `{"path":"/xh","mode":"auto"}`, `{"path":"/xh","mode":"stream-one"}`, 300000},
		{"auto client mode", false, `{"path":"/xh"}`, `{"path":"/xh"}`, 100000},
		{"host and long path", false, `{"path":"/a/b/c","host":"cdn.example.com","mode":"auto"}`, `{"path":"/a/b/c","host":"cdn.example.com","mode":"packet-up"}`, 50000},
		{"packet-up over TLS h2", true, `{"path":"/xh","mode":"auto"}`, `{"path":"/xh","mode":"packet-up"}`, 300000},
		{"stream-up over TLS h2", true, `{"path":"/xh","mode":"auto"}`, `{"path":"/xh","mode":"stream-up"}`, 300000},
		{"stream-one over TLS h2", true, `{"path":"/xh","mode":"auto"}`, `{"path":"/xh","mode":"stream-one"}`, 300000},
		{"xpadding obfs tokenish + session in header (extra)", false,
			`{"path":"/xh","mode":"auto","extra":{"xPaddingBytes":"200-400","xPaddingObfsMode":true,"xPaddingMethod":"tokenish","xPaddingPlacement":"header","xPaddingHeader":"X-Pad","sessionPlacement":"header","seqPlacement":"header"}}`,
			`{"path":"/xh","mode":"packet-up","extra":{"xPaddingBytes":"200-400","xPaddingObfsMode":true,"xPaddingMethod":"tokenish","xPaddingPlacement":"header","xPaddingHeader":"X-Pad","sessionPlacement":"header","seqPlacement":"header"}}`, 100000},
		{"uplink data in cookie (packet-up)", false,
			// cookie data rides in one header, so POSTs must stay under the server's
			// header limit: scMaxEachPostBytes is lowered on both ends (same as for Xray<->Xray)
			`{"path":"/xh","mode":"packet-up","uplinkDataPlacement":"cookie","scMaxEachPostBytes":4000}`,
			`{"path":"/xh","mode":"packet-up","uplinkDataPlacement":"cookie","scMaxEachPostBytes":4000}`, 20000},
		{"uplink data in header (packet-up)", false,
			`{"path":"/xh","mode":"packet-up","uplinkDataPlacement":"header","scMaxEachPostBytes":4000}`,
			`{"path":"/xh","mode":"packet-up","uplinkDataPlacement":"header","scMaxEachPostBytes":4000}`, 20000},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			serverPort := freePort(t)
			socksPort := freePort(t)

			tlsField := 0
			if tc.tls {
				tlsField = 1
			}
			body := fmt.Sprintf(`{"protocol":"vless","server_port":%d,"network":"xhttp","tls":%d,"network_settings":%s}`,
				serverPort, tlsField, tc.serverNet)
			info, err := (&panel.Client{NodeType: "vless", NodeId: 1}).ParseNodeConfig([]byte(body))
			if err != nil || info == nil {
				t.Fatalf("parse panel config: %v", err)
			}
			in, err := (&Sing{}).getInboundOptions("vless-xhttp", info, &conf.Options{
				ListenIP: "127.0.0.1", SingOptions: &conf.SingOptions{}, CertConfig: conf.NewCertConfig(),
			})
			if err != nil {
				t.Fatalf("getInboundOptions: %v", err)
			}
			vopt := in.Options.(*option.VLESSInboundOptions)
			if vopt.Transport == nil || vopt.Transport.Type != "xhttp" {
				t.Fatalf("transport = %+v, want xhttp", vopt.Transport)
			}
			if tc.tls {
				vopt.TLS = &option.InboundTLSOptions{
					Enabled:         true,
					ServerName:      "xhttp.test",
					CertificatePath: certPath,
					KeyPath:         keyPath,
				}
			}
			vopt.Users = []option.VLESSUser{{Name: "u1", UUID: xhttpTestUUID}}
			startBox(t, option.Options{
				Log:       &option.LogOptions{Level: "error"},
				Inbounds:  []option.Inbound{in},
				Outbounds: unmarshalOptions(t, `{"outbounds":[{"type":"direct","tag":"direct"}]}`).Outbounds,
			})

			security := `"none"`
			tlsSettings := ""
			if tc.tls {
				security = `"tls"`
				tlsSettings = fmt.Sprintf(`,"tlsSettings":{"serverName":"xhttp.test","pinnedPeerCertSha256":%q}`, certPin)
			}
			cfg := fmt.Sprintf(`{
  "log": {"loglevel": "warning"},
  "inbounds": [{"listen": "127.0.0.1", "port": %d, "protocol": "socks", "settings": {"auth": "noauth", "udp": false}}],
  "outbounds": [{
    "protocol": "vless",
    "settings": {"vnext": [{"address": "127.0.0.1", "port": %d, "users": [{"id": %q, "encryption": "none"}]}]},
    "streamSettings": {"network": "xhttp", "security": %s%s, "xhttpSettings": %s}
  }]
}`, socksPort, serverPort, xhttpTestUUID, security, tlsSettings, tc.clientNet)
			cfgPath := filepath.Join(t.TempDir(), "xray.json")
			if err = os.WriteFile(cfgPath, []byte(cfg), 0o600); err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithCancel(context.Background())
			cmd := exec.CommandContext(ctx, xray, "run", "-c", cfgPath)
			var out strings.Builder
			cmd.Stdout, cmd.Stderr = &out, &out
			if err = cmd.Start(); err != nil {
				t.Fatal(err)
			}
			defer func() { cancel(); _ = cmd.Wait() }()
			waitPort(t, fmt.Sprintf("127.0.0.1:%d", socksPort))

			conn, err := socks5Dial(fmt.Sprintf("127.0.0.1:%d", socksPort), echo.Addr().String())
			if err != nil {
				t.Fatalf("Xray XHTTP client could not connect through FNode: %v\nxray log:\n%s", err, out.String())
			}
			defer conn.Close()
			_ = conn.SetDeadline(time.Now().Add(30 * time.Second))

			// a payload larger than one XHTTP POST exercises chunking and reordering
			payload := make([]byte, tc.payload)
			if _, err = rand.Read(payload); err != nil {
				t.Fatal(err)
			}
			writeErr := make(chan error, 1)
			go func() { _, err := conn.Write(payload); writeErr <- err }()
			got := make([]byte, len(payload))
			if _, err = io.ReadFull(conn, got); err != nil {
				t.Fatalf("echo through XHTTP: %v\nxray log:\n%s", err, out.String())
			}
			if err = <-writeErr; err != nil {
				t.Fatalf("write: %v", err)
			}
			if string(got) != string(payload) {
				t.Fatalf("echo payload mismatch (%d bytes)", len(payload))
			}
		})
	}
}
