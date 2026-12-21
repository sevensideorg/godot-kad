package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strconv"
	"strings"
)

type landPad struct {
	Number      string    `json:"number"`
	Kind        string    `json:"kind"`
	Shape       string    `json:"shape"`
	Position    []float64 `json:"position"`
	Size        []float64 `json:"size"`
	Angle       float64   `json:"angle,omitempty"`
	Drill       []float64 `json:"drill,omitempty"`
	Mask        *bool     `json:"mask,omitempty"`
	Paste       *bool     `json:"paste,omitempty"`
	MaskMargin  float64   `json:"maskMargin,omitempty"`
	PasteMargin float64   `json:"pasteMargin,omitempty"`
	PasteRatio  float64   `json:"pasteRatio,omitempty"`
	Roundness   float64   `json:"roundness,omitempty"`
}
type landArray struct {
	Count int       `json:"count"`
	Start int       `json:"start"`
	Step  int       `json:"step"`
	At    []float64 `json:"at"`
	Pitch []float64 `json:"pitch"`
	Pad   landPad   `json:"pad"`
}
type authoredPin struct {
	Number   string    `json:"number"`
	Label    string    `json:"label"`
	Type     string    `json:"type"`
	Unit     int       `json:"unit,omitempty"`
	Position []float64 `json:"position,omitempty"`
	Angle    float64   `json:"angle,omitempty"`
	Length   *float64  `json:"length,omitempty"`
}
type authoredSymbol struct {
	Prefix string        `json:"prefix"`
	Pins   []authoredPin `json:"pins"`
}
type authoredPart struct {
	ID           string    `json:"id"`
	Version      string    `json:"version"`
	Manufacturer string    `json:"manufacturer"`
	MPN          string    `json:"mpn"`
	Units        string    `json:"units"`
	Mounting     string    `json:"mounting"`
	Pin1         string    `json:"pin1"`
	Body         []float64 `json:"body"`
	Source       struct {
		Kind      string `json:"kind"`
		Reference string `json:"reference"`
		File      string `json:"file,omitempty"`
		SHA256    string `json:"sha256,omitempty"`
	} `json:"source"`
	License   string         `json:"license"`
	Confirmed []string       `json:"confirmed"`
	Estimated []string       `json:"estimated"`
	Pads      []landPad      `json:"pads"`
	Arrays    []landArray    `json:"arrays,omitempty"`
	Symbol    authoredSymbol `json:"symbol"`
	Model     string         `json:"model,omitempty"`
}

func authorDecode(input obj) (authoredPart, error) {
	raw, err := json.Marshal(input)
	if err != nil {
		return authoredPart{}, err
	}
	var spec authoredPart
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	err = d.Decode(&spec)
	spec.Source.SHA256 = "" // Evidence hashes are computed from copied bytes, never accepted as assertions.
	return spec, err
}

