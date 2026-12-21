// Package drawing paints an immutable 2D scene without processes, drivers or system fonts.
package drawing

import (
	"bufio"
	"context"
	"encoding/xml"
	"fmt"
	"image"
	"image/color"
	"image/draw"
	"image/png"
	"io"
	"math"
	"strings"

	"golang.org/x/image/vector"
)

type Point struct{ X, Y float64 }

func (p Point) Add(q Point) Point   { return Point{p.X + q.X, p.Y + q.Y} }
func (p Point) Sub(q Point) Point   { return Point{p.X - q.X, p.Y - q.Y} }
func (p Point) Mul(k float64) Point { return Point{p.X * k, p.Y * k} }
func (p Point) Rotate(a float64) Point {
	c, s := math.Cos(a), math.Sin(a)
	return Point{p.X*c - p.Y*s, p.X*s + p.Y*c}
}

type Box struct {
	Min, Max Point
	Valid    bool
}

func (b *Box) Include(p Point) {
	if !b.Valid {
		b.Min = p
		b.Max = p
		b.Valid = true
	}
	b.Min = Point{math.Min(b.Min.X, p.X), math.Min(b.Min.Y, p.Y)}
	b.Max = Point{math.Max(b.Max.X, p.X), math.Max(b.Max.Y, p.Y)}
}
func (b Box) Grow(v float64) Box {
	if b.Valid {
		b.Min = b.Min.Sub(Point{v, v})
		b.Max = b.Max.Add(Point{v, v})
	}
	return b
}
func (b Box) Center() Point { return b.Min.Add(b.Max).Mul(.5) }
func (b Box) Size() Point   { return b.Max.Sub(b.Min) }
func (b Box) Intersects(q Box) bool {
	return b.Valid && q.Valid && b.Min.X < q.Max.X && b.Max.X > q.Min.X && b.Min.Y < q.Max.Y && b.Max.Y > q.Min.Y
}
func (b Box) Contains(q Box) bool {
	return b.Valid && q.Valid && b.Min.X <= q.Min.X && b.Max.X >= q.Max.X && b.Min.Y <= q.Min.Y && b.Max.Y >= q.Max.Y
}

type Command struct {
	Op     byte
	Points []Point
}
type primitive struct {
	Path  []Command
	Ink   color.NRGBA
	Width float64
	Label string
}
type Scene struct {
	Width, Height int
	Scale         float64
	Origin        Point
	items         []primitive
	MissingGlyphs []string
	fonts         *fonts
}

func New(width, height int, bounds Box) (*Scene, error) {
	if width < 128 || height < 128 || width > 4096 || height > 4096 {
		return nil, fmt.Errorf("image dimensions must be 128..4096 pixels")
	}
	if !bounds.Valid {
		bounds = Box{Point{0, 0}, Point{80, 60}, true}
	}
	size := bounds.Size()
	scale := math.Min(float64(width-96)/math.Max(size.X, 1), float64(height-96)/math.Max(size.Y, 1))
	f, err := loadFonts()
	if err != nil {
		return nil, err
	}
	return &Scene{Width: width, Height: height, Scale: scale, Origin: Point{float64(width) / 2, float64(height) / 2}.Sub(bounds.Center().Mul(scale)), fonts: f}, nil
}
func (s *Scene) Map(p Point) Point { return s.Origin.Add(p.Mul(s.Scale)) }
func ink(hex string) color.NRGBA {
	var r, g, b, a uint8
	a = 255
	fmt.Sscanf(strings.TrimPrefix(hex, "#"), "%02x%02x%02x", &r, &g, &b)
	if len(strings.TrimPrefix(hex, "#")) == 8 {
		fmt.Sscanf(strings.TrimPrefix(hex, "#")[6:], "%02x", &a)
	}
	return color.NRGBA{r, g, b, a}
}
func path(points []Point, closed bool) []Command {
	if len(points) == 0 {
		return nil
	}
	out := []Command{{'M', []Point{points[0]}}}
	for _, p := range points[1:] {
		out = append(out, Command{'L', []Point{p}})
	}
	if closed {
		out = append(out, Command{'Z', nil})
	}
	return out
}
func (s *Scene) Polygon(points []Point, fill string) { s.Poly(points, fill, 0, true) }
func (s *Scene) Poly(points []Point, fill string, width float64, closed bool) {
	if len(points) == 0 {
		return
	}
	pixel := make([]Point, len(points))
	for i, p := range points {
		pixel[i] = s.Map(p)
	}
	var bounds Box
	for _, p := range pixel {
		bounds.Include(p)
	}
	bounds = bounds.Grow(math.Max(1, width*s.Scale))
	if bounds.Max.X < 0 || bounds.Max.Y < 0 || bounds.Min.X > float64(s.Width) || bounds.Min.Y > float64(s.Height) {
		return
	}
	w := 0.
	if width > 0 {
		w = math.Max(.65, width*s.Scale)
	}
	s.items = append(s.items, primitive{Path: path(pixel, closed), Ink: ink(fill), Width: w})
}
func CirclePoints(p Point, r float64) []Point {
	pts := make([]Point, 96)
	for i := range pts {
		a := float64(i) * 2 * math.Pi / float64(len(pts))
		pts[i] = p.Add(Point{math.Cos(a) * r, math.Sin(a) * r})
	}
	return pts
}
func (s *Scene) Circle(p Point, r float64, fill string) {
	s.Polygon(CirclePoints(p, r), fill)
}
func (s *Scene) Line(a, b Point, width float64, fill string) {
	s.Poly([]Point{a, b}, fill, width, false)
}

