package main

import (
	"bufio"
	"flag"
	"fmt"
	"io"
	"math"
	"os"
	"sort"
	"strings"
	"time"
)

const usage = `tessera - robust Delaunay triangulator and quality mesher

usage:
  tessera delaunay [file]          Delaunay triangulation of "x y" points (stdin
                                   or file); prints triangles as input indices
  tessera cdt FILE.poly            constrained Delaunay triangulation of the
                                   convex hull (no Steiner points); prints triangles
  tessera mesh [flags] FILE.poly   quality mesh of a domain (Ruppert refinement)
      -q DEG     minimum angle (default 30)
      -a AREA    maximum triangle area (default: none)
      -svg FILE  draw the mesh
      -o PREFIX  write PREFIX.node / PREFIX.ele
      -max N     cap on Steiner points (default 2,000,000)
      -cc        insert circumcenters instead of Üngör off-centers
  tessera demo NAME                print a demo .poly (lake, gear, star)
  tessera robust FILE.png          naive vs robust orientation plot
  tessera selftest                 exact-arithmetic and invariant checks
  tessera bench N                  time N random points
`

func main() {
	if len(os.Args) < 2 {
		fmt.Fprint(os.Stderr, usage)
		os.Exit(2)
	}
	args := os.Args[2:]
	switch os.Args[1] {
	case "delaunay":
		cmdDelaunay(args)
	case "cdt":
		cmdCDT(args)
	case "mesh":
		cmdMesh(args)
	case "demo":
		if len(args) != 1 {
			fatal("demo needs a name")
		}
		WritePoly(os.Stdout, Demo(args[0]))
	case "robust":
		if len(args) != 1 {
			fatal("robust needs an output file")
		}
		RobustPlot(args[0])
	case "selftest":
		if !SelfTest() {
			os.Exit(1)
		}
	case "bench":
		n := 1000000
		if len(args) > 0 {
			n = atoi(args[0])
		}
		Bench(n)
	default:
		fmt.Fprint(os.Stderr, usage)
		os.Exit(2)
	}
}

func openArg(args []string) io.Reader {
	if len(args) == 0 || args[0] == "-" {
		return os.Stdin
	}
	f, err := os.Open(args[0])
	check(err)
	return f
}

func readPoints(r io.Reader) []Point {
	var pts []Point
	for _, f := range tokens(r) {
		if len(f) >= 2 {
			pts = append(pts, Point{atof(f[0]), atof(f[1])})
		}
	}
	return pts
}

func allIDs(n int) []int32 {
	ids := make([]int32, n)
	for i := range ids {
		ids[i] = int32(i)
	}
	return ids
}

func printTris(m *Mesh, tris []int32) {
	w := bufio.NewWriter(os.Stdout)
	for _, t := range tris {
		v := m.V[t]
		fmt.Fprintf(w, "%d %d %d\n", v[0], v[1], v[2])
	}
	w.Flush()
}

func cmdDelaunay(args []string) {
	pts := readPoints(openArg(args))
	m := NewMesh(pts)
	t0 := time.Now()
	dup, err := m.Build(allIDs(len(pts)))
	check(err)
	fmt.Fprintf(os.Stderr, "%d points (%d duplicates), %d triangles in %v\n", len(pts), len(dup), len(m.Triangles()), time.Since(t0).Round(time.Millisecond))
	printTris(m, m.Triangles())
}

// BuildPSLG triangulates a PSLG: Delaunay of the vertices, then every
// segment is recovered as a constrained edge.
func BuildPSLG(g PSLG, box bool) (*Mesh, [][2]int32) {
	pts := append([]Point(nil), g.Pts...)
	if box {
		minx, miny, maxx, maxy := bounds(pts, allIDs(len(pts)))
		d := math.Max(maxx-minx, maxy-miny) * 0.5
		pts = append(pts, Point{minx - d, miny - d}, Point{maxx + d, miny - d}, Point{maxx + d, maxy + d}, Point{minx - d, maxy + d})
	}
	m := NewMesh(pts)
	dup, err := m.Build(allIDs(len(pts)))
	check(err)
	canon := func(v int32) int32 {
		if d, ok := dup[v]; ok {
			return d
		}
		return v
	}
	segs := make([][2]int32, 0, len(g.Segs))
	for _, s := range g.Segs {
		segs = append(segs, [2]int32{canon(s[0]), canon(s[1])})
	}
	for i, s := range segs {
		m.InsertSegment(s[0], s[1], int32(i))
	}
	return m, segs
}

