package main

import (
	"bytes"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

func TestRouteAssist(t *testing.T) {
	_, _, run := boardFixture(t)
	leg := func(net, x, y, xx, yy string) obj {
		return obj{"op": "addTrack", "net": net, "layer": "F.Cu", "width": "0.25mm", "start": []string{x + "mm", y + "mm"}, "end": []string{xx + "mm", yy + "mm"}}
	}
	first := run(0, obj{"baseRevision": 0, "operations": []obj{leg("2", "6", "7", "14", "7")}}, "plan", "--input", "-")["data"].(obj)["plan"].(obj)
	run(0, first, "apply", "--input", "-")
	id := first["operations"].([]any)[0].(obj)["id"]
	request := obj{"baseRevision": 1, "routing": "avoid", "operations": []obj{leg("3", "10", "6", "10", "8")}}
	plan := func() obj { return run(0, request, "plan", "--input", "-")["data"].(obj)["plan"].(obj) }
	around := plan()["operations"].([]any)
	if len(around) != 3 || around[0].(obj)["op"] != "addTrack" {
		t.Fatal(around)
	}
	request["routing"] = "shove"
	p := plan()
	ops := p["operations"].([]any)
	if len(ops) != 4 || ops[0].(obj)["id"] != id || ops[0].(obj)["op"] != "updateTrack" || ops[2].(obj)["end"].([]any)[0] != "14000000nm" {
		t.Fatal(ops)
	}
	run(0, p, "apply", "--input", "-")
	run(0, nil, "undo", "--revision", "2", "--transaction", p["transaction"].(string))
	request["baseRevision"] = 3
	request["operations"] = []obj{leg("3", "10", "6", "10", "7")}
	request["routing"] = "avoid"
	run(5, request, "plan", "--input", "-")
	// A branch attached mid-span makes the original segment immovable.
	branch := run(0, obj{"baseRevision": 3, "operations": []obj{leg("2", "8", "7", "8", "5")}}, "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, branch, "apply", "--input", "-")
	request["routing"] = "shove"
	request["baseRevision"] = 4
	request["operations"] = []obj{leg("3", "10", "6", "10", "8")}
	for _, op := range plan()["operations"].([]any) {
		if op.(obj)["op"] != "addTrack" {
			t.Fatal("shove detached a branch", op)
		}
	}
}

func TestSTEPInterference(t *testing.T) {
	if os.Getenv("PCB_TEST_REVIEW") != "1" {
		t.Skip("requires CadQuery")
	}
	board, _, run := boardFixture(t)
	python := os.Getenv("PCB_REVIEW_PYTHON")
	if python == "" {
		python = "python"
	}
	// U1 and U2 are 18 mm apart in X, 8 mm in Y. U3 is on the reverse.
	cmd := exec.Command(python, "-I", "-c", `import cadquery as cq
cq.exporters.export(cq.Workplane("XY").box(20,10,1,centered=(True,True,False)),"part.step")`)
	cmd.Dir = filepath.Dir(board)
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("%v %s", err, out)
	}
	var ops []obj
	for _, ref := range []string{"U1", "U2", "U3"} {
		id := run(0, nil, "query", "--filter", ref)["data"].(obj)["items"].([]any)[0].(obj)["id"]
		ops = append(ops, obj{"op": "setModel", "id": id, "path": "part.step"})
	}
	apply := func(rev int, ops []obj) {
		p := run(0, obj{"baseRevision": rev, "operations": ops}, "plan", "--input", "-")["data"].(obj)["plan"]
		run(0, p, "apply", "--input", "-")
	}
	apply(0, ops)
	apply(1, []obj{{"op": "flip", "id": ops[2]["id"]}})
	result := run(0, nil, "models")["data"].(obj)
	collisions := result["collisions"].([]any)
	if len(result["meshes"].(obj)) != 3 || len(collisions) != 1 || math.Abs(collisions[0].(obj)["volume"].(float64)-4) > 1e-5 || len(result["issues"].([]any)) == 0 {
		t.Fatal(collisions, result["issues"])
	}
}

func TestDrawingAndModel(t *testing.T) {
	board, original, run := boardFixture(t)
	id := run(0, nil, "query", "--filter", "U1")["data"].(obj)["items"].([]any)[0].(obj)["id"]
	dim := obj{"op": "addSilk", "kind": "dimension", "position": []string{"0mm", "0mm"}, "end": []string{"30mm", "0mm"}, "width": "0.2mm", "offset": "-3mm", "layer": "Dwgs.User"}
	model := obj{"op": "setModel", "id": id, "path": "U1.step"}
	req := obj{"baseRevision": 0, "operations": []obj{dim, model}}
	p := run(0, req, "plan", "--input", "-")["data"].(obj)["plan"].(obj)
	run(0, p, "apply", "--input", "-")
	run(0, nil, "save", "--revision", "1")
	raw, _ := os.ReadFile(board)
	for _, part := range []string{"(type aligned)", "(height -3)", `(model "U1.step"`} {
		if !bytes.Contains(raw, []byte(part)) {
			t.Fatal(part)
		}
	}
	run(0, nil, "undo", "--revision", "1", "--transaction", p["transaction"].(string))
	run(0, nil, "save", "--revision", "2")
	if raw, _ = os.ReadFile(board); !bytes.Equal(raw, original) {
		t.Fatal("undo changed source")
	}
}
