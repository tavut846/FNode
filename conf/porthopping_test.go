package conf

import (
	"encoding/json"
	"testing"
)

func TestHysteria2PortHoppingParses(t *testing.T) {
	var o Options
	raw := `{"Core":"sing","Hysteria2Config":{"PortHopping":"10000-20000","PortHoppingNoNAT":true}}`
	if err := json.Unmarshal([]byte(raw), &o); err != nil {
		t.Fatal(err)
	}
	if o.Hysteria2Config == nil || o.Hysteria2Config.PortHopping != "10000-20000" || !o.Hysteria2Config.PortHoppingNoNAT {
		t.Fatalf("node-level Hysteria2Config: %+v", o.Hysteria2Config)
	}
	if o.SingOptions == nil || o.SingOptions.Hysteria2Config == nil || o.SingOptions.Hysteria2Config.PortHopping != "10000-20000" {
		t.Fatalf("sing options Hysteria2Config: %+v", o.SingOptions)
	}
}
