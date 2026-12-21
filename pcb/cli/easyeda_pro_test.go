package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func proFixture(t *testing.T) map[string][]byte {
	t.Helper()
	files := map[string][]byte{}
	for kind, ext := range map[string]string{"symbol": "esym", "footprint": "efoo", "device": "edevice"} {
		b, err := os.ReadFile("../tests/fixtures/easyeda-pro/demo." + ext)
		if err != nil {
			t.Fatal(err)
		}
		files[kind] = b
	}
	return files
}

func TestProDocuments(t *testing.T) {
	files := proFixture(t)
	converted, ids, err := convertPro(files, "ProDemo", "U")
	if err != nil || ids["symbol"] != "pro-symbol" || !bytes.Contains(converted["device"], []byte("DEMO||3")) {
		t.Fatal(ids, err)
	}
	var symbol struct{ Pins map[string]obj }
	json.Unmarshal(converted["symbol"], &symbol)
	if len(symbol.Pins) != 3 || symbol.Pins["3"]["type"] != "power_in" {
		t.Fatal(symbol)
	}
	for _, change := range []struct{ kind, old, new string }{
		{"device", `"Footprint":"pro-footprint"`, `"Footprint":"wrong"`},
		{"symbol", `"value":"3"`, `"value":"99"`},
		{"symbol", `"value":"Ground"`, `"value":"unknown"`},
		{"symbol", `"value":"2"`, `"value":"1"`},
		{"footprint", `"specialPad":[]`, `"specialPad":[{}]`},
		{"footprint", `"padOffsetX":0`, `"padOffsetX":"invalid"`},
		{"footprint", `"layerId":3`, `"layerId":99`},
		{"footprint", `"type":"LINE"`, `"type":"UNKNOWN"`},
		{"footprint", `"holeType":"SLOT"`, `"holeType":"RECT"`},
		{"footprint", `"radius":5`, `"radius":500`},
		{"footprint", `"plated":true`, `"plated":"true"`},
		{"footprint", `"hole":{"holeType":"ROUND","width":0,"height":0}`, `"hole":4`},
		{"footprint", `"topSolderExpansion":2`, `"topSolderExpansion":{}`},
	} {
		t.Run(change.kind+change.old, func(t *testing.T) {
			copy := proFixture(t)
			copy[change.kind] = bytes.Replace(copy[change.kind], []byte(change.old), []byte(change.new), 1)
			if _, _, err := convertPro(copy, "ProDemo", "U"); err == nil {
				t.Fatal("invalid document accepted")
			}
		})
	}
	for _, raw := range []string{
		`["DOCTYPE","FOOTPRINT","1.0"]`,
		`{"type":"DOCHEAD"}||{"docType":"PCB","uuid":"x"}`,
		`{"type":"DOCHEAD"}||{"docType":"FOOTPRINT","uuid":"x"}` + "\n" + `{"type":"PAD","id":"p"}||null`,
		string(files["footprint"]) + `{"type":"PAD","id":"pad1"}||{}`,
		string(files["footprint"]) + `{"type":"PAD","id":"other"}||{}junk`,
		string(files["footprint"]) + string(files["footprint"]),
	} {
		if _, err := readPro([]byte(raw), "FOOTPRINT"); err == nil {
			t.Fatal("invalid snapshot accepted", raw)
		}
	}
	bad := proFixture(t)
	bad["footprint"] = append(bad["footprint"], []byte(`{"type":"ATTR","id":"visible"}||{"valueVisible":true}`)...)
	if _, _, err := convertPro(bad, "ProDemo", "U"); err == nil {
		t.Fatal("visible attribute discarded")
	}
	bom := append([]byte{0xef, 0xbb, 0xbf}, bytes.ReplaceAll(files["footprint"], []byte("\n"), []byte("\r\n"))...)
	if _, err := readPro(bom, "FOOTPRINT"); err != nil {
		t.Fatal("Windows snapshot rejected", err)
	}
}

