package main

import (
	"bytes"
	"fmt"
	"os"
	"strings"
	"testing"
)

func f3id(n int) string { return fmt.Sprintf("f3000000-0000-4000-8000-%012d", n) }
func f3board(t *testing.T, source string) (string, []byte, func(int, any, ...string) obj) {
	t.Helper()
	board, _, run := boardFixture(t)
	b := []byte(source)
	if e := os.WriteFile(board, b, 0600); e != nil {
		t.Fatal(e)
	}
	return board, b, run
}
func f3source(t *testing.T, extra string) string {
	t.Helper()
	b, e := os.ReadFile("../tests/fixtures/Connectivity.kicad_pcb")
	if e != nil {
		t.Fatal(e)
	}
	return strings.TrimSuffix(strings.TrimSpace(string(b)), ")") + "\n" + extra + ")\n"
}

func TestF3PlacementRepair(t *testing.T) {
	for _, mode := range []string{"fixed", "repair"} {
		t.Run(mode, func(t *testing.T) {
			branch := fmt.Sprintf(`(segment (start 15 10) (end 15 15) (width 0.2) (layer "F.Cu") (net 1) (uuid "%s"))`, f3id(7))
			board, original, run := f3board(t, f3source(t, branch))
			request := obj{"baseRevision": 0, "placementRouting": mode, "operations": []obj{{"op": "move", "id": f3id(2), "dx": "0mm", "dy": "1mm"}}}
			diff := run(0, request, "plan", "--input", "-")["data"].(obj)
			impact := diff["connections"].(obj)
			if impact["complete"] != true || impact["lost"] != 1.0 {
				t.Fatal(impact)
			}
			changes := diff["changes"].([]any)
			if (len(changes) > 1) != (mode == "repair") {
				t.Fatal(changes)
			}
			for _, raw := range changes {
				c := raw.(obj)
				if c["id"] == f3id(6) || c["id"] == f3id(7) {
					t.Fatal("changed fixed track/branch", c)
				}
			}
			net := impact["netAnalysis"].(obj)["nets"].([]any)[0].(obj)
			want := 2.
			if mode == "repair" {
				want = 1
			}
			if net["beforeIslands"] != 1.0 || net["afterIslands"] != want {
				t.Fatal(net)
			}
			p := diff["plan"].(obj)
			run(0, p, "apply", "--input", "-")
			run(0, nil, "save", "--revision", "1")
			drc := run(0, nil, "drc")["data"].(obj)
			if drc["counts"].(obj)["unconnected"] != want-1 {
				t.Fatal(drc["counts"])
			}
			if run(0, nil, "doctor")["data"].(obj)["fullDrc"] == true {
				external := run(0, nil, "drc", "--engine", "kicad")["data"].(obj)
				if external["counts"].(obj)["unconnected"] != want-1 {
					t.Fatal("KiCad connectivity differs", external["counts"])
				}
			}
			run(0, nil, "undo", "--revision", "1", "--transaction", p["transaction"].(string))
			run(0, nil, "save", "--revision", "2")
			b, e := os.ReadFile(board)
			if e != nil || !bytes.Equal(b, original) {
				t.Fatal("repair undo changed original bytes", e)
			}
		})
	}
}
func TestF3RepairAtomic(t *testing.T) {
	obstacle := fmt.Sprintf(`(footprint "Fixture:Block" (layer "F.Cu") (uuid "%s") (at 10 11)
 (property "Reference" "R1" (at 0 -2) (layer "F.SilkS") (effects (font (size 1 1))))
 (pad "1" smd rect (at 0 0) (size 0.6 0.6) (layers "F.Cu") (net 2 "B") (uuid "%s")))`, f3id(8), f3id(9))
	board, original, run := f3board(t, f3source(t, obstacle))
	run(5, obj{"baseRevision": 0, "placementRouting": "repair", "operations": []obj{{"op": "move", "id": f3id(2), "dx": "0mm", "dy": "1mm"}}}, "plan", "--input", "-")
	snap := run(0, nil, "inspect")
	if snap["revision"] != 0.0 || snap["data"].(obj)["dirty"] != false {
		t.Fatal(snap)
	}
	b, e := os.ReadFile(board)
	if e != nil || !bytes.Equal(b, original) {
		t.Fatal(e)
	}
}
func TestF3ArcAndGroups(t *testing.T) {
	extra := fmt.Sprintf(`(footprint "Fixture:USB" (layer "F.Cu") (uuid "%s") (at 30 10)
 (property "Reference" "J2" (at 0 -2) (layer "F.SilkS") (effects (font (size 1 1))))
 (pad "1" smd rect (at 0 0) (size 1 1) (layers "F.Cu") (net 1 "A") (uuid "%s"))
 (pad "1" smd rect (at 2 0) (size 1 1) (layers "F.Cu") (net 1 "A") (uuid "%s")))
 (arc (start 20 10) (mid 25 5) (end 30 10) (width 0.2) (layer "F.Cu") (net 1) (uuid "%s"))
 (segment (start 30 10) (end 32 10) (width 0.2) (layer "F.Cu") (net 1) (uuid "%s"))
 (group "Fixed copper" (uuid "%s") (members "%s"))`, f3id(10), f3id(11), f3id(12), f3id(13), f3id(14), f3id(15), f3id(14))
	_, _, run := f3board(t, f3source(t, extra))
	data := run(0, nil, "drc")["data"].(obj)
	if data["counts"].(obj)["unconnected"] != 0.0 || data["coverage"].(obj)["complete"] != true {
		t.Fatal(data)
	}
	snap := run(0, nil, "inspect")["data"].(obj)
	if snap["routingEnabled"] != true {
		t.Fatal("arc/group blocked all routing")
	}
	run(5, obj{"baseRevision": 0, "operations": []obj{{"op": "deleteTrack", "id": f3id(14)}}}, "plan", "--input", "-")
	run(0, obj{"baseRevision": 0, "operations": []obj{{"op": "addTrack", "net": "2", "layer": "F.Cu", "width": "0.2mm", "start": []string{"3mm", "20mm"}, "end": []string{"4mm", "20mm"}}}}, "plan", "--input", "-")
}

