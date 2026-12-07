package sing

import (
	"strings"
	"testing"

	"github.com/sagernet/sing-box/option"
	"github.com/tavut846/FNode/api/panel"
	"github.com/tavut846/FNode/conf"
)

func xhttpNode(typ, network string) *panel.NodeInfo {
	settings := []byte(`{"path":"/xh","host":"example.com","mode":"auto"}`)
	info := &panel.NodeInfo{Id: 1, Type: typ, Common: &panel.CommonNode{ServerPort: 8443}}
	switch typ {
	case "vless", "vmess":
		info.VAllss = &panel.VAllssNode{
			CommonNode:      panel.CommonNode{ServerPort: 8443},
			Network:         network,
			NetworkSettings: settings,
		}
	case "trojan":
		info.Trojan = &panel.TrojanNode{
			CommonNode:      panel.CommonNode{ServerPort: 8443},
			Network:         network,
			NetworkSettings: settings,
		}
	}
	return info
}

// A node whose network is xhttp must be rejected with a clear error unless the
// sing-box core really has an XHTTP transport; it must never be turned into an
// httpupgrade inbound (an Xray/Mihomo XHTTP client cannot talk to that).
func TestGetInboundOptions_XHTTP(t *testing.T) {
	opt := &conf.Options{ListenIP: "0.0.0.0", SingOptions: &conf.SingOptions{}, CertConfig: conf.NewCertConfig()}
	for _, typ := range []string{"vless", "vmess", "trojan"} {
		for _, network := range []string{"xhttp", "splithttp"} {
			t.Run(typ+"/"+network, func(t *testing.T) {
				in, err := (&Sing{}).getInboundOptions("xh-"+typ, xhttpNode(typ, network), opt)
				if err != nil {
					if !strings.Contains(err.Error(), "xhttp") {
						t.Fatalf("error does not mention xhttp: %v", err)
					}
					return
				}
				// Supported by the core: must be a real xhttp transport, never httpupgrade.
				var tr *option.V2RayTransportOptions
				switch o := in.Options.(type) {
				case *option.VLESSInboundOptions:
					tr = o.Transport
				case *option.VMessInboundOptions:
					tr = o.Transport
				case *option.TrojanInboundOptions:
					tr = o.Transport
				}
				if tr == nil || tr.Type != "xhttp" {
					t.Fatalf("expected an xhttp transport, got %+v", tr)
				}
			})
		}
	}
}
