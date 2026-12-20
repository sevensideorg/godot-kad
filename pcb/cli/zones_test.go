package main

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

func TestZones(t *testing.T) {
	board, original, run := boardFixture(t)
	plan := func(want, rev int, op obj) obj {
		t.Helper()
		reply := run(want, obj{"baseRevision": rev, "operations": []obj{op}}, "plan", "--input", "-")
		if want != 0 {
			return nil
		}
		return reply["data"].(obj)["plan"].(obj)
	}
	items := func() []any {
		return run(0, nil, "query", "--type", "zones")["data"].(obj)["items"].([]any)
	}
	apply := func(p obj) {
		t.Helper()
		run(0, p, "diff", "--input", "-")
		run(0, p, "apply", "--input", "-")
	}
	run(5, nil, "refill", "--revision", "0")
	pts := [][]string{{"0mm", "0mm"}, {"72mm", "0mm"}, {"72mm", "40mm"}, {"0mm", "40mm"}}
	op := obj{"op": "addZone", "layer": "F.Cu", "net": "99", "points": pts}
	plan(5, 0, op)
	op["net"] = "1"
	op["points"] = [][]string{pts[0], pts[2], pts[1], pts[3]}
	plan(5, 0, op)
	op["points"] = pts
	p := plan(0, 0, op)
	id := p["operations"].([]any)[0].(obj)["id"]
	if len(items()) != 0 {
		t.Fatal("preview created a zone")
	}
	apply(p)
	if z := items()[0].(obj); z["id"] != id || z["filled"] != false || z["connection"] != "solid" {
		t.Fatal("bad zone defaults")
	}
	run(4, nil, "refill", "--revision", "0")
	run(5, nil, "drc")
	doctor := run(0, nil, "doctor")["data"].(obj)
	target := filepath.Join(filepath.Dir(board), "fab")
	if doctor["fullDrc"] == true {
		run(5, nil, "drc", "--engine", "kicad")
		run(5, nil, "export", "--format", "gerber", "--output", target)
	}
	plan(2, 1, obj{"op": "updateZone", "id": id, "priority": -1})
	plan(2, 1, obj{"op": "updateZone", "id": id, "filled": true})
	p = plan(0, 1, obj{"op": "updateZone", "id": id, "layer": "B.Cu", "priority": 2, "connection": "thermal", "clearance": "0.24mm"})
	apply(p)
	if z := items()[0].(obj); z["layer"] != "B.Cu" || z["connection"] != "thermal" || z["priority"] != 2.0 || z["clearance"] != "240000" {
		t.Fatal("bad edit")
	}
	run(0, nil, "undo", "--revision", "2", "--transaction", p["transaction"].(string))
	if raw, err := os.ReadFile(board); err != nil || !bytes.Equal(raw, original) {
		t.Fatal("implicit save")
	}
	run(0, nil, "save", "--revision", "3")
	raw, err := os.ReadFile(board)
	if err != nil || !bytes.Contains(raw, []byte(id.(string))) {
		t.Fatal("missing saved zone")
	}
	t.Run("locked", func(t *testing.T) {
		other, _, call := boardFixture(t)
		if err := os.WriteFile(other, bytes.Replace(raw, []byte("(zone (uuid"), []byte("(zone (locked yes) (uuid"), 1), 0600); err != nil {
			t.Fatal(err)
		}
		if call(0, nil, "inspect")["data"].(obj)["zonesEnabled"] != false {
			t.Fatal("locked zone editable")
		}
		call(5, obj{"baseRevision": 0, "operations": []obj{{"op": "deleteZone", "id": id}}}, "plan", "--input", "-")
	})
	if zonePython() == "" || exec.Command(zonePython(), "-I", "-c", "import pcbnew; assert pcbnew.GetBuildVersion().startswith('9.')").Run() != nil {
		t.Skip("KiCad 9 pcbnew unavailable")
	}
	run(0, nil, "refill", "--revision", "3")
	filled := func() bool { z := items()[0].(obj); return z["filled"] == true && len(z["fills"].([]any)) > 0 }
	if !filled() {
		t.Fatal("no filled polygons")
	}
	if doctor["fullDrc"] == true {
		run(0, nil, "drc", "--engine", "kicad")
		run(0, nil, "export", "--format", "gerber", "--output", target)
	}
	run(0, nil, "save", "--revision", "4")
	saved, err := os.ReadFile(board)
	if err != nil || !bytes.Contains(saved, []byte("(filled_polygon")) {
		t.Fatal("no saved polygons")
	}
	other, _, call := boardFixture(t)
	if err := os.WriteFile(other, saved, 0600); err != nil {
		t.Fatal(err)
	}
	if call(0, nil, "query", "--type", "zones")["data"].(obj)["items"].([]any)[0].(obj)["filled"] != true {
		t.Fatal("fill lost on reopen")
	}
	// Exercise the patch path on an imported zone alongside a new one.
	changed := obj{"op": "updateZone", "id": id, "priority": 1, "connection": "thermal", "clearance": "0.25mm"}
	back := obj{"op": "addZone", "layer": "B.Cu", "net": "1", "points": pts}
	mixed := call(0, obj{"baseRevision": 0, "operations": []obj{changed, back}}, "plan", "--input", "-")["data"].(obj)["plan"]
	call(0, mixed, "apply", "--input", "-")
	both := call(0, nil, "refill", "--revision", "1")["data"].(obj)
	if both["zones"] != 2.0 || both["changed"] != 2.0 {
		t.Fatal("incomplete two-layer refill")
	}
	call(0, nil, "save", "--revision", "2")
	readback := exec.Command(zonePython(), "-I", "-c", `
import pcbnew, sys
board=pcbnew.LoadBoard(sys.argv[1])
zones={z.GetLayer():z for z in board.Zones()}
assert set(zones)=={pcbnew.F_Cu,pcbnew.B_Cu}
assert all(z.GetNetname()=='GND' and z.GetFilledArea()>0 for z in zones.values())
assert zones[pcbnew.F_Cu].GetLocalClearance()==250000
`, other)
	if out, err := readback.CombinedOutput(); err != nil {
		t.Fatalf("KiCad readback: %s", out)
	}
	p = plan(0, 4, obj{"op": "addVia", "net": "2", "position": []string{"12mm", "7mm"}, "size": "0.7mm", "drill": "0.3mm"})
	apply(p)
	if filled() {
		t.Fatal("stale fill after adding via")
	}
	run(0, nil, "undo", "--transaction", p["transaction"].(string), "--revision", "5")
	if !filled() {
		t.Fatal("undo did not restore copper")
	}
	apply(plan(0, 6, obj{"op": "deleteZone", "id": id}))
	run(0, nil, "save", "--revision", "7")
	if len(items()) != 0 {
		t.Fatal("zone not deleted")
	}
	if raw, err := os.ReadFile(board); err != nil || !bytes.Equal(raw, original) {
		t.Fatal("board changed outside zone")
	}
}
