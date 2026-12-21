package main

import (
	"context"
	"errors"
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"

	"github.com/sevensideorg/godot-kad/pcb/cli/drawing"
)

type point2 = drawing.Point
type box2 = drawing.Box

func renderNumber(v any) float64 {
	switch x := v.(type) {
	case string:
		n, _ := strconv.ParseFloat(x, 64)
		return n
	case float64:
		return x
	case int:
		return float64(x)
	}
	return 0
}
func renderPoint(v any) point2 {
	p, _ := v.([]any)
	if len(p) != 2 {
		return point2{}
	}
	return point2{X: renderNumber(p[0]) / 1e6, Y: renderNumber(p[1]) / 1e6}
}
func renderPoints(v any) []point2 {
	a, _ := v.([]any)
	p := make([]point2, len(a))
	for i, x := range a {
		p[i] = renderPoint(x)
	}
	return p
}
func renderList(v any) []obj {
	a, _ := v.([]any)
	out := make([]obj, 0, len(a))
	for _, x := range a {
		if o, ok := x.(obj); ok {
			out = append(out, o)
		}
	}
	return out
}
func renderObject(v any) obj {
	o, _ := v.(obj)
	if o == nil {
		return obj{}
	}
	return o
}
func renderValues(v any) []obj {
	o := renderObject(v)
	keys := make([]string, 0, len(o))
	for k := range o {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make([]obj, 0, len(keys))
	for _, k := range keys {
		out = append(out, renderObject(o[k]))
	}
	return out
}
func renderAngle(v any) float64 { return -renderNumber(v) * math.Pi / 180 }
func transform2(points []point2, at point2, a float64, mirror bool) []point2 {
	out := make([]point2, len(points))
	for i, p := range points {
		if mirror {
			p.Y = -p.Y
		}
		out[i] = at.Add(p.Rotate(a))
	}
	return out
}
func boxPoints(b box2) []point2 {
	return []point2{b.Min, {X: b.Max.X, Y: b.Min.Y}, b.Max, {X: b.Min.X, Y: b.Max.Y}}
}
func includePoints(b *box2, p []point2) {
	for _, v := range p {
		b.Include(v)
	}
}

type softwareScene struct {
	canvas       *drawing.Scene
	warnings     []string
	incomplete   []obj
	targets      []obj
	textBoxes    []renderTextBox
	minPinFont   float64
	smallLabels  int
	symbolIssues []obj
}
type renderTextBox struct {
	id, text string
	box      box2
	at       point2 // World anchor; pin-label pixel offsets do not scale with the camera.
}

func (s *softwareScene) label(p point2, text string, px, angle float64, mirror bool, ink, owner string) error {
	return s.labelAt(p, point2{}, text, px, angle, mirror, ink, owner)
}
func (s *softwareScene) labelAt(p, offsetPx point2, text string, px, angle float64, mirror bool, ink, owner string) error {
	if text == "" {
		return nil
	}
	b, err := s.canvas.Text(p.Add(offsetPx.Mul(1/s.canvas.Scale)), text, px, angle, mirror, ink)
	if b.Valid {
		s.textBoxes = append(s.textBoxes, renderTextBox{owner, text, b, p})
	}
	return err
}
func (s *softwareScene) omit(id, reason string) {
	s.incomplete = append(s.incomplete, obj{"id": id, "reason": reason})
}
func (s *softwareScene) target(part obj, p point2) {
	p = s.canvas.Map(p)
	if p.X < 0 || p.Y < 0 || p.X > float64(s.canvas.Width) || p.Y > float64(s.canvas.Height) {
		return
	}
	if len(s.targets) == 100 {
		s.warnings = append(s.warnings, "Only the first 100 component centers are listed")
		return
	}
	t := obj{"id": part["id"], "ref": part["ref"], "centerPx": []float64{p.X, p.Y}}
	if part["sheet"] != nil {
		t["unit"] = part["unit"]
		t["footprint"] = part["footprint"]
	}
	s.targets = append(s.targets, t)
}
func (s *softwareScene) elements(list []obj, at point2, a float64, mirror bool, ink string) {
	for _, e := range list {
		p := transform2(renderPoints(e["points"]), at, a, mirror)
		if e["filled"] == true && len(p) >= 3 {
			s.canvas.Polygon(p, ink)
		}
		if w := renderNumber(e["width"]) / 1e6; w > 0 {
			s.canvas.Poly(p, ink, w, e["closed"] == true)
		}
	}
}
func softwareRenderScene(ctx context.Context, job obj, width, height int) (*softwareScene, obj, error) {
	data := renderObject(job["board"])
	view := stringValue(job, "view")
	focus := stringValue(job, "focus")
	var bounds box2
	parts := renderList(data["footprints"])
	if view == "pcb" {
		if renderObject(data["drawing2D"])["version"] != float64(1) {
			return nil, nil, errors.New("software drawing requires a matching current core; restart older PCB sessions")
		}
		if focus == "" {
			for _, e := range renderList(renderObject(data["drawing2D"])["edges"]) {
				includePoints(&bounds, renderPoints(e["points"]))
			}
		}
		if !bounds.Valid {
			for _, fp := range parts {
				if focus != "" && fp["id"] != focus {
					continue
				}
				at := renderPoint(fp["position"])
				b, _ := fp["geometryBounds"].([]any)
				if len(b) == 2 {
					lo, hi := renderPoint(b[0]), renderPoint(b[1])
					includePoints(&bounds, transform2(boxPoints(box2{Min: lo, Max: hi, Valid: true}), at, renderAngle(fp["angle"]), false))
				} else {
					bounds.Include(at)
				}
			}
		}
		bounds = bounds.Grow(2)
	} else {
		parts = nil
		for _, s := range renderList(renderObject(data["circuit"])["symbols"]) {
			if s["sheet"] != job["sheet"] {
				continue
			}
			parts = append(parts, s)
			if focus != "" && s["id"] != focus {
				continue
			}
			at := renderPoint(s["position"])
			b := schematicBody(s)
			includePoints(&bounds, transform2(boxPoints(b), at, 0, false))
			for _, p := range renderList(s["pins"]) {
				bounds.Include(at.Add(renderPoint(p["offset"])))
			}
		}
		if focus == "" {
			for _, item := range renderList(renderObject(renderObject(data["circuit"])["artwork"])[stringValue(job, "sheet")]) {
				includePoints(&bounds, renderPoints(item["points"]))
				if item["position"] != nil {
					bounds.Include(renderPoint(item["position"]))
				}
			}
		}
		bounds = bounds.Grow(14)
	}
	var pivot point2
	if focus != "" {
		for _, part := range parts {
			if part["id"] == focus {
				pivot = renderPoint(part["position"])
				break
			}
		}
		half := point2{X: math.Max(math.Abs(bounds.Min.X-pivot.X), math.Abs(bounds.Max.X-pivot.X)), Y: math.Max(math.Abs(bounds.Min.Y-pivot.Y), math.Abs(bounds.Max.Y-pivot.Y))}
		bounds = box2{Min: pivot.Sub(half), Max: pivot.Add(half), Valid: true}
	}
	var s *softwareScene
	focusScale := math.Inf(1)
	viewport := box2{Min: point2{}, Max: point2{X: float64(width), Y: float64(height)}, Valid: true}
	// Fixed-size fonts need a second camera fit after their actual outlines are known.
	// Bound the work; labels too wide for the image are explicitly reported below.
	for attempt := 0; attempt < 4; attempt++ {
		if err := ctx.Err(); err != nil {
			return nil, nil, err
		}
		canvas, err := drawing.New(width, height, bounds)
		if err != nil {
			return nil, nil, err
		}
		if focus != "" {
			canvas.Scale = math.Min(canvas.Scale, focusScale)
			canvas.Origin = viewport.Max.Mul(.5).Sub(pivot.Mul(canvas.Scale))
		}
		s = &softwareScene{canvas: canvas, minPinFont: 256, targets: []obj{}, incomplete: []obj{}, symbolIssues: []obj{}}
		bg := "0e131c"
		if view == "schematic" {
			bg = "20252c"
		}
		// Background is part of the scene so PNG and SVG have identical opacity.
		worldViewport := box2{Min: point2{}.Sub(canvas.Origin).Mul(1 / canvas.Scale), Max: viewport.Max.Sub(canvas.Origin).Mul(1 / canvas.Scale), Valid: true}
		s.canvas.Polygon(boxPoints(worldViewport), bg)
		if view == "pcb" {
			err = s.board(ctx, data)
		} else {
			err = s.schematic(ctx, data, parts, stringValue(job, "sheet"))
		}
		if err != nil {
			return nil, nil, err
		}
		wanted := bounds
		fits := true
		for _, label := range s.textBoxes {
			if focus != "" && label.id != focus {
				continue
			}
			b := label.box.Grow(8)
			if viewport.Contains(b) {
				continue
			}
			fits = false
			if focus != "" {
				focusScale = math.Min(focusScale, label.focusedScale(canvas, pivot))
			} else {
				wanted.Include(b.Min.Sub(canvas.Origin).Mul(1 / canvas.Scale))
				wanted.Include(b.Max.Sub(canvas.Origin).Mul(1 / canvas.Scale))
			}
		}
		if fits || focus != "" && focusScale >= canvas.Scale {
			break
		}
		bounds = wanted
	}
	canvas := s.canvas
	clippedText := []obj{}
	for _, label := range s.textBoxes {
		if !viewport.Contains(label.box) && (focus == "" || label.id == focus || viewport.Intersects(label.box)) {
			clippedText = append(clippedText, obj{"id": label.id, "text": label.text, "boundsPx": [][]float64{{label.box.Min.X, label.box.Min.Y}, {label.box.Max.X, label.box.Max.Y}}})
			if len(clippedText) == 100 {
				break
			}
		}
	}
	if len(clippedText) > 0 {
		s.warnings = append(s.warnings, "Text clipped by image bounds; inspect clippedText or increase image dimensions")
	}
	for _, fp := range renderList(data["footprints"]) {
		if len(renderList(fp["geometryIssues"])) > 0 {
			s.incomplete = append(s.incomplete, obj{"id": fp["id"], "ref": fp["ref"], "issues": fp["geometryIssues"]})
		}
	}
	if data["zoneFillRequired"] == true {
		s.warnings = append(s.warnings, "Zone refill required")
	}
	if s.smallLabels > 0 {
		s.warnings = append(s.warnings, "Small board labels omitted at this scale; focus a component or increase image dimensions")
	}
	if len(s.incomplete) > 0 {
		s.warnings = append(s.warnings, "Incomplete display geometry; inspect geometry.incomplete")
	}
	textOverlaps := []obj{}
	if view == "schematic" {
		textOverlaps = s.overlaps()
		if len(textOverlaps) > 0 {
			s.warnings = append(s.warnings, "Text overlaps detected; inspect textOverlaps")
		}
	}
	sort.Strings(canvas.MissingGlyphs)
	canvas.MissingGlyphs = compactStrings(canvas.MissingGlyphs)
	if len(canvas.MissingGlyphs) > 0 {
		s.warnings = append(s.warnings, "Unsupported glyphs replaced with '?' (see missingGlyphs)")
	}
	sort.Strings(s.warnings)
	s.warnings = compactStrings(s.warnings)
	meta := obj{"renderer": "software/1", "backend": "software", "originPx": []float64{canvas.Origin.X, canvas.Origin.Y}, "pixelsPerMm": canvas.Scale, "warnings": s.warnings, "targets": s.targets, "missingGlyphs": canvas.MissingGlyphs, "smallLabelsOmitted": s.smallLabels,
		"geometry": obj{"version": 1, "toleranceNm": "250", "incomplete": s.incomplete}, "clippedText": clippedText}
	if view == "schematic" {
		if s.minPinFont == 256 {
			s.minPinFont = 0
		}
		meta["sheet"] = job["sheet"]
		meta["textOverlaps"] = textOverlaps
		meta["schematic"] = obj{"retainedSource": renderObject(data["circuit"])["project"] != nil, "minPinFontPx": s.minPinFont, "netPresentation": "source wires or named terminal labels", "incompleteSymbols": s.symbolIssues}
	}
	return s, meta, nil
}
func compactStrings(a []string) []string {
	out := make([]string, 0, len(a))
	for _, v := range a {
		if len(out) == 0 || out[len(out)-1] != v {
			out = append(out, v)
		}
	}
	return out
}

func outlineLoops(edges []obj) ([][]point2, [][]point2) {
	var closed, chains [][]point2
	for _, e := range edges {
		p := renderPoints(e["points"])
		if len(p) < 2 {
			continue
		}
		if e["closed"] == true {
			closed = append(closed, p)
		} else {
			chains = append(chains, p)
		}
	}
	var open [][]point2
	for len(chains) > 0 {
		p := chains[len(chains)-1]
		chains = chains[:len(chains)-1]
		for math.Hypot(p[len(p)-1].X-p[0].X, p[len(p)-1].Y-p[0].Y) > .001 {
			found := -1
			reverse := false
			for i, q := range chains {
				if math.Hypot(q[0].X-p[len(p)-1].X, q[0].Y-p[len(p)-1].Y) <= .001 {
					found = i
					break
				}
				if math.Hypot(q[len(q)-1].X-p[len(p)-1].X, q[len(q)-1].Y-p[len(p)-1].Y) <= .001 {
					found = i
					reverse = true
					break
				}
			}
			if found < 0 {
				break
			}
			q := chains[found]
			chains = append(chains[:found], chains[found+1:]...)
			if reverse {
				for i, j := 0, len(q)-1; i < j; i, j = i+1, j-1 {
					q[i], q[j] = q[j], q[i]
				}
			}
			p = append(p, q[1:]...)
		}
		if math.Hypot(p[len(p)-1].X-p[0].X, p[len(p)-1].Y-p[0].Y) <= .001 {
			closed = append(closed, p[:len(p)-1])
		} else {
			open = append(open, p)
		}
	}
	return closed, open
}
func insideLoop(p point2, loop []point2) bool {
	inside := false
	for i, j := 0, len(loop)-1; i < len(loop); j, i = i, i+1 {
		a, b := loop[i], loop[j]
		if (a.Y > p.Y) != (b.Y > p.Y) && p.X < (b.X-a.X)*(p.Y-a.Y)/(b.Y-a.Y)+a.X {
			inside = !inside
		}
	}
	return inside
}
func (s *softwareScene) board(ctx context.Context, data obj) error {
	paths := renderObject(data["drawing2D"])
	closed, open := outlineLoops(renderList(paths["edges"]))
	type loopDepth struct {
		points []point2
		depth  int
	}
	var loops []loopDepth
	for i, p := range closed {
		depth := 0
		for j, q := range closed {
			if i != j && len(p) > 0 && len(q) > 0 && insideLoop(p[0], q) {
				depth++
			}
		}
		loops = append(loops, loopDepth{p, depth})
	}
	sort.SliceStable(loops, func(i, j int) bool { return loops[i].depth < loops[j].depth })
	for _, l := range loops {
		fill := "141c28"
		if l.depth%2 == 1 {
			fill = "0e131c"
		}
		s.canvas.Polygon(l.points, fill)
	}
	if len(open) > 0 || renderObject(data["preview3D"])["incomplete"] == true {
		s.omit("outline", "Open or incomplete board outline; only available contours are drawn")
	}
	layers, _ := renderObject(data["stackup"])["layers"].([]any)
	palette := []string{"f25c55", "eda949", "ad85fa", "49d1bf", "f984aa", "99c650", "65ccf7", "518bff"}
	colors := map[string]string{}
	for i, l := range layers {
		colors[l.(string)] = palette[i%len(palette)]
		if l == "B.Cu" {
			colors[l.(string)] = palette[7]
		}
	}
	for i := len(layers) - 1; i >= 0; i-- {
		if err := ctx.Err(); err != nil {
			return err
		}
		layer := layers[i].(string)
		ink := colors[layer]
		for _, z := range renderValues(data["zoneItems"]) {
			if z["layer"] != layer {
				continue
			}
			if z["editable"] != true {
				s.omit(stringValue(z, "id"), "Unsupported zone geometry")
				continue
			}
			for _, f := range renderList(z["fills"]) {
				s.canvas.Polygon(renderPoints(f["points"]), ink+"8f")
			}
			s.canvas.Poly(renderPoints(z["points"]), "72ddca", .06, true)
		}
	}
	// Keep tracks readable over translucent planes, as in the interactive view.
	for i := len(layers) - 1; i >= 0; i-- {
		layer := layers[i].(string)
		ink := colors[layer]
		for _, line := range renderList(data["segments"]) {
			if line["layer"] == layer {
				s.canvas.Line(renderPoint(line["start"]), renderPoint(line["end"]), renderNumber(line["width"])/1e6, ink)
			}
		}
		for _, arc := range renderList(paths["arcs"]) {
			if arc["layer"] == layer {
				s.canvas.Poly(renderPoints(arc["points"]), ink, renderNumber(arc["width"])/1e6, false)
			}
		}
	}
	profiles := renderObject(data["geometryProfiles"])
	var holes [][]point2
	for _, fp := range renderList(data["footprints"]) {
		if err := ctx.Err(); err != nil {
			return err
		}
		at := renderPoint(fp["position"])
		a := renderAngle(fp["angle"])
		for _, pad := range renderList(fp["pads"]) {
			center := at.Add(renderPoint(pad["local"]).Rotate(a))
			profile := renderObject(profiles[stringValue(pad, "geometryRef")])
			rot := renderAngle(pad["angle"])
			mirror := pad["geometryMirrored"] == true
			for _, h := range renderList(profile["holes"]) {
				holes = append(holes, transform2(renderPoints(h["points"]), center, rot, mirror))
			}
			if pad["kind"] == "np_thru_hole" {
				continue
			}
			layer := padCopperLayer(pad)
			if layer == "" {
				continue
			}
			ink := colors[layer]
			if pad["kind"] == "thru_hole" || layer == "*.Cu" {
				ink = "e9b767"
			}
			if ink == "" {
				s.omit(stringValue(pad, "id"), "Unknown copper layer "+layer)
				continue
			}
			if len(profile) == 0 {
				s.omit(stringValue(pad, "id"), "Missing pad profile")
				continue
			}
			s.elements(renderList(profile["copper"]), center, rot, mirror, ink)
		}
		for _, e := range renderList(renderObject(profiles[stringValue(fp, "graphicsRef")])["elements"]) {
			layer := stringValue(e, "layer")
			if fp["geometryMirrored"] == true {
				if strings.HasPrefix(layer, "F.") {
					layer = "B." + layer[2:]
				} else if strings.HasPrefix(layer, "B.") {
					layer = "F." + layer[2:]
				}
			}
			if visibleMarking(layer) {
				s.elements([]obj{e}, at, a, fp["geometryMirrored"] == true, "dce7e4")
			} else if c, ok := colors[layer]; ok {
				s.elements([]obj{e}, at, a, fp["geometryMirrored"] == true, c)
			}
		}
		for _, t := range renderList(fp["texts"]) {
			if t["visible"] != true || !visibleMarking(stringValue(t, "layer")) {
				continue
			}
			if err := s.marking(t, at.Add(renderPoint(t["local"]).Rotate(a)), stringValue(fp, "id")); err != nil {
				return err
			}
		}
		s.target(fp, at)
	}
	for _, v := range renderList(data["vias"]) {
		at := renderPoint(v["position"])
		s.canvas.Circle(at, renderNumber(v["size"])/2e6, "e9b767")
		pts := drawing.CirclePoints(at, renderNumber(v["drill"])/2e6)
		holes = append(holes, pts)
	}
	for _, h := range renderValues(data["mechanical"]) {
		if h["kind"] == "hole" {
			holes = append(holes, drawing.CirclePoints(renderPoint(h["position"]), renderNumber(h["diameter"])/2e6))
		}
	}
	for _, p := range holes {
		s.canvas.Polygon(p, "060b11")
	}
	for _, l := range loops {
		s.canvas.Poly(l.points, "e8cb74", .08, true)
	}
	for _, p := range open {
		s.canvas.Poly(p, "e8cb74", .08, false)
	}
	for _, fp := range renderList(data["footprints"]) {
		for _, pad := range renderList(fp["pads"]) {
			span := renderPoint(pad["size"]).Mul(s.canvas.Scale)
			number := stringValue(pad, "number")
			if padCopperLayer(pad) == "" || pad["drillSize"] != nil || number == "" || math.Min(span.X, span.Y) < 14 {
				continue
			}
			at := renderPoint(fp["position"]).Add(renderPoint(pad["local"]).Rotate(renderAngle(fp["angle"])))
			a := renderAngle(pad["angle"])
			long := span.X
			if span.Y > span.X {
				a += math.Pi / 2
				long = span.Y
			}
			px := math.Min(12, long/(float64(len([]rune(number)))*.75+1))
			if err := s.label(at, number, px, a, false, "14212a", stringValue(fp, "id")); err != nil {
				return err
			}
		}
	}
	for _, fp := range renderList(data["footprints"]) {
		at := renderPoint(fp["position"])
		ref := renderObject(fp["reference"])
		if len(ref) > 0 && ref["visible"] == true {
			ref = cloneRenderObject(ref)
			ref["text"] = fp["ref"]
			if err := s.marking(ref, at.Add(renderPoint(ref["local"]).Rotate(renderAngle(fp["angle"]))), stringValue(fp, "id")); err != nil {
				return err
			}
		} else if len(ref) == 0 {
			if err := s.label(at, stringValue(fp, "ref"), 10, 0, false, "edf1e7", stringValue(fp, "id")); err != nil {
				return err
			}
		}
	}
	for _, item := range renderValues(data["silk"]) {
		if err := s.silk(item); err != nil {
			return err
		}
	}
	return nil
}
func visibleMarking(layer string) bool {
	return layer == "F.SilkS" || layer == "B.SilkS" || layer == "Dwgs.User"
}
func padCopperLayer(pad obj) string {
	layer := ""
	for _, l := range stringSlice(pad["layers"]) {
		if strings.HasSuffix(l, ".Cu") {
			if layer != "" && layer != l {
				return "*.Cu"
			}
			layer = l
		}
	}
	return layer
}
func cloneRenderObject(o obj) obj {
	out := obj{}
	for k, v := range o {
		out[k] = v
	}
	return out
}
func stringSlice(v any) []string {
	a, _ := v.([]any)
	out := make([]string, 0, len(a))
	for _, x := range a {
		if s, ok := x.(string); ok {
			out = append(out, s)
		}
	}
	return out
}
func (s *softwareScene) marking(item obj, at point2, id string) error {
	px := renderNumber(item["height"]) / 1e6 * s.canvas.Scale * 1.3
	if px < 6 {
		s.smallLabels++
		return nil
	}
	px = math.Min(160, px)
	return s.label(at, stringValue(item, "text"), px, renderAngle(item["angle"]), item["layer"] == "B.SilkS", "edf1e7", id)
}
func (s *softwareScene) silk(item obj) error {
	kind := stringValue(item, "kind")
	at := renderPoint(item["position"])
	end := renderPoint(item["end"])
	w := renderNumber(item["width"]) / 1e6
	if kind == "text" {
		return s.marking(item, at, stringValue(item, "id"))
	}
	var p []point2
	closed := false
	switch kind {
	case "line":
		p = []point2{at, end}
	case "rect":
		p = boxPoints(box2{Min: at, Max: end, Valid: true})
		closed = true
	case "circle":
		p = drawing.CirclePoints(at, math.Hypot(end.X-at.X, end.Y-at.Y))
		closed = true
	case "poly":
		p = renderPoints(item["points"])
		closed = true
	case "dimension":
		d := end.Sub(at)
		n := point2{X: -d.Y, Y: d.X}
		length := math.Hypot(n.X, n.Y)
		if length > 0 {
			n = n.Mul(renderNumber(item["offset"]) / 1e6 / length)
		}
		p = []point2{at, at.Add(n), end.Add(n), end}
		if err := s.label(at.Add(end).Mul(.5).Add(n).Add(point2{Y: -1}), fmt.Sprintf("%.3f mm", math.Hypot(d.X, d.Y)), 12, 0, false, "edf1e7", stringValue(item, "id")); err != nil {
			return err
		}
	default:
		s.omit(stringValue(item, "id"), "Unsupported silkscreen kind "+kind)
		return nil
	}
	if item["filled"] == true {
		s.canvas.Polygon(p, "edf1e7")
	}
	s.canvas.Poly(p, "edf1e7", math.Max(.04, w), closed)
	return nil
}

func schematicBody(s obj) box2 {
	var b box2
	for _, d := range renderList(s["drawings"]) {
		includePoints(&b, renderPoints(d["points"]))
	}
	if strokes, ok := s["strokes"].([]any); ok {
		for _, raw := range strokes {
			a, _ := raw.([]any)
			for _, raw := range a {
				p, _ := raw.([]any)
				if len(p) == 2 {
					b.Include(point2{X: renderNumber(p[0]) * 1.27, Y: renderNumber(p[1]) * 1.27})
				}
			}
		}
	}
	if !b.Valid {
		h := renderNumber(s["halfHeight"]) / 1e6
		b = box2{Min: point2{X: -7.62, Y: -h}, Max: point2{X: 7.62, Y: h}, Valid: true}
	}
	return b
}
func (s *softwareScene) schematic(ctx context.Context, data obj, parts []obj, sheet string) error {
	circuit := renderObject(data["circuit"])
	retained := circuit["project"] != nil
	for i, item := range renderList(renderObject(circuit["artwork"])[sheet]) {
		p := renderPoints(item["points"])
		if len(p) > 1 {
			s.canvas.Poly(p, "72dcb5", .15, false)
		}
		at := renderPoint(item["position"])
		if item["kind"] == "junction" {
			s.canvas.Circle(at, .3, "72dcb5")
		}
		if item["kind"] == "no_connect" {
			r := math.Max(.45, 3/s.canvas.Scale)
			s.canvas.Line(at.Sub(point2{X: r, Y: r}), at.Add(point2{X: r, Y: r}), .15, "72dcb5")
			s.canvas.Line(at.Add(point2{X: -r, Y: r}), at.Add(point2{X: r, Y: -r}), .15, "72dcb5")
		}
		if item["text"] != nil {
			id := stringValue(item, "id")
			if id == "" {
				id = fmt.Sprintf("%s/artwork/%d", sheet, i)
			}
			if err := s.label(at, stringValue(item, "text"), 12, 0, false, "72dcb5", id); err != nil {
				return err
			}
		}
	}
	if len(parts) == 0 {
		names := []string{}
		for _, child := range renderValues(circuit["sheets"]) {
			if child["parent"] == sheet {
				names = append(names, stringValue(child, "name"))
			}
		}
		sort.Strings(names)
		center := point2{X: float64(s.canvas.Width) / 2, Y: float64(s.canvas.Height) / 2}.Sub(s.canvas.Origin).Mul(1 / s.canvas.Scale)
		title := "Add a symbol to start a circuit"
		if len(names) > 0 {
			title = "Child sheets"
		}
		if err := s.label(center.Add(point2{Y: -float64(len(names)) * 16 / s.canvas.Scale}), title, 16, 0, false, "d1e4ef", ""); err != nil {
			return err
		}
		for i, name := range names {
			if err := s.label(center.Add(point2{Y: (float64(i)*32 + 40 - float64(len(names))*16) / s.canvas.Scale}), name, 14, 0, false, "72dcb5", ""); err != nil {
				return err
			}
		}
	}
	for _, part := range parts {
		if err := ctx.Err(); err != nil {
			return err
		}
		at := renderPoint(part["position"])
		id := stringValue(part, "id")
		b := schematicBody(part)
		extent := b
		for _, pin := range renderList(part["pins"]) {
			extent.Include(renderPoint(pin["offset"]))
		}
		if part["geometryComplete"] == false {
			s.omit(id, "Incomplete schematic symbol geometry")
			s.symbolIssues = append(s.symbolIssues, obj{"id": id, "reason": "Incomplete schematic symbol geometry"})
		}
		drawings := renderList(part["drawings"])
		strokes, _ := part["strokes"].([]any)
		for _, d := range drawings {
			p := transform2(renderPoints(d["points"]), at, 0, false)
			if d["fill"] == "background" && len(p) >= 3 {
				s.canvas.Polygon(p, "293742")
			}
			if d["fill"] == "outline" && len(p) >= 3 {
				s.canvas.Polygon(p, "d1e4ef")
			}
			if len(p) > 1 {
				s.canvas.Poly(p, "d1e4ef", .12, false)
			}
			if d["text"] != nil {
				if err := s.label(at.Add(renderPoint(d["position"])), stringValue(d, "text"), 11, 0, false, "d1e4ef", id); err != nil {
					return err
				}
			}
		}
		for _, stroke := range strokes {
			a, _ := stroke.([]any)
			p := make([]point2, 0, len(a))
			for _, raw := range a {
				v, _ := raw.([]any)
				if len(v) == 2 {
					p = append(p, at.Add(point2{X: renderNumber(v[0]) * 1.27, Y: renderNumber(v[1]) * 1.27}))
				}
			}
			s.canvas.Poly(p, "d1e4ef", .15, false)
		}
		if len(drawings) == 0 && len(strokes) == 0 {
			s.canvas.Polygon(transform2(boxPoints(b), at, 0, false), "293742")
			s.canvas.Poly(transform2(boxPoints(b), at, 0, false), "d1e4ef", .12, true)
		}
		// Group truly coincident logical terminals; never move their electrical endpoints.
		groups := map[string]obj{}
		order := []string{}
		for _, pin := range renderList(part["pins"]) {
			key := fmt.Sprint(pin["offset"], pin["tip"], pin["net"], pin["label"])
			if g, ok := groups[key]; ok {
				g["number"] = stringValue(g, "number") + "," + stringValue(pin, "number")
			} else {
				groups[key] = cloneRenderObject(pin)
				order = append(order, key)
			}
		}
		for _, key := range order {
			pin := groups[key]
			offset := renderPoint(pin["offset"])
			tip := renderPoint(pin["tip"])
			if pin["tip"] == nil {
				tip = point2{X: math.Copysign(7.62, offset.X), Y: offset.Y}
			}
			out := offset.Sub(tip)
			length := math.Hypot(out.X, out.Y)
			if length < 1e-6 {
				out = point2{X: 1}
			} else {
				out = out.Mul(1 / length)
			}
			p, q := at.Add(offset), at.Add(tip)
			s.canvas.Line(p, q, .12, "d1e4ef")
			s.canvas.Circle(p, .22, "72dcb5")
			spacing := math.Inf(1)
			for _, other := range renderList(part["pins"]) {
				d := renderPoint(other["offset"]).Sub(offset)
				dist := math.Hypot(d.X, d.Y)
				if dist > .01 && dist < spacing {
					spacing = dist
				}
			}
			px := math.Max(6, math.Min(12, spacing*s.canvas.Scale*.65))
			s.pinFont(px)
			if err := s.label(p.Add(q).Mul(.5).Add(point2{X: -out.Y, Y: out.X}.Mul((px*.75+2)/s.canvas.Scale)), stringValue(pin, "number"), px, 0, false, "a6b9c9", id); err != nil {
				return err
			}
			label := stringValue(pin, "label")
			if label != "" && len(strokes) == 0 {
				if err := s.pinLabel(q, out.Mul(-1), label, px, 5, "d1e4ef", id); err != nil {
					return err
				}
			}
			if !retained && stringValue(pin, "net") != "" {
				name := stringValue(pin, "name")
				if err := s.pinLabel(p, out, name, px, 9, "72dcb5", id); err != nil {
					return err
				}
			}
		}
		if err := s.label(at.Add(point2{X: b.Center().X, Y: extent.Min.Y - 5}), stringValue(part, "ref"), 13, 0, false, "ffbf65", id); err != nil {
			return err
		}
		if err := s.label(at.Add(point2{X: b.Center().X, Y: extent.Max.Y + 5}), stringValue(part, "value"), 12, 0, false, "a6bfd5", id); err != nil {
			return err
		}
		s.target(part, at)
	}
	return nil
}
func (s *softwareScene) pinLabel(at, direction point2, text string, px, padding float64, ink, id string) error {
	span, err := s.canvas.TextSize(text, px)
	if err != nil {
		return err
	}
	// Leave room on either side of a centered component. Wider labels remain
	// readable where possible; unavoidably clipped text is reported in metadata.
	budget := math.Max(16, float64(s.canvas.Width-96)/2-padding)
	if span.X > budget {
		px = math.Max(6, px*budget/span.X)
		span, err = s.canvas.TextSize(text, px)
		if err != nil {
			return err
		}
	}
	s.pinFont(px)
	gap := math.Abs(direction.X)*span.X/2 + math.Abs(direction.Y)*span.Y/2 + padding
	return s.labelAt(at, direction.Mul(gap), text, px, 0, false, ink, id)
}
func (s *softwareScene) pinFont(px float64) {
	s.minPinFont = math.Min(s.minPinFont, px)
	if px < 8 {
		s.warnings = append(s.warnings, "Dense pin text; increase image dimensions or focus a component")
	}
}
func (text renderTextBox) focusedScale(canvas *drawing.Scene, pivot point2) float64 {
	anchor := canvas.Map(text.at)
	d := text.at.Sub(pivot)
	limit := canvas.Scale
	for _, axis := range []struct{ distance, low, high, half float64 }{
		{d.X, text.box.Min.X - anchor.X, text.box.Max.X - anchor.X, float64(canvas.Width)/2 - 8},
		{d.Y, text.box.Min.Y - anchor.Y, text.box.Max.Y - anchor.Y, float64(canvas.Height)/2 - 8},
	} {
		available := axis.half - axis.high
		if axis.distance < 0 {
			available = axis.half + axis.low
		}
		if axis.distance != 0 && available > 0 {
			limit = math.Min(limit, available/math.Abs(axis.distance))
		}
	}
	return limit
}
func (s *softwareScene) overlaps() []obj {
	// Sweep visible text boxes, bounded just like the Godot metadata report.
	viewport := box2{Min: point2{}, Max: point2{X: float64(s.canvas.Width), Y: float64(s.canvas.Height)}, Valid: true}
	visible := make([]renderTextBox, 0, len(s.textBoxes))
	for _, label := range s.textBoxes {
		if viewport.Intersects(label.box) {
			visible = append(visible, label)
		}
	}
	sort.SliceStable(visible, func(i, j int) bool { return visible[i].box.Min.X < visible[j].box.Min.X })
	hits := []obj{}
	for i, a := range visible {
		p := a.box
		for _, b := range visible[i+1:] {
			q := b.box
			if q.Min.X >= p.Max.X {
				break
			}
			if p.Intersects(q) {
				hits = append(hits, obj{"ids": []any{a.id, b.id}, "labels": []any{a.text, b.text}})
				if len(hits) == 100 {
					return hits
				}
			}
		}
	}
	return hits
}
