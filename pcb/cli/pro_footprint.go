package main

import (
	"errors"
	"fmt"
	"math"
	"strconv"
	"strings"
)

// Pro lengths are mil; Std's helpers use 10 mil. Pro PCB coordinates are Y-up;
// translate the canvas anchor and reflect Y when entering KiCad geometry.
func proFootprint(doc proDocument, id string) ([]byte, error) {
	origin := stdPoint{}
	for _, r := range doc.Records {
		if r.Type == "CANVAS" && (r.Data["originX"] != nil || r.Data["originY"] != nil) {
			var err error
			origin.x, err = proNumber(r.Data, "originX")
			if err != nil {
				return nil, err
			}
			origin.y, err = proNumber(r.Data, "originY")
			if err != nil {
				return nil, err
			}
		}
	}
	lines := []string{fmt.Sprintf("(footprint %q (version 20241229) (generator pcb_studio) (layer \"F.Cu\")", id),
		`(property "Reference" "REF**" (at 0 -2) (layer "F.SilkS") (hide yes) (effects (font (size 1 1) (thickness .15))))`,
		fmt.Sprintf("(property \"Value\" %q (at 0 2) (layer \"F.Fab\") (hide yes) (effects (font (size 1 1) (thickness .15))))", id)}
	pads := 0
	for _, r := range doc.Records {
		var out []string
		var err error
		switch r.Type {
		case "META", "CANVAS", "LAYER", "GROUP", "PREFERENCE", "ACTIVE_LAYER":
			continue // Retained in the source document, not geometry.
		case "ATTR":
			if r.Data["keyVisible"] == true || r.Data["valueVisible"] == true {
				return nil, fmt.Errorf("Pro ATTR %s: visible footprint attributes require STRING geometry", r.ID)
			}
			continue
		case "PAD":
			var text string
			text, err = proPad(r.Data, origin)
			out = []string{text}
			pads++
		default:
			out, err = proGraphic(r.Type, r.Data, origin)
		}
		if err != nil {
			return nil, fmt.Errorf("Pro %s %s: %w", r.Type, r.ID, err)
		}
		lines = append(lines, out...)
	}
	if pads == 0 {
		return nil, errors.New("Pro footprint has no pads")
	}
	return []byte(strings.Join(append(lines, ")"), "\n")), nil
}

func proLayer(m obj) (string, error) {
	id, err := proNumber(m, "layerId")
	if err != nil {
		return "", err
	}
	layer, ok := map[float64]string{1: "F.Cu", 2: "B.Cu", 3: "F.SilkS", 4: "B.SilkS", 5: "F.Mask", 6: "B.Mask", 7: "F.Paste", 8: "B.Paste", 9: "F.Fab", 10: "B.Fab", 11: "Edge.Cuts", 13: "Dwgs.User", 14: "Cmts.User", 48: "F.Fab", 49: "F.Fab", 50: "F.Fab", 51: "F.Fab"}[id]
	if !ok {
		return "", fmt.Errorf("unsupported Pro layer %g", id)
	}
	return layer, nil
}

