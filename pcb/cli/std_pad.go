package main

import (
	"errors"
	"fmt"
	"math"
	"sort"
)

func stdFields(f []string, index ...int) ([]float64, error) {
	v := make([]float64, len(index))
	for j, i := range index {
		if i >= len(f) {
			return nil, errors.New("short Std shape")
		}
		var err error
		v[j], err = stdNumber(f[i])
		if err != nil {
			return nil, err
		}
	}
	return v, nil
}
func stdLayer(id string) (string, error) {
	layer := map[string]string{"1": "F.Cu", "2": "B.Cu", "3": "F.SilkS", "4": "B.SilkS", "5": "F.Paste", "6": "B.Paste", "7": "F.Mask", "8": "B.Mask", "10": "Edge.Cuts", "12": "Dwgs.User", "13": "F.Fab", "14": "B.Fab", "15": "Dwgs.User"}
	if name, ok := layer[id]; ok {
		return name, nil
	}
	return "", errors.New("unsupported layer " + id)
}
func stdPad(f []string, ox, oy float64) (string, error) {
	if len(f) < 13 {
		return "", errors.New("short PAD")
	}
	v, err := stdFields(f, 2, 3, 4, 5, 9, 11)
	if err != nil {
		return "", err
	}
	if v[2] <= 0 || v[3] <= 0 || v[4] < 0 {
		return "", errors.New("invalid pad dimensions")
	}
	at := stdPoint{(v[0] - ox) * .254, (v[1] - oy) * .254}
	size := stdPoint{v[2] * .254, v[3] * .254}
	angle := v[5]
	shape := map[string]string{"RECT": "rect", "OVAL": "oval", "ELLIPSE": "circle", "POLYGON": "custom"}[f[1]]
	if shape == "" {
		return "", errors.New("unknown pad shape")
	}
	if shape == "circle" && math.Abs(size.x-size.y) > 1e-6 {
		shape = "custom"
	}
	typ, layers, drill := "smd", `"F.Cu" "F.Paste" "F.Mask"`, ""
	if f[6] == "2" {
		layers = `"B.Cu" "B.Paste" "B.Mask"`
	} else if f[6] == "11" {
		if v[4] <= 0 {
			return "", errors.New("through-hole pad needs a drill")
		}
		typ, layers = "thru_hole", `"*.Cu" "*.Mask"`
		if len(f) > 15 && f[15] == "N" {
			typ = "np_thru_hole"
		}
		drill = fmt.Sprintf("(drill %.6f)", v[4]*.508)
	} else if f[6] != "1" {
		return "", errors.New("invalid pad layer")
	}
	if typ == "smd" && v[4] != 0 {
		return "", errors.New("SMD pad with drill")
	}
	if f[8] == "" && typ != "np_thru_hole" {
		return "", errors.New("electrical pad number missing")
	}
	if len(f) > 13 && f[13] != "" {
		length, e := stdNumber(f[13])
		if e != nil {
			return "", e
		}
		if length > 0 {
			if typ == "smd" || len(f) < 15 {
				return "", errors.New("slot requires through-hole pad and endpoints")
			}
			pts, e := stdPoints(f[14], ox, oy)
			if e != nil || len(pts) != 2 {
				return "", errors.New("expected two slot endpoints")
			}
			width := v[4] * .508
			long := length * .254
			if long < width || math.Abs(pts[1].sub(pts[0]).length()+width-long) > 1e-4 {
				return "", errors.New("slot length and endpoints differ")
			}
			mid := pts[0].add(pts[1]).mul(.5)
			if mid.sub(at).length() > 1e-4 {
				return "", errors.New("slot center differs from pad")
			}
			axis := math.Atan2(pts[1].y-pts[0].y, pts[1].x-pts[0].x) * 180 / math.Pi
			// A KiCad oval drill shares the pad's axes. Rotate rectangular copper as a polygon if needed.
			if math.Abs(math.Sin((axis+angle)*math.Pi/180)) < 1e-6 {
				drill = fmt.Sprintf("(drill oval %.6f %.6f)", long, width)
			} else if math.Abs(math.Cos((axis+angle)*math.Pi/180)) < 1e-6 {
				drill = fmt.Sprintf("(drill oval %.6f %.6f)", width, long)
			} else {
				// Custom copper below is rotated relative to the slot's common frame.
				shape = "custom"
				angle = -axis
				drill = fmt.Sprintf("(drill oval %.6f %.6f)", long, width)
			}
		} else if length < 0 {
			return "", errors.New("negative slot length")
		}
	}
	primitives := ""
	if shape == "custom" {
		var points []stdPoint
		if f[1] == "POLYGON" {
			points, err = stdPoints(f[10], ox, oy)
			if err != nil {
				return "", err
			}
		} else if f[1] == "ELLIPSE" {
			r := math.Max(size.x, size.y) / 2
			n := int(math.Ceil(math.Pi / math.Acos(math.Max(-1, 1-stdTolerance/r))))
			if n < 16 {
				n = 16
			}
			if n > 8192 {
				return "", errors.New("ellipse too large")
			}
			si, co := math.Sincos(-v[5] * math.Pi / 180)
			for i := 0; i < n; i++ {
				t := 2 * math.Pi * float64(i) / float64(n)
				x, y := size.x/2*math.Cos(t), size.y/2*math.Sin(t)
				points = append(points, at.add(stdPoint{co*x - si*y, si*x + co*y}))
			}
		} else if f[1] == "OVAL" {
			radius := math.Min(size.x, size.y) / 2
			count := int(math.Ceil(math.Pi / math.Acos(math.Max(-1, 1-stdTolerance/radius))))
			if count < 16 {
				count = 16
			}
			if count > 2048 {
				return "", errors.New("oval too large")
			}
			si, co := math.Sincos(-v[5] * math.Pi / 180)
			for i := 0; i < count; i++ {
				t := 2 * math.Pi * float64(i) / float64(count)
				x, y := radius*math.Cos(t), radius*math.Sin(t)
				if size.x >= size.y {
					x += math.Copysign((size.x-size.y)/2, x)
				} else {
					y += math.Copysign((size.y-size.x)/2, y)
				}
				points = append(points, at.add(stdPoint{co*x - si*y, si*x + co*y}))
			}
		} else {
			si, co := math.Sincos(-v[5] * math.Pi / 180)
			for _, p := range []stdPoint{{-size.x / 2, -size.y / 2}, {size.x / 2, -size.y / 2}, {size.x / 2, size.y / 2}, {-size.x / 2, size.y / 2}} {
				points = append(points, at.add(stdPoint{co*p.x - si*p.y, si*p.x + co*p.y}))
			}
		}
		if err = stdPolygon(points); err != nil {
			return "", err
		}
		if !insidePolygon(at, points) {
			if typ != "smd" {
				return "", errors.New("drill outside pad copper")
			}
			at = polygonInterior(points)
		}
		si, co := math.Sincos(angle * math.Pi / 180)
		local := ""
		for _, p := range points {
			p = p.sub(at)
			local += stdPoint{co*p.x - si*p.y, si*p.x + co*p.y}.xy()
		}
		primitives = fmt.Sprintf("(options (clearance outline) (anchor circle)) (primitives (gr_poly (pts %s) (width 0) (fill yes)))", local)
		size = stdPoint{.000001, .000001}
	}
	return fmt.Sprintf("(pad %q %s %s (at %.6f %.6f %.6f) (size %.6f %.6f) %s (layers %s) %s)", f[8], typ, shape, at.x, at.y, angle, size.x, size.y, drill, layers, primitives), nil
}
func cross(a, b stdPoint) float64 { return a.x*b.y - a.y*b.x }
func stdPolygon(p []stdPoint) error {
	if len(p) > 1 && p[0].sub(p[len(p)-1]).length() < 1e-9 {
		p = p[:len(p)-1]
	}
	if len(p) < 3 || len(p) > 4096 {
		return errors.New("polygon needs 3–4096 points")
	}
	area := 0.
	for i, a := range p {
		b := p[(i+1)%len(p)]
		area += cross(a, b)
		if a.sub(b).length() < 1e-8 {
			return errors.New("duplicate polygon vertex")
		}
		for j := i + 2; j < len(p); j++ {
			if (j+1)%len(p) == i {
				continue
			}
			c, d := p[j], p[(j+1)%len(p)]
			x, y, u, v := cross(b.sub(a), c.sub(a)), cross(b.sub(a), d.sub(a)), cross(d.sub(c), a.sub(c)), cross(d.sub(c), b.sub(c))
			if x*y <= 0 && u*v <= 0 && math.Max(a.x, b.x) >= math.Min(c.x, d.x) && math.Max(c.x, d.x) >= math.Min(a.x, b.x) && math.Max(a.y, b.y) >= math.Min(c.y, d.y) && math.Max(c.y, d.y) >= math.Min(a.y, b.y) {
				return errors.New("self-intersecting polygon")
			}
		}
	}
	if math.Abs(area) < 1e-10 {
		return errors.New("zero-area polygon")
	}
	return nil
}
func insidePolygon(at stdPoint, p []stdPoint) bool {
	in := false
	for i, a := range p {
		b := p[(i+1)%len(p)]
		if (a.y > at.y) != (b.y > at.y) && at.x < (b.x-a.x)*(at.y-a.y)/(b.y-a.y)+a.x {
			in = !in
		}
	}
	return in
}
func polygonInterior(p []stdPoint) stdPoint {
	min, max := p[0].y, p[0].y
	for _, v := range p {
		min = math.Min(min, v.y)
		max = math.Max(max, v.y)
	}
	for k := 1; k < 100; k++ {
		y := min + (max-min)*float64(k)/100
		xs := []float64{}
		for i, a := range p {
			b := p[(i+1)%len(p)]
			if (a.y > y) != (b.y > y) {
				xs = append(xs, a.x+(b.x-a.x)*(y-a.y)/(b.y-a.y))
			}
		}
		sort.Float64s(xs)
		if len(xs) >= 2 {
			return stdPoint{(xs[0] + xs[1]) / 2, y}
		}
	}
	return p[0]
}