func TestF3Tolerance(t *testing.T) {
	for _, tc := range []struct {
		name, y string
		want    string
	}{{"boundary", "10.7", "warning"}, {"clear", "10.701", ""}, {"violation", "10.69", "error"}, {"short", "10", "error"}} {
		t.Run(tc.name, func(t *testing.T) {
			start, end := "9.7", "10.3"
			if tc.name == "short" {
				start, end = "9", "11"
			}
			extra := fmt.Sprintf(`(segment (start %s %s) (end %s %s) (width 0.2) (layer "F.Cu") (net 2) (uuid "%s"))`, start, tc.y, end, tc.y, f3id(20))
			if tc.name == "short" {
				// Anchor both nets: KiCad propagates pad nets into unattached tracks on load.
				extra += fmt.Sprintf(`(footprint "Fixture:Short" (layer "F.Cu") (uuid "%s") (at 9 10)
 (pad "1" smd rect (at 0 0) (size 0.2 0.2) (layers "F.Cu") (net 2 "B") (uuid "%s")))`, f3id(50), f3id(51))
			}
			board, _, run := f3board(t, f3source(t, extra))
			data := run(0, nil, "drc", "--clearance", "0.2mm")["data"].(obj)
			seen := false
			for _, raw := range data["findings"].([]any) {
				f := raw.(obj)
				if f["type"] == "clearance" {
					seen = true
					if f["severity"] != tc.want {
						t.Fatal(f)
					}
				}
			}
			if seen != (tc.want != "") || (data["coverage"].(obj)["complete"] == false) != (tc.name == "boundary") {
				t.Fatal(data)
			}
			project := strings.TrimSuffix(board, ".kicad_pcb") + ".kicad_pro"
			if e := os.WriteFile(project, []byte(`{"board":{"design_settings":{"rules":{"min_clearance":0.2}}},"net_settings":{"classes":[{"name":"Default","clearance":0.2,"track_width":0.2}]}}`), 0600); e != nil {
				t.Fatal(e)
			}
			if external := f3External(run); external != nil {
				if tc.name == "short" {
					shorted := false
					for _, raw := range external["findings"].([]any) {
						f := raw.(obj)
						if f["rule"] == "shorting_items" {
							for _, item := range f["items"].([]any) {
								shorted = shorted || item.(obj)["id"] == f3id(20)
							}
						}
					}
					if !shorted {
						t.Fatal("KiCad did not identify the foreign-net short", external)
					}
					return
				}
				want := 0.
				if tc.name == "violation" {
					want = 1
				}
				if external["counts"].(obj)["clearance"] != want {
					t.Fatal("KiCad clearance differs", external["counts"])
				}
			}
		})
	}
}
func TestF3DrillRegions(t *testing.T) {
	for _, kind := range []string{"plated slot", "nonplated slot", "via"} {
		t.Run(kind, func(t *testing.T) {
			var extra string
			switch kind {
			case "via":
				extra = fmt.Sprintf(`(via (at 10 20) (size 0.8) (drill 0.6) (layers "F.Cu" "B.Cu") (net 1) (uuid "%s"))`, f3id(21))
			case "nonplated slot":
				extra = fmt.Sprintf(`(footprint "Fixture:Hole" (layer "F.Cu") (uuid "%s") (at 10 20) (pad "" np_thru_hole oval (at 0 0) (size 1.8 0.8) (drill oval 1.8 0.8) (layers "*.Cu") (uuid "%s")))`, f3id(22), f3id(21))
			default:
				extra = fmt.Sprintf(`(footprint "Fixture:Slot" (layer "F.Cu") (uuid "%s") (at 10 20) (pad "1" thru_hole roundrect (at 0 0) (size 4 3) (drill oval 1.8 0.8 (offset 0.4 0.3)) (roundrect_rratio 0.2) (layers "*.Cu") (net 1 "A") (uuid "%s")))`, f3id(22), f3id(21))
			}
			extra += fmt.Sprintf(`(segment (start 9.95 20) (end 10.05 20) (width 0.1) (layer "F.Cu") (net 2) (uuid "%s"))`, f3id(23))
			_, _, run := f3board(t, f3source(t, extra))
			data := run(0, nil, "drc", "--clearance", "0.1mm")["data"].(obj)
			if data["counts"].(obj)["clearance"] != 0.0 {
				t.Fatal("hole was filled with copper", data)
			}
			drill := false
			for _, raw := range data["findings"].([]any) {
				f := raw.(obj)
				if f["rule"] == "copper_drill" {
					drill = true
				}
			}
			if !drill {
				t.Fatal("did not detect copper inside drill", data)
			}
			run(5, obj{"baseRevision": 0, "operations": []obj{{"op": "addTrack", "net": "2", "layer": "F.Cu", "width": "0.1mm", "start": []string{"9.96mm", "20mm"}, "end": []string{"10.06mm", "20mm"}}}}, "plan", "--input", "-")
		})
	}
}
func TestF3UnsupportedCoverage(t *testing.T) {
	extra := fmt.Sprintf(`(gr_text "Unknown copper text" (at 30 25) (layer "F.Cu") (effects (font (size 1 1))) (uuid "%s"))`, f3id(91))
	_, _, run := f3board(t, f3source(t, extra))
	snap := run(0, nil, "inspect")["data"].(obj)
	if snap["internalDrcCoverage"].(obj)["supported"] != false {
		t.Fatal(snap["internalDrcCoverage"])
	}
	failed := run(5, nil, "drc")["data"].(obj)["coverage"].(obj)
	if failed["complete"] != false || failed["untested"].([]any)[0].(obj)["id"] != f3id(91) {
		t.Fatal(failed)
	}
	run(5, obj{"baseRevision": 0, "operations": []obj{{"op": "addTrack", "net": "2", "layer": "F.Cu", "width": "0.1mm", "start": []string{"3mm", "20mm"}, "end": []string{"4mm", "20mm"}}}}, "plan", "--input", "-")
}

