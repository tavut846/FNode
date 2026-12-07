package sing

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	"github.com/sagernet/sing-box/option"
)

// errXHTTPUnsupported is returned for a node whose panel network is "xhttp"
// (Xray's SplitHTTP) when the sing-box core linked into this build has no XHTTP
// transport (upstream sing-box has none; it comes from the FNode-sing patch).
// The node is rejected instead of being silently run as "httpupgrade": an
// Xray/Mihomo XHTTP client cannot talk to an httpupgrade server, so that old
// fallback produced a node that looked healthy in the panel but never carried
// traffic.
var errXHTTPUnsupported = errors.New("network \"xhttp\" is not supported: this FNode build's sing-box core has no XHTTP transport; " +
	"change the node's transport (ws, grpc or httpupgrade) in the panel")

// xhttpTransportOptions maps the panel's network_settings of an "xhttp" node
// to a sing-box v2ray transport.
//
// The panel object is Xray's SplitHTTP settings (path, host, mode, extra,
// xPaddingBytes, ...), exactly what v2node feeds to Xray. It is handed to the
// core's "xhttp" transport unchanged, so FNode keeps no copy of the field list.
// The transport is built from JSON, not from option.V2RayXHTTPOptions, so FNode
// still compiles against a sing-box core without XHTTP and reports
// errXHTTPUnsupported at node start instead.
func xhttpTransportOptions(raw json.RawMessage) (option.V2RayTransportOptions, error) {
	settings := map[string]json.RawMessage{}
	if trimmed := bytes.TrimSpace(raw); len(trimmed) > 0 && !bytes.Equal(trimmed, []byte("null")) {
		if err := json.Unmarshal(trimmed, &settings); err != nil {
			return option.V2RayTransportOptions{}, fmt.Errorf("decode NetworkSettings error: %s", err)
		}
	}
	settings["type"] = json.RawMessage(`"xhttp"`)
	body, err := json.Marshal(settings)
	if err != nil {
		return option.V2RayTransportOptions{}, err
	}
	var transport option.V2RayTransportOptions
	if err = json.Unmarshal(body, &transport); err != nil {
		if strings.Contains(err.Error(), "unknown transport type") {
			return option.V2RayTransportOptions{}, errXHTTPUnsupported
		}
		return option.V2RayTransportOptions{}, fmt.Errorf("xhttp network_settings: %w", err)
	}
	return transport, nil
}