func TestProPathGeometry(t *testing.T) {
	for _, angle := range []float64{90, -90, 270, -270} {
		path, err := proPath([]any{0., 0., "ARC", angle, 100., 100.})
		if err != nil {
			t.Fatal(err)
		}
		s, err := stdSVG(path, 0, 0)
		if err != nil || len(s) != 2 || s[1].kind != "arc" || s[1].pts[2].sub(stdPoint{2.54, -2.54}).length() > 1e-9 {
			t.Fatal(s, err)
		}
		// Independent quarter-circle midpoint in screen coordinates.
		if angle == 90 && s[1].pts[1].sub(stdPoint{2.54 / math.Sqrt(2), -2.54 * (1 - 1/math.Sqrt(2))}).length() > 1e-6 {
			t.Fatal("arc sweep reversed")
		}
	}
	points, err := proPolygon([]any{"CIRCLE", 40., 50., 100.})
	if err != nil || len(points) < 100 {
		t.Fatal(len(points), err)
	}
	for i, p := range points {
		q := points[(i+1)%len(points)]
		center := stdPoint{1.016, -1.27}
		if math.Abs(p.sub(center).length()-2.54) > 1e-6 || 2.54-p.add(q).mul(.5).sub(center).length() > stdTolerance+1e-8 {
			t.Fatal("circle tolerance exceeded", p)
		}
	}
	for _, path := range [][]any{{0., 0., "ARC", 0., 10., 10.}, {0., 0., "L"}, {"R", 0., 0., 10., 10., 0., 20.}, {0., 0., "CARC", 90., 10., 10.}} {
		if _, err := proPath(path); err == nil {
			t.Fatal("invalid path accepted", path)
		}
	}
}

