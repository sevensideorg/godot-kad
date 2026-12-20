package main

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"testing"
)

func TestStackup(t *testing.T) {
	board, original, run := boardFixture(t)
	var history []string
	edit := func(want int, ops ...obj) {
		t.Helper()
		result := run(want, obj{"baseRevision": len(history), "operations": ops}, "plan", "--input", "-")
		if want != 0 {
			return
		}
		p := result["data"].(obj)["plan"].(obj)
		run(0, p, "apply", "--input", "-")
		history = append(history, p["transaction"].(string))
	}
	stack := func(n int) obj { return obj{"op": "setStackup", "count": n, "thickness": "1.6mm"} }
	edit(2, stack(3))
	four := stack(4)
	four["gaps"] = []string{"0.2mm", "1mm", "0.2mm"}
	edit(2, four)
	four["gaps"] = []string{"0.2mm", "1.06mm", "0.2mm"}
	edit(0, four)
	run(0, nil, "save", "--revision", "1")
	track := func(layer, net string) obj {
		return obj{"op": "addTrack", "layer": layer, "net": net, "start": []string{"6mm", "7mm"}, "end": []string{"12mm", "7mm"}, "width": "0.25mm"}
	}
	edit(5, track("In3.Cu", "1"))
	edit(0, track("In1.Cu", "2"), track("In2.Cu", "2"), track("B.Cu", "3"))
	edit(5, stack(2))
	via := obj{"op": "addVia", "net": "2", "position": []string{"6mm", "7mm"}, "size": "0.7mm", "drill": "0.3mm"}
	edit(5, via) // touches B.Cu, even though both route endpoints are internal
	check := func(unconnected, dangling float64) {
		t.Helper()
		c := run(0, nil, "drc")["data"].(obj)["counts"].(obj)
		if c["unconnected"] != unconnected || c["dangling"] != dangling || c["clearance"] != 0.0 {
			t.Fatal(c)
		}
	}
	check(150, 54)
	via["position"] = []string{"5mm", "7mm"}
	bridge := track("In1.Cu", "2")
	bridge["end"] = via["position"]
	other := track("In2.Cu", "2")
	other["end"] = via["position"]
	edit(0, bridge, other, via)
	check(149, 52)
	run(0, nil, "save", "--revision", "3")
	otherPath, _, read := boardFixture(t)
	saved, err := os.ReadFile(board)
	if err != nil {
		t.Fatal(err)
	}
	writeFixture(t, otherPath, saved)
	data := read(0, nil, "inspect")["data"].(obj)
	if data["stackup"].(obj)["gaps"].([]any)[1] != 1060000.0 || !data["routingEnabled"].(bool) {
		t.Fatal("stack round trip")
	}
	doctor := read(0, nil, "doctor")["data"].(obj)
	if doctor["fullDrc"] == true {
		read(0, nil, "drc", "--engine", "kicad")
		out := filepath.Join(t.TempDir(), "fab")
		m := read(0, nil, "export", "--format", "gerber,drill", "--output", out)["data"].(obj)
		if len(m["gerberLayers"].([]any)) != 6 {
			t.Fatal("missing copper plots")
		}
		raw, err := os.ReadFile(filepath.Join(out, "実装 試験-job.gbrjob"))
		if err != nil || !bytes.Contains(raw, []byte("Copper,L2,Inr")) || !bytes.Contains(raw, []byte("Copper,L3,Inr")) {
			t.Fatal("incorrect inner copper numbering", err)
		}
		if os.Getenv("PCB_TEST_REVIEW") == "1" {
			plots := func() obj { return read(0, nil, "plots", "--directory", out)["data"].(obj) }
			review := plots()
			if len(review["layers"].([]any)) != 8 || len(review["issues"].([]any)) == 0 {
				t.Fatal("expected four copper layers, silk, edges, drills and a missing DRC warning")
			}
			layer := gerberName("実装 試験", "In1.Cu")
			if err := os.Remove(filepath.Join(out, layer)); err != nil {
				t.Fatal(err)
			}
			damaged := plots()
			if len(damaged["layers"].([]any)) != 7 || len(damaged["issues"].([]any)) <= len(review["issues"].([]any)) {
				t.Fatal("lost layer was not reported")
			}
		}
	}
	for rev := 3; rev < 6; rev++ {
		run(0, nil, "undo", "--transaction", history[5-rev], "--revision", strconv.Itoa(rev))
	}
	run(0, nil, "save", "--revision", "6")
	if raw, _ := os.ReadFile(board); !bytes.Equal(raw, original) {
		t.Fatal("stack undo changed original bytes")
	}
	custom, _, inspect := boardFixture(t)
	writeFixture(t, custom, bytes.ReplaceAll(saved, []byte(`"FR4"`), []byte(`"Custom dielectric"`)))
	if inspect(0, nil, "inspect")["data"].(obj)["stackup"].(obj)["editable"] != false {
		t.Fatal("custom stack was editable")
	}
	inspect(5, obj{"baseRevision": 0, "operations": []obj{stack(6)}}, "plan", "--input", "-")
	editZone := obj{"op": "addZone", "layer": "In2.Cu", "net": "2", "points": [][]string{{"0mm", "0mm"}, {"72mm", "0mm"}, {"72mm", "40mm"}, {"0mm", "40mm"}}}
	plan := read(0, obj{"baseRevision": 0, "operations": []obj{editZone}}, "plan", "--input", "-")["data"].(obj)["plan"]
	read(0, plan, "apply", "--input", "-")
	if zonePython() != "" && exec.Command(zonePython(), "-I", "-c", "import pcbnew; assert pcbnew.GetBuildVersion().startswith('9.')").Run() == nil {
		read(0, nil, "refill", "--revision", "1")
		read(0, nil, "save", "--revision", "2")
		read(5, obj{"baseRevision": 2, "operations": []obj{stack(2)}}, "plan", "--input", "-")
		if out, err := exec.Command(zonePython(), "-I", "-c", `import pcbnew,sys
b=pcbnew.LoadBoard(sys.argv[1])
assert b.GetCopperLayerCount()==4 and b.GetDesignSettings().GetBoardThickness()==1600000
assert any(z.GetLayer()==pcbnew.In2_Cu and z.GetFilledArea()>0 for z in b.Zones())`, otherPath).CombinedOutput(); err != nil {
			t.Fatal(err, string(out))
		}
	}
}
