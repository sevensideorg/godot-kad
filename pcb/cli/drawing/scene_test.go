package drawing

import (
	"bytes"
	"context"
	"encoding/xml"
	"errors"
	"image/color"
	"image/png"
	"io"
	"strings"
	"testing"
)

func TestFontsAndOutputs(t *testing.T) {
	s, err := New(640, 480, Box{Min: Point{0, 0}, Max: Point{20, 10}, Valid: true})
	if err != nil {
		t.Fatal(err)
	}
	s.Polygon([]Point{{-100, -100}, {100, -100}, {100, 100}, {-100, 100}}, "102030")
	s.Polygon([]Point{{0, 0}, {5, 0}, {5, 5}, {0, 5}}, "f25c55")
	s.Circle(Point{2.5, 2.5}, .7, "060b11")
	if _, err := s.Text(Point{12, 5}, "基板・回路図 信号 A1 <script> & \"", 20, .3, true, "ffffff"); err != nil {
		t.Fatal(err)
	}
	if len(s.MissingGlyphs) != 0 {
		t.Fatal(s.MissingGlyphs)
	}
	if _, err := s.Text(Point{10, 8}, "\U0001F9EC", 14, 0, false, "ffffff"); err != nil || len(s.MissingGlyphs) != 1 || s.MissingGlyphs[0] != "U+1F9EC" {
		t.Fatal("missing glyph not reported", s.MissingGlyphs, err)
	}
	var out bytes.Buffer
	if err := s.PNG(context.Background(), &out); err != nil {
		t.Fatal(err)
	}
	img, err := png.Decode(bytes.NewReader(out.Bytes()))
	if err != nil {
		t.Fatal(err)
	}
	for _, probe := range []struct {
		p Point
		c color.NRGBA
	}{{Point{2.5, 2.5}, color.NRGBA{6, 11, 17, 255}}, {Point{1, 1}, color.NRGBA{242, 92, 85, 255}}} {
		p := s.Map(probe.p)
		got := color.NRGBAModel.Convert(img.At(int(p.X), int(p.Y))).(color.NRGBA)
		if got != probe.c {
			t.Fatal(probe, got)
		}
	}
	var svg bytes.Buffer
	if err := s.SVG(context.Background(), &svg); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(svg.String(), "基板・回路図") || strings.Contains(svg.String(), "<script>") || strings.Contains(svg.String(), "href=") {
		t.Fatal("unsafe or external SVG")
	}
	d := xml.NewDecoder(bytes.NewReader(svg.Bytes()))
	for {
		_, err = d.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			t.Fatal(err)
		}
	}
	var second bytes.Buffer
	s.SVG(context.Background(), &second)
	if !bytes.Equal(svg.Bytes(), second.Bytes()) {
		t.Fatal("nondeterministic SVG")
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if !errors.Is(s.PNG(ctx, io.Discard), context.Canceled) {
		t.Fatal("ignored cancellation")
	}
	count := len(s.items)
	s.Polygon([]Point{{1e6, 1e6}, {1e6 + 1, 1e6}, {1e6 + 1, 1e6 + 1}}, "ffffff")
	if len(s.items) != count {
		t.Fatal("offscreen polygon retained")
	}
}

type failingWriter struct{}

func (failingWriter) Write([]byte) (int, error) { return 0, io.ErrClosedPipe }
func TestOutputErrors(t *testing.T) {
	s, _ := New(128, 128, Box{})
	s.Line(Point{}, Point{1, 1}, .2, "ffffff")
	if s.SVG(context.Background(), failingWriter{}) == nil || s.PNG(context.Background(), failingWriter{}) == nil {
		t.Fatal("write failure hidden")
	}
	for _, n := range []int{0, 127, 4097} {
		if _, err := New(n, 900, Box{}); err == nil {
			t.Fatal("invalid dimensions", n)
		}
	}
}
