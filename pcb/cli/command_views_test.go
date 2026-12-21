package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

func reportObject(t *testing.T, path string) obj {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var value obj
	if err = json.Unmarshal(raw, &value); err != nil {
		t.Fatal(err)
	}
	return value
}
func checkSessionStatus(t *testing.T, run func(int, any, ...string) obj) obj {
	t.Helper()
	status := run(0, nil, "status")
	full := run(0, nil, "inspect")
	a, b := status["data"].(obj), full["data"].(obj)
	if status["revision"] != full["revision"] || a["dirty"] != b["dirty"] {
		t.Fatal(status, full["revision"])
	}
	for _, key := range []string{"footprints", "nets", "segments", "vias"} {
		if a["counts"].(obj)[key] != float64(len(b[key].([]any))) {
			t.Fatal("wrong count", key, a)
		}
	}
	for _, key := range []string{"mechanical", "silk"} {
		if a["counts"].(obj)[key] != float64(len(b[key].(obj))) {
			t.Fatal("wrong count", key, a)
		}
	}
	pads := 0
	for _, fp := range renderList(b["footprints"]) {
		pads += len(fp["pads"].([]any))
	}
	if a["counts"].(obj)["pads"] != float64(pads) || a["counts"].(obj)["zones"] != float64(len(b["zoneItems"].(obj))) {
		t.Fatal("wrong derived counts", a)
	}
	if a["zoneFillRequired"] != b["zoneFillRequired"] || a["undo"] != b["history"].(obj)["undo"] || a["redo"] != b["history"].(obj)["redo"] {
		t.Fatal("wrong session summary", a)
	}
	if !reflect.DeepEqual(a["stackup"], b["stackup"]) || a["partsEnabled"] != b["partsEnabled"] || a["routingEnabled"] != b["routingEnabled"] {
		t.Fatal("wrong capabilities/stack", a)
	}
	raw, _ := json.Marshal(status)
	if len(raw) > 2048 {
		t.Fatal("status expanded", len(raw))
	}
	return status
}

func TestLightweightCommands(t *testing.T) {
	board, source, run := boardFixture(t)
	source = bytes.Replace(source, []byte(`"Reference" "U2"`), []byte(`"Reference" "U10"`), 1)
	if err := os.WriteFile(board, source, 0600); err != nil {
		t.Fatal(err)
	}
	checkSessionStatus(t, run)
	got := runFixtureCLI(t, "", 0, nil, "get", board, "U1")["data"].(obj)
	item := got["item"].(obj)
	if item["ref"] != "U1" || item["pads"] != nil || item["padCount"] != float64(48) {
		t.Fatal(got)
	}
	raw, _ := json.Marshal(got)
	if len(raw) > 4096 {
		t.Fatal("get expanded", len(raw))
	}
	withPads := run(0, nil, "get", "--target", item["id"].(string), "--pads")["data"].(obj)["item"].(obj)
	if len(withPads["pads"].([]any)) != 48 {
		t.Fatal("missing requested pad detail")
	}
	if run(0, nil, "query", "--filter", "U1", "--brief")["data"].(obj)["total"] != float64(2) {
		t.Fatal("fixture did not exercise U1/U10")
	}
	run(2, nil, "get", "missing")
	run(4, nil, "get", "U1", "--revision", "1")
	runFixtureCLI(t, "", 2, nil, "status", board, "--board", board)
	plan := run(0, obj{"operations": []obj{{"op": "lock", "id": item["id"]}}}, "plan", "--revision", "0", "--input", "-")["data"].(obj)["plan"]
	run(0, plan, "apply", "--input", "-")
	locked := run(0, nil, "get", "U1")["data"].(obj)["item"].(obj)
	if locked["locked"] != true || locked["capabilities"].(obj)["move"].(obj)["available"] != false {
		t.Fatal("stale capabilities", locked)
	}
	checkSessionStatus(t, run)
	undo := run(0, nil, "status")["data"].(obj)["undo"].(string)
	run(0, nil, "undo", "--revision", "1", "--transaction", undo)
	checkSessionStatus(t, run)
	if after, _ := os.ReadFile(board); !bytes.Equal(source, after) {
		t.Fatal("reads/unsaved edits changed source")
	}
	// Duplicated references must stop with compact candidate identities.
	other, original, read := boardFixture(t)
	if err := os.WriteFile(other, bytes.Replace(original, []byte(`"Reference" "U2"`), []byte(`"Reference" "U1"`), 1), 0600); err != nil {
		t.Fatal(err)
	}
	bad := read(2, nil, "get", "U1")["data"].(obj)
	if bad["total"] != float64(2) || len(bad["candidates"].([]any)) != 2 {
		t.Fatal(bad)
	}
}

