package main

import (
	"bytes"
	"context"
	"encoding/xml"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func readRenderPNG(t *testing.T, path string) image.Image {
	t.Helper()
	f, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	im, err := png.Decode(f)
	if err != nil {
		t.Fatal(err)
	}
	return im
}
func sampleRender(im image.Image, meta obj, p point2) color.NRGBA {
	origin := meta["originPx"].([]any)
	k := meta["pixelsPerMm"].(float64)
	x, y := int(math.Round(origin[0].(float64)+p.X*k)), int(math.Round(origin[1].(float64)+p.Y*k))
	return color.NRGBAModel.Convert(im.At(x, y)).(color.NRGBA)
}

func TestSoftwareGeometry(t *testing.T) {
	board, before, run := geometryFixture(t)
	dir := filepath.Dir(board)
	for phase := 0; phase < 3; phase++ {
		fp := geometryPart(t, run(0, nil, "inspect"))
		out := filepath.Join(dir, fmt.Sprintf("geometry-%d.png", phase))
		meta := run(0, nil, "render", "--backend", "software", "--focus", geometryID, "--width", "1600", "--height", "1000", "--output", out)["data"].(obj)
		im := readRenderPNG(t, out)
		at := renderPoint(fp["position"])
		angle := -renderNumber(fp["angle"]) * math.Pi / 180
		pads := fp["pads"].([]any)
		pad := pads[0].(obj)
		centre := at.Add(renderPoint(pad["local"]).Rotate(angle))
		rot := -renderNumber(pad["angle"]) * math.Pi / 180
		for i, p := range []point2{{X: -.7, Y: .7}, {X: .7, Y: .7}, {X: 1.6, Y: .3}, {X: 2.2}} {
			if pad["geometryMirrored"] == true {
				p.Y = -p.Y
			}
			c := sampleRender(im, meta, centre.Add(p.Rotate(rot)))
			copper := c.R > 200 && c.G < 130 && c.B < 130
			if fp["layer"] == "B.Cu" {
				copper = c.B > 200 && c.R < 140
			}
			if copper != (i == 0 || i == 3) {
				t.Fatalf("phase %d probe %d: %v", phase, i, c)
			}
		}
		bore := sampleRender(im, meta, at)
		if bore.R != 6 || bore.G != 11 || bore.B != 17 {
			t.Fatal("NPTH missing", phase, bore)
		}
		if phase < 2 {
			op := obj{"op": "rotate", "id": geometryID, "degrees": "90"}
			if phase == 1 {
				op = obj{"op": "flip", "id": geometryID}
			}
			plan := run(0, obj{"baseRevision": phase, "operations": []obj{op}}, "plan", "--input", "-")["data"].(obj)["plan"]
			run(0, plan, "apply", "--input", "-")
		}
	}
	if after, _ := os.ReadFile(board); !bytes.Equal(before, after) {
		t.Fatal("render or unsaved transforms wrote board")
	}
}

func TestSoftwareRenderContract(t *testing.T) {
	board, before, run := boardFixture(t)
	dir := filepath.Dir(board)
	for _, args := range [][]string{{"--backend", "bad"}, {"--backend", "software", "--view", "3d"}, {"--width", "1000000000"}, {"--height", "0"}, {"--backend", "godot", "--output", filepath.Join(dir, "bad.svg")}} {
		if !strings.Contains(strings.Join(args, " "), "--output") {
			args = append(args, "--output", filepath.Join(dir, "bad.png"))
		}
		run(2, nil, append([]string{"render"}, args...)...)
	}
	for _, view := range []string{"pcb", "schematic"} {
		for _, ext := range []string{"png", "svg"} {
			out := filepath.Join(dir, view+"."+ext)
			meta := run(0, nil, "render", "--view", view, "--focus", "U1", "--output", out)["data"].(obj)
			if meta["renderer"] != "software/1" || meta["backend"] != "software" {
				t.Fatal(meta)
			}
			for _, target := range renderList(meta["targets"]) {
				if target["id"] == meta["focus"] {
					p := target["centerPx"].([]any)
					if p[0] != float64(720) || p[1] != float64(450) {
						t.Fatal("focus moved off center", target)
					}
				}
			}
			if ext == "png" {
				im := readRenderPNG(t, out)
				if im.Bounds().Dx() != 1440 {
					t.Fatal(im.Bounds())
				}
			} else {
				raw, _ := os.ReadFile(out)
				d := xml.NewDecoder(bytes.NewReader(raw))
				for {
					_, err := d.Token()
					if err == io.EOF {
						break
					}
					if err != nil {
						t.Fatal(err)
					}
				}
			}
			run(4, nil, "render", "--output", out)
		}
	}
	if after, _ := os.ReadFile(board); !bytes.Equal(before, after) {
		t.Fatal("render changed source")
	}
}

func TestSoftwareArcsZonesAndJapanese(t *testing.T) {
	if os.Getenv("PCB_CLI") == "" {
		t.Skip("built CLI required")
	}
	dir := t.TempDir()
	created := runFixtureCLI(t, "", 0, nil, "new", "--directory", dir, "--name", "Paths")
	board := created["data"].(obj)["board"].(string)
	raw, err := os.ReadFile(board)
	if err != nil {
		t.Fatal(err)
	}
	addition := `
(net 1 "GND")
(arc (start 20 20) (mid 25 15) (end 30 20) (width 0.4) (layer "F.Cu") (net 1) (uuid "b1000000-0000-4000-8000-000000000001"))
(gr_circle (center 50 20) (end 52 20) (stroke (width 0.05) (type default)) (fill none) (layer "Edge.Cuts") (uuid "b1000000-0000-4000-8000-000000000002"))
(gr_text "基板・回路図 信号" (at 15 5) (layer "F.SilkS") (uuid "b1000000-0000-4000-8000-000000000003") (effects (font (size 1 1) (thickness 0.15))))
(zone (net 1) (net_name "GND") (layer "F.Cu") (uuid "b1000000-0000-4000-8000-000000000004") (hatch edge 0.5) (connect_pads (clearance 0.25)) (min_thickness 0.2) (fill yes)
 (polygon (pts (xy 60 3) (xy 68 3) (xy 68 8) (xy 60 8)))
 (filled_polygon (layer "F.Cu") (pts (xy 60 3) (xy 68 3) (xy 68 8) (xy 60 8) (xy 60 3) (xy 62 4) (xy 62 6) (xy 64 6) (xy 64 4) (xy 62 4) (xy 60 3))))
`
	raw = append(bytes.TrimSuffix(bytes.TrimSpace(raw), []byte(")")), []byte(addition+")\n")...)
	if err := os.WriteFile(board, raw, 0600); err != nil {
		t.Fatal(err)
	}
	run := func(args ...string) obj { return runFixtureCLI(t, board, 0, nil, args...) }
	out := filepath.Join(dir, "paths.png")
	meta := run("render", "--output", out)["data"].(obj)
	im := readRenderPNG(t, out)
	if c := sampleRender(im, meta, point2{X: 25, Y: 15}); c.R < 200 || c.G > 130 {
		t.Fatal("arc midpoint missing", c)
	}
	for _, p := range []point2{{X: 25, Y: 20}, {X: 63, Y: 5}} {
		if c := sampleRender(im, meta, p); c.R != 20 || c.G != 28 || c.B != 40 {
			t.Fatal("filled arc centre or lost zone hole", p, c)
		}
	}
	if c := sampleRender(im, meta, point2{X: 61, Y: 4.5}); c.R < c.G+30 {
		t.Fatal("zone fill missing", c, meta)
	}
	if c := sampleRender(im, meta, point2{X: 50, Y: 20}); c.R != 14 || c.G != 19 || c.B != 28 {
		t.Fatal("board cutout missing", c)
	}
	svg := filepath.Join(dir, "paths.svg")
	r := run("render", "--output", svg)["data"].(obj)
	b, _ := os.ReadFile(svg)
	if !bytes.Contains(b, []byte("基板・回路図 信号")) || len(r["missingGlyphs"].([]any)) != 0 {
		t.Fatal("Japanese missing", r)
	}
}

func TestSoftwareEmptySheets(t *testing.T) {
	circuit := obj{"symbols": []any{}, "sheets": obj{"child": obj{"parent": "", "name": "Power 基板"}}}
	for _, sheet := range []string{"", "child"} {
		job := obj{"board": obj{"circuit": circuit}, "view": "schematic", "sheet": sheet}
		s, _, err := softwareRenderScene(context.Background(), job, 640, 480)
		if err != nil {
			t.Fatal(err)
		}
		var svg bytes.Buffer
		if err := s.canvas.SVG(context.Background(), &svg); err != nil {
			t.Fatal(err)
		}
		want := "Add a symbol to start a circuit"
		if sheet == "" {
			want = "Power 基板"
		}
		if !bytes.Contains(svg.Bytes(), []byte(want)) {
			t.Fatal("empty sheet information missing from viewport", sheet)
		}
	}
}

func TestSoftwareMixedPadLayers(t *testing.T) {
	board, original, run := boardFixture(t)
	const id = "a2000000-0000-4000-8000-000000000001"
	module := `(footprint "Review:Mixed" (layer "F.Cu") (uuid "` + id + `") (at 20 20)
 (property "Reference" "JX" (at 0 -3) (layer "F.SilkS") (effects (font (size 1 1))))
 (property "Value" "Mixed" (at 0 3) (layer "F.Fab") (effects (font (size 1 1))))
 (pad "1" smd rect (at -2 0) (size 2 2) (layers "F.Cu") (uuid "a2000000-0000-4000-8000-000000000002"))
 (pad "2" smd rect (at 2 0) (size 2 2) (layers "B.Cu") (uuid "a2000000-0000-4000-8000-000000000003")))`
	raw := append(bytes.TrimSuffix(bytes.TrimSpace(original), []byte(")")), []byte(module+")\n")...)
	if err := os.WriteFile(board, raw, 0600); err != nil {
		t.Fatal(err)
	}
	for phase := 0; phase < 3; phase++ {
		var part obj
		for _, fp := range renderList(run(0, nil, "inspect")["data"].(obj)["footprints"]) {
			if fp["id"] == id {
				part = fp
			}
		}
		if part == nil {
			t.Fatal("missing mixed-layer footprint")
		}
		out := filepath.Join(filepath.Dir(board), fmt.Sprintf("mixed-%d.png", phase))
		meta := run(0, nil, "render", "--focus", id, "--output", out)["data"].(obj)
		im := readRenderPNG(t, out)
		for _, pad := range renderList(part["pads"]) {
			p := renderPoint(part["position"]).Add(renderPoint(pad["local"]).Rotate(renderAngle(part["angle"]))).Add(point2{X: .65, Y: .65}.Rotate(renderAngle(pad["angle"])))
			got := sampleRender(im, meta, p)
			want := color.NRGBA{242, 92, 85, 255}
			if stringSlice(pad["layers"])[0] == "B.Cu" {
				want = color.NRGBA{81, 139, 255, 255}
			}
			if got != want {
				t.Fatalf("phase %d pad %v: %v != %v", phase, pad["number"], got, want)
			}
		}
		if phase < 2 {
			op := obj{"op": "rotate", "id": id, "degrees": "90"}
			if phase == 1 {
				op = obj{"op": "flip", "id": id}
			}
			plan := run(0, obj{"baseRevision": phase, "operations": []obj{op}}, "plan", "--input", "-")["data"].(obj)["plan"]
			run(0, plan, "apply", "--input", "-")
		}
	}
}

func schematicRenderJob() obj {
	pin := obj{"number": "1", "offset": []any{"12700000", "0"}, "tip": []any{"7620000", "0"}, "net": "1", "name": "SIG", "label": ""}
	part := obj{"id": "u1", "ref": "U1", "value": "", "sheet": "", "position": []any{"0", "0"}, "halfHeight": "10000000", "pins": []any{pin}, "strokes": []any{}}
	return obj{"view": "schematic", "sheet": "", "focus": "u1", "board": obj{"circuit": obj{"symbols": []any{part}}}}
}

func TestSoftwareSourceArtwork(t *testing.T) {
	job := schematicRenderJob()
	circuit := job["board"].(obj)["circuit"].(obj)
	circuit["project"] = obj{}
	artwork := []any{
		obj{"id": "label-a", "kind": "label", "text": "AAA", "position": []any{"12700000", "-4000000"}},
		obj{"id": "label-b", "kind": "global_label", "text": "BBB", "position": []any{"12700000", "-4000000"}},
		obj{"id": "off-a", "kind": "label", "text": "OFF", "position": []any{"1000000000", "1000000000"}},
		obj{"id": "off-b", "kind": "label", "text": "OFF", "position": []any{"1000000000", "1000000000"}},
	}
	circuit["artwork"] = obj{"": artwork}
	for _, nc := range []bool{false, true} {
		if nc {
			circuit["artwork"].(obj)[""] = append(artwork, obj{"id": "nc", "kind": "no_connect", "position": []any{"12700000", "0"}})
		}
		s, meta, err := softwareRenderScene(context.Background(), job, 1440, 900)
		if err != nil {
			t.Fatal(err)
		}
		var pngData bytes.Buffer
		if err = s.canvas.PNG(context.Background(), &pngData); err != nil {
			t.Fatal(err)
		}
		im, err := png.Decode(bytes.NewReader(pngData.Bytes()))
		if err != nil {
			t.Fatal(err)
		}
		p := s.canvas.Map(point2{X: 13.05, Y: .35})
		c := color.NRGBAModel.Convert(im.At(int(math.Round(p.X)), int(math.Round(p.Y)))).(color.NRGBA)
		if marked := c.G > 150 && c.R < 160 && c.G > c.B; marked != nc {
			t.Fatal("no-connect cross missing or spurious", nc, c)
		}
		hits := meta["textOverlaps"].([]obj)
		if len(hits) != 1 || fmt.Sprint(hits[0]["ids"]) != "[label-a label-b]" {
			t.Fatal("source collision lost or offscreen collision reported", hits)
		}
		if len(meta["warnings"].([]string)) == 0 {
			t.Fatal("overlap warning missing")
		}
	}
}

func TestSoftwareTextFraming(t *testing.T) {
	for _, name := range []string{strings.Repeat("W", 64) + "_SCL", strings.Repeat("信号", 32) + "_SCL", strings.Repeat("W", 256) + "_SCL"} {
		job := schematicRenderJob()
		pin := job["board"].(obj)["circuit"].(obj)["symbols"].([]any)[0].(obj)["pins"].([]any)[0].(obj)
		pin["name"] = name
		s, meta, err := softwareRenderScene(context.Background(), job, 1440, 900)
		if err != nil {
			t.Fatal(err)
		}
		clipped := meta["clippedText"].([]obj)
		if p := s.canvas.Map(point2{}); p.X != 720 || p.Y != 450 {
			t.Fatal("text fitting moved focus", p)
		}
		if len([]rune(name)) < 200 {
			viewport := box2{Min: point2{}, Max: point2{X: 1440, Y: 900}, Valid: true}
			for _, text := range s.textBoxes {
				if !viewport.Contains(text.box) {
					t.Fatal("focused text still clipped", text)
				}
				if text.text == name && text.box.Min.X < s.canvas.Map(renderPoint(pin["offset"])).X+6 {
					t.Fatal("net name intrudes into terminal", text)
				}
			}
			if len(clipped) != 0 {
				t.Fatal(clipped)
			}
		} else {
			found := false
			for _, text := range clipped {
				if text["text"] == name {
					found = true
				}
			}
			if !found || len(meta["warnings"].([]string)) == 0 {
				t.Fatal("oversize text clipped silently", meta)
			}
		}
	}
}