func proPad(m obj, origin stdPoint) (string, error) {
	// Layer-specific copper and offsets cannot be represented by one Std pad.
	for _, key := range []string{"specialPad", "unusedInnerLayers"} {
		if m[key] != nil {
			items, ok := m[key].([]any)
			if !ok || len(items) != 0 {
				return "", fmt.Errorf("nonempty/invalid %s requires unsupported pad stacks", key)
			}
		}
	}
	for _, key := range []string{"connectMode", "spokeSpace", "spokeWidth", "spokeAngle"} {
		if m[key] != nil {
			return "", fmt.Errorf("explicit %s requires unsupported thermal settings", key)
		}
	}
	for _, key := range []string{"padOffsetX", "padOffsetY"} {
		if m[key] != nil {
			n, e := proNumber(m, key)
			if e != nil {
				return "", e
			}
			if h, ok := m["hole"].(obj); ok && (h["width"] != float64(0) || h["height"] != float64(0)) && n != 0 {
				return "", fmt.Errorf("nonzero drill %s is unsupported", key)
			}
		}
	}
	relative := float64(0)
	if m["relativeAngle"] != nil {
		var err error
		relative, err = proNumber(m, "relativeAngle")
		if err != nil || math.Abs(relative/90-math.Round(relative/90)) > 1e-8 {
			return "", fmt.Errorf("drill rotation must be a multiple of 90 degrees")
		}
	}
	if typ := proText(m, "padType"); typ != "" && typ != "NORMAL" {
		return "", errors.New("unsupported pad purpose " + typ)
	}
	def, ok := m["defaultPad"].(obj)
	if !ok {
		return "", errors.New("defaultPad required")
	}
	f := make([]string, 16)
	f[0], f[1], f[7], f[8], f[12], f[15] = "PAD", proText(def, "padType"), "", proText(m, "num"), "pro", "Y"
	for i, key := range map[int]string{2: "centerX", 3: "centerY", 11: "padAngle"} {
		n, err := proNumber(m, key)
		if err != nil {
			return "", err
		}
		if i == 2 {
			n = (n - origin.x) / 10
		} else if i == 3 {
			n = -(n - origin.y) / 10
		}
		f[i] = fmt.Sprint(n)
	}
	if f[1] == "POLYGON" {
		path, _ := def["path"].([]any)
		points, e := proPolygon(path, origin)
		if e != nil {
			return "", e
		}
		// Polygon pad paths are absolute footprint coordinates.
		for _, p := range points {
			f[10] += fmt.Sprintf("%g %g ", p.x/.254, p.y/.254)
		}
		f[4], f[5] = "1", "1"
	} else {
		for i, key := range map[int]string{4: "width", 5: "height"} {
			n, err := proNumber(def, key)
			if err != nil {
				return "", err
			}
			f[i] = fmt.Sprint(n / 10)
		}
	}
	layer, err := proNumber(m, "layerId")
	if err != nil || (layer != 1 && layer != 2 && layer != 12 && layer != 47) {
		return "", errors.New("pads require outer copper, MULTI or HOLE layer")
	}
	f[6], f[9] = fmt.Sprint(layer), "0"
	if layer == 12 || layer == 47 {
		f[6] = "11"
	}
	plated, ok := m["plated"].(bool)
	if !ok || layer == 47 && plated {
		return "", errors.New("explicit plating required; HOLE-layer pads must be non-plated")
	}
	if !plated {
		f[15] = "N"
	}
	if m["hole"] != nil {
		if _, ok := m["hole"].(obj); !ok {
			return "", errors.New("hole must be an object or null")
		}
	}
	if h, ok := m["hole"].(obj); ok {
		w, e := proNumber(h, "width")
		if e != nil {
			return "", e
		}
		ht, e := proNumber(h, "height")
		if e != nil || w < 0 || ht < 0 {
			return "", errors.New("invalid drill dimensions")
		}
		f[9] = fmt.Sprint(ht / 20)
		if proText(h, "holeType") != "ROUND" || math.Abs(w-ht) > 1e-6 {
			if proText(h, "holeType") != "SLOT" || w < ht || ht <= 0 {
				return "", errors.New("unsupported drill shape or mismatched round drill dimensions")
			}
			x, _ := strconv.ParseFloat(f[2], 64)
			y, _ := strconv.ParseFloat(f[3], 64)
			a, _ := strconv.ParseFloat(f[11], 64)
			si, co := math.Sincos(-(a + relative) * math.Pi / 180)
			d := (w - ht) / 20
			f[13], f[14] = fmt.Sprint(w/10), fmt.Sprintf("%g %g %g %g", x-co*d, y-si*d, x+co*d, y+si*d)
		}
	}
	text, err := stdPad(f, 0, 0)
	if err != nil {
		return "", err
	}
	if f[1] == "RECT" {
		r, e := proNumber(def, "radius")
		w, _ := proNumber(def, "width")
		h, _ := proNumber(def, "height")
		if e != nil || r < 0 || r > math.Min(w, h)/2 {
			return "", errors.New("invalid rectangular pad corner radius")
		}
		if r > 0 {
			text = strings.Replace(text, " rect ", " roundrect ", 1)
			text = strings.TrimSuffix(text, ")") + fmt.Sprintf(" (roundrect_rratio %.9f))", r/math.Min(w, h))
		}
	}
	// KiCad has one margin per pad. Different top/bottom margins require a stack.
	for _, pair := range [][3]string{{"topSolderExpansion", "bottomSolderExpansion", "solder_mask_margin"}, {"topPasteExpansion", "bottomPasteExpansion", "solder_paste_margin"}} {
		for _, key := range pair[:2] {
			if m[key] != nil {
				if _, e := proNumber(m, key); e != nil {
					return "", e
				}
			}
		}
		value := m[pair[0]]
		if layer == 2 {
			value = m[pair[1]]
		} else if (layer == 12 || layer == 47) && value != m[pair[1]] {
			return "", errors.New("asymmetric mask/paste expansions are unsupported")
		}
		if value != nil {
			n, e := stdNumber(fmt.Sprint(value))
			if e != nil {
				return "", e
			}
			text = strings.TrimSuffix(text, ")") + fmt.Sprintf(" (%s %.6f))", pair[2], n*.0254)
		}
	}
	return text, nil
}