func TestBriefPagesAndReports(t *testing.T) {
	board, _, _ := boardFixture(t)
	dir := t.TempDir()
	for i, args := range [][]string{
		{"query", board, "--limit", "2", "--offset", "1"},
		{"query", board, "--type", "pads", "--limit", "2", "--offset", "1"},
		{"query", board, "--type", "nets", "--limit", "2"},
		{"schematic", board, "--limit", "2", "--offset", "1"},
		{"library", "--filter", "Starter", "--limit", "2"},
		{"symbols", "--limit", "2", "--offset", "1"},
		{"inspect", board},
	} {
		briefArgs := append(append([]string{}, args...), "--brief")
		brief := runFixtureCLI(t, "", 0, nil, briefArgs...)
		path := filepath.Join(dir, fmt.Sprintf("report-%d.json", i))
		withReport := runFixtureCLI(t, "", 0, nil, append(briefArgs, "--report", path)...)
		data := withReport["data"].(obj)
		delete(data, "report")
		if !reflect.DeepEqual(data, brief["data"]) {
			t.Fatalf("projection differs for %v: %v vs %v", args, data, brief["data"])
		}
		full := reportObject(t, path)
		if full["revision"] != brief["revision"] || full["ok"] != true {
			t.Fatal("report mismatch", full)
		}
		if args[0] == "inspect" && full["data"].(obj)["geometryProfiles"] == nil {
			t.Fatal("report lost full geometry")
		}
	}
	runFixtureCLI(t, "", 2, nil, "query", board, "--brief", "--limit", "0")
	runFixtureCLI(t, "", 2, nil, "symbols", "--brief", "--offset", "-1")
	for _, entry := range mustReadDir(t, dir) {
		if strings.HasPrefix(entry.Name(), ".pcb-json-") {
			t.Fatal("staging file leaked", entry.Name())
		}
	}
}
func mustReadDir(t *testing.T, path string) []os.DirEntry {
	t.Helper()
	rows, err := os.ReadDir(path)
	if err != nil {
		t.Fatal(err)
	}
	return rows
}

