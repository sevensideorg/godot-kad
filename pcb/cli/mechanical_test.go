package main

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

func TestMechanical(t *testing.T) {
	board, original, run := boardFixture(t)
	plan := func(want, rev int, ops ...obj) obj {
		t.Helper()
		result := run(want, obj{"baseRevision": rev, "operations": ops}, "plan", "--input", "-")
		if want != 0 {
			return nil
		}
		return result["data"].(obj)["plan"].(obj)
	}
	read := func(path string) []byte {
		t.Helper()
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		return data
	}
	hole := obj{"op": "addHole", "position": []string{"5mm", "4mm"}, "diameter": "3.2mm"}
	cut := obj{"op": "addCutout", "position": []string{"54mm", "7mm"}, "size": []string{"4mm", "3mm"}}
	pts := [][]string{{"0mm", "0mm"}, {"76mm", "0mm"}, {"76mm", "40mm"}, {"0mm", "40mm"}, {"0mm", "16mm"}, {"4mm", "16mm"}, {"4mm", "8mm"}, {"0mm", "8mm"}}
	line := obj{"op": "setOutline", "points": pts, "radius": "1mm"}
	plan(5, 0, hole, hole)
	plan(5, 0, obj{"op": "addHole", "position": []string{"71.9mm", "20mm"}, "diameter": "2mm"})
	plan(5, 0, line, obj{"op": "addHole", "position": []string{"2mm", "12mm"}, "diameter": "1mm"})
	plan(5, 0, line, obj{"op": "addCutout", "position": []string{"1mm", "5mm"}, "size": []string{"6mm", "15mm"}})
	plan(5, 0, obj{"op": "setOutline", "points": pts, "radius": "2mm"})
	plan(5, 0, obj{"op": "setOutline", "points": [][]string{pts[0], pts[2], pts[1], pts[3]}})
	plan(2, 0, obj{"op": "setOutline", "points": pts, "radius": "2"})
	p := plan(0, 0, line, hole, cut)
	run(0, p, "diff", "--input", "-")
	run(0, p, "apply", "--input", "-")
	if !bytes.Equal(read(board), original) {
		t.Fatal("mechanical apply wrote disk")
	}
	ids := p["operations"].([]any)
	h := ids[1].(obj)["id"].(string)
	c := ids[2].(obj)["id"].(string)
	data := run(0, nil, "inspect")["data"].(obj)
	if data["mechanicalEnabled"] != true || len(data["preview3D"].(obj)["edges"].([]any)) != 17 || len(data["footprints"].([]any)) != 15 {
		t.Fatal("wrong live geometry")
	}
	run(0, nil, "save", "--revision", "1")
	saved := read(board)
	if bytes.Count(saved, []byte("(gr_arc")) != 8 || !bytes.Contains(saved, []byte("(drill 3.2)")) || !bytes.Contains(saved, []byte(`(footprint "PCBStudio_NPTH"`)) {
		t.Fatal("missing arc or drill")
	}
	if run(0, nil, "doctor")["data"].(obj)["kicadCli"].(obj)["exports"].(obj)["drill"] == true {
		target := filepath.Join(filepath.Dir(board), "holes")
		run(0, nil, "export", "--format", "drill", "--output", target)
		files, err := filepath.Glob(filepath.Join(target, "*-NPTH.drl"))
		if err != nil || len(files) != 1 || !bytes.Contains(read(files[0]), []byte("C3.200")) || !bytes.Contains(read(files[0]), []byte("X5.0Y-4.0")) {
			t.Fatal("missing non-plated drill hit")
		}
	}
	other, _, second := boardFixture(t)
	legacy := bytes.ReplaceAll(saved, []byte("PCBStudio_NPTH"), []byte("PCBStudio:NPTH"))
	if err := os.WriteFile(other, legacy, 0600); err != nil {
		t.Fatal(err)
	}
	if second(0, nil, "query", "--type", "mechanical")["data"].(obj)["total"] != 3.0 {
		t.Fatal("lost openings")
	}
	update := obj{"baseRevision": 0, "operations": []obj{
		{"op": "updateHole", "id": h, "position": []string{"6.000001mm", "4mm"}, "diameter": "2mm"},
		{"op": "deleteCutout", "id": c}}}
	p2 := second(0, update, "plan", "--input", "-")["data"].(obj)["plan"]
	second(0, p2, "apply", "--input", "-")
	second(0, nil, "save", "--revision", "1")
	updated := read(other)
	if !bytes.Contains(updated, []byte("(at 6.000001 4)")) || !bytes.Contains(updated, []byte("(drill 2)")) || bytes.Contains(updated, []byte(c)) || bytes.Contains(updated, []byte("PCBStudio:NPTH")) {
		t.Fatal("lost edits after reopening")
	}
	run(0, nil, "undo", "--revision", "1", "--transaction", p["transaction"].(string))
	run(0, nil, "save", "--revision", "2")
	if !bytes.Equal(read(board), original) {
		t.Fatal("undo did not restore original bytes")
	}
	run(0, nil, "redo", "--revision", "2", "--transaction", p["transaction"].(string))
	run(0, nil, "save", "--revision", "3")
	if !bytes.Equal(read(board), saved) {
		t.Fatal("redo changed identifiers")
	}
}

