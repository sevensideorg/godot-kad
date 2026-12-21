package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func f4id(s string) string { return sheetID("f4/" + s) }
func f4Library() string {
	var b strings.Builder
	fmt.Fprint(&b, `(symbol "Fixture:Dual" (pin_names (offset 0.5)) (in_bom yes) (on_board yes) (property "Reference" "U" (at 0 0 0) (effects (font (size 1 1)))) (property "Value" "Dual" (at 0 0 0) (effects (font (size 1 1)))))`)
	head := strings.TrimSuffix(b.String(), ")")
	b.Reset()
	b.WriteString(head)
	units := [][]int{{1, 2, 3}, {5, 6, 7}, {4, 8}}
	for i, pins := range units {
		fmt.Fprintf(&b, `(symbol "Dual_%d_1" (polyline (pts (xy -2.54 -3.81) (xy 2.54 0) (xy -2.54 3.81) (xy -2.54 -3.81)) (stroke (width 0.254) (type default)) (fill (type none)))`, i+1)
		for row, n := range pins {
			kind := "passive"
			if n == 4 || n == 8 {
				kind = "power_in"
			}
			fmt.Fprintf(&b, `(pin %s line (at -5.08 %g 0) (length 2.54) (name "P%d" (effects (font (size 1 1)))) (number "%d" (effects (font (size 1 1)))))`, kind, float64(row-1)*2.54, n, n)
		}
		b.WriteString(")")
	}
	b.WriteString(")")
	return b.String()
}
func f4Fixture(t *testing.T) (string, string) {
	t.Helper()
	dir := t.TempDir()
	lib := f4Library()
	resistor := `(symbol "Fixture:R" (pin_names (offset 0)) (in_bom yes) (on_board yes) (property "Reference" "R" (at 0 0 0) (effects (font (size 1 1)))) (property "Value" "10k" (at 0 0 0) (effects (font (size 1 1)))) (symbol "R_1_1" (rectangle (start -2.54 1.27) (end 2.54 -1.27) (stroke (width 0.254) (type default)) (fill (type none))) (pin passive line (at -5.08 0 0) (length 2.54) (name "~" (effects (font (size 1 1)))) (number "1" (effects (font (size 1 1))))) (pin passive line (at 5.08 0 180) (length 2.54) (name "~" (effects (font (size 1 1)))) (number "2" (effects (font (size 1 1)))))))`
	const font = `(effects (font (size 1 1)))`
	symbol := func(ref, model, pkg, value, page string, unit int, x, y, angle float64) string {
		id := f4id(ref + fmt.Sprint(unit))
		var s strings.Builder
		fmt.Fprintf(&s, `(symbol (lib_id "Fixture:%s") (at %g %g %g) (unit %d) (in_bom yes) (on_board yes) (dnp no) (uuid "%s") (property "Reference" "%s" (at %g %g 0) %s) (property "Value" "%s" (at %g %g 0) %s) (property "Footprint" "%s" (at %g %g 0) %s) (instances (project "Circuit" (path "%s" (reference "%s") (unit %d)))))`, model, x, y, angle, unit, id, ref, x, y-5, font, value, x, y+5, font, pkg, x, y, font, page, ref, unit)
		pins := []int{1, 2}
		if model == "Dual" {
			pins = [][]int{{1, 2, 3}, {5, 6, 7}, {4, 8}}[unit-1]
		}
		for row, n := range pins {
			dx, dy := -5.08, 0.
			net := "GND"
			kind := "global_label"
			if model == "R" {
				if n == 1 {
					net = "SIG"
					kind = "label"
				} else {
					dx = 5.08
				}
			} else {
				dy = -float64(row-1) * 2.54
				net = fmt.Sprintf("N%d", n)
				if n == 4 {
					net = "GND"
				}
				if n == 8 {
					net = "VCC"
				}
			}
			theta := angle * math.Pi / 180
			px, py := x+dx*math.Cos(theta)+dy*math.Sin(theta), y-dx*math.Sin(theta)+dy*math.Cos(theta)
			fmt.Fprintf(&s, `(%s "%s" %s (at %.6f %.6f 0) %s (uuid "%s"))`, kind, net, map[bool]string{true: `(shape bidirectional)`, false: ""}[kind == "global_label"], px, py, font, f4id(ref+fmt.Sprint(n)+"label"))
		}
		return s.String()
	}
	rootPath := "/" + f4id("root")
	root := ""
	var board strings.Builder
	board.WriteString(`(kicad_pcb (version 20241229) (general (thickness 1.6)) (layers (0 "F.Cu" signal) (2 "B.Cu" signal) (9 "F.SilkS" user) (25 "Edge.Cuts" user)) (net 0 "")`)
	fmt.Fprintf(&board, `(gr_rect (start 0 0) (end 60 40) (stroke (width 0.05) (type default)) (fill no) (layer "Edge.Cuts") (uuid "%s"))`, f4id("outline"))
	for i, ref := range []string{"U1", "R1", "R2"} {
		pkg := "Fixture:Dual8"
		pins := 8
		if i > 0 {
			pkg = "Starter:R_0603"
			pins = 2
		}
		fmt.Fprintf(&board, `(footprint "%s" (layer "F.Cu") (uuid "%s") (at %d 10 90) (property "Reference" "%s" (at 0 -2) (layer "F.SilkS") %s) (property "Value" "%s" (at 0 2) (layer "F.Fab") %s)`, pkg, f4id(ref+"board"), 10+i*15, ref, font, map[bool]string{true: "Dual", false: "10k"}[i == 0], font)
		for n := 1; n <= pins; n++ {
			fmt.Fprintf(&board, `(pad "%d" smd rect (at %d 0 90) (size 0.5 0.5) (layers "F.Cu") (uuid "%s"))`, n, n, f4id(ref+fmt.Sprint(n)+"pad"))
		}
		board.WriteString(")")
	}
	board.WriteString(")")
	for u := 1; u <= 3; u++ {
		angle := 0.
		if u == 2 {
			angle = 90
		}
		root += symbol("U1", "Dual", "Fixture:Dual8", "Dual", rootPath, u, float64(20+u*30), 40, angle)
	}
	for i, name := range []string{"Left", "Right"} {
		page := f4id(name)
		path := rootPath + "/" + page
		ref := fmt.Sprintf("R%d", i+1)
		source := fmt.Sprintf(`(kicad_sch (version 20250114) (generator "f4_fixture") (uuid "%s") (paper "A4") (lib_symbols %s) %s (text "KEEP SOURCE ARTWORK" (at 80 90 0) %s (uuid "%s")))`, f4id(name+"doc"), resistor, symbol(ref, "R", "Starter:R_0603", "10k", path, 1, 40, 40, 0), font, f4id(name+"text"))
		writeFixture(t, filepath.Join(dir, name+".kicad_sch"), []byte(source))
		root += fmt.Sprintf(`(sheet (at %d 100) (size 30 20) (stroke (width 0) (type default)) (fill (color 0 0 0 0)) (uuid "%s") (property "Sheetname" "%s" (at 140 98 0) %s) (property "Sheetfile" "%s.kicad_sch" (at 140 122 0) %s) (instances (project "Circuit" (path "%s" (page "%d")))))`, 140+i*50, page, name, font, name, font, rootPath, i+2)
	}
	root = fmt.Sprintf(`(kicad_sch (version 20250114) (generator "f4_fixture") (uuid "%s") (paper "A4") (lib_symbols %s) %s (sheet_instances (path "/" (page "1"))))`, f4id("root"), lib, root)
	path := filepath.Join(dir, "Circuit.kicad_sch")
	writeFixture(t, path, []byte(root))
	return path, board.String()
}