func TestBriefPlanWorkflow(t *testing.T) {
	board, before, run := boardFixture(t)
	dir := t.TempDir()
	t.Setenv("TMPDIR", dir)
	t.Setenv("TMP", dir)
	t.Setenv("TEMP", dir)
	item := run(0, nil, "get", "U1")["data"].(obj)["item"].(obj)
	ops := []obj{{"op": "move", "id": item["id"], "x": "37mm", "y": "20mm"}}
	legacy := run(0, obj{"baseRevision": 0, "operations": ops}, "plan", "--input", "-")
	path, report := filepath.Join(dir, "plan.json"), filepath.Join(dir, "review.json")
	brief := run(0, obj{"operations": ops}, "plan", "--revision", "0", "--input", "-", "--output", path, "--report", report, "--brief")
	full := reportObject(t, report)
	if !reflect.DeepEqual(legacy["data"].(obj)["changes"], full["data"].(obj)["changes"]) {
		t.Fatal("normalization changed diff")
	}
	plan := reportObject(t, path)
	if !reflect.DeepEqual(plan, full["data"].(obj)["plan"]) || brief["data"].(obj)["transaction"] != plan["transaction"] {
		t.Fatal("wrong applicable plan")
	}
	changed := run(0, nil, "apply", "--input", path, "--brief")
	if changed["revision"] != float64(1) || changed["data"].(obj)["transaction"] != plan["transaction"] {
		t.Fatal(changed)
	}
	if reportObject(t, changed["data"].(obj)["report"].(string))["ok"] != true {
		t.Fatal("apply details lost")
	}
	retry := run(0, nil, "apply", "--input", path, "--brief")
	if retry["revision"] != float64(1) || retry["data"].(obj)["duplicate"] != true || retry["data"].(obj)["transaction"] != plan["transaction"] {
		t.Fatal("retry applied twice", retry)
	}
	run(4, obj{"operations": ops}, "plan", "--revision", "0", "--input", "-", "--brief")
	run(2, obj{"baseRevision": 0, "operations": ops}, "plan", "--revision", "1", "--input", "-", "--brief")
	run(4, nil, "apply", "--input", path, "--brief", "--report", report)
	if run(0, nil, "status")["revision"] != float64(1) {
		t.Fatal("report preflight modified board")
	}
	run(0, nil, "undo", "--revision", "1", "--transaction", plan["transaction"].(string), "--brief")
	checkSessionStatus(t, run)
	run(0, nil, "redo", "--revision", "2", "--transaction", plan["transaction"].(string), "--brief")
	run(0, nil, "save", "--revision", "3", "--brief")
	saved, err := os.ReadFile(board)
	if err != nil || bytes.Equal(saved, before) {
		t.Fatal("save failed")
	}
	copy := filepath.Join(dir, "reopen.kicad_pcb")
	if err = os.WriteFile(copy, saved, 0600); err != nil {
		t.Fatal(err)
	}
	got := runFixtureCLI(t, "", 0, nil, "get", copy, "U1")["data"].(obj)["item"].(obj)
	if got["position"].([]any)[0] != "37000000" {
		t.Fatal("reopen lost placement")
	}
}

func TestReportFailureAcknowledgesApply(t *testing.T) {
	board, _, run := boardFixture(t)
	dir := t.TempDir()
	id := run(0, nil, "get", "U1")["data"].(obj)["item"].(obj)["id"]
	plan := run(0, obj{"baseRevision": 0, "operations": []obj{{"op": "move", "id": id, "x": "37mm", "y": "20mm"}}}, "plan", "--input", "-")["data"].(obj)["plan"]
	report := filepath.Join(dir, "report.json")
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, os.Getenv("PCB_CLI"), "apply", board, "--input", "-", "--brief", "--report", report)
	in, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	var output bytes.Buffer
	cmd.Stdout = &output
	cmd.Stderr = &output
	if err = cmd.Start(); err != nil {
		t.Fatal(err)
	}
	for {
		found := false
		for _, entry := range mustReadDir(t, dir) {
			found = found || strings.HasPrefix(entry.Name(), ".pcb-json-")
		}
		if found {
			break
		}
		if ctx.Err() != nil {
			t.Fatal("report was not staged")
		}
		time.Sleep(10 * time.Millisecond)
	}
	foreign := []byte("another writer")
	if err = os.WriteFile(report, foreign, 0600); err != nil {
		t.Fatal(err)
	}
	if err = json.NewEncoder(in).Encode(plan); err != nil {
		t.Fatal(err)
	}
	in.Close()
	cmd.Wait()
	var result obj
	if json.Unmarshal(output.Bytes(), &result) != nil || cmd.ProcessState.ExitCode() != 3 || result["data"].(obj)["operationSucceeded"] != true || result["revision"] != float64(1) {
		t.Fatal("lost apply acknowledgement", output.String())
	}
	if got, _ := os.ReadFile(report); !bytes.Equal(got, foreign) {
		t.Fatal("overwrote another report")
	}
	if run(0, nil, "status")["revision"] != float64(1) {
		t.Fatal("apply did not commit once")
	}
}

