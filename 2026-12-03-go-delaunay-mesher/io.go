package main

// Input/output: Triangle-compatible .poly / .node / .ele files and SVG.

import (
	"bufio"
	"fmt"
	"io"
	"math"
	"os"
	"strconv"
	"strings"
)

type PSLG struct {
	Pts   []Point
	Segs  [][2]int32
	Holes []Point
}

func tokens(r io.Reader) [][]string {
	var lines [][]string
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 1<<20), 1<<26)
	for sc.Scan() {
		l := sc.Text()
		if i := strings.IndexByte(l, '#'); i >= 0 {
			l = l[:i]
		}
		f := strings.Fields(l)
		if len(f) > 0 {
			lines = append(lines, f)
		}
	}
	return lines
}

func atof(s string) float64 {
	v, err := strconv.ParseFloat(s, 64)
	if err != nil {
		fatal("bad number %q", s)
	}
	return v
}

func atoi(s string) int {
	v, err := strconv.Atoi(s)
	if err != nil {
		fatal("bad integer %q", s)
	}
	return v
}

// ReadPoly parses Triangle's .poly format (vertex numbering may start at 0 or 1).
func ReadPoly(r io.Reader) PSLG {
	L := tokens(r)
	var g PSLG
	pos := 0
	next := func() []string {
		if pos >= len(L) {
			fatal(".poly file ended early")
		}
		pos++
		return L[pos-1]
	}
	h := next()
	nv := atoi(h[0])
	base := 0
	for i := 0; i < nv; i++ {
		f := next()
		if i == 0 {
			base = atoi(f[0])
		}
		g.Pts = append(g.Pts, Point{atof(f[1]), atof(f[2])})
	}
	if pos >= len(L) {
		return g
	}
	ns := atoi(next()[0])
	for i := 0; i < ns; i++ {
		f := next()
		g.Segs = append(g.Segs, [2]int32{int32(atoi(f[1]) - base), int32(atoi(f[2]) - base)})
	}
	if pos >= len(L) {
		return g
	}
	nh := atoi(next()[0])
	for i := 0; i < nh; i++ {
		f := next()
		g.Holes = append(g.Holes, Point{atof(f[1]), atof(f[2])})
	}
	return g
}

func WritePoly(w io.Writer, g PSLG) {
	fmt.Fprintf(w, "%d 2 0 0\n", len(g.Pts))
	for i, p := range g.Pts {
		fmt.Fprintf(w, "%d %.17g %.17g\n", i, p.X, p.Y)
	}
	fmt.Fprintf(w, "%d 0\n", len(g.Segs))
	for i, s := range g.Segs {
		fmt.Fprintf(w, "%d %d %d\n", i, s[0], s[1])
	}
	fmt.Fprintf(w, "%d\n", len(g.Holes))
	for i, h := range g.Holes {
		fmt.Fprintf(w, "%d %.17g %.17g\n", i, h.X, h.Y)
	}
}

// WriteNodeEle writes the mesh's in-domain triangles in Triangle's formats.
func WriteNodeEle(prefix string, m *Mesh, tris []int32) {
	remap := make([]int32, len(m.P))
	for i := range remap {
		remap[i] = -1
	}
	var used []int32
	for _, t := range tris {
		for _, v := range m.V[t] {
			if remap[v] < 0 {
				remap[v] = int32(len(used))
				used = append(used, v)
			}
		}
	}
	fn, err := os.Create(prefix + ".node")
	check(err)
	bw := bufio.NewWriter(fn)
	fmt.Fprintf(bw, "%d 2 0 0\n", len(used))
	for i, v := range used {
		fmt.Fprintf(bw, "%d %.17g %.17g\n", i, m.P[v].X, m.P[v].Y)
	}
	bw.Flush()
	fn.Close()
	fe, err := os.Create(prefix + ".ele")
	check(err)
	bw = bufio.NewWriter(fe)
	fmt.Fprintf(bw, "%d 3 0\n", len(tris))
	for i, t := range tris {
		v := m.V[t]
		fmt.Fprintf(bw, "%d %d %d %d\n", i, remap[v[0]], remap[v[1]], remap[v[2]])
	}
	bw.Flush()
	fe.Close()
}