func TestF4RoundTrip(t *testing.T) {
	path, source := f4Fixture(t)
	board, original, run := f3board(t, source)
	if run(0, nil, "doctor")["data"].(obj)["fullDrc"] != true {
		t.Skip("KiCad 9 required")
	}
	before := run(0, nil, "inspect")["data"].(obj)["footprints"]
	diff := run(0, nil, "sync", "--input", path)["data"].(obj)
	plan := diff["plan"].(obj)
	run(0, plan, "apply", "--input", "-")
	if run(0, nil, "sync", "--input", path)["data"].(obj)["unchanged"] != true {
		t.Fatal("sync is not idempotent")
	}
	if dir := os.Getenv("PCB_TEST_F4_EVIDENCE"); dir != "" {
		if err := os.MkdirAll(dir, 0700); err != nil {
			t.Fatal(err)
		}
		run(0, nil, "save", "--revision", "1")
		raw, err := os.ReadFile(board)
		if err != nil {
			t.Fatal(err)
		}
		writeFixture(t, filepath.Join(dir, "F4.kicad_pcb"), raw)
	}
	state := run(0, nil, "inspect")["data"].(obj)
	circuit := state["circuit"].(obj)
	symbols := circuit["symbols"].([]any)
	if len(symbols) != 5 {
		t.Fatal("expected three units and two resistors", len(symbols))
	}
	ids := map[string]bool{}
	nets := map[string]string{}
	for _, raw := range symbols {
		s := raw.(obj)
		if ids[s["id"].(string)] {
			t.Fatal("duplicate instance")
		}
		ids[s["id"].(string)] = true
		if s["ref"] == "U1" && s["footprint"] != f4id("U1board") {
			t.Fatal("unit lost physical association")
		}
		for _, raw := range s["pins"].([]any) {
			p := raw.(obj)
			if s["ref"] == "R1" || s["ref"] == "R2" {
				nets[s["ref"].(string)+p["number"].(string)] = p["name"].(string)
			}
		}
	}
	if nets["R11"] == nets["R21"] || nets["R12"] != "GND" || nets["R22"] != "GND" {
		t.Fatal("local/global scope lost", nets)
	}
	for i, raw := range state["footprints"].([]any) {
		fp := raw.(obj)
		old := before.([]any)[i].(obj)
		for _, key := range []string{"position", "angle", "layer", "locked"} {
			if !reflect.DeepEqual(fp[key], old[key]) {
				t.Fatal("sync changed PCB pose")
			}
		}
	}
	out := filepath.Join(t.TempDir(), "roundtrip")
	run(0, nil, "export", "--format", "schematic,bom", "--output", out)
	exported := filepath.Join(out, strings.TrimSuffix(filepath.Base(board), ".kicad_pcb")+".kicad_sch")
	if run(0, nil, "sync", "--input", exported)["data"].(obj)["unchanged"] != true {
		t.Fatal("export changed retained source", run(0, nil, "sync", "--input", exported)["data"])
	}
	bom, _ := os.ReadFile(filepath.Join(out, strings.TrimSuffix(filepath.Base(board), ".kicad_pcb")+"-bom.csv"))
	if !bytes.Contains(bom, []byte("U1,Dual,Fixture:Dual8,1")) {
		t.Fatal("BOM duplicated units", string(bom))
	}
	child := filepath.Join(out, childFile(f4id("Leftdoc")))
	raw, e := os.ReadFile(child)
	if e != nil || !bytes.Contains(raw, []byte("KEEP SOURCE ARTWORK")) {
		t.Fatal("lost original drawing", e)
	}
	// Preserve UUIDs while KiCad-style edits change reference and value.
	raw = bytes.ReplaceAll(raw, []byte(`"R1"`), []byte(`"R9"`))
	raw = bytes.ReplaceAll(raw, []byte(`"Value" "10k"`), []byte(`"Value" "22k"`))
	writeFixture(t, child, raw)
	diff = run(0, nil, "sync", "--input", exported)["data"].(obj)
	for _, raw := range diff["changes"].([]any) {
		if raw.(obj)["op"] == "addFootprint" || raw.(obj)["op"] == "deleteFootprint" {
			t.Fatal("UUID rename became membership replacement")
		}
	}
	p := diff["plan"].(obj)
	run(0, p, "apply", "--input", "-")
	fp := run(0, nil, "query", "--filter", "R9")["data"].(obj)["items"].([]any)[0].(obj)
	if fp["id"] != f4id("R1board") || fp["value"] != "22k" {
		t.Fatal(fp)
	}
	conflict, _ := os.ReadFile(exported)
	conflict = bytes.ReplaceAll(conflict, []byte(`(reference "U1") (unit 2)`), []byte(`(reference "U7") (unit 2)`))
	writeFixture(t, exported, conflict)
	run(5, nil, "sync", "--input", exported)
	if run(0, nil, "inspect")["revision"] != 2.0 {
		t.Fatal("conflicting units changed board")
	}
	run(0, nil, "save", "--revision", "2")
	run(0, nil, "undo", "--revision", "2", "--transaction", p["transaction"].(string))
	run(0, nil, "undo", "--revision", "3", "--transaction", plan["transaction"].(string))
	run(0, nil, "save", "--revision", "4")
	saved, _ := os.ReadFile(board)
	if !bytes.Equal(saved, original) {
		t.Fatal("schematic undo was not byte exact")
	}
}