// Work on integer nanometres. Inputs are mm and cannot hide sub-nm rounding.
func landNumber(v float64, positive bool) (string, error) {
	n := math.Round(v * 1e6)
	if math.IsNaN(v) || math.IsInf(v, 0) || math.Abs(n) > 1e9 || math.Abs(v*1e6-n) > 1e-6 || positive && n <= 0 {
		return "", errors.New("dimensions must be finite mm within 1000 mm at nanometre precision")
	}
	return strconv.FormatFloat(n/1e6, 'f', -1, 64), nil
}
func landVector(p []float64, n int, positive bool) error {
	if len(p) != n {
		return fmt.Errorf("expected %d dimensions", n)
	}
	for _, v := range p {
		if _, e := landNumber(v, positive); e != nil {
			return e
		}
	}
	return nil
}
func authorExpand(spec *authoredPart) error {
	for _, a := range spec.Arrays {
		if a.Count < 1 || a.Count > 1024 || a.Start < 1 || a.Start > 100000 || a.Step == 0 || len(spec.Pads)+a.Count > 1024 {
			return errors.New("invalid pad array count or numbering")
		}
		if err := landVector(a.At, 2, false); err != nil {
			return err
		}
		if err := landVector(a.Pitch, 2, false); err != nil {
			return err
		}
		if a.Count > 1 && a.Pitch[0] == 0 && a.Pitch[1] == 0 {
			return errors.New("array needs pitch")
		}
		for i := 0; i < a.Count; i++ {
			p := a.Pad
			p.Number = strconv.Itoa(a.Start + i*a.Step)
			if a.Start+i*a.Step < 1 {
				return errors.New("array pin numbers must be positive")
			}
			p.Position = []float64{a.At[0] + float64(i)*a.Pitch[0], a.At[1] + float64(i)*a.Pitch[1]}
			spec.Pads = append(spec.Pads, p)
		}
	}
	spec.Arrays = nil
	return nil
}
func authorText(value string) bool {
	return !strings.ContainsFunc(value, func(c rune) bool { return c < 32 || c == 127 })
}
func authorKey(value string) bool {
	if !assetKey.MatchString(value) || !filepath.IsLocal(value) || strings.HasSuffix(value, ".") {
		return false
	}
	stem := strings.ToUpper(strings.Split(value, ".")[0])
	if slices.Contains([]string{"CON", "PRN", "AUX", "NUL"}, stem) {
		return false
	}
	return !(len(stem) == 4 && (strings.HasPrefix(stem, "COM") || strings.HasPrefix(stem, "LPT")) && stem[3] >= '1' && stem[3] <= '9')
}
func authorValidate(spec *authoredPart) error {
	if !authorKey(spec.ID) || !authorKey(spec.Version) {
		return errors.New("invalid part id/version")
	}
	if spec.Units != "mm" || spec.Mounting != "F.Cu" && spec.Mounting != "B.Cu" || spec.Pin1 == "" {
		return errors.New("specify mm, mounting F.Cu/B.Cu and pin1")
	}
	for _, s := range []string{spec.Manufacturer, spec.MPN, spec.Source.Reference, spec.License, spec.Symbol.Prefix} {
		if strings.TrimSpace(s) == "" || len(s) > 1024 || !authorText(s) {
			return errors.New("manufacturer, MPN, source citation, license and prefix required")
		}
	}
	if !slices.Contains([]string{"drawing", "measurement", "photo", "name", "cad"}, spec.Source.Kind) || spec.Confirmed == nil || spec.Estimated == nil {
		return errors.New("source kind and confirmed/estimated lists required")
	}
	for _, list := range [][]string{spec.Confirmed, spec.Estimated} {
		seen := map[string]bool{}
		for _, v := range list {
			if v == "" || seen[v] || len(v) > 256 || strings.ContainsAny(v, "\x00\r\n") {
				return errors.New("invalid measurement declaration")
			}
			seen[v] = true
		}
	}
	for _, v := range spec.Confirmed {
		if slices.Contains(spec.Estimated, v) {
			return errors.New("a measurement cannot be confirmed and estimated")
		}
	}
	for _, v := range spec.Body {
		if _, e := landNumber(v/2, true); e != nil {
			return errors.New("centered body dimensions need two-nanometre precision")
		}
	}
	if err := landVector(spec.Body, 2, true); err != nil {
		return err
	}
	if err := authorExpand(spec); err != nil {
		return err
	}
	if len(spec.Pads) < 1 || len(spec.Pads) > 1024 {
		return errors.New("expected 1..1024 pads")
	}
	numbers := map[string]bool{}
	pin1 := false
	for i, p := range spec.Pads {
		if p.Kind != "smd" && p.Kind != "thru_hole" && p.Kind != "np_thru_hole" {
			return errors.New("pad kind must be smd, thru_hole or np_thru_hole")
		}
		if !slices.Contains([]string{"rect", "roundrect", "circle", "oval"}, p.Shape) {
			return errors.New("unsupported pad shape")
		}
		if err := landVector(p.Position, 2, false); err != nil {
			return err
		}
		if err := landVector(p.Size, 2, true); err != nil {
			return err
		}
		if _, err := landNumber(p.Angle, false); err != nil {
			return err
		}
		if p.Shape == "circle" && p.Size[0] != p.Size[1] {
			return errors.New("circle needs equal dimensions")
		}
		if p.Roundness < 0 || p.Roundness > 0.5 || p.Shape != "roundrect" && p.Roundness != 0 {
			return errors.New("roundness must be 0..0.5 for roundrect only")
		}
		if p.Kind == "smd" {
			if len(p.Drill) != 0 {
				return errors.New("SMD pads cannot have a drill")
			}
		} else {
			if err := landVector(p.Drill, 2, true); err != nil {
				return err
			}
			if p.Kind == "thru_hole" && (p.Drill[0] >= p.Size[0] || p.Drill[1] >= p.Size[1]) {
				return errors.New("plated drill must fit inside pad copper")
			}
			if p.Kind == "np_thru_hole" && (p.Number != "" || !slices.Equal(p.Size, p.Drill)) {
				return errors.New("NPTH needs no pin number and size equal to drill")
			}
			if p.Shape != "circle" && p.Shape != "oval" && p.Kind == "np_thru_hole" {
				return errors.New("NPTH shape must match its drill")
			}
		}
		if p.Paste != nil && *p.Paste && p.Kind != "smd" {
			return errors.New("paste is supported on SMD pads only")
		}
		for _, v := range []float64{p.MaskMargin, p.PasteMargin} {
			if _, err := landNumber(v, false); err != nil {
				return err
			}
		}
		if math.IsNaN(p.PasteRatio) || math.IsInf(p.PasteRatio, 0) || p.PasteRatio < -0.5 || p.PasteRatio > .5 {
			return errors.New("paste ratio must be -0.5..0.5")
		}
		for _, v := range []float64{p.Roundness, p.PasteRatio} {
			if _, e := landNumber(v, false); e != nil {
				return e
			}
		}
		for _, size := range p.Size {
			if size+2*p.MaskMargin <= 0 || size*(1+p.PasteRatio)+2*p.PasteMargin <= 0 {
				return errors.New("mask/paste opening disappears")
			}
		}
		if p.Kind != "np_thru_hole" {
			if p.Number == "" || len(p.Number) > 64 || !authorText(p.Number) {
				return errors.New("numbered pads required")
			}
			numbers[p.Number] = true
			pin1 = pin1 || p.Number == spec.Pin1
		}
		spec.Pads[i] = p
	}
	if !pin1 {
		return errors.New("pin1 does not identify a numbered copper pad")
	}
	pins := map[string]bool{}
	for _, p := range spec.Symbol.Pins {
		if pins[p.Number] || !numbers[p.Number] || !slices.Contains([]string{"input", "output", "bidirectional", "tri_state", "passive", "free", "unspecified", "power_in", "power_out", "open_collector", "open_emitter", "no_connect"}, p.Type) || p.Unit < 0 || p.Unit > 64 || !authorText(p.Label) {
			return errors.New("symbol pins must uniquely match numbered pads")
		}
		pins[p.Number] = true
		if len(p.Position) > 0 {
			if err := landVector(p.Position, 2, false); err != nil {
				return err
			}
		}
		if p.Length != nil {
			if _, e := landNumber(*p.Length, false); e != nil || *p.Length < 0 {
				return errors.New("invalid symbol pin length")
			}
		}
		if _, e := landNumber(p.Angle, false); e != nil {
			return e
		}
	}
	units := map[int]bool{}
	maxUnit := 1
	for _, pin := range spec.Symbol.Pins {
		u := max(1, pin.Unit)
		units[u] = true
		maxUnit = max(maxUnit, u)
	}
	for u := 1; u <= maxUnit; u++ {
		if !units[u] {
			return errors.New("symbol units must be consecutive from 1")
		}
	}
	if len(pins) != len(numbers) {
		return errors.New("symbol and numbered pad sets differ")
	}
	return nil
}
func authorFiles(spec authoredPart) (string, string) {
	number := func(v float64) string { s, _ := landNumber(v, false); return s }
	var fp, symbol strings.Builder
	fmt.Fprintf(&fp, `(footprint %q (version 20241229) (generator "pcb_studio") (layer "F.Cu") (descr %q) (property "Reference" %q (at 0 %s) (layer "F.SilkS") (effects (font (size 1 1)))) (property "Value" %q (at 0 %s) (layer "F.Fab") (effects (font (size 1 1)))))`, spec.ID, spec.Manufacturer+" "+spec.MPN+" / "+spec.Version, spec.Symbol.Prefix+"**", number(-spec.Body[1]/2-1.5), spec.MPN, number(spec.Body[1]/2+1.5))
	raw := strings.TrimSuffix(fp.String(), ")")
	fp.Reset()
	fp.WriteString(raw)
	fmt.Fprintf(&fp, ` (fp_rect (start %s %s) (end %s %s) (stroke (width 0.1) (type default)) (fill none) (layer "F.Fab"))`, number(-spec.Body[0]/2), number(-spec.Body[1]/2), number(spec.Body[0]/2), number(spec.Body[1]/2))
	for _, p := range spec.Pads {
		layers := `"F.Cu"`
		if p.Kind != "smd" {
			layers = `"*.Cu"`
		}
		mask := p.Mask == nil || *p.Mask
		paste := p.Kind == "smd" && (p.Paste == nil || *p.Paste)
		if mask {
			if p.Kind == "smd" {
				layers += ` "F.Mask"`
			} else {
				layers += ` "*.Mask"`
			}
		}
		if paste {
			layers += ` "F.Paste"`
		}
		fmt.Fprintf(&fp, ` (pad %q %s %s (at %s %s %s) (size %s %s) (layers %s)`, p.Number, p.Kind, p.Shape, number(p.Position[0]), number(p.Position[1]), number(p.Angle), number(p.Size[0]), number(p.Size[1]), layers)
		if len(p.Drill) > 0 {
			if p.Drill[0] == p.Drill[1] {
				fmt.Fprintf(&fp, ` (drill %s)`, number(p.Drill[0]))
			} else {
				fmt.Fprintf(&fp, ` (drill oval %s %s)`, number(p.Drill[0]), number(p.Drill[1]))
			}
		}
		if p.Shape == "roundrect" {
			fmt.Fprintf(&fp, ` (roundrect_rratio %s)`, number(p.Roundness))
		}
		fmt.Fprintf(&fp, ` (solder_mask_margin %s) (solder_paste_margin %s) (solder_paste_margin_ratio %s))`, number(p.MaskMargin), number(p.PasteMargin), number(p.PasteRatio))
		if p.Number == spec.Pin1 {
			fmt.Fprintf(&fp, ` (fp_circle (center %s %s) (end %s %s) (stroke (width 0.15) (type default)) (fill none) (layer "F.Fab"))`, number(p.Position[0]), number(p.Position[1]), number(p.Position[0]+.3), number(p.Position[1]))
		}
	}
	for _, pair := range [][2]string{{"Manufacturer", spec.Manufacturer}, {"MPN", spec.MPN}, {"PCBStudio.Part", spec.ID + "/" + spec.Version}} {
		key, value := pair[0], pair[1]
		fmt.Fprintf(&fp, ` (property %q %q (at 0 0) (layer "F.Fab") (effects (font (size 1 1)) hide))`, key, value)
	}
	fp.WriteString(")")
	fmt.Fprintf(&symbol, `(kicad_symbol_lib (version 20241209) (generator "pcb_studio") (symbol %q (pin_names (offset 0.5)) (in_bom yes) (on_board yes) (property "Reference" %q (at 0 0 0) (effects (font (size 1 1)))) (property "Value" %q (at 0 0 0) (effects (font (size 1 1)))))`, spec.ID, spec.Symbol.Prefix, spec.MPN)
	raw = strings.TrimSuffix(symbol.String(), ")")
	symbol.Reset()
	symbol.WriteString(raw)
	units := map[int][]authoredPin{}
	for _, p := range spec.Symbol.Pins {
		u := p.Unit
		if u == 0 {
			u = 1
		}
		units[u] = append(units[u], p)
	}
	keys := []int{}
	for u := range units {
		keys = append(keys, u)
	}
	sort.Ints(keys)
	for _, u := range keys {
		pins := units[u]
		half := math.Max(2.54, float64(len(pins)+1)*1.27)
		fmt.Fprintf(&symbol, ` (symbol %q (rectangle (start -2.54 %s) (end 2.54 %s) (stroke (width 0.254) (type default)) (fill (type background)))`, fmt.Sprintf("%s_%d_1", spec.ID, u), number(half), number(-half))
		for i, p := range pins {
			pos := p.Position
			if len(pos) == 0 {
				pos = []float64{-5.08, float64(len(pins)-1-2*i) * 1.27}
			}
			length := 2.54
			if p.Length != nil {
				length = *p.Length
			}
			label := p.Label
			if label == "" {
				label = "~"
			}
			fmt.Fprintf(&symbol, ` (pin %s line (at %s %s %s) (length %s) (name %q (effects (font (size 1 1)))) (number %q (effects (font (size 1 1)))))`, p.Type, number(pos[0]), number(pos[1]), number(p.Angle), number(length), label, p.Number)
		}
		symbol.WriteString(")")
	}
	symbol.WriteString("))")
	return fp.String(), symbol.String()
}

