package main

import (
	"bytes"
	"context"
	"encoding/csv"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"testing"
)

func TestSupplyAssembly(t *testing.T) {
	board, _, run := boardFixture(t)
	if _, err := exec.LookPath("pwsh"); err != nil {
		t.Skip("PowerShell 7 needed for LED workflow")
	}
	exe := os.Getenv("PCB_CLI")
	dir := t.TempDir()
	c := exec.Command("pwsh", "-NoProfile", "-File", "../skills/pcb-cli/templates/led-board.ps1", "-Pcb", exe, "-Directory", dir)
	if output, err := c.CombinedOutput(); err != nil {
		t.Fatalf("%v %s", err, output)
	}
	b, err := os.ReadFile(filepath.Join(dir, "Beacon", "Beacon.kicad_pcb"))
	if err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(board, b, 0600); err != nil {
		t.Fatal(err)
	}
	snap := run(0, nil, "inspect")
	ops := []obj{}
	for _, raw := range snap["data"].(obj)["footprints"].([]any) {
		fp := raw.(obj)
		if fp["ref"] == "J1" {
			ops = append(ops, obj{"op": "flip", "id": fp["id"]})
		}
		if fp["ref"] == "R1" {
			ops = append(ops, obj{"op": "rotate", "id": fp["id"], "degrees": "90"})
		}
	}
	edit := run(0, obj{"baseRevision": 0, "operations": ops}, "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, edit, "apply", "--input", "-")
	snap = run(0, nil, "inspect")
	db := filepath.Join(dir, "parts.db")
	input := filepath.Join(dir, "parts.json")
	var offers []catalogPart
	bindings := supplyMap{}
	angle := 0.
	for i, raw := range snap["data"].(obj)["footprints"].([]any) {
		fp := raw.(obj)
		p := sampleOffer("C" + strconv.Itoa(i+100))
		p.Package = fp["package"].(string)
		p.MPN = fp["value"].(string)
		offers = append(offers, p)
		bindings[fp["id"].(string)] = supplyBinding{Provider: p.Provider, SKU: p.SKU, Rotation: &angle, RotationEvidence: "synthetic reference orientation"}
	}
	writeJSON(input, obj{"parts": offers})
	r, err := importCatalog(context.Background(), db, input)
	if err != nil || r["ok"] != true {
		t.Fatal(r, err)
	}
	plan := run(0, obj{"bindings": bindings}, "sourcing", "plan", "--revision", "1", "--input", "-", "--db", db)["data"]
	run(0, plan, "sourcing", "apply", "--revision", "1", "--input", "-", "--db", db)
	run(4, plan, "sourcing", "apply", "--revision", "1", "--input", "-", "--db", db)
	status := run(0, nil, "sourcing", "check", "--boards", "5", "--db", db)["data"].(obj)
	if status["ready"] != true {
		t.Fatal(status)
	}
	out := filepath.Join(dir, "assembly")
	run(0, nil, "export", "--profile", "jlcpcb", "--revision", "1", "--db", db, "--boards", "5", "--output", out)
	file, err := os.Open(filepath.Join(out, "jlcpcb-cpl.csv"))
	if err != nil {
		t.Fatal(err)
	}
	rows, err := csv.NewReader(file).ReadAll()
	file.Close()
	foundBottom := false
	for _, row := range rows[1:] {
		if row[0] == "J1" && row[4] == "bottom" {
			foundBottom = true
		}
	}
	if !foundBottom {
		t.Fatal("bottom placement lost", rows)
	}
	if err != nil || len(rows) != 4 {
		t.Fatal(rows, err)
	}
	after, _ := os.ReadFile(board)
	if !bytes.Equal(b, after) {
		t.Fatal("supplier/export changed board")
	}
	offers[0].Stock = new(int)
	writeJSON(input, obj{"parts": offers})
	importCatalog(context.Background(), db, input)
	if run(0, nil, "sourcing", "check", "--db", db)["data"].(obj)["ready"] != false {
		t.Fatal("stock shortfall missed")
	}
	rejected := filepath.Join(dir, "rejected")
	run(5, nil, "export", "--profile", "jlcpcb", "--revision", "1", "--db", db, "--output", rejected)
	if _, e := os.Stat(rejected); !os.IsNotExist(e) {
		t.Fatal("failed export left output")
	}
}
func TestStdConversions(t *testing.T) {
	f := obj{"head": obj{"docType": "4", "x": 100., "y": 200.}, "shape": []any{"PAD~RECT~95~200~4~5~1~~1~0~~90~p1", "PAD~RECT~105~200~4~5~1~~2~0~~0~p2"}}
	b, e := stdFootprint(f, "test")
	if e != nil || !bytes.Contains(b, []byte("-1.270000")) || !bytes.Contains(b, []byte("90.000000")) {
		t.Fatal(string(b), e)
	}
	f["shape"] = []any{"COPPERAREA~unsupported"}
	if _, e = stdFootprint(f, "test"); e == nil {
		t.Fatal("unsupported copper accepted")
	}
	s := obj{"head": obj{"docType": "2", "x": 0., "y": 0.}, "shape": []any{"P~show~1~1~0~0~0~id^^0~0^^M 0 0 h -20~red^^1~0~0~0~IN~end~~11pt^^1~0~0~0~1~start~~11pt^^0~0~0"}}
	b, e = stdSymbol(s, "U")
	if e != nil || !bytes.Contains(b, []byte("input")) {
		t.Fatal(string(b), e)
	}
	s["shape"] = append(s["shape"].([]any), s["shape"].([]any)[0])
	if _, e = stdSymbol(s, "U"); e == nil {
		t.Fatal("duplicate pin accepted")
	}
}

func TestPartImportWorkflow(t *testing.T) {
	_, _, run := boardFixture(t)
	dir := t.TempDir()
	input := filepath.Join(dir, "import.json")
	symbol, err := filepath.Abs("../tests/fixtures/sensor.kicad_sym")
	if err != nil {
		t.Fatal(err)
	}
	footprint, err := filepath.Abs("starter/R_0805.kicad_mod")
	if err != nil {
		t.Fatal(err)
	}
	rights := permission{"allowed", "allowed", "allowed", "allowed", "repository test fixture"}
	writeJSON(input, obj{"id": "test", "version": "1", "rights": rights, "source": "test data", "files": obj{"symbol": symbol, "footprint": footprint}})
	out := filepath.Join(dir, "project")
	result := run(0, nil, "part", "import", "--input", input, "--output", out)
	if result["data"].(obj)["path"] == "" {
		t.Fatal(result)
	}
	run(4, nil, "part", "import", "--input", input, "--output", out)
	// A supported EasyEDA Std package uses the same native footprint validator.
	source := filepath.Join(dir, "footprint.json")
	writeJSON(source, obj{"head": obj{"docType": "4", "x": 0, "y": 0}, "shape": []string{"PAD~RECT~-5~0~4~5~1~~1~0~~0~p1", "PAD~RECT~5~0~4~5~1~~2~0~~0~p2"}})
	writeJSON(input, obj{"id": "std", "version": "1", "format": "easyeda-std", "rights": rights, "source": "synthetic Std fixture", "files": obj{"footprint": source}})
	run(0, nil, "part", "import", "--input", input, "--output", out)
	writeJSON(source, obj{"head": obj{"docType": "4", "x": 0, "y": 0}, "shape": []string{"SOLIDREGION~unsupported"}})
	writeJSON(input, obj{"id": "unsupported", "version": "1", "format": "easyeda-std", "rights": rights, "source": "synthetic Std fixture", "files": obj{"footprint": source}})
	run(5, nil, "part", "import", "--input", input, "--output", out)
	if _, err := os.Stat(filepath.Join(out, "assets", "cad", "unsupported", "1")); !os.IsNotExist(err) {
		t.Fatal("partial CAD version")
	}
}
