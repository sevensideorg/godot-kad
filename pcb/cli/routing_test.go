package main

import (
	"bytes"
	"os"
	"strconv"
	"strings"
	"testing"
)

func TestRouting(t *testing.T) {
	board, original, run := boardFixture(t)
	rev := 0
	plan := func(want int, ops ...obj) obj {
		t.Helper()
		result := run(want, obj{"baseRevision": rev, "operations": ops}, "plan", "--input", "-")
		if want != 0 {
			return nil
		}
		return result["data"].(obj)["plan"].(obj)
	}
	var history []string
	commit := func(p obj) {
		t.Helper()
		run(0, p, "diff", "--input", "-")
		run(0, p, "apply", "--input", "-")
		if run(0, p, "apply", "--input", "-")["data"].(obj)["duplicate"] != true {
			t.Fatal("retry duplicated copper")
		}
		rev++
		history = append(history, p["transaction"].(string))
	}
	fetch := func(kind string, id any) obj {
		t.Helper()
		items := run(0, nil, "query", "--type", kind, "--filter", id.(string))["data"].(obj)["items"].([]any)
		if len(items) == 0 {
			return nil
		}
		return items[0].(obj)
	}
	track := func(net, layer, x1, y1, x2, y2 string) obj {
		return obj{"op": "addTrack", "net": net, "layer": layer, "width": "0.25mm", "start": []string{x1, y1}, "end": []string{x2, y2}}
	}
	via := obj{"op": "addVia", "net": "2", "position": []string{"12mm", "7mm"}, "size": "0.7mm", "drill": "0.3mm"}
	top := track("2", "F.Cu", "6mm", "7mm", "12mm", "7mm")
	bottom := track("2", "B.Cu", "12mm", "7mm", "15mm", "10mm")
	cross := track("3", "F.Cu", "10mm", "6mm", "10mm", "8mm")
	plan(5, top, cross)
	plan(5, top, top)
	plan(0, top, track("3", "B.Cu", "10mm", "6mm", "10mm", "8mm"))
	plan(5, track("2", "F.Cu", "16.5mm", "10mm", "16.5mm", "11mm"))
	plan(5, track("2", "F.Cu", "1mm", "1mm", "1mm", "1mm"))
	plan(5, track("99", "F.Cu", "6mm", "7mm", "12mm", "7mm"))
	plan(5, track("2", "In1.Cu", "6mm", "7mm", "12mm", "7mm"))
	badVia := obj{"op": "addVia", "net": "2", "position": []string{"12mm", "7mm"}, "size": "0.3mm", "drill": "0.3mm"}
	plan(5, top, badVia)
	plan(2, obj{"op": "addVia", "size": "0.3mm", "drill": "0.1mm", "net": "2", "position": []string{"0", "1"}})
	p := plan(0, top, via, bottom)
	ops := p["operations"].([]any)
	a, b := ops[0].(obj)["id"], ops[1].(obj)["id"]
	if fetch("segments", a) != nil || fetch("vias", b) != nil {
		t.Fatal("plan changed state")
	}
	stale := plan(0, cross)
	commit(p)
	run(4, stale, "apply", "--input", "-")
	plan(5, cross)
	plan(5, obj{"op": "addVia", "net": "3", "size": "0.7mm", "drill": "0.3mm", "position": []string{"8mm", "7mm"}})
	plan(5, top)
	plan(5, obj{"op": "deleteVia", "id": a})
	plan(5, obj{"op": "updateTrack", "id": a, "width": "0mm"})
	plan(2, obj{"op": "updateVia", "id": b, "layer": "F.Cu"})
	plan(2, obj{"op": "deleteTrack", "id": a}, obj{"op": "deleteTrack", "id": a})
	if fetch("segments", a)["width"] != "250000" || fetch("vias", b)["drill"] != "300000" {
		t.Fatal("bad dimensions")
	}
	run(0, nil, "save", "--revision", "1")
	saved, _ := os.ReadFile(board)
	if !bytes.Contains(saved, []byte(a.(string))) || !bytes.Contains(saved, []byte(b.(string))) {
		t.Fatal("missing copper")
	}
	commit(plan(0, obj{"op": "updateTrack", "id": a, "width": "0.35mm", "start": []string{"5mm", "7mm"}}, obj{"op": "updateVia", "id": b, "size": "0.8mm", "drill": "0.4mm"}))
	if fetch("segments", a)["width"] != "350000" || fetch("vias", b)["drill"] != "400000" {
		t.Fatal("update lost")
	}
	commit(plan(0, obj{"op": "deleteTrack", "id": a}, obj{"op": "deleteVia", "id": b}))
	if fetch("segments", a) != nil || fetch("vias", b) != nil {
		t.Fatal("delete failed")
	}
	run(0, nil, "save", "--revision", "3")
	for i := len(history) - 1; i >= 0; i-- {
		run(0, nil, "undo", "--revision", strconv.Itoa(rev), "--transaction", history[i])
		rev++
	}
	run(0, nil, "save", "--revision", strconv.Itoa(rev))
	if restored, err := os.ReadFile(board); err != nil || !bytes.Equal(restored, original) {
		t.Fatal("failed to restore original bytes")
	}
	run(0, nil, "redo", "--revision", strconv.Itoa(rev), "--transaction", history[0])
	if fetch("segments", a)["width"] != "250000" || fetch("vias", b)["drill"] != "300000" {
		t.Fatal("incomplete group redo")
	}
}

func TestExistingCopper(t *testing.T) {
	board, original, run := boardFixture(t)
	raw := strings.Replace(string(original), "(segment (start", "(segment (locked yes) (start", 1)
	raw = strings.Replace(raw, "(via (at", "(via (locked yes) (at", 1)
	if err := os.WriteFile(board, []byte(raw), 0600); err != nil {
		t.Fatal(err)
	}
	data := run(0, nil, "inspect")["data"].(obj)
	lines, vias := data["segments"].([]any), data["vias"].([]any)
	for _, op := range []obj{{"op": "deleteTrack", "id": lines[0].(obj)["id"]}, {"op": "deleteVia", "id": vias[0].(obj)["id"]}} {
		run(5, obj{"operations": []obj{op}, "baseRevision": 0}, "plan", "--input", "-")
	}
	ops := []obj{{"op": "deleteTrack", "id": lines[1].(obj)["id"]}, {"op": "deleteVia", "id": vias[1].(obj)["id"]}, {"op": "updateTrack", "id": lines[2].(obj)["id"], "width": "0.15mm"}, {"op": "updateVia", "id": vias[2].(obj)["id"], "drill": "0.24mm"}}
	plan := run(0, obj{"baseRevision": 0, "operations": ops}, "plan", "--input", "-")["data"].(obj)["plan"].(obj)
	run(0, plan, "apply", "--input", "-")
	run(0, nil, "save", "--revision", "1")
	edited, _ := os.ReadFile(board)
	if bytes.Contains(edited, []byte(ops[0]["id"].(string))) || bytes.Contains(edited, []byte(ops[1]["id"].(string))) || !bytes.Contains(edited, []byte("(width 0.15)")) || !bytes.Contains(edited, []byte("(drill 0.24)")) {
		t.Fatal("existing copper edits missing")
	}
	run(0, nil, "undo", "--transaction", plan["transaction"].(string), "--revision", "1")
	run(0, nil, "save", "--revision", "2")
	restored, _ := os.ReadFile(board)
	if string(restored) != raw {
		t.Fatal("undo did not restore copper tokens")
	}
}
