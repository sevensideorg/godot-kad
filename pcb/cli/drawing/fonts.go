package drawing

import (
	_ "embed"
	"fmt"
	"math"
	"sync"

	"golang.org/x/image/font"
	"golang.org/x/image/font/sfnt"
	"golang.org/x/image/math/fixed"
)

// Existing Godot checkout fonts, converted losslessly from WOFF2 for the Go reader.
//
//go:embed fonts/Inter.ttf
var latin []byte

//go:embed fonts/DroidSansJapanese.ttf
var japanese []byte

type fonts struct{ list []*sfnt.Font }

var fontsOnce sync.Once
var builtin *fonts
var fontsError error

func loadFonts() (*fonts, error) {
	fontsOnce.Do(func() {
		builtin = &fonts{}
		for _, raw := range [][]byte{latin, japanese} {
			f, err := sfnt.Parse(raw)
			if err != nil {
				fontsError = err
				return
			}
			builtin.list = append(builtin.list, f)
		}
	})
	return builtin, fontsError
}

type glyph struct {
	face    *sfnt.Font
	index   sfnt.GlyphIndex
	advance float64
}

type textLayout struct {
	glyphs                    []glyph
	advance, baseline, height float64
}

func (s *Scene) layoutText(text string, px float64) (textLayout, error) {
	px = math.Max(6, math.Min(256, px))
	ppem := fixed.Int26_6(px * 64)
	var buffer sfnt.Buffer
	var layout textLayout
	for _, r := range text {
		if r == '\n' || r == '\r' {
			r = ' '
		}
		var face *sfnt.Font
		var index sfnt.GlyphIndex
		for _, f := range s.fonts.list {
			i, err := f.GlyphIndex(&buffer, r)
			if err != nil {
				return layout, err
			}
			if i != 0 {
				face = f
				index = i
				break
			}
		}
		if face == nil {
			s.MissingGlyphs = append(s.MissingGlyphs, fmt.Sprintf("U+%04X", r))
			face = s.fonts.list[0]
			index, _ = face.GlyphIndex(&buffer, '?')
		}
		a, err := face.GlyphAdvance(&buffer, index, ppem, font.HintingNone)
		if err != nil {
			return layout, err
		}
		layout.glyphs = append(layout.glyphs, glyph{face, index, float64(a) / 64})
		layout.advance += float64(a) / 64
	}
	metrics, err := s.fonts.list[0].Metrics(&buffer, ppem, font.HintingNone)
	layout.baseline = float64(metrics.Ascent-metrics.Descent) / 128
	layout.height = float64(metrics.Ascent+metrics.Descent) / 64
	return layout, err
}

func (s *Scene) TextSize(text string, px float64) (Point, error) {
	l, err := s.layoutText(text, px)
	return Point{l.advance, l.height}, err
}

func (s *Scene) Text(at Point, text string, px, angle float64, mirror bool, fill string) (Box, error) {
	layout, err := s.layoutText(text, px)
	if err != nil {
		return Box{}, err
	}
	ppem := fixed.Int26_6(math.Max(6, math.Min(256, px)) * 64)
	var buffer sfnt.Buffer
	anchor := s.Map(at)
	x := -layout.advance / 2
	var commands []Command
	var box Box
	transform := func(p Point) Point {
		if mirror {
			p.X = -p.X
		}
		return anchor.Add(p.Rotate(angle))
	}
	// Keep bounds for camera fitting, even when glyph paths can be culled.
	var extent Box
	for _, p := range []Point{{-layout.advance / 2, -layout.height / 2}, {layout.advance / 2, -layout.height / 2}, {layout.advance / 2, layout.height / 2}, {-layout.advance / 2, layout.height / 2}} {
		extent.Include(transform(p))
	}
	if !extent.Intersects(Box{Min: Point{}, Max: Point{float64(s.Width), float64(s.Height)}, Valid: true}) {
		return extent, nil
	}
	for _, g := range layout.glyphs {
		segments, err := g.face.LoadGlyph(&buffer, g.index, ppem, nil)
		if err != nil {
			return Box{}, err
		}
		for _, segment := range segments {
			var c Command
			count := 1
			switch segment.Op {
			case sfnt.SegmentOpMoveTo:
				if len(commands) > 0 {
					commands = append(commands, Command{Op: 'Z'})
				}
				c.Op = 'M'
			case sfnt.SegmentOpLineTo:
				c.Op = 'L'
			case sfnt.SegmentOpQuadTo:
				c.Op = 'Q'
				count = 2
			case sfnt.SegmentOpCubeTo:
				c.Op = 'C'
				count = 3
			}
			for i := 0; i < count; i++ {
				a := segment.Args[i]
				p := transform(Point{x + float64(a.X)/64, layout.baseline + float64(a.Y)/64})
				c.Points = append(c.Points, p)
				box.Include(p)
			}
			commands = append(commands, c)
		}
		commands = append(commands, Command{Op: 'Z'})
		x += g.advance
	}
	s.items = append(s.items, primitive{Path: commands, Ink: ink(fill), Label: text})
	return box, nil
}
