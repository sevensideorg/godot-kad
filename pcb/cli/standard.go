package main

import (
	"math"
	"strings"
)

// Nominal package bodies in mm. Check land pattern geometry as well as names.
func standard(fp obj, pads []padSite) []float64 {
	pkg := strings.ToUpper(fp["package"].(string))
	ref := fp["ref"].(string)
	n := len(pads)
	if n < 2 {
		return nil
	}
	minX, maxX, minY, maxY := pads[0].x, pads[0].x, pads[0].y, pads[0].y
	through := true
	for i, p := range pads {
		minX, maxX = math.Min(minX, p.x), math.Max(maxX, p.x)
		minY, maxY = math.Min(minY, p.y), math.Max(maxY, p.y)
		through = through && fp["pads"].([]any)[i].(obj)["kind"] == "thru_hole"
	}
	dx, dy := maxX-minX, maxY-minY
	grid := func(x float64) bool { return math.Abs(x-math.Round(x)) < 0.015 }
	if through && strings.Contains(pkg, "HEADER") {
		seen := map[[2]int]bool{}
		for _, p := range pads {
			x, y := (p.x-minX)/2.54, (p.y-minY)/2.54
			if !grid(x) || !grid(y) {
				return nil
			}
			seen[[2]int{int(math.Round(x)), int(math.Round(y))}] = true
		}
		if len(seen) == n && math.Round(dx/2.54+1)*math.Round(dy/2.54+1) == float64(n) {
			return []float64{2.48, 0.64, 8.5}
		}
	}
	if through {
		return nil
	}
	if n == 2 && (strings.HasPrefix(ref, "R") || strings.HasPrefix(ref, "C")) && math.Min(dx, dy) < 0.02 {
		for key, body := range map[string][3]float64{"0402": {1, .5, .35}, "0603": {1.6, .8, .45}, "0805": {2, 1.25, .5}, "1206": {3.2, 1.6, .55}} {
			if strings.Contains(pkg, key) && math.Abs(math.Max(dx, dy)-body[0]) <= body[0]*0.22 {
				if strings.HasPrefix(ref, "C") {
					body[2] = body[1] * .85
				}
				return body[:]
			}
		}
	}
	// The two-row and four-row templates use the same perimeter pitch check.
	for _, ic := range []struct {
		name                 string
		pins, rows           int
		pitch, span, w, d, h float64
	}{
		{"SOT-23", 5, 2, 1, 3, 1.6, 2.9, 1.15}, {"SOT-23", 3, 2, .95, 2, 1.3, 2.9, 1.1},
		{"SOIC", 8, 2, 1.27, 6.2, 3.9, 4.9, 1.75}, {"SOIC", 16, 2, 1.27, 6.2, 3.9, 9.9, 1.75},
		{"QFP", 48, 4, .5, 8.5, 7, 7, 1.6}, {"QFP", 64, 4, .5, 11.5, 10, 10, 1.6}, {"QFP", 100, 4, .5, 15.5, 14, 14, 1.6},
	} {
		if n != ic.pins || !strings.Contains(pkg, ic.name) || math.Abs(dx-ic.span) > .45 {
			continue
		}
		side := n / ic.rows
		if ic.name == "SOT-23" {
			side = 3
		}
		counts := [4]int{}
		occupied := map[[2]int]bool{}
		for _, p := range pads {
			x, y := p.x-(maxX+minX)/2, p.y-(maxY+minY)/2
			row := 0
			if ic.rows == 4 && math.Abs(y) > math.Abs(x) {
				x, y = y, x
				row = 2
			}
			if x < 0 {
				row++
			}
			slot := y/ic.pitch + float64(side-1)/2
			if math.Abs(math.Abs(x)-ic.span/2) > .24 || math.Abs(slot-math.Round(slot)) > .08 || slot < -.08 || slot > float64(side-1)+.08 {
				return nil
			}
			counts[row]++
			occupied[[2]int{row, int(math.Round(slot))}] = true
		}
		if len(occupied) == n && counts[0] > 0 && counts[1] > 0 {
			return []float64{ic.w, ic.d, ic.h}
		}
	}
	return nil
}
