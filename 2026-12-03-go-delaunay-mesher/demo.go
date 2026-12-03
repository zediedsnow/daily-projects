package main

import "math"

type polyBuilder struct{ g PSLG }

// loop adds a closed polygon and returns its vertex ids.
func (b *polyBuilder) loop(pts []Point) {
	base := int32(len(b.g.Pts))
	b.g.Pts = append(b.g.Pts, pts...)
	n := int32(len(pts))
	for i := int32(0); i < n; i++ {
		b.g.Segs = append(b.g.Segs, [2]int32{base + i, base + (i+1)%n})
	}
}

func (b *polyBuilder) segment(p, q Point) {
	base := int32(len(b.g.Pts))
	b.g.Pts = append(b.g.Pts, p, q)
	b.g.Segs = append(b.g.Segs, [2]int32{base, base + 1})
}

func blob(cx, cy, r float64, n int, f func(t float64) float64) []Point {
	var pts []Point
	for i := 0; i < n; i++ {
		t := 2 * math.Pi * float64(i) / float64(n)
		rr := r * f(t)
		pts = append(pts, Point{cx + rr*math.Cos(t), cy + rr*math.Sin(t)})
	}
	return pts
}

func circle(cx, cy, r float64, n int) []Point {
	return blob(cx, cy, r, n, func(float64) float64 { return 1 })
}

func Demo(name string) PSLG {
	var b polyBuilder
	switch name {
	case "lake":
		// A lake with a wobbly shoreline, two islands, a breakwater
		// (interior segment) and a few depth-sounding points.
		b.loop(blob(0, 0, 10, 220, func(t float64) float64 {
			return 1 + 0.22*math.Sin(3*t+1) + 0.1*math.Sin(7*t+2) + 0.04*math.Sin(17*t)
		}))
		b.loop(blob(-3.2, 1.8, 1.9, 60, func(t float64) float64 { return 1 + 0.25*math.Sin(2*t) + 0.08*math.Sin(5*t+1) }))
		b.loop(blob(3.6, -2.4, 1.2, 40, func(t float64) float64 { return 1 + 0.3*math.Cos(3*t) }))
		b.g.Holes = append(b.g.Holes, Point{-3.2, 1.8}, Point{3.6, -2.4})
		b.segment(Point{1.0, 4.4}, Point{5.2, 2.6})
		b.g.Pts = append(b.g.Pts, Point{-6, -3}, Point{0.5, -6}, Point{-1, -1.2})
	case "gear":
		const teeth = 18
		var outer []Point
		for i := 0; i < teeth; i++ {
			t0 := 2 * math.Pi * float64(i) / teeth
			dt := 2 * math.Pi / teeth
			for _, s := range [][2]float64{{0.0, 8.6}, {0.18, 8.6}, {0.30, 10}, {0.55, 10}, {0.67, 8.6}} {
				a := t0 + s[0]*dt
				outer = append(outer, Point{s[1] * math.Cos(a), s[1] * math.Sin(a)})
			}
		}
		b.loop(outer)
		b.loop(circle(0, 0, 2.2, 40))
		b.g.Holes = append(b.g.Holes, Point{0, 0})
		// keyway-free hub with five lightening holes
		for k := 0; k < 5; k++ {
			a := 2*math.Pi*float64(k)/5 + 0.3
			cx, cy := 5.3*math.Cos(a), 5.3*math.Sin(a)
			b.loop(circle(cx, cy, 1.45, 28))
			b.g.Holes = append(b.g.Holes, Point{cx, cy})
		}
	case "star":
		// Sharp 9-pointed star (tip angle ~19 degrees) with a round hole:
		// exercises concentric-shell splitting at small input angles.
		const n = 9
		var pts []Point
		for i := 0; i < 2*n; i++ {
			r := 10.0
			if i%2 == 1 {
				r = 3.4
			}
			a := math.Pi*float64(i)/n + math.Pi/2
			pts = append(pts, Point{r * math.Cos(a), r * math.Sin(a)})
		}
		b.loop(pts)
		b.loop(circle(0, 0, 1.6, 36))
		b.g.Holes = append(b.g.Holes, Point{0, 0})
	default:
		fatal("unknown demo %q (lake, gear, star)", name)
	}
	return b.g
}