func svgPath(w io.Writer, p []Command) {
	for _, c := range p {
		fmt.Fprintf(w, "%c", c.Op)
		for _, v := range c.Points {
			fmt.Fprintf(w, "%.3f,%.3f ", v.X, v.Y)
		}
	}
}
func (s *Scene) SVG(ctx context.Context, w io.Writer) error {
	buffer := bufio.NewWriter(w)
	w = buffer
	if _, err := fmt.Fprintf(w, "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\">\n", s.Width, s.Height, s.Width, s.Height); err != nil {
		return err
	}
	for _, p := range s.items {
		if err := ctx.Err(); err != nil {
			return err
		}
		fmt.Fprint(w, "<path d=\"")
		svgPath(w, p.Path)
		paint := fmt.Sprintf("#%02x%02x%02x", p.Ink.R, p.Ink.G, p.Ink.B)
		if p.Width > 0 {
			fmt.Fprintf(w, "\" fill=\"none\" stroke=\"%s\" stroke-width=\"%.3f\" stroke-linecap=\"round\" stroke-linejoin=\"round\"", paint, p.Width)
		} else {
			fmt.Fprintf(w, "\" fill=\"%s\"", paint)
		}
		if p.Label != "" {
			fmt.Fprint(w, " aria-label=\"")
			if err := xml.EscapeText(w, []byte(p.Label)); err != nil {
				return err
			}
			fmt.Fprint(w, "\"")
		}
		if _, err := fmt.Fprintf(w, " opacity=\"%.5f\"/>\n", float64(p.Ink.A)/255); err != nil {
			return err
		}
	}
	if _, err := io.WriteString(w, "</svg>\n"); err != nil {
		return err
	}
	return buffer.Flush()
}
func addPath(r *vector.Rasterizer, p []Command, offset Point) {
	for _, c := range p {
		pts := make([]Point, len(c.Points))
		for i, v := range c.Points {
			pts[i] = v.Sub(offset)
		}
		switch c.Op {
		case 'M':
			r.MoveTo(float32(pts[0].X), float32(pts[0].Y))
		case 'L':
			r.LineTo(float32(pts[0].X), float32(pts[0].Y))
		case 'Q':
			r.QuadTo(float32(pts[0].X), float32(pts[0].Y), float32(pts[1].X), float32(pts[1].Y))
		case 'C':
			r.CubeTo(float32(pts[0].X), float32(pts[0].Y), float32(pts[1].X), float32(pts[1].Y), float32(pts[2].X), float32(pts[2].Y))
		case 'Z':
			r.ClosePath()
		}
	}
}
func strokePath(p primitive) []Command {
	var result []Command
	var at, start Point
	segment := func(a, b Point) {
		d := b.Sub(a)
		length := math.Hypot(d.X, d.Y)
		r := p.Width / 2
		if length > 0 {
			n := Point{-d.Y / length * r, d.X / length * r}
			result = append(result, path([]Point{a.Sub(n), b.Sub(n), b.Add(n), a.Add(n)}, true)...)
		}
		for _, c := range []Point{a, b} {
			pts := make([]Point, 24)
			for i := range pts {
				t := float64(i) * 2 * math.Pi / 24
				pts[i] = c.Add(Point{r * math.Cos(t), r * math.Sin(t)})
			}
			result = append(result, path(pts, true)...)
		}
	}
	for _, c := range p.Path {
		switch c.Op {
		case 'M':
			at = c.Points[0]
			start = at
		case 'L':
			segment(at, c.Points[0])
			at = c.Points[0]
		case 'Z':
			segment(at, start)
		}
	}
	return result
}
func (s *Scene) PNG(ctx context.Context, w io.Writer) error {
	img := image.NewNRGBA(image.Rect(0, 0, s.Width, s.Height))
	for _, p := range s.items {
		if err := ctx.Err(); err != nil {
			return err
		}
		var box Box
		for _, c := range p.Path {
			for _, v := range c.Points {
				box.Include(v)
			}
		}
		if !box.Valid {
			continue
		}
		box = box.Grow(p.Width/2 + 1)
		clip := image.Rect(int(math.Floor(math.Max(0, box.Min.X))), int(math.Floor(math.Max(0, box.Min.Y))), int(math.Ceil(math.Min(float64(s.Width), box.Max.X))), int(math.Ceil(math.Min(float64(s.Height), box.Max.Y)))).Intersect(img.Bounds())
		if clip.Empty() {
			continue
		}
		r := vector.NewRasterizer(clip.Dx(), clip.Dy())
		geometry := p.Path
		if p.Width > 0 {
			geometry = strokePath(p)
		}
		addPath(r, geometry, Point{float64(clip.Min.X), float64(clip.Min.Y)})
		mask := image.NewAlpha(image.Rect(0, 0, clip.Dx(), clip.Dy()))
		r.Draw(mask, mask.Bounds(), image.White, image.Point{})
		draw.DrawMask(img, clip, image.NewUniform(p.Ink), image.Point{}, mask, image.Point{}, draw.Over)
	}
	return png.Encode(w, img)
}
