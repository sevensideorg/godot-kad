package main

import (
	"bytes"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestStdPathGeometry(t *testing.T) {
	segments, e := stdSVG("M10,20 h10 v10 l-10,0 z M30 20 q10,-10 20,0 t20,0 C80 20 90 20 100 20 S110 20 120 20", 10, 20)
	if e != nil || len(segments) != 10 {
		t.Fatal(len(segments), e)
	}
	if segments[2].pts[1].sub(stdPoint{2.54, 2.54}).length() > 1e-9 {
		t.Fatal(segments)
	}
	for _, flags := range []string{"0 0", "0 1", "1 0", "1 1"} {
		s, e := stdSVG("M0 0 A10 10 0 "+flags+" 10 10", 0, 0)
		if e != nil || len(s) != 2 || s[1].kind != "arc" {
			t.Fatal(s, e)
		}
		mid := s[1].pts[1]
		if math.IsNaN(mid.x) || math.IsNaN(mid.y) {
			t.Fatal(s)
		}
	}
	ellipse, e := stdSVG("M0 0 A10 20 30 0 1 10 20", 0, 0)
	if e != nil || len(ellipse) < 10 {
		t.Fatal(len(ellipse), e)
	}
	for _, s := range []string{"M0 0 X5 5", "M0 0 A5 5 0 3 0 10 10", "M0 0 C1 2", "L0 0", "M0 0 @ 10 10"} {
		if _, e := stdSVG(s, 0, 0); e == nil {
			t.Fatal("invalid path accepted", s)
		}
	}
}
func richStdFootprint() obj {
	return obj{"head": obj{"docType": "4", "x": 100, "y": 100}, "shape": []any{
		"PAD~POLYGON~100~100~8~8~1~~1~0~96 96 104 96 104 104 96 104~0~poly",
		"PAD~OVAL~120~100~8~16~11~~2~2~~0~slot~12~120 96 120 104~Y",
		"PAD~ELLIPSE~140~100~12~8~2~~3~0~~30~ellipse",
		"HOLE~100~120~4~hole",
		"RECT~90~140~20~4~3~rect",
		"CIRCLE~100~100~6~0.5~3~circle",
		"ARC~0.5~4~~M 95 100 A 10 10 0 1 1 105 110~~arc",
		"TEXT~L~100~100~0.5~30~none~3~~5~ABC~M 90 90 C 91 92 93 94 95 95~~text",
		"TEXT~P~100~80~0.5~0~none~3~~5~J?~~~reference",
		"SOLIDREGION~3~~90 120 95 120 95 125 90 125~solid~region",
		"SOLIDREGION~10~~130 120 140 120 140 125 130 125~cutout~cut",
		"DIMENSION~12~M 90 130 h60~dimension",
		"COPPERAREA~0.4~1~~150 90 170 90 170 100 150 100~0.5~solid~zone~spoke~none~[]",
		"COPPERAREA~0.4~2~~150 110 170 110 170 120 150 120~0.5~none~zone2~direct~none~[]",
	}}
}
func TestStdRichImport(t *testing.T) {
	board, _, run := boardFixture(t)
	dir := t.TempDir()
	source := filepath.Join(dir, "rich.json")
	writeJSON(source, richStdFootprint())
	input := filepath.Join(dir, "manifest.json")
	writeJSON(input, obj{"id": "Rich", "version": "1", "format": "easyeda-std", "source": "synthetic Std geometry fixture", "rights": permission{"allowed", "allowed", "allowed", "allowed", "MIT fixture"}, "files": obj{"footprint": source}})
	result := run(0, nil, "part", "import", "--input", input, "--output", dir)["data"].(obj)
	if result["readOnly"] != true {
		t.Fatal(result)
	}
	library := filepath.Join(dir, "assets", "cad", "Rich", "1", "Rich.pretty")
	raw, err := os.ReadFile(filepath.Join(library, "Rich.kicad_mod"))
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"custom", "drill oval 1.016000 3.048000", "fp_curve", "fp_arc", "Edge.Cuts", "fp_poly", "REF**", "(zone"} {
		if !bytes.Contains(raw, []byte(want)) {
			t.Fatal("lost shape", want)
		}
	}
	// Add without changing copper primitives, then retain the read-only placement.
	added := run(0, obj{"baseRevision": 0, "operations": []obj{{"op": "addFootprint", "package": "Rich:Rich", "ref": "J99", "position": []string{"50mm", "30mm"}}}}, "plan", "--input", "-", "--library-dir", filepath.Dir(library))["data"].(obj)["plan"]
	run(0, added, "apply", "--input", "-")
	parts := run(0, nil, "query", "--filter", "J99")["data"].(obj)["items"].([]any)
	if len(parts) != 1 || parts[0].(obj)["editable"] != false {
		t.Fatal(parts)
	}
	run(0, nil, "save", "--revision", "1")
	saved, e := os.ReadFile(board)
	if e != nil || !bytes.Contains(saved, []byte("primitives")) || !bytes.Contains(saved, []byte("drill oval")) {
		t.Fatal("geometry changed on save", e)
	}
	if python := zonePython(); python != "" {
		code := `import pcbnew,sys
fp=pcbnew.FootprintLoad(sys.argv[1],"Rich")
pads={p.GetNumber():p for p in fp.Pads()}
assert len(pads)==4, list(pads)
d=pads["2"].GetDrillSize()
assert abs(pcbnew.ToMM(d.x)-1.016)<1e-6 and abs(pcbnew.ToMM(d.y)-3.048)<1e-6
assert pads["1"].GetShape()==pcbnew.PAD_SHAPE_CUSTOM
assert pads["3"].GetShape()==pcbnew.PAD_SHAPE_CUSTOM
`
		if out, e := exec.Command(python, "-I", "-c", code, library).CombinedOutput(); e != nil {
			t.Fatalf("KiCad pad geometry: %v %s", e, out)
		}
	}
	cli, e := exec.LookPath("kicad-cli")
	if e != nil {
		t.Skip("KiCad parser unavailable")
	}
	cmd := exec.Command(cli, "fp", "export", "svg", "--output", filepath.Join(dir, "svg"), library)
	if out, e := cmd.CombinedOutput(); e != nil {
		t.Fatalf("KiCad rejected geometry: %v %s", e, out)
	}
	if matches, _ := filepath.Glob(filepath.Join(dir, "svg", "*.svg")); len(matches) != 1 {
		t.Fatal(matches)
	}
}
func TestStdPadValidation(t *testing.T) {
	for _, row := range []string{
		"PAD~POLYGON~0~0~4~4~1~~1~0~-2 -2 2 2 2 -2 -2 2~0~bad",
		"PAD~OVAL~0~0~8~16~11~~1~2~~0~slot~12~0 -5 0 5~Y",
	} {
		if _, err := stdPad(strings.Split(row, "~"), 0, 0); err == nil {
			t.Fatal("bad polygon/slot accepted")
		}
	}
	row := "PAD~RECT~0~0~8~16~11~~1~2~~30~slot~12~0 -4 0 4~Y"
	if _, err := stdPad(strings.Split(row, "~"), 0, 0); err != nil {
		t.Fatal(err)
	}
}
