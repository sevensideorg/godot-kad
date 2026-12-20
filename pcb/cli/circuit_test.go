package main

import (
	"bytes"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"testing"
)

func TestCircuit(t *testing.T) {
	board, original, run := boardFixture(t)
	find := func() obj { return run(0, nil, "query", "--filter", "R1")["data"].(obj)["items"].([]any)[0].(obj) }
	first := find()
	id := first["id"]
	rev := 0
	var history []string
	edit := func(want int, op obj) {
		t.Helper()
		res := run(want, obj{"baseRevision": rev, "operations": []obj{op}}, "plan", "--input", "-")
		if want != 0 {
			return
		}
		p := res["data"].(obj)["plan"].(obj)
		run(0, p, "apply", "--input", "-")
		rev++
		history = append(history, p["transaction"].(string))
	}
	save := func() { run(0, nil, "save", "--revision", strconv.Itoa(rev)) }
	check := func() {
		data := run(0, nil, "inspect")["data"].(obj)
		if data["netRules"].(obj)["1"].(obj)["width"] != "400000" {
			t.Fatal("class width")
		}
	}
	rule := obj{"op": "setNetClass", "id": "Power", "nets": []string{"GND", "+3V3"}, "width": "0.4mm", "clearance": "0.45mm", "size": "0.7mm", "drill": "0.8mm"}
	edit(5, rule)
	rule["drill"] = "0.3mm"
	edit(0, rule)
	check()
	rule["id"] = "Other"
	edit(5, rule)
	if run(0, nil, "drc")["data"].(obj)["counts"].(obj)["clearance"] == 0.0 {
		t.Fatal("ignored class clearance")
	}
	edit(0, obj{"op": "renameNet", "id": "1", "name": "0V"})
	check()
	edit(0, obj{"op": "moveSymbol", "id": id, "position": []string{"42.5mm", "33mm"}})
	edit(0, obj{"op": "setValue", "id": id, "value": "2k2"})
	pad := first["pads"].([]any)[0].(obj)
	edit(0, obj{"op": "assignPadNet", "id": pad["id"], "net": "3"})
	edit(5, obj{"op": "replaceFootprint", "id": id, "package": "Starter:J_PinHeader_1x04"})
	edit(0, obj{"op": "replaceFootprint", "id": id, "package": "Starter:R_0603"})
	save()
	after := find()
	pin := after["pads"].([]any)[0].(obj)
	if after["value"] != "2k2" || after["package"] != "Starter:R_0603" || !reflect.DeepEqual(after["position"], first["position"]) || pin["net"] != "3" || pin["id"] != pad["id"] {
		t.Fatal("lost placement, pad identity or net")
	}
	other, _, read := boardFixture(t)
	family, err := os.ReadFile(board)
	if err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(other, family, 0600); err != nil {
		t.Fatal(err)
	}
	data := read(0, nil, "inspect")["data"].(obj)
	if data["netRules"].(obj)["1"].(obj)["name"] != "Power" || data["design"].(obj)["symbols"].(obj)[id.(string)].([]any)[0] != "42500000" {
		t.Fatal("design metadata round trip")
	}
	parent, child := sheetID("input"), sheetID("conditioner")
	edit(0, obj{"op": "setSheet", "id": parent, "name": "Input", "parent": ""})
	edit(0, obj{"op": "setSheet", "id": child, "name": "Conditioner", "parent": parent})
	edit(5, obj{"op": "setSheet", "id": parent, "name": "Input", "parent": child})
	edit(5, obj{"op": "setSheet", "id": sheetID("other"), "name": "Input", "parent": ""})
	edit(5, obj{"op": "setSymbol", "id": id, "model": "Connector 4"})
	models := run(0, nil, "symbols", "--input", "../tests/fixtures/sensor.kicad_sym")["data"].(obj)
	if models["skipped"] != 1.0 {
		t.Fatal("unsupported symbol not skipped")
	}
	edit(0, obj{"op": "defineSymbol", "id": "Sensor", "definition": models["models"].(obj)["KiCad:Sensor"]})
	edit(0, obj{"op": "setSymbol", "id": id, "sheet": child, "model": "Sensor"})
	edit(5, obj{"op": "deleteSheet", "id": child})
	edit(5, obj{"op": "deleteSheet", "id": parent})
	save()
	findings := run(0, nil, "erc")["data"].(obj)["findings"].([]any)
	if !slices.ContainsFunc(findings, func(raw any) bool {
		f := raw.(obj)
		return f["id"] == id && strings.HasPrefix(f["message"].(string), "No power output")
	}) {
		t.Fatal("missing power input warning")
	}
	edit(0, obj{"op": "deleteFootprint", "id": id})
	edit(0, obj{"op": "deleteSheet", "id": child})
	edit(0, obj{"op": "deleteSheet", "id": parent})
	save()
	edit(0, obj{"op": "deleteNetClass", "id": "Power"})
	for i := len(history) - 1; i >= 0; i-- {
		run(0, nil, "undo", "--transaction", history[i], "--revision", strconv.Itoa(rev))
		rev++
		save()
	}
	if raw, _ := os.ReadFile(board); !bytes.Equal(raw, original) {
		t.Fatal("byte-exact undo failed")
	}
}