func proGraphic(kind string, m obj, origin stdPoint) ([]string, error) {
	layer, err := proLayer(m)
	if err != nil {
		return nil, err
	}
	width, err := proNumber(m, "width")
	if kind == "STRING" {
		width, err = proNumber(m, "strokeWidth")
	}
	if err != nil || width <= 0 {
		return nil, errors.New("positive graphic width required")
	}
	var path []any
	switch kind {
	case "LINE", "ARC":
		v := make([]float64, 4)
		for i, key := range []string{"startX", "startY", "endX", "endY"} {
			v[i], err = proNumber(m, key)
			if err != nil {
				return nil, err
			}
		}
		path = []any{v[0], v[1], "L", v[2], v[3]}
		if kind == "ARC" {
			if proText(m, "arcType") != "DOT" {
				return nil, errors.New("center-defined arcs are unsupported")
			}
			a, e := proNumber(m, "angle")
			if e != nil {
				return nil, e
			}
			path = []any{v[0], v[1], "ARC", a, v[2], v[3]}
		}
	case "POLY":
		path, _ = m["path"].([]any)
	case "FILL":
		if proText(m, "fillStyle") != "SOLID" || m["isBridgingCopper"] == true {
			return nil, errors.New("only non-bridging solid fills are supported")
		}
		paths, ok := m["path"].([]any)
		if !ok || len(paths) == 0 || len(paths) > 4096 {
			return nil, errors.New("invalid fill paths")
		}
		out := []string{}
		contours := [][]stdPoint{}
		for _, raw := range paths {
			p, _ := raw.([]any)
			points, e := proPolygon(p, origin)
			if e != nil {
				return nil, e
			}
			if m["legacyContours"] == true {
				for _, other := range contours {
					if insidePolygon(points[0], other) || insidePolygon(other[0], points) {
						return nil, fmt.Errorf("nested legacy fill contours require unsupported hole geometry")
					}
				}
				contours = append(contours, points)
			}
			pts := ""
			for _, p := range points {
				pts += p.xy()
			}
			out = append(out, fmt.Sprintf("(fp_poly (pts %s) (stroke (width %.6f) (type default)) (fill solid) (layer %q))", pts, width*.0254, layer))
		}
		return out, nil
	case "STRING":
		return proTextGraphic(m, layer, width, origin)
	default:
		return nil, fmt.Errorf("unsupported footprint record %s", kind)
	}
	text, err := proPath(path, origin)
	if err != nil {
		return nil, err
	}
	segments, err := stdSVG(text, 0, 0)
	if err != nil {
		return nil, err
	}
	out := []string{}
	for _, seg := range segments {
		if line := stdGraphic(seg, layer, width*.0254); line != "" {
			out = append(out, line)
		}
	}
	if len(out) == 0 {
		return nil, errors.New("empty graphic")
	}
	return out, nil
}

func proTextGraphic(m obj, layer string, width float64, origin stdPoint) ([]string, error) {
	v := make([]float64, 4)
	for i, key := range []string{"x", "y", "angle", "fontSize"} {
		n, e := proNumber(m, key)
		if e != nil {
			return nil, e
		}
		v[i] = n
	}
	if v[3] <= 0 || m["reverse"] == true {
		return nil, errors.New("invalid text size or unsupported reverse text")
	}
	justify, ok := map[string]string{"LEFT_BOTTOM": "left bottom", "CENTER_BOTTOM": "bottom", "RIGHT_BOTTOM": "right bottom", "LEFT_MIDDLE": "left", "CENTER_MIDDLE": "", "RIGHT_MIDDLE": "right", "LEFT_TOP": "left top", "CENTER_TOP": "top", "RIGHT_TOP": "right top"}[proText(m, "origin")]
	if !ok {
		return nil, errors.New("unknown text alignment")
	}
	if m["mirror"] == true || m["mirror"] == float64(1) {
		justify += " mirror"
	}
	return []string{fmt.Sprintf("(fp_text user %q (at %.6f %.6f %.6f) (layer %q) (effects (font (size %.6f %.6f) (thickness %.6f)) (justify %s)))", proText(m, "text"), (v[0]-origin.x)*.0254, -(v[1]-origin.y)*.0254, v[2], layer, v[3]*.0254, v[3]*.0254, width*.0254, justify)}, nil
}
