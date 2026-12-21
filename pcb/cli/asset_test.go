package main

import (
	"fmt"
	"testing"
)

// A shared display name never selects a connector. Include unnumbered posts.
func TestConnectorFit(t *testing.T) {
	pad := func(number, x, y string) obj { return obj{"number": number, "local": []any{x, y}, "kind": "smd"} }
	fp := obj{"ref": "J1", "manufacturer": "Maker", "mpn": "USB-A", "package": "USB-C", "pads": []any{pad("1", "0", "0"), pad("", "4000000", "2000000")}}
	edge := 6.0
	req := partRequest{Opening: "-X", EdgeMm: &edge}
	spec := assetSpec{ID: "c", Version: "1", Manufacturer: "Maker", MPN: "USB-A", Opening: "-X", EdgeMm: &edge, ToleranceMm: 0.05, Pads: [][]any{{"1", 0., 0.}, {"", 4., 2.}}}
	a := &partAsset{Spec: spec, Solid: true}
	c := catalogParts{byIdentity: map[[2]string][]string{{"Maker", "USB-A"}: {"c/1"}}, assets: map[string]*partAsset{"c/1": a}, requests: map[string]partRequest{"J1": req}}
	check := func(status string) {
		t.Helper()
		r, _ := c.match(fp)
		if r["status"] != status {
			t.Fatal(r)
		}
	}
	check("exact")
	c.edge = obj{"start": []any{"0", "0"}, "end": []any{"72000000", "40000000"}}
	fp["angle"], fp["position"] = "0", []any{"6000000", "20000000"}
	check("exact")
	fp["angle"] = "180"
	check("unresolved")
	fp["angle"] = "0"
	fp["mpn"] = "USB-B"
	check("provisional")
	fp["mpn"] = "USB-A"
	a.Spec = spec
	a.Spec.Opening = "+X"
	check("unresolved")
	a.Spec = spec
	other := 5.6
	a.Spec.EdgeMm = &other
	check("unresolved")
	a.Spec = spec
	a.Spec.Pads = [][]any{{"1", 0., 0.}, {"", 4., 2.1}}
	check("unresolved")
	fp["layer"] = "B.Cu"
	fp["pads"].([]any)[1].(obj)["local"] = []any{"4000000", "-2000000"}
	a.Spec = spec
	check("exact")
	c.assets["c/2"] = a
	c.byIdentity[[2]string{"Maker", "USB-A"}] = []string{"c/1", "c/2"}
	check("unresolved")
	req.Asset = "c/1"
	c.requests["J1"] = req
	check("assigned")
	a.Solid = false
	check("provisional")
	fp["models"] = []any{obj{"path": "assets/parts/c/1/model.step"}}
	check("unresolved")
}

func TestPackageDimensions(t *testing.T) {
	var pads []any
	for i := 0; i < 12; i++ {
		u := fmt.Sprint(i*500000 - 2750000)
		for _, v := range []string{"-4250000", "4250000"} {
			for _, xy := range [][]any{{u, v}, {v, u}} {
				pads = append(pads, obj{"number": "1", "local": xy, "kind": "smd"})
			}
		}
	}
	fp := obj{"ref": "U1", "package": "LQFP-48", "pads": pads}
	if dims := standard(fp, sites(fp)); len(dims) != 3 || dims[0] != 7 {
		t.Fatal(dims)
	}
	pads[0].(obj)["local"] = []any{"-2650000", "-4250000"}
	if standard(fp, sites(fp)) != nil {
		t.Fatal("incorrect pitch accepted")
	}
}