func TestStatusAfterStructuralChanges(t *testing.T) {
	_, _, run := boardFixture(t)
	before := checkSessionStatus(t, run)["data"].(obj)["counts"].(obj)
	plan := run(0, obj{"operations": []obj{
		{"op": "addFootprint", "ref": "RX", "package": "Starter:R_0805", "value": "1k", "position": []string{"150mm", "150mm"}},
		{"op": "addTrack", "net": "1", "layer": "F.Cu", "start": []string{"120mm", "120mm"}, "end": []string{"121mm", "120mm"}, "width": "0.25mm"},
		{"op": "addVia", "net": "1", "position": []string{"121mm", "120mm"}, "size": "0.8mm", "drill": "0.4mm"},
	}}, "plan", "--revision", "0", "--input", "-")["data"].(obj)["plan"].(obj)
	run(0, plan, "apply", "--input", "-")
	after := checkSessionStatus(t, run)["data"].(obj)["counts"].(obj)
	for _, key := range []string{"footprints", "segments", "vias"} {
		if after[key] != before[key].(float64)+1 {
			t.Fatal(key, after, before)
		}
	}
	ops := []obj{}
	for _, op := range renderList(plan["operations"]) {
		kind := map[string]string{"addFootprint": "deleteFootprint", "addTrack": "deleteTrack", "addVia": "deleteVia"}[op["op"].(string)]
		ops = append(ops, obj{"op": kind, "id": op["id"]})
	}
	deleted := run(0, obj{"operations": ops}, "plan", "--revision", "1", "--input", "-")["data"].(obj)["plan"]
	run(0, deleted, "apply", "--input", "-")
	if got := checkSessionStatus(t, run)["data"].(obj)["counts"]; !reflect.DeepEqual(got, before) {
		t.Fatal("delete counts differ", got, before)
	}
	stack := run(0, obj{"operations": []obj{{"op": "setStackup", "count": 4, "thickness": "1.6mm"}}}, "plan", "--revision", "2", "--input", "-")["data"].(obj)["plan"]
	run(0, stack, "apply", "--input", "-")
	checkSessionStatus(t, run)
	net := run(0, obj{"operations": []obj{{"op": "addNet", "name": "STATUS_TEST"}}}, "plan", "--revision", "3", "--input", "-")["data"].(obj)["plan"]
	run(0, net, "apply", "--input", "-")
	checkSessionStatus(t, run)
	changed := run(0, obj{"operations": []obj{
		{"op": "addZone", "layer": "In1.Cu", "net": "1", "points": [][]string{{"0mm", "0mm"}, {"72mm", "0mm"}, {"72mm", "40mm"}, {"0mm", "40mm"}}},
	}}, "plan", "--revision", "4", "--input", "-")["data"].(obj)["plan"].(obj)
	run(0, changed, "apply", "--input", "-")
	data := checkSessionStatus(t, run)["data"].(obj)
	if data["zoneFillRequired"] != true || data["counts"].(obj)["nets"] != before["nets"].(float64)+1 {
		t.Fatal("new net/pour missing from status", data)
	}
	run(0, nil, "undo", "--revision", "5", "--transaction", changed["transaction"].(string))
	checkSessionStatus(t, run)
}

