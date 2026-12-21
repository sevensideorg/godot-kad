package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func f5spec(t *testing.T) obj {
	t.Helper()
	raw, e := os.ReadFile("../examples/parts/keyed-2/part.json")
	if e != nil {
		t.Fatal(e)
	}
	var spec obj
	if e = json.Unmarshal(raw, &spec); e != nil {
		t.Fatal(e)
	}
	source := spec["source"].(obj)
	source["file"], e = filepath.Abs("../examples/parts/keyed-2/drawing.svg")
	if e != nil {
		t.Fatal(e)
	}
	return spec
}
func f5clone(input obj) obj {
	b, _ := json.Marshal(input)
	var out obj
	json.Unmarshal(b, &out)
	return out
}
func TestF5Versions(t *testing.T) {
	board, _, run := boardFixture(t)
	root := t.TempDir()
	spec := f5spec(t)
	preview := run(0, spec, "part", "preview", "--input", "-")["data"].(obj)
	if preview["copperCheck"].(obj)["complete"] != true {
		t.Fatal(preview)
	}
	created := run(0, spec, "part", "create", "--input", "-", "--output", root)["data"].(obj)
	dest := created["path"].(string)
	manifest := filepath.Join(dest, "cad.json")
	first, _ := os.ReadFile(manifest)
	run(4, spec, "part", "create", "--input", "-", "--output", root)
	shown := run(0, nil, "part", "show", "--input", manifest)["data"].(obj)
	pads := shown["spec"].(obj)["pads"].([]any)
	if len(pads) != 2 || !reflect.DeepEqual(pads[0].(obj)["position"], []any{-1.27, 0.0}) {
		t.Fatal("array expansion", pads)
	}
	if shown["manifest"].(obj)["qualification"] != "dimensions-confirmed" || shown["spec"].(obj)["source"].(obj)["sha256"] == nil {
		t.Fatal("missing source record", shown)
	}
	next := []obj{}
	for _, p := range pads {
		pad := p.(obj)
		pad["size"] = []float64{2, 2.4}
		next = append(next, pad)
	}
	revised := run(0, obj{"version": "2", "pads": next}, "part", "revise", "--input", "-", "--from", manifest, "--output", root)["data"].(obj)
	after, _ := os.ReadFile(manifest)
	if !bytes.Equal(first, after) {
		t.Fatal("revision mutated old version")
	}
	other := t.TempDir()
	run(0, nil, "part", "install", "--input", manifest, "--output", other)
	run(4, nil, "part", "install", "--input", manifest, "--output", other)
	copied, _ := os.ReadFile(filepath.Join(other, "assets", "cad", "keyed-2", "1", "cad.json"))
	if !bytes.Equal(first, copied) {
		t.Fatal("reuse changed manifest")
	}
	// Load the original version after a revision and mount it on the back.
	library := filepath.Join(dest, "keyed-2.pretty")
	item := run(0, nil, "library", "--library-dir", library, "--package", "keyed-2:keyed-2")["data"].(obj)
	oldSize := item["footprint"].(obj)["pads"].([]any)[0].(obj)["size"]
	newItem := run(0, nil, "library", "--library-dir", filepath.Join(revised["path"].(string), "keyed-2.pretty"), "--package", "keyed-2:keyed-2")["data"].(obj)
	if reflect.DeepEqual(oldSize, newItem["footprint"].(obj)["pads"].([]any)[0].(obj)["size"]) {
		t.Fatal("revision did not change geometry")
	}
	op := obj{"op": "addFootprint", "id": sheetID("f5-instance"), "package": "keyed-2:keyed-2", "module": item["module"], "ref": "J99", "position": []string{"5mm", "5mm"}, "layer": "B.Cu", "model": created["modelName"], "definition": created["definition"]}
	bad := f5clone(op)
	bad["module"] = strings.ReplaceAll(op["module"].(string), `(pad "1"`, `(pad "3"`)
	run(5, obj{"baseRevision": 0, "operations": []obj{bad}}, "plan", "--input", "-")
	state0 := run(0, nil, "inspect")["data"].(obj)
	if state0["symbolLibrary"].(obj)[created["modelName"].(string)] != nil {
		t.Fatal("failed part leaked a symbol definition")
	}
	plan := run(0, obj{"baseRevision": 0, "operations": []obj{op}}, "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, plan, "apply", "--input", "-")
	run(0, nil, "save", "--revision", "1")
	state := run(0, nil, "query", "--filter", "J99")["data"].(obj)["items"].([]any)[0].(obj)
	if state["authoredPart"] != "keyed-2/1" || state["layer"] != "B.Cu" {
		t.Fatal("version or mounting lost", state)
	}
	module := filepath.Join(library, "keyed-2.kicad_mod")
	if python := zonePython(); python != "" {
		cmd := exec.Command(python, "../tests/kicad_part.py", module, board)
		if b, e := cmd.CombinedOutput(); e != nil {
			t.Fatalf("KiCad land oracle: %v %s", e, b)
		}
	}
	// Altering a hashed file prevents reuse instead of producing a mixed version.
	writeFixture(t, module, []byte("corrupt"))
	run(5, nil, "part", "install", "--input", manifest, "--output", t.TempDir())
	t.Run("SMD openings and slots", func(t *testing.T) {
		spec := f5spec(t)
		spec["id"] = "land-check"
		spec["mounting"] = "B.Cu"
		spec["source"] = obj{"kind": "measurement", "reference": "Owned synthetic SMD/opening/slot oracle"}
		delete(spec, "arrays")
		spec["pads"] = []obj{
			{"number": "1", "kind": "smd", "shape": "roundrect", "position": []float64{-2, 0}, "size": []float64{1.2, 1.8}, "angle": 90, "roundness": .25, "maskMargin": .04, "pasteMargin": -.02, "pasteRatio": -.1},
			{"number": "2", "kind": "smd", "shape": "circle", "position": []float64{2, 0}, "size": []float64{1.4, 1.4}},
			{"number": "3", "kind": "thru_hole", "shape": "oval", "position": []float64{0, 3}, "size": []float64{2.4, 3.2}, "drill": []float64{.8, 1.6}},
			{"number": "", "kind": "np_thru_hole", "shape": "oval", "position": []float64{0, -3}, "size": []float64{1.4, .8}, "drill": []float64{1.4, .8}}}
		pins := spec["symbol"].(obj)["pins"].([]any)
		spec["symbol"].(obj)["pins"] = append(pins, obj{"number": "3", "label": "SHIELD", "type": "passive"})
		made := run(0, spec, "part", "create", "--input", "-", "--output", root)["data"].(obj)
		module := filepath.Join(made["library"].(string), "land-check.kicad_mod")
		if python := zonePython(); python != "" {
			cmd := exec.Command(python, "../tests/kicad_lands.py", module)
			if b, e := cmd.CombinedOutput(); e != nil {
				t.Fatalf("KiCad opening oracle: %v %s", e, b)
			}
		}
	})
}
func TestF5Validation(t *testing.T) {
	_, _, run := boardFixture(t)
	cases := []struct {
		name string
		edit func(obj)
		code int
	}{
		{"bad pin", func(s obj) { s["symbol"].(obj)["pins"].([]any)[0].(obj)["number"] = "3" }, 2},
		{"missing unit", func(s obj) {
			for _, p := range s["symbol"].(obj)["pins"].([]any) {
				p.(obj)["unit"] = 3
			}
		}, 2},
		{"missing source", func(s obj) { s["source"].(obj)["reference"] = "" }, 2},
		{"invalid drill", func(s obj) { s["arrays"].([]any)[0].(obj)["pad"].(obj)["drill"] = []float64{3, 3} }, 2},
		{"missing mask", func(s obj) { s["arrays"].([]any)[0].(obj)["pad"].(obj)["maskMargin"] = -1.0 }, 2},
		{"sub nm", func(s obj) { s["body"] = []float64{6.4000001, 4.4} }, 2},
		{"control", func(s obj) { s["mpn"] = "bad\x01pin" }, 2},
		{"reserved file", func(s obj) { s["id"] = "CON" }, 2},
		{"mixed certainty", func(s obj) { s["estimated"] = []string{"pads"} }, 2},
		{"copper overlap", func(s obj) { s["arrays"].([]any)[0].(obj)["pitch"] = []float64{.5, 0} }, 5},
		{"drill collision", func(s obj) {
			s["pads"] = []obj{{"number": "", "kind": "np_thru_hole", "shape": "circle", "position": []float64{-1.27, 0}, "size": []float64{1.5, 1.5}, "drill": []float64{1.5, 1.5}}}
		}, 5},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			spec := f5spec(t)
			tc.edit(spec)
			root := t.TempDir()
			run(tc.code, spec, "part", "create", "--input", "-", "--output", root)
			if _, e := os.Stat(filepath.Join(root, "assets", "cad", "keyed-2", "1")); !os.IsNotExist(e) {
				t.Fatal("failed part was published")
			}
		})
	}
	// A picture/name-based estimate remains draft even if the user lists confirmations.
	spec := f5spec(t)
	spec["source"].(obj)["kind"] = "photo"
	spec["estimated"] = []string{"height"}
	r := run(0, spec, "part", "create", "--input", "-", "--output", t.TempDir())["data"].(obj)
	if r["manifest"].(obj)["qualification"] != "draft" {
		t.Fatal("photo became verified")
	}
}
func TestF5Models(t *testing.T) {
	if os.Getenv("PCB_TEST_REVIEW") != "1" {
		t.Skip("enable optional asset geometry worker")
	}
	board, _, run := boardFixture(t)
	root := filepath.Dir(board)
	raw, e := os.ReadFile("../skills/pcb-part-model/references/keyed.json")
	if e != nil {
		t.Fatal(e)
	}
	var model obj
	json.Unmarshal(raw, &model)
	asset := runFixtureCLI(t, "", 0, model, "asset", "--input", "-", "--directory", root)["data"].(obj)
	for _, kind := range []string{"solid", "visual", "mismatch"} {
		t.Run(kind, func(t *testing.T) {
			spec := f5spec(t)
			spec["version"] = kind
			spec["model"] = asset["path"]
			if kind == "mismatch" {
				spec["arrays"].([]any)[0].(obj)["at"] = []float64{-1, 0}
				run(5, spec, "part", "create", "--input", "-", "--output", root)
				return
			}
			if kind == "visual" {
				model["version"] = "preview"
				model["estimated"] = []string{"height"}
				model["source"].(obj)["kind"] = "name"
				spec["model"] = runFixtureCLI(t, "", 0, model, "asset", "--input", "-", "--directory", root)["data"].(obj)["path"]
			}
			part := run(0, spec, "part", "create", "--input", "-", "--output", root)["data"].(obj)
			if part["manifest"].(obj)["model"].(obj)["status"] != kind {
				t.Fatal("wrong model qualification", part)
			}
			lib := filepath.Join(part["path"].(string), "keyed-2.pretty")
			item := run(0, nil, "library", "--library-dir", lib, "--package", "keyed-2:keyed-2")["data"].(obj)
			rev := 0
			if kind == "visual" {
				rev = 1
			}
			op := obj{"op": "addFootprint", "id": sheetID("f5-" + kind), "ref": map[bool]string{true: "J98", false: "J99"}[kind == "solid"], "package": "keyed-2:keyed-2", "module": item["module"], "position": []string{"5mm", fmt.Sprint(5+rev*5) + "mm"}}
			p := run(0, obj{"baseRevision": rev, "operations": []obj{op}}, "plan", "--input", "-")["data"].(obj)["plan"]
			run(0, p, "apply", "--input", "-")
			var resolved obj
			for _, raw := range run(0, nil, "resolve")["data"].(obj)["items"].([]any) {
				r := raw.(obj)
				if r["ref"] == op["ref"] {
					resolved = r
				}
			}
			want := "assigned"
			if kind == "visual" {
				want = "provisional"
			}
			if resolved == nil || resolved["status"] != want || resolved["asset"] != "cad/keyed-2/"+kind {
				t.Fatal("bundle version was not selected", resolved)
			}
			if os.Getenv("PCB_TEST_RENDER") == "1" {
				png := filepath.Join(root, kind+".png")
				r := run(0, nil, "render", "--view", "part", "--focus", op["ref"].(string), "--angle", "top", "--output", png)["data"].(obj)
				if r["padOverlay"] != true || r["model"].(obj)["asset"] != "cad/keyed-2/"+kind || r["model"].(obj)["solid"] != (kind == "solid") {
					t.Fatal("authored model rendering lost identity or qualification", r)
				}
				if dir := os.Getenv("PCB_TEST_F5_EVIDENCE"); dir != "" {
					if e := os.MkdirAll(dir, 0700); e != nil {
						t.Fatal(e)
					}
					b, e := os.ReadFile(png)
					if e != nil {
						t.Fatal(e)
					}
					writeFixture(t, filepath.Join(dir, kind+".png"), b)
					if e = writeJSON(filepath.Join(dir, kind+".json"), r); e != nil {
						t.Fatal(e)
					}
				}
			}
			run(0, nil, "part", "install", "--input", filepath.Join(part["path"].(string), "cad.json"), "--output", t.TempDir())
		})
	}
}