func TestMechanicalCreateAndProtect(t *testing.T) {
	for _, tc := range []struct {
		name, edge string
		want       int
	}{
		{"empty", "", 0},
		{"polygon", `(gr_poly (pts (xy 0 0) (xy 72 0) (xy 0 40)) (layer "Edge.Cuts"))`, 0},
		{"locked", "(gr_rect (locked yes) (start 0 0) (end 72 40) (layer \"Edge.Cuts\"))", 5},
		{"curve", "(gr_circle (center 20 20) (end 22 20) (layer \"Edge.Cuts\"))", 5},
	} {
		t.Run(tc.name, func(t *testing.T) {
			board, raw, run := boardFixture(t)
			start := bytes.Index(raw, []byte("(gr_rect"))
			end := start + bytes.IndexByte(raw[start:], '\n')
			if err := os.WriteFile(board, bytes.Replace(raw, raw[start:end], []byte(tc.edge), 1), 0600); err != nil {
				t.Fatal(err)
			}
			op := obj{"op": "setOutline", "points": [][]string{{"0mm", "0mm"}, {"72mm", "0mm"}, {"72mm", "40mm"}, {"0mm", "40mm"}}}
			p := run(tc.want, obj{"baseRevision": 0, "operations": []obj{op}}, "plan", "--input", "-")
			if tc.want == 0 {
				run(0, p["data"].(obj)["plan"], "apply", "--input", "-")
				run(0, nil, "save", "--revision", "1")
			}
		})
	}
}

func TestMechanicalZoneRefill(t *testing.T) {
	if zonePython() == "" || exec.Command(zonePython(), "-I", "-c", "import pcbnew;assert pcbnew.GetBuildVersion().startswith('9.')").Run() != nil {
		t.Skip("KiCad 9 pcbnew unavailable")
	}
	_, _, run := boardFixture(t)
	apply := func(rev int, op obj) {
		p := run(0, obj{"baseRevision": rev, "operations": []obj{op}}, "plan", "--input", "-")["data"].(obj)["plan"]
		run(0, p, "apply", "--input", "-")
	}
	apply(0, obj{"op": "addZone", "net": "1", "layer": "F.Cu", "points": [][]string{{"0mm", "0mm"}, {"72mm", "0mm"}, {"72mm", "40mm"}, {"0mm", "40mm"}}})
	run(0, nil, "refill", "--revision", "1")
	apply(2, obj{"op": "addHole", "position": []string{"6mm", "7mm"}, "diameter": "2mm"})
	if run(0, nil, "inspect")["data"].(obj)["zoneFillRequired"] != true {
		t.Fatal("hole did not invalidate fill")
	}
	run(0, nil, "refill", "--revision", "3")
	run(0, nil, "save", "--revision", "4")
}