func TestF4Library(t *testing.T) {
	_, source := f4Fixture(t)
	_, _, run := f3board(t, source)
	if run(0, nil, "doctor")["data"].(obj)["fullDrc"] != true {
		t.Skip("KiCad 9 required")
	}
	path := filepath.Join(t.TempDir(), "dual.kicad_sym")
	writeFixture(t, path, []byte(`(kicad_symbol_lib (version 20241209) (generator "f4_fixture") `+f4Library()+`)`))
	models := run(0, nil, "symbols", "--input", path)["data"].(obj)
	if models["skipped"] != 0.0 {
		t.Fatal(models)
	}
	rev := 0
	for _, op := range []obj{{"op": "defineSymbol", "id": "Dual", "definition": models["models"].(obj)["KiCad:Fixture:Dual"]}, {"op": "setSymbol", "id": f4id("U1board"), "model": "Dual"}} {
		diff := run(0, obj{"baseRevision": rev, "operations": []obj{op}}, "plan", "--input", "-")["data"].(obj)
		run(0, diff["plan"], "apply", "--input", "-")
		rev++
	}
	circuit := run(0, nil, "schematic")["data"].(obj)
	n := 0
	for _, raw := range circuit["symbols"].([]any) {
		s := raw.(obj)
		if s["ref"] == "U1" {
			n++
			if len(s["drawings"].([]any)) == 0 {
				t.Fatal("lost unit artwork")
			}
		}
	}
	if n != 3 {
		t.Fatal("expected three units", n)
	}
	run(0, nil, "export", "--format", "schematic,bom", "--output", filepath.Join(t.TempDir(), "library-roundtrip"))
}

