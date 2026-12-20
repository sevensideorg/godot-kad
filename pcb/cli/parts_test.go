package main

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"
)

func TestParts(t *testing.T) {
	board, original, run := boardFixture(t)
	folder := filepath.Join(t.TempDir(), "試験.pretty")
	if err := os.Mkdir(folder, 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(folder, "R_0603.kicad_mod")
	raw, err := starter.ReadFile("starter/R_0603.kicad_mod")
	if err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(path, raw, 0600); err != nil {
		t.Fatal(err)
	}
	list := run(0, nil, "library", "--library-dir", folder, "--filter", "試験 r_0603")["data"].(obj)
	if list["total"] != 1.0 || list["items"].([]any)[0] != "試験:R_0603" {
		t.Fatal(list)
	}
	preview := run(0, nil, "library", "--library-dir", folder, "--package", "Starter:R_0603")["data"].(obj)
	if len(preview["footprint"].(obj)["pads"].([]any)) != 2 {
		t.Fatal("starter preview")
	}
	find := func(ref string) obj {
		t.Helper()
		items := run(0, nil, "query", "--filter", ref)["data"].(obj)["items"].([]any)
		for _, item := range items {
			if item.(obj)["ref"] == ref {
				return item.(obj)
			}
		}
		return nil
	}
	plan := func(want, rev int, ops ...obj) obj {
		t.Helper()
		result := run(want, obj{"baseRevision": rev, "operations": ops}, "plan", "--library-dir", folder, "--input", "-")
		if want != 0 {
			return nil
		}
		return result["data"].(obj)["plan"].(obj)
	}
	add := obj{"op": "addFootprint", "package": "試験:R_0603", "ref": "R40", "value": "47k", "position": []string{"10mm", "5mm"}}
	source := find("U1")
	clone := obj{"op": "duplicateFootprint", "source": source["id"], "ref": "U9", "position": []string{"20mm", "30mm"}}
	remove := func(id any) obj { return obj{"op": "deleteFootprint", "id": id} }
	plan(5, 0, add, remove(find("J1")["id"]))
	plan(5, 0, add, add)
	clone["ref"] = "u1"
	plan(5, 0, clone)
	clone["ref"] = "U9"
	p := plan(0, 0, add, clone)
	if err = os.WriteFile(path, []byte("(footprint broken)"), 0600); err != nil {
		t.Fatal(err)
	}
	run(5, nil, "library", "--library-dir", folder, "--package", "試験:R_0603")
	run(0, p, "diff", "--input", "-")
	run(0, p, "apply", "--input", "-")
	part, copyPart := find("R40"), find("U9")
	if part["value"] != "47k" || copyPart["id"] == source["id"] || copyPart["value"] != source["value"] {
		t.Fatal("wrong new footprint")
	}
	for _, pad := range copyPart["pads"].([]any) {
		if pad.(obj)["net"] != "" {
			t.Fatal("inherited pad net")
		}
	}
	if data, err := os.ReadFile(board); err != nil || !bytes.Equal(original, data) {
		t.Fatal("apply wrote disk")
	}
	turn := plan(0, 1, obj{"op": "rotate", "id": part["id"], "degrees": "90"})
	run(0, turn, "apply", "--input", "-")
	run(0, nil, "save", "--revision", "2")
	saved, err := os.ReadFile(board)
	if err != nil || !bytes.Contains(saved, []byte("試験:R_0603")) {
		t.Fatal("lost library identifier")
	}
	del := plan(0, 2, remove(part["id"]), remove(source["id"]))
	run(0, del, "apply", "--input", "-")
	if find("R40") != nil || find("U1") != nil || find("U9") == nil {
		t.Fatal("delete targets")
	}
	run(0, nil, "save", "--revision", "3")
	run(0, nil, "undo", "--revision", "3", "--transaction", del["transaction"].(string))
	run(0, nil, "save", "--revision", "4")
	if data, err := os.ReadFile(board); err != nil || !bytes.Equal(saved, data) {
		t.Fatal("undo did not restore poses and IDs")
	}
	run(0, nil, "redo", "--revision", "4", "--transaction", del["transaction"].(string))
	if find("R40") != nil {
		t.Fatal("redo delete")
	}
	other, _, second := boardFixture(t)
	if err = os.WriteFile(other, saved, 0600); err != nil {
		t.Fatal(err)
	}
	rows := second(0, nil, "query", "--filter", "R40")["data"].(obj)["items"].([]any)
	if len(rows) != 1 || rows[0].(obj)["id"] != part["id"] || rows[0].(obj)["angle"] != "90" {
		t.Fatal("reopen rotated addition")
	}
}