func minAngleDeg(a, b, c Point) float64 {
	la, lb, lc := dist(b, c), dist(c, a), dist(a, b)
	ang := func(opp, x, y float64) float64 {
		v := (x*x + y*y - opp*opp) / (2 * x * y)
		return math.Acos(math.Max(-1, math.Min(1, v))) * 180 / math.Pi
	}
	return math.Min(ang(la, lb, lc), math.Min(ang(lb, lc, la), ang(lc, la, lb)))
}

// palette: dark plum (bad) through teal to pale gold (equilateral).
func angleColor(deg float64) string {
	stops := [][4]float64{
		{0, 0x5b, 0x1a, 0x45},
		{15, 0xc2, 0x3b, 0x4e},
		{25, 0xf0, 0x8a, 0x4b},
		{35, 0x3f, 0xa7, 0x96},
		{48, 0x2b, 0x6f, 0x9e},
		{60, 0xe9, 0xe4, 0xc9},
	}
	if deg <= 0 {
		deg = 0
	}
	for i := 1; i < len(stops); i++ {
		if deg <= stops[i][0] || i == len(stops)-1 {
			a, b := stops[i-1], stops[i]
			t := (deg - a[0]) / (b[0] - a[0])
			t = math.Max(0, math.Min(1, t))
			return fmt.Sprintf("#%02x%02x%02x", int(a[1]+t*(b[1]-a[1])), int(a[2]+t*(b[2]-a[2])), int(a[3]+t*(b[3]-a[3])))
		}
	}
	return "#fff"
}

// WriteSVG draws the in-domain triangles coloured by minimum angle and the
// constrained segments on top.
func WriteSVG(w io.Writer, m *Mesh, tris []int32, size float64, title string) {
	var ids []int32
	for _, t := range tris {
		ids = append(ids, m.V[t][:]...)
	}
	if len(ids) == 0 {
		return
	}
	minx, miny, maxx, maxy := bounds(m.P, ids)
	span := math.Max(maxx-minx, maxy-miny)
	pad := 0.03 * span
	s := size / (span + 2*pad)
	W := (maxx - minx + 2*pad) * s
	H := (maxy - miny + 2*pad) * s
	tx := func(p Point) (float64, float64) { return (p.X - minx + pad) * s, (maxy - p.Y + pad) * s }
	stroke := math.Max(0.25, math.Min(1.0, 2.2*size/math.Sqrt(float64(len(tris))+1)/60))
	fmt.Fprintf(w, `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %.1f %.1f" width="%.0f" height="%.0f">`+"\n", W, H, W, H)
	fmt.Fprintf(w, `<title>%s</title><rect width="100%%" height="100%%" fill="#14121a"/>`+"\n", title)
	fmt.Fprintf(w, `<g stroke="#14121a" stroke-width="%.2f" stroke-linejoin="round">`+"\n", stroke)
	for _, t := range tris {
		v := m.V[t]
		a, b, c := m.P[v[0]], m.P[v[1]], m.P[v[2]]
		ax, ay := tx(a)
		bx, by := tx(b)
		cx, cy := tx(c)
		fmt.Fprintf(w, `<path d="M%.2f %.2fL%.2f %.2fL%.2f %.2fZ" fill="%s"/>`+"\n", ax, ay, bx, by, cx, cy, angleColor(minAngleDeg(a, b, c)))
	}
	fmt.Fprintln(w, `</g><g stroke="#f4efe1" stroke-width="1.6" stroke-linecap="round">`)
	for k := range m.Segs {
		a, b := unkey(k)
		ax, ay := tx(m.P[a])
		bx, by := tx(m.P[b])
		fmt.Fprintf(w, `<path d="M%.2f %.2fL%.2f %.2f"/>`+"\n", ax, ay, bx, by)
	}
	fmt.Fprintln(w, "</g></svg>")
}

func fatal(f string, a ...any) {
	fmt.Fprintf(os.Stderr, "tessera: "+f+"\n", a...)
	os.Exit(1)
}

func check(err error) {
	if err != nil {
		fatal("%v", err)
	}
}