func TestF4MoveAndVerify(t *testing.T) {
	path, source := f4Fixture(t)
	board, _, run := f3board(t, source)
	if run(0, nil, "doctor")["data"].(obj)["fullDrc"] != true {
		t.Skip("KiCad 9 required")
	}
	p := run(0, nil, "sync", "--input", path)["data"].(obj)["plan"]
	run(0, p, "apply", "--input", "-")
	snap := run(0, nil, "inspect")["data"].(obj)
	var symbol obj
	for _, raw := range snap["circuit"].(obj)["symbols"].([]any) {
		s := raw.(obj)
		if s["ref"] == "U1" && s["unit"] == 2.0 {
			symbol = s
		}
	}
	if symbol == nil {
		t.Fatal("missing unit")
	}
	p = run(0, obj{"baseRevision": 1, "operations": []obj{{"op": "moveSymbol", "id": symbol["id"], "position": []string{"85mm", "45mm"}}}}, "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, p, "apply", "--input", "-")
	run(0, nil, "save", "--revision", "2")
	out := filepath.Join(t.TempDir(), "moved")
	run(0, nil, "export", "--format", "schematic", "--output", out)
	exported := filepath.Join(out, strings.TrimSuffix(filepath.Base(board), ".kicad_pcb")+".kicad_sch")
	if run(0, nil, "sync", "--input", exported)["data"].(obj)["unchanged"] != true {
		t.Fatal("moving one unit created a new sync")
	}
	latest := run(0, nil, "inspect")["data"].(obj)
	for _, raw := range latest["footprints"].([]any) {
		fp := raw.(obj)
		if fp["id"] == f4id("U1board") && !reflect.DeepEqual(fp["position"], []any{"10000000", "10000000"}) {
			t.Fatal("symbol move changed board placement")
		}
	}
	// Source edit wins over a prior position override, and is undoable.
	raw, _ := os.ReadFile(exported)
	raw = bytes.ReplaceAll(raw, []byte("(at 85 45 90)"), []byte("(at 90 45 90)"))
	writeFixture(t, exported, raw)
	change := run(0, nil, "sync", "--input", exported)["data"].(obj)["plan"].(obj)
	run(0, change, "apply", "--input", "-")
	check := func(want string) {
		t.Helper()
		for _, raw := range run(0, nil, "schematic")["data"].(obj)["symbols"].([]any) {
			s := raw.(obj)
			if s["id"] == symbol["id"] && s["position"].([]any)[0] != want {
				t.Fatal("source position override lost", s["position"])
			}
		}
	}
	check("90000000")
	run(0, nil, "undo", "--revision", "3", "--transaction", change["transaction"].(string))
	check("85000000")
	// A board-only net reassignment cannot publish a stale retained drawing.
	fp := latest["footprints"].([]any)[0].(obj)
	pad := fp["pads"].([]any)[0].(obj)
	p = run(0, obj{"baseRevision": 4, "operations": []obj{{"op": "assignPadNet", "id": pad["id"], "net": "0"}}}, "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, p, "apply", "--input", "-")
	dest := filepath.Join(t.TempDir(), "reject")
	run(3, nil, "export", "--format", "schematic", "--output", dest)
	if _, err := os.Stat(dest); !os.IsNotExist(err) {
		t.Fatal("published a divergent circuit")
	}
}

func TestF4ReusedSheets(t *testing.T) {
	path, source := f4Fixture(t)
	_, _, run := f3board(t, source)
	if run(0, nil, "doctor")["data"].(obj)["fullDrc"] != true {
		t.Skip("KiCad 9 required")
	}
	raw, _ := os.ReadFile(path)
	raw = bytes.ReplaceAll(raw, []byte(`"Right.kicad_sch"`), []byte(`"Left.kicad_sch"`))
	for i, name := range []string{"Left", "Right"} {
		marker := fmt.Sprintf(`(uuid "%s") (property "Sheetname"`, f4id(name))
		replacement := fmt.Sprintf(`(uuid "%s") (pin "PORT" input (at %d 110 180) (effects (font (size 1 1))) (uuid "%s")) (property "Sheetname"`, f4id(name), 140+i*50, f4id(name+"port"))
		raw = bytes.ReplaceAll(raw, []byte(marker), []byte(replacement))
	}
	extra := fmt.Sprintf(`(wire (pts (xy 140 110) (xy 190 110)) (stroke (width 0) (type default)) (uuid "%s")) (label "LINK" (at 140 110 0) (effects (font (size 1 1))) (uuid "%s"))`, f4id("wire"), f4id("link"))
	raw = append(bytes.TrimSuffix(raw, []byte(")")), []byte(extra+")")...)
	writeFixture(t, path, raw)
	child := filepath.Join(filepath.Dir(path), "Left.kicad_sch")
	raw, _ = os.ReadFile(child)
	marker := fmt.Sprintf(`(path "/%s/%s" (reference "R1") (unit 1))`, f4id("root"), f4id("Left"))
	replacement := marker + fmt.Sprintf(` (path "/%s/%s" (reference "R2") (unit 1))`, f4id("root"), f4id("Right"))
	raw = bytes.ReplaceAll(raw, []byte(marker), []byte(replacement))
	extra = fmt.Sprintf(`(hierarchical_label "PORT" (shape input) (at 34.92 40 180) (effects (font (size 1 1))) (uuid "%s"))`, f4id("port-label"))
	raw = append(bytes.TrimSuffix(raw, []byte(")")), []byte(extra+")")...)
	writeFixture(t, child, raw)
	diff := run(0, nil, "sync", "--input", path)["data"].(obj)
	run(0, diff["plan"], "apply", "--input", "-")
	circuit := run(0, nil, "schematic")["data"].(obj)
	connections := map[string]string{}
	for _, raw := range circuit["symbols"].([]any) {
		s := raw.(obj)
		if s["ref"] == "R1" || s["ref"] == "R2" {
			for _, raw := range s["pins"].([]any) {
				p := raw.(obj)
				if p["number"] == "1" {
					connections[s["ref"].(string)] = p["name"].(string)
				}
			}
		}
	}
	if connections["R1"] != connections["R2"] || !strings.Contains(connections["R1"], "LINK") {
		t.Fatal("hierarchy ports did not connect reused pages", connections)
	}
	project := circuit["project"].(obj)
	if len(project["documents"].(obj)) != 2 || len(project["pages"].(obj)) != 3 {
		t.Fatal("reused source was duplicated", project)
	}
	run(0, nil, "export", "--format", "schematic", "--output", filepath.Join(t.TempDir(), "reused"))
}

func TestF4ERC(t *testing.T) {
	path, source := f4Fixture(t)
	_, _, run := f3board(t, source)
	caps := run(0, nil, "doctor")["data"].(obj)
	if caps["fullDrc"] != true {
		t.Skip("KiCad 9 required")
	}
	diff := run(0, nil, "sync", "--input", path)["data"].(obj)
	run(0, diff["plan"], "apply", "--input", "-")
	count := 0
	for _, raw := range run(0, nil, "erc")["data"].(obj)["findings"].([]any) {
		f := raw.(obj)
		if f["id"] == f4id("U1board") && (f["pin"] == "4" || f["pin"] == "8") && strings.HasPrefix(f["message"].(string), "No power output") {
			count++
		}
	}
	if count != 2 {
		t.Fatal("imported power unit lost electrical types", count)
	}
	cli := caps["kicadCli"].(obj)["path"].(string)
	if _, err := sheetERC(context.Background(), cli, path); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(filepath.Join(filepath.Dir(path), "erc.json"))
	if err != nil {
		t.Fatal(err)
	}
	var report struct {
		Sheets []struct{ Violations []struct{ Type string } }
	}
	if err = json.Unmarshal(raw, &report); err != nil {
		t.Fatal(err)
	}
	count = 0
	for _, s := range report.Sheets {
		for _, v := range s.Violations {
			if v.Type == "power_pin_not_driven" {
				count++
			}
		}
	}
	if count != 2 {
		t.Fatal("KiCad power-unit ERC differs", count)
	}
}
