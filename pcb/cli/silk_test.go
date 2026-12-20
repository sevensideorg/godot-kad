package main

import (
	"bytes"
	"os"
	"testing"
)

func TestSilk(t *testing.T) {
	board, original, run := boardFixture(t)
	plan := func(want, rev int, ops ...obj) obj {
		t.Helper()
		res := run(want, obj{"baseRevision": rev, "operations": ops}, "plan", "--input", "-")
		if want != 0 {
			return nil
		}
		return res["data"].(obj)["plan"].(obj)
	}
	point := func(x, y string) []string { return []string{x + "mm", y + "mm"} }
	u1 := run(0, nil, "query", "--filter", "U1")["data"].(obj)["items"].([]any)[0].(obj)
	move := obj{"op": "moveReference", "id": u1["id"], "local": point("1.125", "-7")}
	label := obj{"op": "addSilk", "layer": "F.SilkS", "kind": "text", "text": "試作 \"A\"", "height": "1.5mm", "width": "0.2mm", "position": point("14", "5")}
	rect := obj{"op": "addSilk", "layer": "B.SilkS", "kind": "rect", "position": point("9", "5"), "end": point("10", "6"), "width": "0.1mm"}
	poly := obj{"op": "addSilk", "layer": "F.SilkS", "kind": "poly", "width": "0.1mm", "points": [][]string{point("1", "1"), point("3", "3"), point("1", "3"), point("3", "1")}}
	plan(5, 0, poly)
	rect["layer"] = "F.Cu"
	plan(2, 0, rect)
	rect["layer"] = "B.SilkS"
	label["text"] = "bad\nlabel"
	plan(2, 0, label)
	label["text"] = "試作 \"A\""
	line := obj{"op": "addSilk", "layer": "F.SilkS", "kind": "line", "position": point("4", "7"), "end": point("15", "7"), "width": "0.1mm"}
	p := plan(0, 0, label, rect, line, move)
	diff := run(0, p, "diff", "--input", "-")["data"].(obj)
	changes := diff["changes"].([]any)
	id := changes[0].(obj)["id"]
	if changes[3].(obj)["afterLocal"].([]any)[0] != "1125000" {
		t.Fatal("missing local preview")
	}
	run(0, p, "apply", "--input", "-")
	checkDisk := func(expected []byte) {
		t.Helper()
		if file, err := os.ReadFile(board); err != nil || !bytes.Equal(file, expected) {
			t.Fatal("unexpected file changes")
		}
	}
	checkDisk(original)
	run(0, nil, "save", "--revision", "1")
	first, _ := os.ReadFile(board)
	if !bytes.Contains(first, []byte("B.SilkS")) || !bytes.Contains(first, []byte("(at 1.125 -7)")) {
		t.Fatal("missing layer or reference")
	}
	locked := run(0, nil, "query", "--filter", "J1")["data"].(obj)["items"].([]any)[0].(obj)
	plan(5, 1, obj{"op": "moveReference", "id": locked["id"], "local": point("2", "3")})
	plan(5, 1, obj{"op": "updateSilk", "id": changes[2].(obj)["id"], "end": point("4", "7")})
	update := obj{"op": "updateSilk", "id": id, "angle": "-90", "layer": "B.SilkS", "text": "REV-B"}
	edit := plan(0, 1, update, obj{"op": "deleteSilk", "id": changes[1].(obj)["id"]}, obj{"op": "flip", "id": u1["id"]})
	run(0, edit, "apply", "--input", "-")
	run(0, nil, "save", "--revision", "2")
	saved, _ := os.ReadFile(board)
	if !bytes.Contains(saved, []byte("(justify mirror)")) || !bytes.Contains(saved, []byte("(at 1.125 7")) {
		t.Fatal("mirror")
	}
	path, _, reopen := boardFixture(t)
	if err := os.WriteFile(path, saved, 0600); err != nil {
		t.Fatal(err)
	}
	result := reopen(0, nil, "query", "--type", "silk", "--filter", "REV-B")["data"].(obj)["items"].([]any)
	if len(result) != 1 || result[0].(obj)["angle"] != "270" || result[0].(obj)["id"] != id {
		t.Fatal(result)
	}
	del := plan(0, 2, obj{"op": "deleteFootprint", "id": u1["id"]})
	run(0, del, "apply", "--input", "-")
	run(0, nil, "undo", "--revision", "3", "--transaction", del["transaction"].(string))
	run(0, nil, "save", "--revision", "4")
	checkDisk(saved)
	run(0, nil, "undo", "--revision", "4", "--transaction", edit["transaction"].(string))
	run(0, nil, "save", "--revision", "5")
	checkDisk(first)
	run(0, nil, "undo", "--revision", "5", "--transaction", p["transaction"].(string))
	run(0, nil, "save", "--revision", "6")
	checkDisk(original)
	run(0, nil, "redo", "--revision", "6", "--transaction", p["transaction"].(string))
	run(0, nil, "save", "--revision", "7")
	checkDisk(first)
	turn := plan(0, 7, obj{"op": "rotate", "id": u1["id"], "degrees": "90"})
	run(0, turn, "apply", "--input", "-")
	run(0, nil, "save", "--revision", "8")
	ref := run(0, nil, "query", "--filter", "U1")["data"].(obj)["items"].([]any)[0].(obj)["reference"].(obj)
	if ref["angle"] != "90" || ref["local"].([]any)[0] != "1125000" {
		t.Fatal(ref)
	}
}

func TestSilkProtection(t *testing.T) {
	const id = "007a705e-7f13-4762-bebe-f69cd00510c2"
	for _, test := range []struct{ name, fields, extra string }{
		{"locked", "(locked yes)", ""},
		{"unsupported", "(knockout yes)", ""},
		{"grouped", "", "(group \"mark\" (uuid \"62e4b7b8-f537-4e58-9152-477b217ea3db\") (members \"" + id + "\"))"},
	} {
		t.Run(test.name, func(t *testing.T) {
			board, orig, run := boardFixture(t)
			text := "(gr_text \"KEEP\" (at 1 3) (layer \"F.SilkS\") (uuid \"" + id + "\") (effects (font (size 1 1) (thickness 0.18))) " + test.fields + ")"
			raw := append(orig[:bytes.LastIndexByte(orig, ')')], []byte(text+test.extra+")\n")...)
			if err := os.WriteFile(board, raw, 0600); err != nil {
				t.Fatal(err)
			}
			result := run(0, nil, "query", "--type", "silk")["data"].(obj)["items"].([]any)
			if len(result) != 1 || result[0].(obj)["editable"] != false {
				t.Fatal(result)
			}
			run(5, obj{"baseRevision": 0, "operations": []obj{{"op": "deleteSilk", "id": id}}}, "plan", "--input", "-")
			add := obj{"op": "addSilk", "kind": "text", "layer": "F.SilkS", "height": "1mm", "text": "OK", "width": "0.1mm", "position": []string{"2mm", "2mm"}}
			ops := obj{"baseRevision": 0, "operations": []obj{add}}
			if test.name == "grouped" {
				run(5, ops, "plan", "--input", "-")
				return
			}
			p := run(0, ops, "plan", "--input", "-")["data"].(obj)["plan"]
			run(0, p, "apply", "--input", "-")
			run(0, nil, "save", "--revision", "1")
			if saved, err := os.ReadFile(board); err != nil || !bytes.Contains(saved, []byte(text)) {
				t.Fatal("read-only marking changed")
			}
		})
	}
}