func authorPreview(ctx context.Context, input obj) (obj, error) {
	spec, err := authorDecode(input)
	if err == nil {
		err = authorValidate(&spec)
	}
	if err != nil {
		return failure(2, err.Error()), nil
	}
	module, symbol := authorFiles(spec)
	fp, err := call(ctx, "", obj{"command": "previewFootprint", "checkCopper": true, "module": module, "package": spec.ID + ":" + spec.ID})
	if err != nil || fp["ok"] != true {
		return fp, err
	}
	checks, ok := fp["data"].(obj)["copperCheck"].(obj)
	if !ok {
		return failure(5, "part checks require the matching core build"), nil
	}
	if checks["complete"] != true || len(checks["findings"].([]any)) > 0 {
		r := failure(5, "unverified copper isolation or drill collision")
		r["data"] = obj{"copperCheck": checks}
		return r, nil
	}
	models, err := call(ctx, "", obj{"command": "symbols", "source": symbol})
	if err != nil || models["ok"] != true {
		return models, err
	}
	if models["data"].(obj)["skipped"] != 0.0 {
		return failure(5, "generated symbol contains unsupported pins"), nil
	}
	return success(obj{"spec": spec, "module": module, "symbol": symbol, "footprint": fp["data"].(obj)["footprint"], "models": models["data"].(obj)["models"], "package": spec.ID + ":" + spec.ID, "copperCheck": checks, "modelName": "Part:" + sheetID(spec.ID+"/"+spec.Version), "definition": models["data"].(obj)["models"].(obj)["KiCad:"+spec.ID]}), nil
}
func partAuthor(ctx context.Context, input obj, base, output string) (obj, error) {
	preview, err := authorPreview(ctx, input)
	if err != nil || preview["ok"] != true {
		return preview, err
	}
	data := preview["data"].(obj)
	spec := data["spec"].(authoredPart)
	parent := filepath.Join(output, "assets", "cad", spec.ID)
	if err = os.MkdirAll(parent, 0700); err != nil {
		return nil, err
	}
	dest := filepath.Join(parent, spec.Version)
	if _, err = os.Lstat(dest); !os.IsNotExist(err) {
		return failure(4, "part version exists; choose a new version"), nil
	}
	stage, err := os.MkdirTemp(parent, ".author-")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(stage)
	files := obj{}
	write := func(name string, b []byte) error {
		p := filepath.Join(stage, name)
		if err := os.MkdirAll(filepath.Dir(p), 0700); err != nil {
			return err
		}
		if err := os.WriteFile(p, b, 0600); err != nil {
			return err
		}
		files[filepath.ToSlash(name)] = fmt.Sprintf("%x", sha256.Sum256(b))
		return nil
	}
	if spec.Source.File != "" {
		path := spec.Source.File
		if !filepath.IsAbs(path) {
			path = filepath.Join(base, path)
		}
		b, e := partFile(filepath.Dir(path), filepath.Base(path), "", 16<<20)
		if e != nil {
			return failure(2, e.Error()), nil
		}
		name := "evidence/source" + strings.ToLower(filepath.Ext(path))
		if !slices.Contains([]string{".pdf", ".svg", ".png", ".jpg", ".jpeg", ".step", ".stp", ".kicad_mod", ".kicad_sym", ".json"}, filepath.Ext(name)) {
			return failure(2, "unsupported evidence file type"), nil
		}
		if err = write(name, b); err != nil {
			return nil, err
		}
		spec.Source.File = name
		spec.Source.SHA256 = fmt.Sprintf("%x", sha256.Sum256(b))
	}
	model := obj{"status": "missing"}
	if spec.Model != "" {
		path := spec.Model
		if !filepath.IsAbs(path) {
			path = filepath.Join(base, path)
		}
		if filepath.Base(path) != "part.json" {
			return failure(2, "model must identify an asset part.json"), nil
		}
		a, e := loadPart(filepath.Dir(path))
		if e == nil {
			_, e = a.mesh()
		}
		if e != nil {
			return failure(5, e.Error()), nil
		}
		fp := data["footprint"].(obj)
		if reason := a.Spec.mismatch(partRequest{Manufacturer: spec.Manufacturer, MPN: spec.MPN, Opening: a.Spec.Opening, EdgeMm: a.Spec.EdgeMm}, fp, sites(fp)); reason != "" {
			return failure(5, "3D correspondence: "+reason), nil
		}
		names := []string{"part.json", "mesh.json"}
		if a.Solid {
			names = append(names, "model.step")
		}
		for _, name := range names {
			b, e := partFile(a.dir, name, "", 64<<20)
			if e != nil {
				return nil, e
			}
			if err = write(filepath.Join("model", name), b); err != nil {
				return nil, err
			}
		}
		model = obj{"id": a.Spec.ID, "version": a.Spec.Version, "status": "visual", "meshHash": a.MeshHash}
		if a.Solid {
			model["status"] = "solid"
			model["stepHash"] = a.StepHash
			module := data["module"].(string)
			path := "${KIPRJMOD}/assets/cad/" + spec.ID + "/" + spec.Version + "/model/model.step"
			data["module"] = strings.TrimSuffix(module, ")") + fmt.Sprintf(` (model %q (offset (xyz 0 0 0)) (scale (xyz 1 1 1)) (rotate (xyz 0 0 0))))`, path)
		}
		spec.Model = "model/part.json"
	}
	raw, _ := json.MarshalIndent(spec, "", "  ")
	for name, b := range map[string][]byte{"author.json": raw, "symbol.kicad_sym": []byte(data["symbol"].(string)), spec.ID + ".pretty/" + spec.ID + ".kicad_mod": []byte(data["module"].(string))} {
		if err = write(name, b); err != nil {
			return nil, err
		}
	}
	status := "draft"
	if len(spec.Estimated) == 0 && slices.Contains(spec.Confirmed, "pads") && slices.Contains(spec.Confirmed, "body") && slices.Contains(spec.Confirmed, "pinout") && spec.Source.Kind != "photo" && spec.Source.Kind != "name" {
		status = "dimensions-confirmed"
	}
	manifest := obj{"format": "pcb-authored-v1", "id": spec.ID, "version": spec.Version, "manufacturer": spec.Manufacturer, "mpn": spec.MPN, "package": data["package"], "mounting": spec.Mounting, "pin1": spec.Pin1, "source": spec.Source, "license": spec.License, "files": files, "model": model, "qualification": status, "copperCheck": data["copperCheck"], "fullDrc": false}
	if err = writeJSON(filepath.Join(stage, "cad.json"), manifest); err != nil {
		return nil, err
	}
	if err = ctx.Err(); err != nil {
		return nil, err
	}
	if err = publishDir(stage, dest); err != nil {
		return nil, err
	}
	return success(obj{"path": dest, "manifest": manifest, "library": filepath.Join(dest, spec.ID+".pretty"), "symbol": filepath.Join(dest, "symbol.kicad_sym"), "spec": spec, "definition": data["definition"], "modelName": data["modelName"]}), nil
}
func loadAuthored(path string) (obj, obj, error) {
	if filepath.Base(path) != "cad.json" {
		return nil, nil, errors.New("choose an authored cad.json")
	}
	b, e := partFile(filepath.Dir(path), "cad.json", "", 2<<20)
	if e != nil {
		return nil, nil, e
	}
	var manifest obj
	if e = json.Unmarshal(b, &manifest); e != nil {
		return nil, nil, e
	}
	if manifest["format"] != "pcb-authored-v1" {
		return nil, nil, errors.New("expected an authored part")
	}
	files, ok := manifest["files"].(obj)
	if !ok || len(files) < 3 || len(files) > 7 {
		return nil, nil, errors.New("invalid authored file manifest")
	}
	for name, hash := range files {
		h, ok := hash.(string)
		if !ok || len(h) != 64 || !filepath.IsLocal(name) || strings.Contains(name, "\\") {
			return nil, nil, errors.New("invalid authored file entry")
		}
		if _, e = partFile(filepath.Dir(path), name, h, 64<<20); e != nil {
			return nil, nil, e
		}
	}
	hash, ok := files["author.json"].(string)
	if !ok {
		return nil, nil, errors.New("author.json is missing from manifest")
	}
	b, e = partFile(filepath.Dir(path), "author.json", hash, 2<<20)
	if e != nil {
		return nil, nil, e
	}
	var spec obj
	e = json.Unmarshal(b, &spec)
	if e == nil && (spec["id"] != manifest["id"] || spec["version"] != manifest["version"]) {
		e = errors.New("part identity differs from author source")
	}
	return manifest, spec, e
}
func authorMerge(base, patch obj) obj {
	out := obj{}
	for k, v := range base {
		out[k] = v
	}
	for k, v := range patch {
		if v == nil {
			delete(out, k)
		} else if inner, ok := v.(obj); ok {
			old, _ := out[k].(obj)
			out[k] = authorMerge(old, inner)
		} else {
			out[k] = v
		}
	}
	return out
}
func authorCommand(ctx context.Context, mode, input, from, output string) (obj, error) {
	if mode == "show" {
		m, s, e := loadAuthored(input)
		if e != nil {
			return failure(5, e.Error()), nil
		}
		return success(obj{"manifest": m, "spec": s}), nil
	}
	if mode == "install" {
		m, _, e := loadAuthored(input)
		if e != nil {
			return failure(5, e.Error()), nil
		}
		id, _ := m["id"].(string)
		version, _ := m["version"].(string)
		if !authorKey(id) || !authorKey(version) {
			return failure(5, "invalid part identity"), nil
		}
		parent := filepath.Join(output, "assets", "cad", id)
		if e = os.MkdirAll(parent, 0700); e != nil {
			return nil, e
		}
		dest := filepath.Join(parent, version)
		if _, e = os.Lstat(dest); !os.IsNotExist(e) {
			return failure(4, "part version exists"), nil
		}
		stage, e := os.MkdirTemp(parent, ".install-")
		if e != nil {
			return nil, e
		}
		defer os.RemoveAll(stage)
		names := []string{"cad.json"}
		for n := range m["files"].(obj) {
			names = append(names, n)
		}
		for _, n := range names {
			hash, _ := m["files"].(obj)[n].(string)
			b, e := partFile(filepath.Dir(input), n, hash, 64<<20)
			if e != nil {
				return nil, e
			}
			p := filepath.Join(stage, n)
			if e = os.MkdirAll(filepath.Dir(p), 0700); e != nil {
				return nil, e
			}
			if e = os.WriteFile(p, b, 0600); e != nil {
				return nil, e
			}
		}
		if e = ctx.Err(); e != nil {
			return nil, e
		}
		if e = publishDir(stage, dest); e != nil {
			return nil, e
		}
		return success(obj{"path": dest}), nil
	}
	request, e := inputFile(input)
	if e != nil {
		return failure(2, e.Error()), nil
	}
	base := filepath.Dir(input)
	if mode == "revise" {
		_, previous, e := loadAuthored(from)
		if e != nil {
			return failure(5, e.Error()), nil
		}
		if request["version"] == nil || request["version"] == previous["version"] || request["id"] != nil && request["id"] != previous["id"] {
			return failure(2, "revision requires the same id and a fresh version"), nil
		}
		request = authorMerge(previous, request)
		base = filepath.Dir(from)
	}
	if mode == "preview" {
		return authorPreview(ctx, request)
	}
	return partAuthor(ctx, request, base, output)
}
