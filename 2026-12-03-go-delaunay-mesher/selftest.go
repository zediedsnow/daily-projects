package main

import (
	"fmt"
	"image"
	"image/color"
	"image/png"
	"math"
	"math/big"
	"os"
	"time"
)

func ratOrient(a, b, c Point) int {
	r := func(x float64) *big.Rat { return new(big.Rat).SetFloat64(x) }
	sub := func(x, y *big.Rat) *big.Rat { return new(big.Rat).Sub(x, y) }
	mul := func(x, y *big.Rat) *big.Rat { return new(big.Rat).Mul(x, y) }
	acx, acy := sub(r(a.X), r(c.X)), sub(r(a.Y), r(c.Y))
	bcx, bcy := sub(r(b.X), r(c.X)), sub(r(b.Y), r(c.Y))
	return sub(mul(acx, bcy), mul(acy, bcx)).Sign()
}

func ratInCircle(a, b, c, d Point) int {
	r := func(x float64) *big.Rat { return new(big.Rat).SetFloat64(x) }
	sub := func(x, y *big.Rat) *big.Rat { return new(big.Rat).Sub(x, y) }
	mul := func(x, y *big.Rat) *big.Rat { return new(big.Rat).Mul(x, y) }
	add := func(x, y *big.Rat) *big.Rat { return new(big.Rat).Add(x, y) }
	adx, ady := sub(r(a.X), r(d.X)), sub(r(a.Y), r(d.Y))
	bdx, bdy := sub(r(b.X), r(d.X)), sub(r(b.Y), r(d.Y))
	cdx, cdy := sub(r(c.X), r(d.X)), sub(r(c.Y), r(d.Y))
	al := add(mul(adx, adx), mul(ady, ady))
	bl := add(mul(bdx, bdx), mul(bdy, bdy))
	cl := add(mul(cdx, cdx), mul(cdy, cdy))
	t1 := mul(al, sub(mul(bdx, cdy), mul(cdx, bdy)))
	t2 := mul(bl, sub(mul(cdx, ady), mul(adx, cdy)))
	t3 := mul(cl, sub(mul(adx, bdy), mul(bdx, ady)))
	return add(add(t1, t2), t3).Sign()
}

type xs struct{ s uint64 }

func (x *xs) u() uint64 {
	x.s ^= x.s << 13
	x.s ^= x.s >> 7
	x.s ^= x.s << 17
	return x.s
}
func (x *xs) f() float64 { return float64(x.u()>>11) / (1 << 53) }

// nudge moves a double by k ulps.
func nudge(v float64, k int) float64 {
	for ; k > 0; k-- {
		v = math.Nextafter(v, math.Inf(1))
	}
	for ; k < 0; k++ {
		v = math.Nextafter(v, math.Inf(-1))
	}
	return v
}