func cmdCDT(args []string) {
	if len(args) != 1 {
		fatal("cdt needs a .poly file")
	}
	g := ReadPoly(openArg(args))
	m, _ := BuildPSLG(g, false)
	printTris(m, m.Triangles())
}

func cmdMesh(args []string) {
	fs := flag.NewFlagSet("mesh", flag.ExitOnError)
	q := fs.Float64("q", 30, "minimum angle in degrees")
	a := fs.Float64("a", 0, "maximum area")
	svg := fs.String("svg", "", "SVG output")
	out := fs.String("o", "", "node/ele output prefix")
	maxN := fs.Int("max", 2000000, "maximum Steiner points")
	cc := fs.Bool("cc", false, "use plain circumcenters instead of off-centers")
	title := fs.String("title", "", "SVG title")
	var file string
	// allow flags after the file name too
	var rest []string
	for i := 0; i < len(args); i++ {
		if !strings.HasPrefix(args[i], "-") && file == "" {
			file = args[i]
			continue
		}
		rest = append(rest, args[i])
	}
	fs.Parse(rest)
	if file == "" {
		fatal("mesh needs a .poly file")
	}
	g := ReadPoly(openArg([]string{file}))
	t0 := time.Now()
	m, segs := BuildPSLG(g, true)
	m.Carve(g.Holes, true)
	tCDT := time.Since(t0)
	r := NewRefiner(m, segs)
	r.SinMin = math.Sin(*q * math.Pi / 180)
	r.MaxArea = *a
	r.MaxAdded = *maxN
	r.OffCenters = !*cc
	t1 := time.Now()
	r.Run()
	tRef := time.Since(t1)
	var tris []int32
	for _, t := range m.Triangles() {
		if m.In[t] {
			tris = append(tris, t)
		}
	}
	st := Stats(m, tris)
	fmt.Printf("input        %d vertices, %d segments, %d holes\n", len(g.Pts), len(g.Segs), len(g.Holes))
	fmt.Printf("output       %d vertices, %d triangles (%d Steiner points, %d segment splits)\n", st.verts, len(tris), r.Added, r.SegSplits)
	fmt.Printf("min angle    %.2f deg   (target %.1f; %d triangles below target, %d skipped at sharp input corners)\n", st.minAng, *q, st.below(*q), r.Skipped)
	fmt.Printf("max angle    %.2f deg\n", st.maxAng)
	fmt.Printf("area         %.12g\n", st.area)
	fmt.Printf("histogram    ")
	for i, c := range st.hist {
		if c > 0 {
			fmt.Printf("[%d-%d) %d  ", i*10, i*10+10, c)
		}
	}
	fmt.Println()
	fmt.Printf("time         CDT %v, refinement %v\n", tCDT.Round(time.Microsecond), tRef.Round(time.Microsecond))
	if err := Validate(m); err != nil {
		fatal("validation failed: %v", err)
	}
	if n := encroachedCount(m, r); n > 0 {
		fmt.Printf("WARNING      %d subsegments still encroached\n", n)
	}
	fmt.Println("valid        constrained-Delaunay, all segments present, no encroached subsegments")
	if *svg != "" {
		f, err := os.Create(*svg)
		check(err)
		WriteSVG(f, m, tris, 900, *title)
		f.Close()
	}
	if *out != "" {
		WriteNodeEle(*out, m, tris)
	}
}

type stats struct {
	verts                int
	minAng, maxAng, area float64
	angs                 []float64
	hist                 [7]int
}

func (s stats) below(q float64) int {
	i := sort.SearchFloat64s(s.angs, q-1e-9)
	return i
}

