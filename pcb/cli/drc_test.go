package main

import (
	"bytes"
	"os"
	"strings"
	"testing"
)

func TestDRC(t *testing.T) {
	board, original, run := boardFixture(t)
	check := func(result obj, n, g, d int) obj {
		t.Helper()
		data := result["data"].(obj)
		counts := data["counts"].(obj)
		if data["stale"] != false || data["units"] != "nm" || counts["unconnected"] != float64(n) || counts["clearance"] != float64(g) || counts["dangling"] != float64(d) {
			t.Fatalf("unexpected DRC summary %v", counts)
		}
		return data
	}
	run(2, nil, "drc", "--clearance", "0nm")
	run(2, nil, "drc", "--engine", "bad")
	run(2, nil, "drc", "--engine", "kicad", "--clearance", "0.2mm")
	run(4, nil, "drc", "--revision", "5")
	run(124, nil, "drc", "--timeout", "1ns")
	check(run(0, nil, "drc"), 147, 0, 48)
	report := check(run(0, nil, "drc", "--clearance", "200001nm"), 147, 15, 48)
	first := report["findings"].([]any)[0].(obj)
	if first["actual"] != "200000" || first["required"] != "200001" || first["key"] == "" || len(first["items"].([]any)) != 2 {
		t.Fatal(first)
	}
	if report["dirty"] != false || report["fullDrc"] != false {
		t.Fatal("incorrect snapshot flags")
	}
	// Test a never-saved extra island and independent read-back by KiCad.
	via := obj{"op": "addVia", "net": "2", "position": []string{"12mm", "7mm"}, "size": "0.7mm", "drill": "0.3mm"}
	plan := run(0, obj{"baseRevision": 0, "operations": []obj{via}}, "plan", "--input", "-")["data"].(obj)["plan"].(obj)
	run(0, plan, "apply", "--input", "-")
	pending := check(run(0, nil, "drc", "--revision", "1"), 148, 0, 49)
	if pending["dirty"] != true {
		t.Fatal("expected pending changes")
	}
	doctor := run(0, nil, "doctor")["data"].(obj)
	if doctor["fullDrc"] == true {
		base := strings.TrimSuffix(board, ".kicad_pcb")
		project := []byte(`{"board":{"design_settings":{"rules":{"min_clearance":0.25}}},"net_settings":{"classes":[{"name":"Default","clearance":0.25,"track_width":0.2}]}}`)
		if err := os.WriteFile(base+".kicad_pro", project, 0600); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(base+".kicad_dru", []byte("(version 1)"), 0600); err != nil {
			t.Fatal(err)
		}
		ext := check(run(0, nil, "drc", "--engine", "kicad"), 148, 15, 49)
		if ext["fullDrc"] != true || len(ext["ruleFiles"].([]any)) != 2 || ext["dirty"] != true {
			t.Fatal("project or revision mismatch")
		}
		if err := os.WriteFile(base+".kicad_dru", []byte("(version 1"), 0600); err != nil {
			t.Fatal(err)
		}
		run(3, nil, "drc", "--engine", "kicad")
	} else {
		run(3, nil, "drc", "--engine", "kicad")
	}
	if b, err := os.ReadFile(board); err != nil || !bytes.Equal(original, b) {
		t.Fatal("DRC overwrote the original")
	}
	run(0, nil, "undo", "--transaction", plan["transaction"].(string), "--revision", "1")
	check(run(0, nil, "drc"), 147, 0, 48)
	if err := os.WriteFile(board, append(original, ' '), 0600); err != nil {
		t.Fatal(err)
	}
	run(4, nil, "drc")
}

func TestDRCLayers(t *testing.T) {
	board, _, run := boardFixture(t)
	source := `(kicad_pcb (version 20241229)
    (layers (0 "F.Cu" signal) (2 "B.Cu" signal))
    (net 0 "") (net 1 "A") (net 2 "B")
    (segment (start 1 4) (end 7 4) (width 0.2) (layer "F.Cu") (net 1) (uuid "10000000-0000-4000-8000-000000000001"))
    (segment (start 4 1) (end 4 7) (width 0.2) (layer "B.Cu") (net 1) (uuid "10000000-0000-4000-8000-000000000002"))
    (segment (start 2 4.4) (end 6 4.4) (width 0.2) (layer "F.Cu") (net 2) (uuid "10000000-0000-4000-8000-000000000003"))
    (segment (start 3 3) (end 3 5) (width 0.2) (layer "F.Cu") (net 2) (uuid "10000000-0000-4000-8000-000000000004"))
    )`
	if err := os.WriteFile(board, []byte(source), 0600); err != nil {
		t.Fatal(err)
	}
	// Two same-net traces on different sides are separate until bridged.
	// The two intersecting front-side B traces form a single island.
	data := run(0, nil, "drc")["data"].(obj)
	counts := data["counts"].(obj)
	if counts["unconnected"] != 1.0 || counts["clearance"] != 1.0 {
		t.Fatal(counts)
	}
	first := data["findings"].([]any)[0].(obj)
	pos := first["items"].([]any)[0].(obj)["position"].([]any)
	if pos[0] != "3000000" || pos[1] != "4000000" || first["actual"] != "0" {
		t.Fatal(first)
	}
	via := obj{"op": "addVia", "net": "1", "position": []string{"4mm", "4mm"}, "size": "0.4mm", "drill": "0.2mm"}
	plan := run(0, obj{"baseRevision": 0, "operations": []obj{via}}, "plan", "--input", "-")["data"].(obj)["plan"].(obj)
	run(0, plan, "apply", "--input", "-")
	counts = run(0, nil, "drc")["data"].(obj)["counts"].(obj)
	if counts["unconnected"] != 0.0 || counts["clearance"] != 2.0 {
		t.Fatal(counts)
	}
}

func TestDRCReports(t *testing.T) {
	for _, s := range []string{"", "{}", `{"coordinate_units":"mm","kicad_version":"9.0.2","source":"a","violations":[]}`} {
		if _, err := parseKiCad([]byte(s), "a"); err == nil {
			t.Fatal("accepted incomplete report")
		}
	}
	if !balancedRules([]byte("(version 1) # )\n(rule \"a(b\")")) || balancedRules([]byte(") (")) {
		t.Fatal("rule delimiters")
	}
}