func SelfTest() bool {
	ok := true
	r := &xs{0xC0FFEE}
	t0 := time.Now()

	// --- predicates against exact rational arithmetic -----------------
	const N = 200000
	var oBad, oNaive, oZero, iBad, iNaive, iZero int
	for i := 0; i < N; i++ {
		var a, b, c, d Point
		switch i % 4 {
		case 0: // generic
			a, b, c, d = Point{r.f(), r.f()}, Point{r.f(), r.f()}, Point{r.f(), r.f()}, Point{r.f(), r.f()}
		case 1: // nearly collinear / cocircular, perturbed by a few ulps
			a, b = Point{r.f()*100 - 50, r.f()*100 - 50}, Point{r.f()*100 - 50, r.f()*100 - 50}
			t := r.f()*3 - 1
			c = Point{nudge(a.X+t*(b.X-a.X), int(r.u()%5)-2), nudge(a.Y+t*(b.Y-a.Y), int(r.u()%5)-2)}
			th := [4]float64{r.f() * 6.3, r.f() * 6.3, r.f() * 6.3, r.f() * 6.3}
			cx, cy, rad := r.f(), r.f(), 1+r.f()*10
			pt := func(t float64) Point {
				return Point{nudge(cx+rad*math.Cos(t), int(r.u()%3)-1), nudge(cy+rad*math.Sin(t), int(r.u()%3)-1)}
			}
			a, b, c, d = pt(th[0]), pt(th[1]), pt(th[2]), pt(th[3])
			if i%8 == 1 { // keep the collinear triple for orient
				a, b = Point{r.f(), r.f()}, Point{r.f() * 1e3, r.f() * 1e3}
				t := r.f()
				c = Point{nudge(a.X+t*(b.X-a.X), int(r.u()%3)-1), nudge(a.Y+t*(b.Y-a.Y), int(r.u()%3)-1)}
			}
		case 2: // tiny ulp grid around (0.5, 0.5), Kettner et al.
			u := math.Ldexp(1, -53)
			a = Point{0.5 + float64(r.u()%64)*u, 0.5 + float64(r.u()%64)*u}
			b, c = Point{12, 12}, Point{24, 24}
			d = Point{0.5 + float64(r.u()%64)*u, 0.5 + float64(r.u()%64)*u}
		case 3: // exact integer cocircular points (Pythagorean), scaled & shifted
			trip := [][2]float64{{3, 4}, {5, 12}, {8, 15}, {7, 24}, {20, 21}, {12, 35}, {9, 40}, {28, 45}}
			k := 12882250225.0 * float64(1+r.u()%4) // lcm of all hypotenuses: coordinates stay exact integers
			pick := func() Point {
				p := trip[r.u()%uint64(len(trip))]
				s := math.Sqrt(p[0]*p[0] + p[1]*p[1])
				f := k / s
				x, y := p[0]*f, p[1]*f
				switch r.u() % 8 {
				case 1:
					x = -x
				case 2:
					y = -y
				case 3:
					x, y = -x, -y
				case 4:
					x, y = y, x
				case 5:
					x, y = -y, x
				case 6:
					x, y = y, -x
				case 7:
					x, y = -y, -x
				}
				return Point{x + 1e6, y + 3}
			}
			a, b, c, d = pick(), pick(), pick(), pick()
		}
		ro := ratOrient(a, b, c)
		if Orient(a, b, c) != ro {
			oBad++
		}
		if OrientNaive(a, b, c) != ro {
			oNaive++
		}
		if ro == 0 {
			oZero++
		}
		if Orient(a, b, c) < 0 {
			b, c = c, b
		}
		ri := ratInCircle(a, b, c, d)
		if InCircle(a, b, c, d) != ri {
			iBad++
		}
		if InCircleNaive(a, b, c, d) != ri {
			iNaive++
		}
		if ri == 0 {
			iZero++
		}
	}
	fmt.Printf("orient2d  vs exact rationals: %d/%d wrong (naive float: %d wrong; %d exactly collinear cases)\n", oBad, N, oNaive, oZero)
	fmt.Printf("incircle  vs exact rationals: %d/%d wrong (naive float: %d wrong; %d exactly cocircular cases)\n", iBad, N, iNaive, iZero)
	if oBad+iBad > 0 {
		ok = false
	}

	// --- triangulations of nasty inputs ------------------------------
	type tc struct {
		name string
		pts  []Point
	}
	var cases []tc
	var grid []Point
	for i := 0; i < 60; i++ {
		for j := 0; j < 60; j++ {
			grid = append(grid, Point{float64(i), float64(j)})
		}
	}
	cases = append(cases, tc{"60x60 integer grid (all cocircular quads)", grid})
	var circ []Point
	for i := 0; i < 2000; i++ {
		t := 2 * math.Pi * float64(i) / 2000
		circ = append(circ, Point{math.Cos(t), math.Sin(t)})
	}
	circ = append(circ, Point{0, 0})
	cases = append(cases, tc{"2000 points on a circle + centre", circ})
	var line []Point
	for i := 0; i < 500; i++ {
		t := r.f()
		line = append(line, Point{0.1 + t*0.7, 0.3 + t*0.11})
	}
	line = append(line, Point{0.2, 0.9}, Point{0.8, -0.5})
	cases = append(cases, tc{"500 near-collinear points (rounded line) + 2", line})
	var dupes []Point
	for i := 0; i < 3000; i++ {
		dupes = append(dupes, Point{float64(r.u() % 20), float64(r.u() % 20)})
	}
	cases = append(cases, tc{"3000 points with heavy duplication", dupes})
	var ulp []Point
	u := math.Ldexp(1, -50)
	for i := 0; i < 2000; i++ {
		ulp = append(ulp, Point{1 + float64(r.u()%40)*u, 1 + float64(r.u()%40)*u})
	}
	cases = append(cases, tc{"2000 points on a 40x40 ulp-scale grid", ulp})
	for _, c := range cases {
		m := NewMesh(c.pts)
		dup, err := m.Build(allIDs(len(c.pts)))
		if err == nil {
			err = Validate(m)
		}
		// Euler: T = 2n - 2 - h
		n := len(c.pts) - len(dup)
		h := 0
		for i := range m.V {
			if m.V[i][0] != dead && m.V[i][2] == G {
				h++
			}
		}
		T := len(m.Triangles())
		eu := T == 2*n-2-h
		status := "ok"
		if err != nil || !eu {
			status = fmt.Sprintf("FAIL %v euler=%v", err, eu)
			ok = false
		}
		fmt.Printf("%-46s %5d unique pts %5d tris  hull %4d  %s\n", c.name, n, T, h, status)
	}
	fmt.Printf("selftest %s in %v\n", map[bool]string{true: "passed", false: "FAILED"}[ok], time.Since(t0).Round(time.Millisecond))
	return ok
}

// RobustPlot reproduces the classic experiment of Kettner, Mehlhorn, Pion,
// Schirra and Yap: classify p = (0.5 + i*u, 0.5 + j*u) against the line
// through (12,12) and (24,24) for a 256x256 grid of ulp-spaced points.
// The true answer is a clean diagonal; naive floating point is chaos.
func RobustPlot(file string) {
	const n, px = 256, 2
	u := math.Ldexp(1, -53)
	q, rr := Point{12, 12}, Point{24, 24}
	gap := 24
	img := image.NewRGBA(image.Rect(0, 0, 2*n*px+gap, n*px))
	bg := color.RGBA{0x14, 0x12, 0x1a, 0xff}
	for y := 0; y < n*px; y++ {
		for x := 0; x < 2*n*px+gap; x++ {
			img.Set(x, y, bg)
		}
	}
	cols := map[int]color.RGBA{1: {0x3f, 0xa7, 0x96, 0xff}, 0: {0xf4, 0xef, 0xe1, 0xff}, -1: {0xc2, 0x3b, 0x4e, 0xff}}
	wrong := 0
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			p := Point{0.5 + float64(i)*u, 0.5 + float64(j)*u}
			a, b := OrientNaive(p, q, rr), Orient(p, q, rr)
			if a != b {
				wrong++
			}
			for dy := 0; dy < px; dy++ {
				for dx := 0; dx < px; dx++ {
					y := (n-1-j)*px + dy
					img.Set(i*px+dx, y, cols[a])
					img.Set(n*px+gap+i*px+dx, y, cols[b])
				}
			}
		}
	}
	f, err := os.Create(file)
	check(err)
	check(png.Encode(f, img))
	f.Close()
	fmt.Printf("naive orient2d misclassifies %d of %d points (%.1f%%); robust: 0 by construction, verified against big.Rat in selftest\n", wrong, n*n, 100*float64(wrong)/float64(n*n))
}
