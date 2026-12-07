package sing

import (
	"bytes"
	"encoding/json"
	"fmt"

	"github.com/sagernet/sing-box/option"
)

// xhttpTransportOptions maps the panel's network_settings of an "xhttp" node
// to a sing-box v2ray transport.
//
// The panel object is Xray's SplitHTTP settings (path, host, mode, extra,
// xPaddingBytes, ...), exactly what v2node feeds to Xray. It is handed to the
// core's "xhttp" transport unchanged (built from JSON rather than
// option.V2RayXHTTPOptions), so FNode keeps no copy of the field list; the
// core's own decoder rejects unknown or invalid fields.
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
		return option.V2RayTransportOptions{}, fmt.Errorf("xhttp network_settings: %w", err)
	}
	return transport, nil
}