func TestF3OtherAnchors(t *testing.T) {
	for _, kind := range []string{"arc", "via"} {
		t.Run(kind, func(t *testing.T) {
			source := f3source(t, "")
			old := fmt.Sprintf(`(segment (start 10 10) (end 20 10) (width 0.2) (layer "F.Cu") (net 1) (uuid "%s") (locked yes))`, f3id(6))
			var replacement string
			if kind == "arc" {
				replacement = fmt.Sprintf(`(arc (start 10 10) (mid 15 5) (end 20 10) (width 0.2) (layer "F.Cu") (net 1) (uuid "%s") (locked yes))`, f3id(6))
			} else {
				replacement = fmt.Sprintf(`(via (at 10 10) (size 0.8) (drill 0.4) (layers "F.Cu" "B.Cu") (net 1) (uuid "%s"))
   (segment (start 10 10) (end 20 10) (width 0.2) (layer "B.Cu") (net 1) (uuid "%s") (locked yes))`, f3id(6), f3id(7))
				source = strings.Replace(source, `(size 1 1) (layers "F.Cu")`, `(size 1 1) (layers "B.Cu")`, 1)
			}
			source = strings.Replace(source, old, replacement, 1)
			_, _, run := f3board(t, source)
			data := run(0, obj{"baseRevision": 0, "placementRouting": "repair", "operations": []obj{{"op": "move", "id": f3id(2), "dx": "0mm", "dy": "1mm"}}}, "plan", "--input", "-")["data"].(obj)
			if len(data["changes"].([]any)) < 2 {
				t.Fatal(data)
			}
			p := data["plan"].(obj)
			run(0, p, "apply", "--input", "-")
			run(0, nil, "save", "--revision", "1")
			if counts := run(0, nil, "drc")["data"].(obj)["counts"].(obj); counts["unconnected"] != 0.0 {
				t.Fatal(counts)
			}
			if external := f3External(run); external != nil && external["counts"].(obj)["unconnected"] != 0.0 {
				t.Fatal("KiCad anchor connectivity differs", external["counts"])
			}
		})
	}
}
func TestF3ZoneRevision(t *testing.T) {
	_, _, run := f3board(t, f3source(t, ""))
	op := obj{"op": "addZone", "layer": "F.Cu", "net": "1", "points": [][]string{{"1mm", "1mm"}, {"39mm", "1mm"}, {"39mm", "29mm"}, {"1mm", "29mm"}}}
	p := run(0, obj{"baseRevision": 0, "operations": []obj{op}}, "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, p, "apply", "--input", "-")
	blocked := run(5, nil, "drc")["data"].(obj)["coverage"].(obj)
	if blocked["complete"] != false || blocked["refillRequired"] != true {
		t.Fatal(blocked)
	}
	if python := zonePython(); python == "" {
		t.Skip("KiCad Python unavailable")
	}
	run(0, nil, "refill", "--revision", "1")
	diff := run(0, obj{"baseRevision": 2, "operations": []obj{{"op": "move", "id": f3id(2), "dx": "0mm", "dy": "1mm"}}}, "plan", "--input", "-")["data"].(obj)
	impact := diff["connections"].(obj)
	if impact["zoneRefillRequired"] != true || impact["netAnalysis"].(obj)["complete"] != false || len(impact["zoneContacts"].([]any)) == 0 {
		t.Fatal(impact)
	}
	run(0, diff["plan"], "apply", "--input", "-")
	run(5, nil, "drc", "--revision", "3")
	run(0, nil, "refill", "--revision", "3")
	run(4, nil, "drc", "--revision", "3")
	run(0, nil, "drc", "--revision", "4")
}
func TestF3CopperIslands(t *testing.T) {
	zone := fmt.Sprintf(`(zone (net 1) (net_name "A") (layer "F.Cu") (uuid "%s")
 (connect_pads yes (clearance 0.2)) (min_thickness 0.1) (fill yes)
 (polygon (pts (xy 5 5) (xy 35 5) (xy 35 25) (xy 5 25)))
 (filled_polygon (layer "F.Cu") (pts (xy 9 9) (xy 11 9) (xy 11 11) (xy 9 11)))
 (filled_polygon (layer "F.Cu") (pts (xy 30 20) (xy 31 20) (xy 31 21) (xy 30 21))))`, f3id(31))
	_, _, run := f3board(t, f3source(t, zone))
	data := run(0, nil, "drc")["data"].(obj)
	if data["counts"].(obj)["unconnected"] != 1.0 {
		t.Fatal("floating copper island was merged", data)
	}
	found := false
	for _, raw := range data["findings"].([]any) {
		f := raw.(obj)
		if f["type"] == "unconnected" {
			for _, item := range f["items"].([]any) {
				if item.(obj)["id"] == f3id(31) {
					found = true
				}
			}
		}
	}
	if !found {
		t.Fatal("island finding lacks zone identity")
	}
	if external := f3External(run); external != nil {
		found = false
		for _, raw := range external["findings"].([]any) {
			f := raw.(obj)
			if f["rule"] == "isolated_copper" {
				for _, item := range f["items"].([]any) {
					found = found || item.(obj)["id"] == f3id(31)
				}
			}
		}
		if !found {
			t.Fatal("KiCad did not identify the same isolated zone", external)
		}
	}
}

func TestF3FourLayers(t *testing.T) {
	source := f3source(t, "")
	source = strings.Replace(source, `(layers (0 "F.Cu" signal) (2 "B.Cu" signal)`, `(layers (0 "F.Cu" signal) (4 "In1.Cu" signal) (6 "In2.Cu" signal) (2 "B.Cu" signal)`, 1)
	source = strings.ReplaceAll(source, `(layers "F.Cu")`, `(layers "In1.Cu")`)
	source = strings.Replace(source, `(width 0.2) (layer "F.Cu")`, `(width 0.2) (layer "In1.Cu")`, 1)
	_, _, run := f3board(t, source)
	data := run(0, nil, "drc")["data"].(obj)
	if data["counts"].(obj)["unconnected"] != 0.0 {
		t.Fatal(data)
	}
	fp := run(0, nil, "inspect")["data"].(obj)["footprints"].([]any)[0].(obj)
	if fp["movable"] != true || fp["rotatable"] != true || fp["flippable"] != false {
		t.Fatal(fp["capabilities"])
	}
	run(5, obj{"baseRevision": 0, "operations": []obj{{"op": "flip", "id": f3id(2)}}}, "plan", "--input", "-")
	run(0, obj{"baseRevision": 0, "operations": []obj{{"op": "rotate", "id": f3id(2), "degrees": "90"}}}, "plan", "--input", "-")
}

func TestF3StrokeRing(t *testing.T) {
	source := f3source(t, fmt.Sprintf(`(segment (start 10.4 10.4) (end 10.5 10.4) (width 0.1) (layer "F.Cu") (net 2) (uuid "%s"))`, f3id(41)))
	polygon := `(gr_poly (pts (xy -0.4 -0.4) (xy 0.4 -0.4) (xy 0.4 0.4) (xy -0.4 0.4)) (width 0) (fill yes))`
	source = strings.Replace(source, polygon, `(gr_circle (center 0 0) (end 1 0) (width 0.2) (fill no))`, 1)
	_, _, run := f3board(t, source)
	data := run(0, nil, "drc", "--clearance", "0.1mm")["data"].(obj)
	if data["counts"].(obj)["clearance"] != 0.0 {
		t.Fatal("stroked ring was filled", data)
	}
}

func f3External(run func(int, any, ...string) obj) obj {
	if run(0, nil, "doctor")["data"].(obj)["fullDrc"] != true {
		return nil
	}
	return run(0, nil, "drc", "--engine", "kicad")["data"].(obj)
}

func TestF3PadOnlyImpact(t *testing.T) {
	source := f3source(t, "")
	line := fmt.Sprintf(`(segment (start 10 10) (end 20 10) (width 0.2) (layer "F.Cu") (net 1) (uuid "%s") (locked yes))`, f3id(6))
	source = strings.Replace(source, line, "", 1)
	source = strings.Replace(source, `(at 20 10)`, `(at 10.8 10)`, 1)
	_, _, run := f3board(t, source)
	ops := []obj{{"op": "move", "id": f3id(2), "dx": "0mm", "dy": "1mm"}}
	impact := run(0, obj{"baseRevision": 0, "operations": ops}, "plan", "--input", "-")["data"].(obj)["connections"].(obj)
	nets := impact["netAnalysis"].(obj)["nets"].([]any)
	if len(nets) != 1 || nets[0].(obj)["beforeIslands"] != 1.0 || nets[0].(obj)["afterIslands"] != 2.0 {
		t.Fatal(impact)
	}
	run(5, obj{"baseRevision": 0, "placementRouting": "repair", "operations": ops}, "plan", "--input", "-")
}

func TestF3MultipleIslands(t *testing.T) {
	source := f3source(t, "")
	source = strings.Replace(source, `(primitives (gr_poly`, `(primitives (gr_poly (pts (xy 0.8 1) (xy 1.2 1) (xy 1.2 1.4) (xy 0.8 1.4)) (width 0) (fill yes)) (gr_poly`, 1)
	_, _, run := f3board(t, source)
	ops := []obj{{"op": "move", "id": f3id(2), "dx": "0mm", "dy": "1mm"}}
	impact := run(0, obj{"baseRevision": 0, "operations": ops}, "plan", "--input", "-")["data"].(obj)["connections"].(obj)
	if impact["complete"] != false || !strings.Contains(impact["reason"].(string), f3id(3)) {
		t.Fatal(impact)
	}
	run(5, obj{"baseRevision": 0, "placementRouting": "repair", "operations": ops}, "plan", "--input", "-")
	if run(0, nil, "inspect")["revision"] != 0.0 {
		t.Fatal("ambiguous reconnect modified state")
	}
}
