package main

import (
	"errors"
	"fmt"
	"math"
	"strings"
)

// Translate Pro's absolute mil path commands to the existing Std SVG parser.
func proPath(raw []any, anchors ...stdPoint) (string, error) {
	origin := stdPoint{}
	if len(anchors) > 0 {
		origin = anchors[0]
	}
	xy := func(v []float64) {
		for i := 0; i < len(v); i += 2 {
			v[i] -= origin.x / 10
			v[i+1] = -(v[i+1] - origin.y/10)
		}
	}
	if len(raw) < 4 || len(raw) > 32768 {
		return "", errors.New("invalid Pro path")
	}
	values := func(start, count int) ([]float64, error) {
		if start+count > len(raw) {
			return nil, errors.New("short Pro path command")
		}
		v := make([]float64, count)
		for i := range v {
			n, e := proNumber(obj{"n": raw[start+i]}, "n")
			if e != nil {
				return nil, e
			}
			v[i] = n / 10
		}
		return v, nil
	}
	if tag, ok := raw[0].(string); ok {
		switch tag {
		case "CIRCLE":
			v, err := values(1, 3)
			if err != nil || len(raw) != 4 || v[2] <= 0 {
				return "", errors.New("invalid path circle")
			}
			xy(v[:2])
			return fmt.Sprintf("M %g %g A %g %g 0 0 0 %g %g A %g %g 0 0 0 %g %g Z", v[0]+v[2], v[1], v[2], v[2], v[0]-v[2], v[1], v[2], v[2], v[0]+v[2], v[1]), nil
		case "R":
			v, err := values(1, 6)
			if err != nil || len(raw) != 7 || v[2] <= 0 || v[3] <= 0 || v[5] < 0 || v[5] > math.Min(v[2], v[3])/2 {
				return "", errors.New("invalid path rectangle")
			}
			xy(v[:2])
			// Rotate about the first corner. Radius is a length, rotation a degree.
			si, co := math.Sincos(-v[4] * 10 * math.Pi / 180)
			point := func(x, y float64) string { return fmt.Sprintf("%g %g", v[0]+co*x-si*y, v[1]+si*x+co*y) }
			w, h, r := v[2], v[3], v[5]
			if r == 0 {
				return fmt.Sprintf("M %s L %s %s %s Z", point(0, 0), point(w, 0), point(w, h), point(0, h)), nil
			}
			arc := func(x, y float64) string { return fmt.Sprintf(" A %g %g 0 0 1 %s", r, r, point(x, y)) }
			return "M " + point(r, 0) + " L " + point(w-r, 0) + arc(w, r) + " L " + point(w, h-r) + arc(w-r, h) + " L " + point(r, h) + arc(0, h-r) + " L " + point(0, r) + arc(r, 0) + " Z", nil
		default:
			return "", errors.New("unsupported Pro path " + tag)
		}
	}
	v, err := values(0, 2)
	if err != nil {
		return "", err
	}
	xy(v)
	last := stdPoint{v[0], v[1]}
	var out strings.Builder
	fmt.Fprintf(&out, "M %g %g", last.x, last.y)
	command := ""
	for i := 2; i < len(raw); {
		if tag, ok := raw[i].(string); ok {
			command = tag
			i++
			if i == len(raw) {
				return "", errors.New("empty path command")
			}
		}
		count := map[string]int{"L": 2, "ARC": 3, "C": 6}[command]
		if count == 0 {
			return "", errors.New("unsupported Pro path command " + command)
		}
		v, err = values(i, count)
		if err != nil {
			return "", err
		}
		i += count
		switch command {
		case "L":
			xy(v)
			fmt.Fprintf(&out, " L %g %g", v[0], v[1])
			last = stdPoint{v[0], v[1]}
		case "C":
			xy(v)
			fmt.Fprintf(&out, " C %g %g %g %g %g %g", v[0], v[1], v[2], v[3], v[4], v[5])
			last = stdPoint{v[4], v[5]}
		case "ARC":
			xy(v[1:])
			a, end := v[0]*10, stdPoint{v[1], v[2]}
			if math.Abs(a) < .01 || math.Abs(a) >= 359.99 || end.sub(last).length() < .01 {
				return "", errors.New("degenerate Pro arc")
			}
			r := end.sub(last).length() / (2 * math.Sin(math.Abs(a)*math.Pi/360))
			large, sweep := 0, 0
			if math.Abs(a) > 180 {
				large = 1
			}
			if a < 0 {
				sweep = 1
			}
			fmt.Fprintf(&out, " A %g %g 0 %d %d %g %g", r, r, large, sweep, end.x, end.y)
			last = end
		}
	}
	return out.String(), nil
}

// Filled/custom copper needs polygon vertices. Preserve circular curvature to
// the same tolerance as Std elliptic geometry; cubic fills are rejected.
func proPolygon(path []any, anchors ...stdPoint) ([]stdPoint, error) {
	text, err := proPath(path, anchors...)
	if err != nil {
		return nil, err
	}
	segs, err := stdSVG(text, 0, 0)
	if err != nil {
		return nil, err
	}
	points := []stdPoint{}
	for _, s := range segs {
		switch s.kind {
		case "move":
			points = append(points, s.pts[0])
		case "line":
			points = append(points, s.pts[1])
		case "arc":
			a, m, b := s.pts[0], s.pts[1], s.pts[2]
			u, v := m.sub(a), b.sub(a)
			d := 2 * cross(u, v)
			center := a.add(stdPoint{(v.y*u.length()*u.length() - u.y*v.length()*v.length()) / d, (u.x*v.length()*v.length() - v.x*u.length()*u.length()) / d})
			r := a.sub(center).length()
			start := math.Atan2(a.y-center.y, a.x-center.x)
			delta := math.Atan2(b.y-center.y, b.x-center.x) - start
			if cross(u, v) > 0 && delta <= 0 {
				delta += 2 * math.Pi
			} else if cross(u, v) < 0 && delta >= 0 {
				delta -= 2 * math.Pi
			}
			n := int(math.Ceil(math.Abs(delta) / (2 * math.Acos(math.Max(-1, 1-stdTolerance/r)))))
			if n < 1 || n+len(points) > 4096 {
				return nil, errors.New("filled arc exceeds approximation limit")
			}
			for i := 1; i <= n; i++ {
				t := start + delta*float64(i)/float64(n)
				points = append(points, center.add(stdPoint{r * math.Cos(t), r * math.Sin(t)}))
			}
		default:
			return nil, errors.New("cubic filled copper is unsupported")
		}
	}
	if len(points) > 1 && points[0].sub(points[len(points)-1]).length() < 1e-8 {
		points = points[:len(points)-1]
	}
	return points, stdPolygon(points)
}
