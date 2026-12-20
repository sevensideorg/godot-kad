package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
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
	write(board, append(original, '\n'))
	run(4, nil, "save", "--revision", "4")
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
