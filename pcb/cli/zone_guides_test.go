package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"testing"
)

// One front fill with a hole, a disjoint island of the same zone and
// a back track under the main fill. Neither the outline nor the retraced
// bridge across the notch should count as copper.
func TestZoneGuides(t *testing.T) {
	board, _, run := boardFixture(t)
	const source = `(kicad_pcb (version 20241229) (generator "test")
 (layers (0 "F.Cu" signal) (2 "B.Cu" signal) (25 "Edge.Cuts" user))
 (net 0 "") (net 1 "GND") (net 2 "SIG")
 (gr_rect (start 0 0) (end 30 24) (layer "Edge.Cuts"))
 (segment (start 2 3) (end 3 3) (width 0.2) (layer "F.Cu") (net 1) (uuid "ba67b3ca-f94e-4512-8ebd-b9b134893751"))
 (segment (start 14 4) (end 17 4) (width 0.2) (layer "F.Cu") (net 1) (uuid "ba67b3ca-f94e-4512-8ebd-b9b134893752"))
 (segment (start 8 9) (end 11 9) (width 0.2) (layer "F.Cu") (net 1) (uuid "ba67b3ca-f94e-4512-8ebd-b9b134893753"))
 (segment (start 2 3) (end 3 3) (width 0.2) (layer "B.Cu") (net 1) (uuid "ba67b3ca-f94e-4512-8ebd-b9b134893754"))
 (zone (net 1) (net_name "GND") (layer "F.Cu") (uuid "bba4a60a-6574-4e85-a2b7-26919a898c47")
   (connect_pads yes (clearance 0.4)) (min_thickness 0.2)
   (fill yes (thermal_gap 0.3) (thermal_bridge_width 0.35))
   (polygon (pts (xy 1 1) (xy 29 1) (xy 29 22) (xy 1 22)))
   (filled_polygon (layer "F.Cu") (pts (xy 1 1) (xy 20 1) (xy 20 20) (xy 1 20)
    (xy 1 12) (xy 6 12) (xy 6 6) (xy 13 6) (xy 13 12) (xy 6 12) (xy 1 12)
    (xy 1 6) (xy 4 6) (xy 4 5) (xy 1 5)))
   (filled_polygon (layer "F.Cu") (island) (pts (xy 24 2) (xy 26 2) (xy 26 4) (xy 24 4)))))`
	if err := os.WriteFile(board, []byte(source), 0600); err != nil {
		t.Fatal(err)
	}
	guides := func(req obj) obj {
		t.Helper()
		req["command"] = "guides"
		req["revision"] = 0
		cmd := exec.Command(os.Getenv("PCB_CLI"), "bridge", "--board", board)
		raw, err := json.Marshal(req)
		if err != nil {
			t.Fatal(err)
		}
		cmd.Stdin = bytes.NewReader(append(raw, '\n'))
		out, err := cmd.Output()
		var result obj
		if err != nil || json.Unmarshal(out, &result) != nil || result["ok"] != true {
			t.Fatalf("guides: %v %.300s", err, out)
		}
		return result["data"].(obj)
	}
	// Main pour joins two tracks. The hole track, back track, and island
	// remain separate, yielding four components and three missing links.
	links := guides(obj{})["links"].([]any)
	if len(links) != 3 {
		t.Fatalf("wrong islands: %v", links)
	}
	probe := func(net, layer, x, y, end string, want string) {
		t.Helper()
		leg := obj{"layer": layer, "width": "0.2mm", "start": []string{x, y}, "end": []string{end, y}}
		hits := guides(obj{"net": net, "clearance": "0.2mm", "draft": []obj{leg}})["hits"].([]any)
		if want == "" && len(hits) == 0 {
			return
		}
		if len(hits) != 1 {
			t.Fatalf("expected gap %q, got %v", want, hits)
		}
		hit := hits[0].(obj)
		if hit["zone"] != true || hit["actual"] != want || hit["required"] != "400000" || hit["position"] == nil {
			t.Fatalf("wrong gap: %v", hit)
		}
	}
	probe("2", "F.Cu", "7mm", "7mm", "9mm", "")
	probe("2", "F.Cu", "7mm", "6.5mm", "9mm", "")
	probe("2", "F.Cu", "7mm", "6.4mm", "9mm", "300000")
	probe("2", "F.Cu", "2mm", "5.5mm", "3mm", "")
	probe("2", "F.Cu", "7mm", "7mm", "15mm", "0")
	probe("2", "F.Cu", "21mm", "3mm", "22mm", "")
	probe("2", "F.Cu", "25mm", "3mm", "25.5mm", "0")
	probe("2", "B.Cu", "25mm", "3mm", "25.5mm", "")
	probe("2", "via", "25mm", "3mm", "25.5mm", "0")
	probe("1", "F.Cu", "25mm", "3mm", "25.5mm", "")
	if run(0, nil, "inspect")["revision"] != 0.0 {
		t.Fatal("guide changed board revision")
	}
}