func TestProImportWorkflow(t *testing.T) {
	board, _, run := boardFixture(t)
	dir := t.TempDir()
	manifest, err := filepath.Abs("../tests/fixtures/easyeda-pro/import.json")
	if err != nil {
		t.Fatal(err)
	}
	result := run(0, nil, "part", "import", "--input", manifest, "--output", dir)["data"].(obj)
	if result["readOnly"] != true || len(result["files"].(obj)) != 6 {
		t.Fatal(result)
	}
	dest := result["path"].(string)
	for kind, source := range proFixture(t) {
		b, err := os.ReadFile(filepath.Join(dest, "source-"+kind+".jsonl"))
		if err != nil || !bytes.Equal(source, b) {
			t.Fatal("source not retained", kind, err)
		}
	}
	run(4, nil, "part", "import", "--input", manifest, "--output", dir)
	library := filepath.Join(dest, "ProDemo.pretty")
	// Exercise custom copper and NPTH with an independent KiCad parser below.
	var polygon obj
	json.Unmarshal([]byte(`{"centerX":200,"centerY":100,"layerId":1,"num":"4","padAngle":45,"hole":null,"defaultPad":{"padType":"POLYGON","path":[180,80,"L",220,80,220,120,180,120,180,80]},"plated":true}`), &polygon)
	var hole obj
	json.Unmarshal([]byte(`{"centerX":0,"centerY":0,"layerId":47,"num":"","padAngle":90,"hole":{"holeType":"SLOT","width":80,"height":30},"defaultPad":{"padType":"OVAL","width":100,"height":60},"plated":false}`), &hole)
	extra, e := proFootprint(proDocument{Kind: "FOOTPRINT", Records: []proRecord{{"PAD", "custom", polygon}, {"PAD", "hole", hole}}}, "ProExtra")
	if e != nil {
		t.Fatal(e)
	}
	if e = os.WriteFile(filepath.Join(library, "ProExtra.kicad_mod"), extra, 0600); e != nil {
		t.Fatal(e)
	}
	definition, err := inputFile(filepath.Join(dest, "symbol.json"))
	if err != nil {
		t.Fatal(err)
	}
	plan := run(0, obj{"baseRevision": 0, "operations": []obj{{"op": "defineSymbol", "id": "ProDemo", "definition": definition}}}, "plan", "--input", "-")["data"].(obj)["plan"]
	run(0, plan, "apply", "--input", "-")
	plan = run(0, obj{"baseRevision": 1, "operations": []obj{{"op": "addFootprint", "package": "ProDemo:ProDemo", "ref": "U99", "position": []string{"50mm", "30mm"}}}}, "plan", "--input", "-", "--library-dir", dest)["data"].(obj)["plan"]
	run(0, plan, "apply", "--input", "-")
	run(0, nil, "save", "--revision", "2")
	b, err := os.ReadFile(board)
	if err != nil || !bytes.Contains(b, []byte("roundrect_rratio")) || !bytes.Contains(b, []byte("drill oval")) {
		t.Fatal("geometry lost on placement/save", err)
	}
	if python := zonePython(); python != "" {
		code := `import pcbnew,sys
fp=pcbnew.FootprintLoad(sys.argv[1],"ProDemo")
p={p.GetNumber():p for p in fp.Pads()}
assert len(p)==3
assert p["1"].GetShape()==pcbnew.PAD_SHAPE_ROUNDRECT
assert abs(p["1"].GetRoundRectRadiusRatio()-.125)<1e-8
assert abs(pcbnew.ToMM(p["1"].GetPosition().x)+2.54)<1e-6
assert abs(pcbnew.ToMM(p["1"].GetPosition().y)+1.27)<1e-6
assert abs(p["1"].GetOrientationDegrees()-90)<1e-6
assert abs(pcbnew.ToMM(p["1"].GetLocalSolderMaskMargin())-.0508)<1e-6
assert abs(pcbnew.ToMM(p["2"].GetLocalSolderMaskMargin())-.0762)<1e-6
assert p["2"].IsOnLayer(pcbnew.B_Cu) and not p["2"].IsOnLayer(pcbnew.F_Cu)
drill=p["3"].GetDrillSize()
assert abs(pcbnew.ToMM(drill.x)-2.032)<1e-6 and abs(pcbnew.ToMM(drill.y)-.762)<1e-6
extra=pcbnew.FootprintLoad(sys.argv[1],"ProExtra")
custom=next(p for p in extra.Pads() if p.GetNumber()=="4")
hole=next(p for p in extra.Pads() if p.GetNumber()=="")
assert custom.GetShape()==pcbnew.PAD_SHAPE_CUSTOM
assert abs(pcbnew.ToMM(custom.GetPosition().x)-5.08)<1e-6
assert abs(pcbnew.ToMM(custom.GetPosition().y)+2.54)<1e-6
box=custom.GetEffectivePolygon(pcbnew.F_Cu).BBox()
assert abs(pcbnew.ToMM(box.GetWidth())-1.016)<.00001
assert abs(pcbnew.ToMM(box.GetHeight())-1.016)<.00001
assert hole.GetAttribute()==pcbnew.PAD_ATTRIB_NPTH
assert abs(pcbnew.ToMM(hole.GetDrillSize().x)-2.032)<1e-6
`
		if out, e := exec.Command(python, "-I", "-c", code, library).CombinedOutput(); e != nil {
			t.Fatalf("KiCad geometry oracle: %v %s", e, out)
		}
	}
	if cli, e := exec.LookPath("kicad-cli"); e == nil {
		if out, e := exec.Command(cli, "fp", "export", "svg", "--output", filepath.Join(dir, "svg"), library).CombinedOutput(); e != nil {
			t.Fatalf("KiCad rejected Pro footprint: %v %s", e, out)
		}
	}
	// Imported custom copper is shape-read-only, but rigid placement is usable.
	var placedID string
	transactions := []string{}
	for i, op := range []obj{
		{"op": "addFootprint", "package": "ProDemo:ProExtra", "ref": "U98", "position": []string{"40mm", "20mm"}},
		{"op": "move", "dx": "1mm", "dy": "0mm"},
		{"op": "rotate", "degrees": "90"},
		{"op": "flip"},
	} {
		if i > 0 {
			op["id"] = placedID
		}
		p := run(0, obj{"baseRevision": i + 2, "operations": []obj{op}}, "plan", "--input", "-", "--library-dir", dest)["data"].(obj)["plan"].(obj)
		transactions = append(transactions, p["transaction"].(string))
		run(0, p, "apply", "--input", "-")
		run(0, nil, "save", "--revision", fmt.Sprint(i+3))
		if i == 0 {
			for _, raw := range run(0, nil, "inspect")["data"].(obj)["footprints"].([]any) {
				fp := raw.(obj)
				if fp["ref"] == "U98" {
					placedID = fp["id"].(string)
					if fp["movable"] != true || fp["editable"] != false {
						t.Fatal(fp)
					}
				}
			}
			if placedID == "" {
				t.Fatal("imported custom footprint missing")
			}
		}
	}
	for i := 0; i < 4; i++ {
		run(0, nil, "undo", "--revision", fmt.Sprint(6+i), "--transaction", transactions[3-i])
	}
	run(0, nil, "save", "--revision", "10")
	if restored, e := os.ReadFile(board); e != nil || !bytes.Equal(restored, b) {
		t.Fatal("Pro placement undo changed source", e)
	}
	bad := proFixture(t)["footprint"]
	source, input := filepath.Join(dir, "bad.efoo"), filepath.Join(dir, "bad.json")
	os.WriteFile(source, []byte(strings.Replace(string(bad), `"type":"LINE"`, `"type":"UNKNOWN"`, 1)), 0600)
	writeJSON(input, obj{"id": "BadPro", "version": "1", "format": "easyeda-pro", "source": "synthetic", "rights": permission{"allowed", "allowed", "allowed", "allowed", "MIT fixture"}, "files": obj{"footprint": source}})
	run(5, nil, "part", "import", "--input", input, "--output", dir)
	if _, e := os.Stat(filepath.Join(dir, "assets", "cad", "BadPro", "1")); !os.IsNotExist(e) {
		t.Fatal("failed Pro import left a published version")
	}
}
