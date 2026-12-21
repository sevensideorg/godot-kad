package main

import (
	"errors"
	"fmt"
	"math"
	"regexp"
	"strings"
)

type stdPoint struct{ x, y float64 }

func (a stdPoint) add(b stdPoint) stdPoint { return stdPoint{a.x + b.x, a.y + b.y} }
func (a stdPoint) sub(b stdPoint) stdPoint { return stdPoint{a.x - b.x, a.y - b.y} }
func (a stdPoint) mul(t float64) stdPoint  { return stdPoint{a.x * t, a.y * t} }
func (a stdPoint) length() float64         { return math.Hypot(a.x, a.y) }
func (a stdPoint) xy() string              { return fmt.Sprintf("(xy %.6f %.6f)", a.x, a.y) }

type stdSegment struct {
	kind string
	pts  []stdPoint
}

var stdToken = regexp.MustCompile(`[MmLlHhVvCcSsQqTtAaZz]|[-+]?(?:[0-9]*\.[0-9]+|[0-9]+\.?[0-9]*)(?:[eE][-+]?[0-9]+)?`)

const stdTolerance = .00025 // mm, maximum geometric deviation for flattened paths.
func svgTokens(s string) ([]string, error) {
	matches := stdToken.FindAllStringIndex(s, -1)
	result := []string{}
	end := 0
	for _, m := range matches {
		if strings.Trim(s[end:m[0]], " \t\r\n,") != "" {
			return nil, errors.New("unsupported SVG path token")
		}
		result = append(result, s[m[0]:m[1]])
		end = m[1]
	}
	if strings.Trim(s[end:], " \t\r\n,") != "" || len(result) > 100000 {
		return nil, errors.New("invalid or oversized SVG path")
	}
	return result, nil
}
func stdSVG(path string, ox, oy float64) ([]stdSegment, error) {
	tokens, err := svgTokens(path)
	if err != nil {
		return nil, err
	}
	out := []stdSegment{}
	at, start, control := stdPoint{}, stdPoint{}, stdPoint{}
	cmd, previous := "", ""
	have := false
	conv := func(p stdPoint) stdPoint { return stdPoint{(p.x - ox) * .254, (p.y - oy) * .254} }
	emit := func(kind string, points ...stdPoint) {
		for i := range points {
			points[i] = conv(points[i])
		}
		out = append(out, stdSegment{kind, points})
	}
	for i := 0; i < len(tokens); {
		token := tokens[i]
		if strings.ContainsAny(token, "MmLlHhVvCcSsQqTtAaZz") && len(token) == 1 {
			cmd = token
			i++
			if strings.EqualFold(cmd, "Z") {
				if !have {
					return nil, errors.New("close without move")
				}
				if at.sub(start).length() > 1e-9 {
					emit("line", at, start)
				}
				at = start
				previous = cmd
				cmd = ""
				continue
			}
		}
		if cmd == "" {
			return nil, errors.New("SVG command required")
		}
		upper := strings.ToUpper(cmd)
		relative := cmd != upper
		counts := map[string]int{"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "T": 2, "A": 7}
		n, ok := counts[upper]
		if !ok || i+n > len(tokens) {
			return nil, errors.New("short SVG command")
		}
		values := make([]float64, n)
		for j := range values {
			values[j], err = stdNumber(tokens[i+j])
			if err != nil {
				return nil, err
			}
		}
		i += n
		point := func(j int) stdPoint {
			p := stdPoint{values[j], values[j+1]}
			if relative {
				p = p.add(at)
			}
			return p
		}
		if upper != "M" && !have {
			return nil, errors.New("SVG path must start with move")
		}
		switch upper {
		case "M":
			at = point(0)
			start = at
			have = true
			cmd = "L"
			if relative {
				cmd = "l"
			}
			// A move marks a new contour, even if it has no drawing segments.
			emit("move", at)
		case "L":
			p := point(0)
			emit("line", at, p)
			at = p
		case "H":
			p := stdPoint{values[0], at.y}
			if relative {
				p.x += at.x
			}
			emit("line", at, p)
			at = p
		case "V":
			p := stdPoint{at.x, values[0]}
			if relative {
				p.y += at.y
			}
			emit("line", at, p)
			at = p
		case "C":
			c1, c2, p := point(0), point(2), point(4)
			emit("curve", at, c1, c2, p)
			control = c2
			at = p
		case "S":
			c1 := at
			if strings.EqualFold(previous, "C") || strings.EqualFold(previous, "S") {
				c1 = at.mul(2).sub(control)
			}
			c2, p := point(0), point(2)
			emit("curve", at, c1, c2, p)
			control = c2
			at = p
		case "Q", "T":
			c, p := point(0), point(n-2)
			if upper == "T" {
				c = at
				if strings.EqualFold(previous, "Q") || strings.EqualFold(previous, "T") {
					c = at.mul(2).sub(control)
				}
			}
			emit("curve", at, at.add(c.sub(at).mul(2.0/3)), p.add(c.sub(p).mul(2.0/3)), p)
			control = c
			at = p
		case "A":
			if (values[3] != 0 && values[3] != 1) || (values[4] != 0 && values[4] != 1) {
				return nil, errors.New("arc flags must be 0 or 1")
			}
			p := point(5)
			segments, e := stdArc(at, p, values[0], values[1], values[2], values[3] != 0, values[4] != 0)
			if e != nil {
				return nil, e
			}
			for _, seg := range segments {
				emit(seg.kind, seg.pts...)
			}
			at = p
		}
		previous = upper
		if len(out) > 20000 {
			return nil, errors.New("SVG path exceeds 20,000 segments")
		}
	}
	return out, nil
}

// SVG endpoint-to-center conversion, including radii correction and sweep.
func stdArc(a, b stdPoint, rx, ry, rotation float64, large, sweep bool) ([]stdSegment, error) {
	rx, ry = math.Abs(rx), math.Abs(ry)
	if a.sub(b).length() < 1e-10 {
		return nil, nil
	}
	if rx == 0 || ry == 0 {
		return []stdSegment{{"line", []stdPoint{a, b}}}, nil
	}
	if rx < 1e-8 || ry < 1e-8 {
		return nil, errors.New("arc radius too small")
	}
	sin, cos := math.Sincos(rotation * math.Pi / 180)
	half := a.sub(b).mul(.5)
	x, y := cos*half.x+sin*half.y, -sin*half.x+cos*half.y
	ratio := x*x/(rx*rx) + y*y/(ry*ry)
	if ratio > 1 {
		scale := math.Sqrt(ratio)
		rx *= scale
		ry *= scale
	}
	scale := math.Sqrt(math.Max(0, (rx*rx*ry*ry-rx*rx*y*y-ry*ry*x*x)/(rx*rx*y*y+ry*ry*x*x)))
	if large == sweep {
		scale = -scale
	}
	cx, cy := scale*rx*y/ry, -scale*ry*x/rx
	center := a.add(b).mul(.5).add(stdPoint{cos*cx - sin*cy, sin*cx + cos*cy})
	angle := math.Atan2((y-cy)/ry, (x-cx)/rx)
	end := math.Atan2((-y-cy)/ry, (-x-cx)/rx)
	delta := end - angle
	if sweep && delta < 0 {
		delta += 2 * math.Pi
	}
	if !sweep && delta > 0 {
		delta -= 2 * math.Pi
	}
	point := func(t float64) stdPoint {
		u, v := rx*math.Cos(t), ry*math.Sin(t)
		return center.add(stdPoint{cos*u - sin*v, sin*u + cos*v})
	}
	if math.Abs(rx-ry) < 1e-9 {
		return []stdSegment{{"arc", []stdPoint{a, point(angle + delta/2), b}}}, nil
	}
	step := 2 * math.Acos(math.Max(-1, 1-stdTolerance/(.254*math.Max(rx, ry))))
	count := int(math.Ceil(math.Abs(delta) / step))
	if count < 1 {
		count = 1
	}
	if count > 8192 {
		return nil, errors.New("ellipse exceeds approximation limit")
	}
	out := make([]stdSegment, 0, count)
	last := a
	for i := 1; i <= count; i++ {
		p := point(angle + delta*float64(i)/float64(count))
		if i == count {
			p = b
		}
		out = append(out, stdSegment{"line", []stdPoint{last, p}})
		last = p
	}
	return out, nil
}
func stdGraphic(seg stdSegment, layer string, width float64) string {
	switch seg.kind {
	case "line":
		return fmt.Sprintf("(fp_line (start %.6f %.6f) (end %.6f %.6f) (stroke (width %.6f) (type default)) (layer %q))", seg.pts[0].x, seg.pts[0].y, seg.pts[1].x, seg.pts[1].y, width, layer)
	case "arc":
		return fmt.Sprintf("(fp_arc (start %.6f %.6f) (mid %.6f %.6f) (end %.6f %.6f) (stroke (width %.6f) (type default)) (layer %q))", seg.pts[0].x, seg.pts[0].y, seg.pts[1].x, seg.pts[1].y, seg.pts[2].x, seg.pts[2].y, width, layer)
	case "curve":
		points := ""
		for _, p := range seg.pts {
			points += p.xy()
		}
		return fmt.Sprintf("(fp_curve (pts %s) (stroke (width %.6f) (type default)) (layer %q))", points, width, layer)
	}
	return ""
}
func stdPoints(text string, ox, oy float64) ([]stdPoint, error) {
	fields := strings.Fields(strings.ReplaceAll(text, ",", " "))
	if len(fields) < 4 || len(fields)%2 != 0 || len(fields) > 32768 {
		return nil, errors.New("invalid point list")
	}
	points := []stdPoint{}
	for i := 0; i < len(fields); i += 2 {
		x, e := stdNumber(fields[i])
		if e != nil {
			return nil, e
		}
		y, e := stdNumber(fields[i+1])
		if e != nil {
			return nil, e
		}
		points = append(points, stdPoint{(x - ox) * .254, (y - oy) * .254})
	}
	return points, nil
}
