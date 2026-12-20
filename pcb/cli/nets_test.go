package main

import (
	"bytes"
	"os"
	"testing"
)

func TestNetEditing(t *testing.T) {
	board, original, run := boardFixture(t)
	plan := func(want, revision int, operations ...obj) obj {
		t.Helper()
		reply := run(want, obj{"baseRevision": revision, "operations": operations}, "plan", "--input", "-")
		if want != 0 {
			return nil
		}
		return reply["data"].(obj)["plan"].(obj)
	}
	apply := func(p obj) {
		t.Helper()
		run(0, p, "diff", "--input", "-")
		run(0, p, "apply", "--input", "-")
	}
	query := func(kind, filter string) []any {
		return run(0, nil, "query", "--type", kind, "--filter", filter)["data"].(obj)["items"].([]any)
	}
	pad := query("pads", "U1.1")[0].(obj)
	if pad["name"] != "GND" || pad["netEditable"] != true || query("nets", "GND")[0].(obj)["usage"].(obj)["pads"] != 43.0 {
		t.Fatal("pad or net lookup")
	}
	assign := func(code string) obj { return obj{"op": "assignPadNet", "id": pad["id"], "net": code} }
	add := obj{"op": "addNet", "name": "LED_CTRL"}
	remove := obj{"op": "deleteNet", "id": "5"}
	rename := obj{"op": "renameNet", "id": "1", "name": "電源_GND"}
	for _, bad := range []obj{
		{"op": "renameNet", "id": "1", "name": "SDA"},
		{"op": "addNet", "name": " "},
		{"op": "addNet", "name": "bad\nname"},
		{"op": "addNet", "name": "other", "id": "1"},
		{"op": "renameNet", "id": "0", "name": "zero"},
		{"op": "deleteNet", "id": "1"},
		{"op": "assignPadNet", "id": pad["footprint"], "net": "1"},
		assign("99"),
	} {
		plan(5, 0, bad)
	}
	plan(2, 0, assign("2"), assign("3"))
	p := plan(0, 0, add, rename, assign("5"))
	if p["operations"].([]any)[0].(obj)["id"] != "5" {
		t.Fatal("plan must record assigned code")
	}
	apply(p)
	plan(5, 1, remove)
	run(4, p, "diff", "--input", "-")
	if data, err := os.ReadFile(board); err != nil || !bytes.Equal(data, original) {
		t.Fatal("implicit save")
	}
	run(0, nil, "save", "--revision", "1")
	saved, err := os.ReadFile(board)
	if err != nil || bytes.Contains(saved, []byte(`"GND"`)) || bytes.Count(saved, []byte(`(net 1 "電源_GND")`)) != 43 || bytes.Count(saved, []byte(`(net 5 "LED_CTRL")`)) != 2 {
		t.Fatal("pad and net names on disk")
	}
	other, _, reopen := boardFixture(t)
	if err = os.WriteFile(other, saved, 0600); err != nil {
		t.Fatal(err)
	}
	rows := reopen(0, nil, "query", "--type", "pads", "--filter", "LED_CTRL")["data"].(obj)["items"].([]any)
	if len(rows) != 1 || rows[0].(obj)["id"] != pad["id"] {
		t.Fatal("reopen lost pad identity")
	}
	del := plan(0, 1, remove, assign(""))
	apply(del)
	if len(query("nets", "LED_CTRL")) != 0 || query("pads", "U1.1")[0].(obj)["net"] != "" {
		t.Fatal("detach and delete")
	}
	run(0, nil, "save", "--revision", "2")
	run(0, nil, "undo", "--revision", "2", "--transaction", del["transaction"].(string))
	run(0, nil, "save", "--revision", "3")
	if data, err := os.ReadFile(board); err != nil || !bytes.Equal(saved, data) {
		t.Fatal("undo changed bytes")
	}
	run(0, nil, "undo", "--revision", "3", "--transaction", p["transaction"].(string))
	run(0, nil, "save", "--revision", "4")
	if data, err := os.ReadFile(board); err != nil || !bytes.Equal(original, data) {
		t.Fatal("original lost")
	}
	run(0, nil, "redo", "--revision", "4", "--transaction", p["transaction"].(string))
	apply(plan(0, 5, obj{"op": "deleteFootprint", "id": pad["footprint"]}))
	apply(plan(0, 6, remove))
	run(0, nil, "save", "--revision", "7")
	if len(query("pads", "LED_CTRL")) != 0 {
		t.Fatal("orphaned assignment")
	}
}

func TestNetZoneAndCopper(t *testing.T) {
	board, original, run := boardFixture(t)
	zone := `
  (net 5 "SHIELD")
  (zone (net 5) (net_name "SHIELD") (layer "F.Cu") (uuid "bba4a60a-6574-4e85-a2b7-26919a898c47")
   (connect_pads yes (clearance 0.4)) (min_thickness 0.2)
   (fill yes (thermal_gap 0.3) (thermal_bridge_width 0.35))
   (polygon (pts (xy 1 1) (xy 29 1) (xy 29 22) (xy 1 22)))
   (filled_polygon (layer "F.Cu") (pts (xy 1 1) (xy 20 1) (xy 20 20) (xy 1 20))))`
	if err := os.WriteFile(board, bytes.Replace(original, []byte(`(net 4 "SCL")`), []byte(`(net 4 "SCL")`+zone), 1), 0600); err != nil {
		t.Fatal(err)
	}
	edit := func(want, rev int, ops ...obj) {
		t.Helper()
		r := run(want, obj{"baseRevision": rev, "operations": ops}, "plan", "--input", "-")
		if want == 0 {
			run(0, r["data"].(obj)["plan"], "apply", "--input", "-")
		}
	}
	del := func(code string) obj { return obj{"op": "deleteNet", "id": code} }
	edit(5, 0, del("5"))
	edit(0, 0, obj{"op": "renameNet", "id": "5", "name": "SHIELD_A"}, obj{"op": "addNet", "name": "PWR"})
	run(0, nil, "save", "--revision", "1")
	data, err := os.ReadFile(board)
	if err != nil || !bytes.Contains(data, []byte(`(net_name "SHIELD_A")`)) {
		t.Fatal("zone name not updated")
	}
	pad := run(0, nil, "query", "--type", "pads", "--filter", "U1.1")["data"].(obj)["items"].([]any)[0].(obj)
	edit(0, 1, obj{"op": "assignPadNet", "id": pad["id"], "net": "5"})
	if run(0, nil, "inspect")["data"].(obj)["zoneFillRequired"] != true {
		t.Fatal("stale zone fill")
	}
	edit(0, 2, obj{"op": "addVia", "net": "6", "position": []string{"3mm", "3mm"}, "size": "0.7mm", "drill": "0.3mm"})
	edit(5, 3, del("6"))
	run(0, nil, "save", "--revision", "3")
	if os.Getenv("PCB_TEST_REFILL") == "1" {
		run(0, nil, "refill", "--revision", "3")
		if run(0, nil, "inspect")["data"].(obj)["zoneFillRequired"] != false {
			t.Fatal("zone refill pending")
		}
	}
}