func TestCatalogBriefPage(t *testing.T) {
	if os.Getenv("PCB_CLI") == "" {
		t.Skip("built CLI required")
	}
	dir := t.TempDir()
	db := filepath.Join(dir, "catalog.db")
	input := filepath.Join(dir, "input.json")
	if err := writeJSON(input, obj{"parts": []catalogPart{sampleOffer("C100"), sampleOffer("C200")}}); err != nil {
		t.Fatal(err)
	}
	if result, err := importCatalog(context.Background(), db, input); err != nil || result["ok"] != true {
		t.Fatal(result, err)
	}
	file := filepath.Join(dir, "report.json")
	result := runFixtureCLI(t, "", 0, nil, "catalog", "search", "--db", db, "--brief", "--limit", "1", "--report", file)["data"].(obj)
	if result["total"] != float64(2) || result["nextOffset"] != float64(1) {
		t.Fatal(result)
	}
	item := result["items"].([]any)[0].(obj)
	if item["parameters"] != nil || item["parameterCount"] != float64(1) || item["rights"] == nil || item["prices"] == nil || item["validUntil"] == nil || item["stock"] == nil {
		t.Fatal("catalog evidence lost", item)
	}
	if full := reportObject(t, file)["data"].(obj)["items"].([]any)[0].(obj); full["parameters"] == nil {
		t.Fatal("report lost parameters")
	}
}

func TestBriefAddedPart(t *testing.T) {
	_, _, run := boardFixture(t)
	dir := t.TempDir()
	t.Setenv("TMPDIR", dir)
	t.Setenv("TMP", dir)
	t.Setenv("TEMP", dir)
	path := filepath.Join(dir, "plan.json")
	result := run(0, obj{"operations": []obj{{"op": "addFootprint", "ref": "RX", "package": "Starter:R_0805", "value": "1k", "position": []string{"100mm", "100mm"}}}}, "plan", "--revision", "0", "--input", "-", "--output", path, "--brief")
	plan := reportObject(t, path)
	op := plan["operations"].([]any)[0].(obj)
	if len(op["id"].(string)) != 36 || !strings.Contains(op["module"].(string), "(pad") {
		t.Fatal("normalization lost generated identity/library bytes")
	}
	if !reflect.DeepEqual(plan, reportObject(t, result["data"].(obj)["report"].(string))["data"].(obj)["plan"]) {
		t.Fatal("report differs from frozen plan")
	}
	run(0, nil, "apply", "--input", path, "--brief")
	if got := run(0, nil, "get", "RX")["data"].(obj)["item"].(obj); got["id"] != op["id"] || got["padCount"] != float64(2) {
		t.Fatal(got)
	}
	op["ref"] = "RW"
	run(4, plan, "apply", "--input", "-", "--brief")
	if run(0, nil, "status")["revision"] != float64(1) {
		t.Fatal("changed retry committed")
	}
}

func TestGetCustomGroup(t *testing.T) {
	board, source, run := geometryFixture(t)
	full := run(0, nil, "inspect")
	peer := full["data"].(obj)["footprints"].([]any)[0].(obj)["id"].(string)
	const group = "a3000000-0000-4000-8000-000000000001"
	text := fmt.Sprintf("(group \"Custom parts\" (uuid %q) (members %q %q))", group, geometryID, peer)
	other := filepath.Join(filepath.Dir(board), "group.kicad_pcb")
	if err := os.WriteFile(other, append(bytes.TrimSuffix(bytes.TrimSpace(source), []byte(")")), []byte(text+")\n")...), 0600); err != nil {
		t.Fatal(err)
	}
	read := func(want int, input any, args ...string) obj { return runFixtureCLI(t, other, want, input, args...) }
	state := read(0, nil, "inspect")
	part := geometryPart(t, state)
	got := read(0, nil, "get", geometryID)["data"].(obj)
	if !reflect.DeepEqual(got["item"].(obj)["capabilities"], part["capabilities"]) || got["groups"].(obj)[group].(obj)["memberCount"] != float64(2) {
		t.Fatal("group/custom capabilities lost", got)
	}
	read(5, obj{"operations": []obj{{"op": "move", "id": geometryID, "x": "50mm", "y": "50mm"}}}, "plan", "--revision", "0", "--input", "-", "--brief")
}
