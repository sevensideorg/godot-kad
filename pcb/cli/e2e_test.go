package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

// Set PCB_CLI to the executable under test, with its sibling C++ core.
func boardFixture(t *testing.T) (string, []byte, func(int, any, ...string) obj) {
	t.Helper()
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
	run := func(want int, stdin any, args ...string) obj { return runFixtureCLI(t, board, want, stdin, args...) }
	return board, original, run
}

func runFixtureCLI(t *testing.T, board string, want int, stdin any, args ...string) obj {
	t.Helper()
	if board != "" {
		args = append(args, "--board", board)
	}
	cmd := exec.Command(os.Getenv("PCB_CLI"), append(args, "--non-interactive", "--json")...)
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

func TestBoardWorkflow(t *testing.T) {
	board, original, run := boardFixture(t)
	dir := filepath.Dir(board)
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

	if err := os.WriteFile(board, append(original, '\n'), 0600); err != nil {
		t.Fatal(err)
	}
	run(4, nil, "save", "--revision", "14")
}

// Run the core directly in an isolated state directory. Each request gets a
// fresh process so passing this test cannot rely on in-memory session state.
func isolatedCore(t *testing.T, b []byte) (string, string, func(obj, int) obj) {
	cli := os.Getenv("PCB_CLI")
	if cli == "" {
		t.Skip("set PCB_CLI")
	}
	exe := filepath.Join(filepath.Dir(cli), "pcb-core"+filepath.Ext(cli))
	dir := t.TempDir()
	board := filepath.Join(dir, "checkpoint.kicad_pcb")
	if err := os.WriteFile(board, b, 0600); err != nil {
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
		in, err := cmd.StdinPipe()
		if err != nil {
			t.Fatal(err)
		}
		out, err := cmd.StdoutPipe()
		if err != nil {
			t.Fatal(err)
		}
		if err = cmd.Start(); err != nil {
			t.Fatal(err)
		}
		defer in.Close()
		// Deliberately terminate after the acknowledgement, before a clean EOF.
		defer func() { cmd.Process.Kill(); cmd.Wait() }()
		if err = json.NewEncoder(in).Encode(req); err != nil {
			t.Fatal(err)
		}
		var result obj
		if err = json.NewDecoder(out).Decode(&result); err != nil || codeOf(result) != want {
			t.Fatalf("checkpoint: %v %v", err, result["errors"])
		}
		return result
	}
	return board, key, request
}

func TestCheckpoint(t *testing.T) {
	b, err := os.ReadFile("../tests/fixtures/orbit.kicad_pcb")
	if err != nil {
		t.Fatal(err)
	}
	board, key, request := isolatedCore(t, b)
	dir := filepath.Dir(board)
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
	delete(old, "copper")
	delete(old, "savedCopper")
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
	// Each request starts a new core. A mixed transaction must survive save and restart as one unit.
	plan["transaction"], plan["baseRevision"] = "mixed", 2
	plan["operations"] = []obj{move,
		{"op": "addVia", "id": "b4210d81-9c02-43d0-8e90-3719a4fa2af0", "net": "2", "position": []string{"12mm", "7mm"}, "size": "0.7mm", "drill": "0.3mm"},
		{"op": "addTrack", "id": "b4210d81-9c02-43d0-8e90-3719a4fa2af1", "net": "2", "layer": "F.Cu", "start": []string{"6mm", "7mm"}, "end": []string{"12mm", "7mm"}, "width": "0.25mm"},
	}
	request(obj{"command": "apply", "plan": plan}, 0)
	request(obj{"command": "save", "revision": 3}, 0)
	data := request(obj{"command": "inspect"}, 0)["data"].(obj)
	if data["dirty"] != false || len(data["segments"].([]any)) != 145 || len(data["vias"].([]any)) != 17 {
		t.Fatal("saved copper missing after restart")
	}
	request(obj{"command": "undo", "revision": 3, "transaction": "mixed"}, 0)
	request(obj{"command": "save", "revision": 4}, 0)
	restored, err = os.ReadFile(board)
	if err != nil || !bytes.Equal(restored, b) {
		t.Fatal("mixed undo did not restore original bytes")
	}
}

func TestRecovery(t *testing.T) {
	board, original, run := boardFixture(t)
	fp := run(0, nil, "inspect")["data"].(obj)["footprints"].([]any)[0].(obj)
	plan := run(0, obj{"baseRevision": 0, "operations": []obj{{"op": "move", "id": fp["id"], "x": "37mm", "y": "20mm"}}}, "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, plan, "apply", "--input", "-")
	external := append(bytes.Clone(original), '\n')
	writeFixture(t, board, external)
	run(4, nil, "save", "--revision", "1")
	copy := board + ".copy.kicad_pcb"
	run(0, nil, "recover", "--output", copy)
	run(4, nil, "recover", "--previous", "--output", copy)
	if b, _ := os.ReadFile(copy); !bytes.Contains(b, []byte("(at 37 20)")) {
		t.Fatal("pending move missing")
	}
	if b, _ := os.ReadFile(board); !bytes.Equal(b, external) {
		t.Fatal("recovery overwrote external edit")
	}
	run(0, nil, "recover", "--previous", "--output", copy+".prior.kicad_pcb")
	if b, _ := os.ReadFile(copy + ".prior.kicad_pcb"); !bytes.Equal(b, original) {
		t.Fatal("incorrect previous generation")
	}

	isolated, key, request := isolatedCore(t, original)
	plan.(obj)["boardId"] = key
	request(obj{"command": "apply", "plan": plan}, 0)
	request(obj{"command": "save", "revision": 1}, 0)
	writeFixture(t, filepath.Join(filepath.Dir(isolated), key+".json"), []byte("{"))
	request(obj{"command": "inspect"}, 3)
	got := request(obj{"command": "recover", "previous": true}, 0)
	if got["revision"] != 1.0 || !strings.Contains(got["data"].(obj)["source"].(string), "(at 37 20)") {
		t.Fatal("corrupt checkpoint fallback")
	}
}

func TestLargeBoard(t *testing.T) {
	if os.Getenv("PCB_TEST_LARGE") != "1" {
		t.Skip("set PCB_TEST_LARGE=1 for release checks")
	}
	var b bytes.Buffer
	b.WriteString(`(kicad_pcb (version 20241229) (generator "pcb_studio_fixture") (layers (0 "F.Cu" signal) (2 "B.Cu" signal))`)
	for i := 0; i < 5000; i++ {
		fmt.Fprintf(&b, `(footprint "Test:R" (layer "F.Cu") (uuid "00000000-0000-4000-8000-%012d") (at %d %d) (property "Reference" "R%d" (at 0 -1) (layer "F.SilkS") (effects (font (size 1 1)))) (pad "1" smd rect (at -1 0) (size 1 1) (layers "F.Cu")) (pad "2" smd rect (at 1 0) (size 1 1) (layers "F.Cu")))`, i+1, (i%100)*5, (i/100)*5, i+1)
	}
	b.WriteByte(')')
	board, key, request := isolatedCore(t, b.Bytes())
	start := time.Now()
	data := request(obj{"command": "inspect"}, 0)["data"].(obj)
	parts := data["footprints"].([]any)
	if len(parts) != 5000 {
		t.Fatal("missing parts")
	}
	t.Log("cold open", time.Since(start))
	start = time.Now()
	ids := make([]any, 1000)
	for i := range ids {
		ids[i] = parts[i].(obj)["id"]
	}
	plan := obj{"transaction": "large", "boardId": key, "baseRevision": 0, "operations": []obj{{"op": "translate", "ids": ids, "dx": "0mm", "dy": "50mm"}}}
	result := request(obj{"command": "apply", "plan": plan}, 0)
	if len(result["data"].(obj)["warnings"].([]any)) != 100 {
		t.Fatal("expected overlap warnings")
	}
	t.Log("1000-part move with cold open", time.Since(start))
	if request(obj{"command": "query", "type": "pads", "limit": 1}, 0)["data"].(obj)["total"] != 10000.0 {
		t.Fatal("pad count")
	}
	request(obj{"command": "save", "revision": 1}, 0)
	request(obj{"command": "undo", "transaction": "large", "revision": 1}, 0)
	request(obj{"command": "save", "revision": 2}, 0)
	if got, _ := os.ReadFile(board); !bytes.Equal(got, b.Bytes()) {
		t.Fatal("large board round trip")
	}
}

func TestArrange(t *testing.T) {
	board, original, run := boardFixture(t)
	first := run(0, nil, "inspect")["data"].(obj)["footprints"].([]any)
	u1, u2, u3 := first[0].(obj)["id"], first[1].(obj)["id"], first[2].(obj)["id"]
	locked := first[4].(obj)["id"]
	ids := []any{u3, u1, u2}
	rev := 0
	plan := func(want int, ops ...obj) obj {
		t.Helper()
		reply := run(want, obj{"baseRevision": rev, "operations": ops}, "plan", "--input", "-")
		if want != 0 {
			return nil
		}
		return reply["data"].(obj)["plan"].(obj)
	}
	apply := func(op obj) string {
		t.Helper()
		p := plan(0, op)
		run(0, p, "apply", "--input", "-")
		rev++
		return p["transaction"].(string)
	}
	position := func(index int, x, y string) {
		t.Helper()
		reply := run(0, nil, "inspect")
		part := reply["data"].(obj)["footprints"].([]any)[index].(obj)
		pos := part["position"].([]any)
		if pos[0] != x || pos[1] != y || reply["revision"] != float64(rev) {
			t.Fatalf("rev %d %s: got %v, want %s,%s", rev, part["ref"], pos, x, y)
		}
	}
	checkOverlap := plan(0, obj{"op": "align", "ids": ids, "pivotId": u1, "axis": "y"})
	diff := run(0, checkOverlap, "diff", "--input", "-")["data"].(obj)
	warnings := diff["warnings"].([]any)
	if len(warnings) != 1 || warnings[0].(obj)["ref"] != "U2" || warnings[0].(obj)["otherRef"] != "Y1" || diff["fullDrc"] != false {
		t.Fatal("expected U2 and Y1 pad bounds warning", warnings)
	}
	plan(5, obj{"op": "align", "ids": []any{u2, locked}, "pivotId": locked, "axis": "y"})
	plan(2, obj{"op": "align", "ids": ids, "pivotId": locked, "axis": "y"})
	plan(2, obj{"op": "align", "ids": ids, "pivotId": u1, "axis": "z"})
	plan(2, obj{"op": "align", "ids": ids, "pivotId": u1, "axis": "y", "edge": "left"})
	plan(2, obj{"op": "distribute", "ids": ids, "axis": "x", "pitch": "0mm", "pivotId": u2})
	plan(2, obj{"op": "distribute", "ids": []any{u2, u1}, "axis": "x"})
	plan(2, obj{"op": "translate", "ids": ids, "dx": "1mm", "dy": "0mm"}, obj{"op": "lock", "id": u2})
	plan(5, obj{"op": "translate", "ids": ids, "x": "2147mm", "y": "5mm", "pivotId": u2})
	position(1, "18000000", "12000000")
	var transactions []string
	record := func(op obj) { transactions = append(transactions, apply(op)) }
	record(obj{"op": "distribute", "ids": ids, "axis": "x"})
	position(0, "35500000", "20000000")
	position(1, "18000000", "12000000")
	position(2, "53000000", "16000000")
	record(obj{"op": "align", "ids": ids, "pivotId": u1, "axis": "y"})
	position(1, "18000000", "20000000")
	position(2, "53000000", "20000000")
	record(obj{"op": "distribute", "ids": ids, "axis": "x", "pitch": "2.540001mm", "pivotId": u1})
	position(1, "32959999", "20000000")
	position(2, "38040001", "20000000")
	record(obj{"op": "translate", "ids": ids, "pivotId": u1, "x": "0mm", "y": "-1nm"})
	position(1, "-2540001", "-1")
	position(2, "2540001", "-1")
	record(obj{"op": "translate", "ids": ids, "dx": "1nm", "dy": "2nm"})
	position(0, "1", "1")
	record(obj{"op": "rotate", "id": u2, "degrees": "90"})
	record(obj{"op": "align", "ids": []any{u2, u3}, "pivotId": u3, "axis": "x", "edge": "min"})
	// U3 has half-width 3.9 mm, U2 after rotation has half-width 1.275 mm.
	position(1, "-84998", "1")
	run(0, nil, "save", "--revision", strconv.Itoa(rev))
	for i := len(transactions) - 1; i >= 0; i-- {
		run(0, nil, "undo", "--revision", strconv.Itoa(rev), "--transaction", transactions[i])
		rev++
	}
	run(0, nil, "save", "--revision", strconv.Itoa(rev))
	if b, err := os.ReadFile(board); err != nil || !bytes.Equal(b, original) {
		t.Fatal("arrangement undo did not restore original bytes")
	}
}
