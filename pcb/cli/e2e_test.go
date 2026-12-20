package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

// Set PCB_CLI to the executable under test, with its sibling C++ core.
func TestBoardWorkflow(t *testing.T) {
	exe := os.Getenv("PCB_CLI")
	if exe == "" {
		t.Skip("set PCB_CLI for cross-process tests")
	}
	dir := t.TempDir()
	original, err := os.ReadFile("../tests/fixtures/orbit.kicad_pcb")
	if err != nil {
		t.Fatal(err)
	}
	board := filepath.Join(dir, "実装 試験.kicad_pcb")
	write := func(path string, b []byte) {
		t.Helper()
		if err := os.WriteFile(path, b, 0600); err != nil {
			t.Fatal(err)
		}
	}
	write(board, original)
	run := func(want int, stdin any, args ...string) obj {
		t.Helper()
		cmd := exec.Command(exe, append(args, "--board", board, "--non-interactive", "--json")...)
		if stdin != nil {
			in, _ := json.Marshal(stdin)
			cmd.Stdin = bytes.NewReader(in)
		}
		var stderr bytes.Buffer
		cmd.Stderr = &stderr
		out, err := cmd.Output()
		var v obj
		if json.Unmarshal(out, &v) != nil || cmd.ProcessState.ExitCode() != want || v["ok"] != (want == 0) || v["apiVersion"] != "1" {
			t.Fatalf("%v: expected %d got %v %.400s %s", args, want, err, out, stderr.String())
		}
		return v
	}
	run(2, nil, "query", "--bad-argument")
	run(2, nil, "apply")
	run(124, nil, "inspect", "--timeout", "1ns")
	run(0, nil, "schema")
	run(0, nil, "doctor")
	run(0, nil, "save", "--revision", "0")
	query := func(ref string) obj {
		t.Helper()
		rows := run(0, nil, "query", "--filter", ref, "--limit", "1")["data"].(obj)["items"].([]any)
		return rows[0].(obj)
	}
	part := query("U1")
	if part["position"].([]any)[0] != "36000000" || part["pads"].([]any)[0].(obj)["net"] != "1" {
		t.Fatal(part)
	}
	op := func(id any, x string) obj { return obj{"op": "move", "id": id, "x": x, "y": "20mm"} }
	payload := func(ops ...obj) obj { return obj{"baseRevision": 0, "operations": ops} }
	first := op(part["id"], "37.000001mm")
	run(5, payload(first, op(query("J1")["id"], "2mm")), "plan", "--input", "-")
	for _, bad := range []string{"0.0000001mm", "9999999999999999999999999nm", "3", "0.9.1mm"} {
		run(2, payload(op(part["id"], bad)), "plan", "--input", "-")
	}
	if query("U1")["position"].([]any)[0] != "36000000" {
		t.Fatal("partial change")
	}
	plan := run(0, payload(first), "plan", "--input", "-", "--output", filepath.Join(dir, "plan.json"))["data"].(obj)["plan"].(obj)
	stale := run(0, payload(first), "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, plan, "diff", "--input", "-")
	tx := plan["transaction"].(string)
	if run(0, plan, "apply", "--input", "-")["revision"] != float64(1) {
		t.Fatal("bad revision")
	}
	if run(0, plan, "apply", "--input", "-")["data"].(obj)["duplicate"] != true {
		t.Fatal("retry")
	}
	run(4, stale, "apply", "--input", "-")
	run(4, nil, "undo", "--revision", "1", "--transaction", "wrong")
	run(4, nil, "save", "--revision", "0")
	run(0, nil, "save", "--revision", "1")
	changed, _ := os.ReadFile(board)
	expected := strings.Replace(string(original), "(at 36 20)", "(at 37.000001 20)", 1)
	if string(changed) != expected {
		t.Fatal("unintended bytes changed")
	}
	if tool, err := exec.LookPath("kicad-cli"); err == nil {
		if output, err := exec.Command(tool, "pcb", "drc", "--format", "json", "-o", filepath.Join(dir, "drc.json"), board).CombinedOutput(); err != nil {
			t.Fatal(string(output))
		}
	}
	run(0, nil, "undo", "--revision", "1", "--transaction", tx)
	run(0, nil, "redo", "--revision", "2", "--transaction", tx)
	run(0, nil, "undo", "--revision", "3", "--transaction", tx)
	run(0, nil, "save", "--revision", "4")
	restored, _ := os.ReadFile(board)
	if !bytes.Equal(restored, original) {
		t.Fatal("undo did not restore exact source")
	}
	// Try to rotate a group containing a locked connector. The unlocked
	// part must remain unchanged even if it was evaluated first.
	u1, u2, j1 := part["id"], query("U2")["id"], query("J1")["id"]
	rotate := func(id any) obj { return obj{"op": "rotate", "id": id, "pivotId": u1, "degrees": "90"} }
	batch := func(rev int, ops ...obj) obj { return obj{"baseRevision": rev, "operations": ops} }
	commit := func(rev int, ops ...obj) string {
		t.Helper()
		p := run(0, batch(rev, ops...), "plan", "--input", "-")["data"].(obj)["plan"].(obj)
		run(0, p, "apply", "--input", "-")
		return p["transaction"].(string)
	}
	run(5, batch(4, rotate(u2), rotate(j1)), "plan", "--input", "-")
	run(2, batch(4, rotate(u2), rotate(u2)), "plan", "--input", "-")
	for _, bad := range []string{"0.0000001", "NaN", "90mm", "1e3", "--1"} {
		run(2, batch(4, obj{"op": "rotate", "id": u2, "degrees": bad}), "plan", "--input", "-")
	}
	run(2, batch(4, obj{"op": "rotate", "id": u2, "pivotId": u1, "degrees": "45"}), "plan", "--input", "-")
	turn := commit(4, rotate(u2), rotate(u1))
	after := query("U2")
	pos := after["position"].([]any)
	if pos[0] != "28000000" || pos[1] != "38000000" || after["angle"] != "90" || after["pads"].([]any)[0].(obj)["angle"] != "90" {
		t.Fatal("rotation did not use a shared pivot and absolute pad angle")
	}
	run(0, nil, "undo", "--transaction", turn, "--revision", "5")
	if query("U1")["angle"] != "0" || query("U2")["angle"] != "0" {
		t.Fatal("partial undo")
	}
	run(0, nil, "redo", "--transaction", turn, "--revision", "6")
	flip := commit(7, obj{"op": "flip", "id": u2, "pivotId": u1}, obj{"op": "flip", "id": u1, "pivotId": u1})
	after = query("U2")
	pad := after["pads"].([]any)[0].(obj)
	if after["layer"] != "B.Cu" || after["position"].([]any)[0] != "44000000" || pad["layers"].([]any)[0] != "B.Cu" || pad["local"].([]any)[1] != "1000000" || pad["net"] != "1" {
		t.Fatal("side, layer, net or local geometry")
	}
	lock := commit(8, obj{"op": "lock", "id": u1}, obj{"op": "lock", "id": u2})
	run(5, batch(9, obj{"op": "flip", "id": u1}), "plan", "--input", "-")
	run(5, batch(9, rotate(u2)), "plan", "--input", "-")
	run(5, batch(9, first), "plan", "--input", "-")
	run(0, nil, "save", "--revision", "9")
	saved, _ := os.ReadFile(board)
	if !bytes.Contains(saved, []byte("(justify mirror)")) || !bytes.Contains(saved, []byte("B.Paste")) {
		t.Fatal("missing mirror")
	}
	for i, target := range []string{lock, flip, turn} {
		run(0, nil, "undo", "--transaction", target, "--revision", strconv.Itoa(9+i))
	}
	run(0, nil, "save", "--revision", "12")
	if restored, _ := os.ReadFile(board); !bytes.Equal(restored, original) {
		t.Fatal("group undo did not restore source bytes")
	}
	commit(12, obj{"op": "unlock", "id": j1})
	commit(13, obj{"op": "move", "id": j1, "dx": "1nm", "dy": "-1nm"}, obj{"op": "rotate", "id": u2, "angle": "-0.000001"})
	if query("U2")["angle"] != "359.999999" || query("J1")["movable"] != true {
		t.Fatal("absolute rotation or unlock")
	}
	run(0, nil, "save", "--revision", "14")

	write(board, append(original, '\n'))
	run(4, nil, "save", "--revision", "14")
}

// Run the core directly in an isolated state directory. Each request gets a
// fresh process so passing this test cannot rely on in-memory session state.
func TestCheckpoint(t *testing.T) {
	cli := os.Getenv("PCB_CLI")
	if cli == "" {
		t.Skip("set PCB_CLI")
	}
	exe := filepath.Join(filepath.Dir(cli), "pcb-core"+filepath.Ext(cli))
	dir := t.TempDir()
	board := filepath.Join(dir, "checkpoint.kicad_pcb")
	b, err := os.ReadFile("../tests/fixtures/orbit.kicad_pcb")
	if err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(board, b, 0600); err != nil {
		t.Fatal(err)
	}
	key := strings.Repeat("6", 64)
	request := func(req obj, want int) obj {
		t.Helper()
		req["board"] = board
		req["session"] = key
		req["apiVersion"] = "1"
		cmd := exec.Command(exe)
		cmd.Dir = dir
		frame, _ := json.Marshal(req)
		cmd.Stdin = bytes.NewReader(append(frame, '\n'))
		data, err := cmd.Output()
		var result obj
		if err != nil || json.Unmarshal(data, &result) != nil || codeOf(result) != want {
			t.Fatalf("checkpoint: %v %.300s", err, data)
		}
		return result
	}
	parts := request(obj{"command": "inspect"}, 0)["data"].(obj)["footprints"].([]any)
	move := obj{"op": "move", "id": parts[0].(obj)["id"], "x": "37mm", "y": "20mm"}
	invalid := obj{"op": "move", "id": "missing", "x": "18mm", "y": "20mm"}
	plan := obj{"boardId": key, "baseRevision": 0, "transaction": "test", "operations": []obj{move, invalid}}
	request(obj{"command": "apply", "plan": plan}, 5)
	if _, err := os.Stat(filepath.Join(dir, key+".json")); !os.IsNotExist(err) {
		t.Fatal("failed transaction persisted")
	}
	plan["operations"] = []obj{move}
	request(obj{"command": "apply", "plan": plan}, 0)
	// Recreate the 0.1 persisted shape and require recovery in a new process.
	statePath := filepath.Join(dir, key+".json")
	raw, err := os.ReadFile(statePath)
	var old obj
	if err != nil || json.Unmarshal(raw, &old) != nil {
		t.Fatal("bad checkpoint")
	}
	for _, field := range []string{"placements", "saved"} {
		m := old[field].(obj)
		for id, p := range m {
			m[id] = p.(obj)["position"]
		}
	}
	old["positions"] = old["placements"]
	delete(old, "placements")
	change := old["history"].([]any)[0].(obj)["changes"].([]any)[0].(obj)
	for _, field := range []string{"beforePose", "afterPose", "op"} {
		delete(change, field)
	}
	raw, err = json.Marshal(old)
	if err != nil || os.WriteFile(statePath, raw, 0600) != nil {
		t.Fatal("legacy checkpoint")
	}

	recovered := request(obj{"command": "inspect"}, 0)
	if recovered["revision"] != float64(1) || recovered["data"].(obj)["dirty"] != true {
		t.Fatal("missing pending edit")
	}
	request(obj{"command": "save", "revision": 1}, 0)
	request(obj{"command": "undo", "revision": 1, "transaction": "test"}, 0)
	request(obj{"command": "save", "revision": 2}, 0)
	restored, err := os.ReadFile(board)
	if err != nil || !bytes.Equal(restored, b) {
		t.Fatal("reopened undo does not preserve bytes")
	}
}