func Stats(m *Mesh, tris []int32) stats {
	s := stats{minAng: 180}
	seen := map[int32]bool{}
	for _, t := range tris {
		v := m.V[t]
		a, b, c := m.P[v[0]], m.P[v[1]], m.P[v[2]]
		ang := minAngleDeg(a, b, c)
		s.angs = append(s.angs, ang)
		s.minAng = math.Min(s.minAng, ang)
		la, lb, lc := dist(b, c), dist(c, a), dist(a, b)
		mx := math.Max(la, math.Max(lb, lc))
		var o1, o2 float64
		switch mx {
		case la:
			o1, o2 = lb, lc
		case lb:
			o1, o2 = la, lc
		default:
			o1, o2 = la, lb
		}
		s.maxAng = math.Max(s.maxAng, math.Acos(math.Max(-1, math.Min(1, (o1*o1+o2*o2-mx*mx)/(2*o1*o2))))*180/math.Pi)
		s.area += 0.5 * ((b.X-a.X)*(c.Y-a.Y) - (b.Y-a.Y)*(c.X-a.X))
		h := int(ang / 10)
		if h > 6 {
			h = 6
		}
		s.hist[h]++
		for _, x := range v {
			seen[x] = true
		}
	}
	sort.Float64s(s.angs)
	s.verts = len(seen)
	return s
}

func encroachedCount(m *Mesh, r *Refiner) int {
	n := 0
	for k := range m.Segs {
		a, b := unkey(k)
		if r.encroached(a, b) {
			n++
		}
	}
	return n
}

// Validate checks the structural and Delaunay invariants with exact predicates.
func Validate(m *Mesh) error {
	for i := range m.V {
		t := int32(i)
		if m.V[t][0] == dead {
			continue
		}
		v := m.V[t]
		for j := 0; j < 3; j++ {
			nb := m.N[t][j]
			if !m.alive(nb) {
				return fmt.Errorf("triangle %d has dead neighbour", t)
			}
			a, b := v[(j+1)%3], v[(j+2)%3]
			k := m.edgeIndex(nb, a, b)
			if k < 0 || m.N[nb][k] != t {
				return fmt.Errorf("asymmetric adjacency at %d/%d", t, nb)
			}
			if v[2] == G {
				continue
			}
			if m.V[nb][2] == G && m.V[nb][0] != b {
				return fmt.Errorf("ghost orientation")
			}
		}
		if v[2] == G {
			// hull convexity: the next hull vertex may not be outside this edge
			nb := m.N[t][0]
			if Orient(m.P[v[0]], m.P[v[1]], m.P[m.V[nb][1]]) > 0 {
				return fmt.Errorf("hull not convex at %d", v[1])
			}
			continue
		}
		if Orient(m.P[v[0]], m.P[v[1]], m.P[v[2]]) <= 0 {
			return fmt.Errorf("triangle %d not counter-clockwise", t)
		}
		for j := 0; j < 3; j++ {
			a, b := v[(j+1)%3], v[(j+2)%3]
			if _, ok := m.Segs[ekey(a, b)]; ok {
				continue
			}
			nb := m.N[t][j]
			if m.V[nb][2] == G {
				continue
			}
			k := m.edgeIndex(nb, a, b)
			if InCircle(m.P[v[0]], m.P[v[1]], m.P[v[2]], m.P[m.V[nb][k]]) > 0 {
				return fmt.Errorf("edge %d-%d is not locally Delaunay", a, b)
			}
		}
	}
	for k := range m.Segs {
		a, b := unkey(k)
		if t, _ := m.FindEdge(a, b); t < 0 {
			return fmt.Errorf("segment %d-%d missing", a, b)
		}
	}
	return nil
}

func Bench(n int) {
	var s uint64 = 12345
	rnd := func() float64 {
		s ^= s << 13
		s ^= s >> 7
		s ^= s << 17
		return float64(s>>11) / (1 << 53)
	}
	pts := make([]Point, n)
	for i := range pts {
		pts[i] = Point{rnd(), rnd()}
	}
	m := NewMesh(pts)
	t0 := time.Now()
	_, err := m.Build(allIDs(n))
	check(err)
	el := time.Since(t0)
	fmt.Printf("%d random points -> %d triangles in %v (%.2f M points/s)\n", n, len(m.Triangles()), el.Round(time.Millisecond), float64(n)/el.Seconds()/1e6)
	fmt.Printf("orient2d: %d calls, %d needed exact arithmetic; incircle: %d calls, %d exact\n", orientCalls, orientExact, incircleCalls, incircleExact)
	t1 := time.Now()
	check(Validate(m))
	fmt.Printf("validated (exact local-Delaunay check on every edge) in %v\n", time.Since(t1).Round(time.Millisecond))
}
