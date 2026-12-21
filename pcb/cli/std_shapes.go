package main

import (
	"errors"
	"fmt"
	"strings"
)

func stdShape(f []string, ox, oy float64) ([]string, error) {
	out := []string{}
	need := map[string]int{"TRACK": 6, "RECT": 7, "CIRCLE": 7, "ARC": 7, "SOLIDREGION": 6, "TEXT": 14, "HOLE": 5, "DIMENSION": 4, "COPPERAREA": 9}
	if n, ok := need[f[0]]; !ok || len(f) < n {
		return nil, errors.New("unknown or incomplete footprint shape")
	}
	path := func(text, layer string, width float64) error {
		if width <= 0 {
			return errors.New("positive graphic width required")
		}
		segments, err := stdSVG(text, ox, oy)
		if err != nil {
			return err
		}
		for _, seg := range segments {
			if line := stdGraphic(seg, layer, width); line != "" {
				out = append(out, line)
			}
		}
		return nil
	}
	switch f[0] {
	case "COPPERAREA":
		l, e := stdLayer(f[2])
		if e != nil {
			return nil, e
		}
		if l != "F.Cu" && l != "B.Cu" {
			return nil, errors.New("footprint zones require outer copper")
		}
		points, e := stdPoints(f[4], ox, oy)
		if e != nil {
			return nil, e
		}
		if e = stdPolygon(points); e != nil {
			return nil, e
		}
		clearance, e := stdNumber(f[5])
		if e != nil || clearance < 0 {
			return nil, errors.New("invalid zone clearance")
		}
		width, e := stdNumber(strings.TrimSuffix(f[1], "px"))
		if e != nil || width <= 0 {
			return nil, errors.New("invalid zone width")
		}
		if f[6] != "solid" && f[6] != "none" {
			return nil, errors.New("unsupported zone fill")
		}
		connection := ""
		if f[8] == "direct" {
			connection = "yes"
		} else if f[8] != "spoke" {
			return nil, errors.New("unsupported zone connection")
		}
		pts := ""
		for _, p := range points {
			pts += p.xy()
		}
		fill := "yes"
		if f[6] == "none" {
			fill = ""
		}
		out = append(out, fmt.Sprintf("(zone (net 0) (net_name \"\") (layer %q) (hatch edge .5) (connect_pads %s (clearance %.6f)) (min_thickness %.6f) (fill %s (thermal_gap %.6f) (thermal_bridge_width %.6f)) (polygon (pts %s)))", l, connection, clearance*.254, width*.254, fill, clearance*.254, width*.254, pts))

	case "HOLE":
		v, e := stdFields(f, 1, 2, 3)
		if e != nil || v[2] <= 0 {
			return nil, errors.New("invalid hole")
		}
		d := v[2] * .254
		out = append(out, fmt.Sprintf("(pad \"\" np_thru_hole circle (at %.6f %.6f) (size %.6f %.6f) (drill %.6f) (layers \"*.Cu\" \"*.Mask\"))", (v[0]-ox)*.254, (v[1]-oy)*.254, d, d, d))
	case "TRACK":
		l, e := stdLayer(f[2])
		if e != nil {
			return nil, e
		}
		v, e := stdFields(f, 1)
		if e != nil || v[0] <= 0 {
			return nil, errors.New("invalid width")
		}
		pts, e := stdPoints(f[4], ox, oy)
		if e != nil {
			return nil, e
		}
		for i := 1; i < len(pts); i++ {
			out = append(out, stdGraphic(stdSegment{"line", pts[i-1 : i+1]}, l, v[0]*.254))
		}
	case "RECT":
		v, e := stdFields(f, 1, 2, 3, 4)
		if e != nil || v[2] <= 0 || v[3] <= 0 {
			return nil, errors.New("invalid rectangle")
		}
		l, e := stdLayer(f[5])
		if e != nil {
			return nil, e
		}
		out = append(out, fmt.Sprintf("(fp_rect (start %.6f %.6f) (end %.6f %.6f) (stroke (width 0) (type default)) (fill solid) (layer %q))", (v[0]-ox)*.254, (v[1]-oy)*.254, (v[0]+v[2]-ox)*.254, (v[1]+v[3]-oy)*.254, l))
	case "CIRCLE":
		v, e := stdFields(f, 1, 2, 3, 4)
		if e != nil || v[2] <= 0 || v[3] <= 0 {
			return nil, errors.New("invalid circle")
		}
		l, e := stdLayer(f[5])
		if e != nil {
			return nil, e
		}
		out = append(out, fmt.Sprintf("(fp_circle (center %.6f %.6f) (end %.6f %.6f) (stroke (width %.6f) (type default)) (fill none) (layer %q))", (v[0]-ox)*.254, (v[1]-oy)*.254, (v[0]+v[2]-ox)*.254, (v[1]-oy)*.254, v[3]*.254, l))
	case "ARC":
		l, e := stdLayer(f[2])
		if e != nil {
			return nil, e
		}
		v, e := stdFields(f, 1)
		if e != nil {
			return nil, e
		}
		if e = path(f[4], l, v[0]*.254); e != nil {
			return nil, e
		}
	case "DIMENSION":
		l, e := stdLayer(f[1])
		if e != nil {
			return nil, e
		}
		if e = path(f[2], l, .0254); e != nil {
			return nil, e
		}
	case "TEXT":
		l, e := stdLayer(f[7])
		if e != nil {
			return nil, e
		}
		v, e := stdFields(f, 2, 3, 4, 5, 9)
		if e != nil || v[2] <= 0 || v[4] <= 0 {
			return nil, errors.New("invalid text dimensions")
		}
		if f[1] == "P" || f[1] == "N" || f[11] == "" {
			kind, content := "user", f[10]
			head := "fp_text"
			if f[1] == "P" {
				kind, content, head = "Reference", "REF**", "property"
			}
			if f[1] == "N" {
				kind, head = "Value", "property"
			}
			flags, hide := "", ""
			if f[12] == "none" {
				if head == "property" {
					hide = "(hide yes)"
				} else {
					hide = "hide"
				}
			}
			if f[6] != "" && f[6] != "none" && f[6] != "0" {
				flags = " mirror"
			}
			font := fmt.Sprintf("(effects (font (size %.6f %.6f) (thickness %.6f)) (justify left%s))", v[4]*.254, v[4]*.254, v[2]*.254, flags)
			if head == "property" {
				out = append(out, fmt.Sprintf("(property %q %q (at %.6f %.6f %.6f) (layer %q) %s %s)", kind, content, (v[0]-ox)*.254, (v[1]-oy)*.254, v[3], l, hide, font))
			} else {
				out = append(out, fmt.Sprintf("(fp_text user %q (at %.6f %.6f %.6f) (layer %q) %s %s)", content, (v[0]-ox)*.254, (v[1]-oy)*.254, v[3], l, hide, font))
			}
		} else if f[12] != "none" {
			// The stored glyph path already includes rotation/mirroring. Keep its geometry.
			if e = path(f[11], l, v[2]*.254); e != nil {
				return nil, e
			}
		} else {
			out = append(out, fmt.Sprintf("(property %q %q (at %.6f %.6f) (layer %q) (hide yes) (effects (font (size 1 1) (thickness .1))))", "StdHiddenText_"+f[13], f[10], (v[0]-ox)*.254, (v[1]-oy)*.254, l))
		}
	case "SOLIDREGION":
		points, e := stdPoints(f[3], ox, oy)
		if e != nil {
			return nil, e
		}
		if e = stdPolygon(points); e != nil {
			return nil, e
		}
		pts := ""
		for _, p := range points {
			pts += p.xy()
		}
		if f[4] == "cutout" || f[4] == "npth" {
			// A footprint-local board cutout. Import preserves it, PCB Studio keeps it read-only.
			for i, p := range points {
				q := points[(i+1)%len(points)]
				if p.sub(q).length() > 1e-9 {
					out = append(out, stdGraphic(stdSegment{"line", []stdPoint{p, q}}, "Edge.Cuts", .05))
				}
			}
		} else if f[4] == "solid" {
			l, e := stdLayer(f[1])
			if e != nil {
				return nil, e
			}
			out = append(out, fmt.Sprintf("(fp_poly (pts %s) (stroke (width 0) (type default)) (fill solid) (layer %q))", pts, l))
		} else {
			return nil, errors.New("unknown region type")
		}
	}
	if len(out) == 0 {
		return nil, errors.New("shape has no drawable geometry")
	}
	return out, nil
}
