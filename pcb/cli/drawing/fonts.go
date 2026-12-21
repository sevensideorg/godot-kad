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

func (s *Scene) Text(at Point, text string, px, angle float64, mirror bool, fill string) (Box, error) {
	px = math.Max(6, math.Min(256, px))
	ppem := fixed.Int26_6(px * 64)
	var buffer sfnt.Buffer
	var glyphs []glyph
	advance := 0.
	for _, r := range text {
		if r == '\n' || r == '\r' {
			r = ' '
		}
		var face *sfnt.Font
		var index sfnt.GlyphIndex
		for _, f := range s.fonts.list {
			i, err := f.GlyphIndex(&buffer, r)
			if err != nil {
				return Box{}, err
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
			return Box{}, err
		}
		glyphs = append(glyphs, glyph{face, index, float64(a) / 64})
		advance += float64(a) / 64
	}
	anchor := s.Map(at)
	metrics, err := s.fonts.list[0].Metrics(&buffer, ppem, font.HintingNone)
	if err != nil {
		return Box{}, err
	}
	x := -advance / 2
	baseline := float64(metrics.Ascent-metrics.Descent) / 128
	if anchor.X+advance/2 < 0 || anchor.X-advance/2 > float64(s.Width) || anchor.Y+px < 0 || anchor.Y-px > float64(s.Height) {
		// Rotation can bring a long label into the viewport; use its radius.
		r := math.Hypot(advance/2, px)
		if anchor.X+r < 0 || anchor.X-r > float64(s.Width) || anchor.Y+r < 0 || anchor.Y-r > float64(s.Height) {
			return Box{}, nil
		}
	}
	var commands []Command
	var box Box
	transform := func(p Point) Point {
		if mirror {
			p.X = -p.X
		}
		return anchor.Add(p.Rotate(angle))
	}
	for _, g := range glyphs {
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
				p := transform(Point{x + float64(a.X)/64, baseline + float64(a.Y)/64})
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