func TestSheet(t *testing.T) {
	board, _, run := boardFixture(t)
	formats := run(0, nil, "doctor")["data"].(obj)["kicadCli"].(obj)["exports"].(obj)
	if formats["pos"] != true {
		t.Skip("KiCad 9 required")
	}
	if formats["bom"] != true || formats["schematic"] != true {
		t.Fatal("missing assembly or schematic export")
	}
	out := filepath.Join(t.TempDir(), "package")
	run(0, nil, "export", "--format", "bom,pos,schematic", "--output", out)
	path := filepath.Join(out, filepath.Base(board[:len(board)-len(".kicad_pcb")])+".kicad_sch")
	if run(0, nil, "sync", "--input", path)["data"].(obj)["unchanged"] != true {
		t.Fatal("unexpected sync changes")
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	write := func(b []byte) {
		if err := os.WriteFile(path, b, 0600); err != nil {
			t.Fatal(err)
		}
	}
	write(bytes.ReplaceAll(raw, []byte("Orbit:LQFP-48"), []byte("Other:Wrong")))
	run(5, nil, "sync", "--input", path)
	write(bytes.ReplaceAll(raw, []byte(`global_label "SDA"`), []byte(`global_label "DATA"`)))
	p := run(0, nil, "sync", "--input", path)["data"].(obj)["plan"].(obj)
	if len(p["operations"].([]any)) < 2 {
		t.Fatal("missing net updates")
	}
	if run(0, nil, "inspect")["data"].(obj)["dirty"] != false {
		t.Fatal("sync performed an implicit edit")
	}
	run(0, p, "apply", "--input", "-")
	if run(0, nil, "sync", "--input", path)["data"].(obj)["unchanged"] != true {
		t.Fatal("sync not idempotent")
	}
	run(0, nil, "undo", "--revision", "1", "--transaction", p["transaction"].(string))
	if run(0, nil, "inspect")["data"].(obj)["dirty"] != false {
		t.Fatal("sync undo")
	}
	parent, child := sheetID("analog"), sheetID("power")
	id := run(0, nil, "query", "--filter", "R1")["data"].(obj)["items"].([]any)[0].(obj)["id"]
	ops := []obj{{"op": "setSheet", "id": parent, "parent": "", "name": "Analog"}, {"op": "setSheet", "id": child, "parent": parent, "name": "Power"}, {"op": "setSymbol", "id": id, "sheet": child, "model": "Resistor"}}
	plan := run(0, obj{"baseRevision": 2, "operations": ops}, "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, plan, "apply", "--input", "-")
	out = filepath.Join(t.TempDir(), "hierarchy")
	run(0, nil, "export", "--format", "schematic", "--output", out)
	for _, page := range []string{parent, child} {
		if _, err := os.Stat(filepath.Join(out, childFile(page))); err != nil {
			t.Fatal(err)
		}
	}
	if run(0, nil, "sync", "--input", filepath.Join(out, filepath.Base(path)))["data"].(obj)["unchanged"] != true {
		t.Fatal("hierarchical round trip changed connections")
	}
}
