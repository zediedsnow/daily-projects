package main

// Triangle-based mesh with ghost triangles.
//
// Every triangle is stored counter-clockwise as three vertex ids plus the
// three neighbouring triangles (N[t][i] is the triangle across the edge
// opposite V[t][i]). The outside of the convex hull is covered by "ghost"
// triangles (a, b, G) that share the virtual vertex G at infinity, so every
// edge has exactly two triangles and there is no special-cased boundary and
// no artificial super-triangle whose corners could distort the result.
// Ghosts always keep G in slot 2; the real triangle across their slot-2 edge
// lies on the right of a->b, so the outside of the hull is on the left of a->b.

import (
	"errors"
	"sort"
)

type Point struct{ X, Y float64 }

const (
	G    int32 = -1 // the vertex at infinity
	dead int32 = -2
)

type Mesh struct {
	P  []Point
	V  [][3]int32
	N  [][3]int32
	In []bool // triangle lies inside the meshing domain

	VT   []int32 // some live triangle incident to each vertex (-1 if not inserted)
	free []int32
	last int32

	Segs map[uint64]int32 // constrained subsegments -> id of the input segment they came from

	mark  []uint32
	stamp uint32

	// scratch buffers reused by every insertion
	stk, cav, nt []int32
	bnd          []bEdge
	inb          []bool
	rng          uint64
}

func ekey(a, b int32) uint64 {
	if a > b {
		a, b = b, a
	}
	return uint64(uint32(a))<<32 | uint64(uint32(b))
}

func unkey(k uint64) (int32, int32) { return int32(k >> 32), int32(uint32(k)) }

func NewMesh(pts []Point) *Mesh {
	m := &Mesh{P: append([]Point(nil), pts...), Segs: map[uint64]int32{}, rng: 0x9E3779B97F4A7C15}
	m.VT = make([]int32, len(pts))
	for i := range m.VT {
		m.VT[i] = -1
	}
	return m
}

func (m *Mesh) rand3() int {
	m.rng ^= m.rng << 13
	m.rng ^= m.rng >> 7
	m.rng ^= m.rng << 17
	return int(m.rng % 3)
}

func (m *Mesh) AddPoint(p Point) int32 {
	m.P = append(m.P, p)
	m.VT = append(m.VT, -1)
	return int32(len(m.P) - 1)
}

func (m *Mesh) alive(t int32) bool { return t >= 0 && int(t) < len(m.V) && m.V[t][0] != dead }
func (m *Mesh) ghost(t int32) bool { return m.V[t][2] == G }

func (m *Mesh) newTri(a, b, c int32) int32 {
	if n := len(m.free); n > 0 {
		t := m.free[n-1]
		m.free = m.free[:n-1]
		m.V[t] = [3]int32{a, b, c}
		m.N[t] = [3]int32{-1, -1, -1}
		m.In[t] = false
		return t
	}
	m.V = append(m.V, [3]int32{a, b, c})
	m.N = append(m.N, [3]int32{-1, -1, -1})
	m.In = append(m.In, false)
	m.mark = append(m.mark, 0)
	return int32(len(m.V) - 1)
}

func (m *Mesh) kill(t int32) {
	m.V[t] = [3]int32{dead, dead, dead}
	m.free = append(m.free, t)
}

// rotate so that G (if present) sits in slot 2.
func (m *Mesh) normalize(t int32) {
	for k := 0; k < 2 && (m.V[t][0] == G || m.V[t][1] == G); k++ {
		v, n := m.V[t], m.N[t]
		m.V[t] = [3]int32{v[1], v[2], v[0]}
		m.N[t] = [3]int32{n[1], n[2], n[0]}
	}
}

// edgeIndex returns the slot i of t whose opposite edge is {a,b}, or -1.
func (m *Mesh) edgeIndex(t, a, b int32) int {
	v := m.V[t]
	for i := 0; i < 3; i++ {
		x, y := v[(i+1)%3], v[(i+2)%3]
		if (x == a && y == b) || (x == b && y == a) {
			return i
		}
	}
	return -1
}

func (m *Mesh) between(a, b, p Point) bool {
	if a.X != b.X {
		return (a.X < p.X && p.X < b.X) || (b.X < p.X && p.X < a.X)
	}
	return (a.Y < p.Y && p.Y < b.Y) || (b.Y < p.Y && p.Y < a.Y)
}

// conflict reports whether p lies inside t's circumcircle. For a ghost
// triangle the "circumcircle" is the open half-plane outside its hull edge
// plus the open hull edge itself.
func (m *Mesh) conflict(t int32, p Point) bool {
	v := m.V[t]
	if v[2] == G {
		a, b := m.P[v[0]], m.P[v[1]]
		switch Orient(a, b, p) {
		case 1:
			return true
		case -1:
			return false
		}
		return m.between(a, b, p)
	}
	return InCircle(m.P[v[0]], m.P[v[1]], m.P[v[2]], p) > 0
}

// Locate walks from the last touched triangle towards p (a remembering
// stochastic walk). It returns a triangle whose closure contains p (or a
// ghost whose half-plane does) and, if p coincides with a vertex, that vertex.
func (m *Mesh) Locate(p Point) (int32, int32) {
	t := m.last
	if !m.alive(t) {
		t = -1
		for i := range m.V {
			if m.V[i][0] != dead {
				t = int32(i)
				break
			}
		}
	}
	for steps := 0; steps < 4*len(m.V)+64; steps++ {
		v := m.V[t]
		if v[2] == G {
			a, b := m.P[v[0]], m.P[v[1]]
			if a == p {
				return t, v[0]
			}
			if b == p {
				return t, v[1]
			}
			o := Orient(a, b, p)
			if o > 0 {
				return t, -1
			}
			if o < 0 {
				t = m.N[t][2]
				continue
			}
			if m.between(a, b, p) {
				return t, -1
			}
			if (p.X-a.X)*(b.X-a.X)+(p.Y-a.Y)*(b.Y-a.Y) < 0 {
				t = m.N[t][1]
			} else {
				t = m.N[t][0]
			}
			continue
		}
		s := m.rand3()
		moved := false
		for k := 0; k < 3; k++ {
			i := (s + k) % 3
			if Orient(m.P[v[(i+1)%3]], m.P[v[(i+2)%3]], p) < 0 {
				t = m.N[t][i]
				moved = true
				break
			}
		}
		if !moved {
			for _, x := range v {
				if m.P[x] == p {
					return t, x
				}
			}
			return t, -1
		}
	}
	// Should never happen; fall back to brute force.
	for i := range m.V {
		t := int32(i)
		if !m.alive(t) {
			continue
		}
		v := m.V[t]
		for _, x := range v {
			if x >= 0 && m.P[x] == p {
				return t, x
			}
		}
		if v[2] != G {
			if Orient(m.P[v[0]], m.P[v[1]], p) >= 0 && Orient(m.P[v[1]], m.P[v[2]], p) >= 0 && Orient(m.P[v[2]], m.P[v[0]], p) >= 0 {
				return t, -1
			}
		} else if m.conflict(t, p) {
			return t, -1
		}
	}
	panic("locate failed")
}

type bEdge struct {
	a, b int32 // boundary edge, oriented as in the removed triangle
	out  int32 // triangle on the other side (survives)
	from int32 // removed triangle that owned the edge
}

// cavity runs the Bowyer-Watson search: all triangles whose circumcircle
// contains p and that are reachable from the seeds without crossing a
// constrained edge (except the edge {sa,sb} being split). This is exactly
// the region to retriangulate for constrained Delaunay insertion.
func (m *Mesh) cavity(p Point, seeds []int32, sa, sb int32) ([]int32, []bEdge) {
	m.stamp++
	st := m.stamp
	stack := append(m.stk[:0], seeds...)
	for _, s := range seeds {
		m.mark[s] = st
	}
	cav := m.cav[:0]
	bnd := m.bnd[:0]
	for len(stack) > 0 {
		t := stack[len(stack)-1]
		stack = stack[:len(stack)-1]
		cav = append(cav, t)
		for i := 0; i < 3; i++ {
			a, b := m.V[t][(i+1)%3], m.V[t][(i+2)%3]
			nb := m.N[t][i]
			if m.mark[nb] == st {
				continue
			}
			blocked := false
			if a >= 0 && b >= 0 {
				if _, ok := m.Segs[ekey(a, b)]; ok && !((a == sa && b == sb) || (a == sb && b == sa)) {
					blocked = true
				}
			}
			if !blocked && m.conflict(nb, p) {
				m.mark[nb] = st
				stack = append(stack, nb)
				continue
			}
			bnd = append(bnd, bEdge{a, b, nb, t})
		}
	}
	// A triangle reached both across a blocked edge and through the cavity
	// would make the blocked edge interior; drop such boundary entries.
	out := bnd[:0]
	for _, e := range bnd {
		if m.mark[e.out] != st {
			out = append(out, e)
		}
	}
	m.stk, m.cav, m.bnd = stack[:0], cav, out
	return cav, out
}

// fill replaces a cavity by the fan of triangles joining v to its boundary.
func (m *Mesh) fill(v int32, cav []int32, bnd []bEdge) []int32 {
	in := m.inb[:0]
	for _, e := range bnd {
		in = append(in, m.In[e.from])
	}
	m.inb = in
	for _, t := range cav {
		m.kill(t)
	}
	nt := m.nt[:0]
	for _, e := range bnd {
		nt = append(nt, m.newTri(e.a, e.b, v))
	}
	m.nt = nt
	for i, e := range bnd {
		t := nt[i]
		var n0, n1 int32 = -1, -1
		for j, f := range bnd {
			if f.a == e.b {
				n0 = nt[j]
			}
			if f.b == e.a {
				n1 = nt[j]
			}
		}
		m.N[t] = [3]int32{n0, n1, e.out}
		if k := m.edgeIndex(e.out, e.a, e.b); k >= 0 {
			m.N[e.out][k] = t
		}
		m.normalize(t)
		if m.V[t][2] != G {
			m.In[t] = in[i]
		}
		for _, x := range m.V[t] {
			if x >= 0 {
				m.VT[x] = t
			}
		}
		if m.V[t][2] != G {
			m.last = t
		}
	}
	return nt
}

func (m *Mesh) insertAt(v int32, seeds []int32, sa, sb int32) []int32 {
	cav, bnd := m.cavity(m.P[v], seeds, sa, sb)
	return m.fill(v, cav, bnd)
}

// linkAll sets neighbour pointers for a fresh set of triangles.
func (m *Mesh) linkAll(ts []int32) {
	type he struct {
		t int32
		i int
	}
	h := map[[2]int32]he{}
	for _, t := range ts {
		for i := 0; i < 3; i++ {
			h[[2]int32{m.V[t][(i+1)%3], m.V[t][(i+2)%3]}] = he{t, i}
		}
	}
	for _, t := range ts {
		for i := 0; i < 3; i++ {
			if o, ok := h[[2]int32{m.V[t][(i+2)%3], m.V[t][(i+1)%3]}]; ok {
				m.N[t][i] = o.t
			}
		}
	}
}

var ErrCollinear = errors.New("all input points are collinear")

// Build triangulates the given vertex ids (Delaunay). Duplicates are
// detected and reported in dup (dup[i] = id of the earlier identical point).
func (m *Mesh) Build(ids []int32) (dup map[int32]int32, err error) {
	dup = map[int32]int32{}
	order := brio(m.P, ids)
	n := 2*len(ids) + 16
	m.V = make([][3]int32, 0, n)
	m.N = make([][3]int32, 0, n)
	m.In = make([]bool, 0, n)
	m.mark = make([]uint32, 0, n)
	// find a non-degenerate starting triangle
	a := order[0]
	b, c := int32(-1), int32(-1)
	for _, x := range order[1:] {
		if b < 0 {
			if m.P[x] != m.P[a] {
				b = x
			}
			continue
		}
		if Orient(m.P[a], m.P[b], m.P[x]) != 0 {
			c = x
			break
		}
	}
	if c < 0 {
		return dup, ErrCollinear
	}
	if Orient(m.P[a], m.P[b], m.P[c]) < 0 {
		b, c = c, b
	}
	t0 := m.newTri(a, b, c)
	g1 := m.newTri(b, a, G)
	g2 := m.newTri(c, b, G)
	g3 := m.newTri(a, c, G)
	m.linkAll([]int32{t0, g1, g2, g3})
	m.VT[a], m.VT[b], m.VT[c] = t0, t0, t0
	m.last = t0
	for _, x := range order {
		if x == a || x == b || x == c {
			continue
		}
		t, d := m.Locate(m.P[x])
		if d >= 0 {
			dup[x] = d
			continue
		}
		m.insertAt(x, []int32{t}, -3, -3)
	}
	return dup, nil
}

// Insert adds a new point to an existing triangulation (unconstrained seed,
// constrained cavity). It returns the vertex id and the new triangles.
func (m *Mesh) Insert(p Point) (int32, []int32) {
	t, d := m.Locate(p)
	if d >= 0 {
		return d, nil
	}
	v := m.AddPoint(p)
	return v, m.insertAt(v, []int32{t}, -3, -3)
}

// brio orders points for insertion: rounds of geometrically growing size,
// each sorted along a Hilbert curve, so walks are short yet randomized.
func brio(P []Point, ids []int32) []int32 {
	ord := append([]int32(nil), ids...)
	var s uint64 = 88172645463325252
	for i := len(ord) - 1; i > 0; i-- {
		s ^= s << 13
		s ^= s >> 7
		s ^= s << 17
		j := int(s % uint64(i+1))
		ord[i], ord[j] = ord[j], ord[i]
	}
	minx, miny, maxx, maxy := bounds(P, ord)
	w := maxx - minx
	if maxy-miny > w {
		w = maxy - miny
	}
	if w == 0 {
		w = 1
	}
	h := func(p Point) uint64 {
		x := uint32((p.X - minx) / w * 65535)
		y := uint32((p.Y - miny) / w * 65535)
		return hilbert(x, y)
	}
	start := 0
	size := 64
	for start < len(ord) {
		end := start + size
		if end > len(ord) || len(ord)-end < size {
			end = len(ord)
		}
		seg := ord[start:end]
		type kv struct {
			k  uint64
			id int32
		}
		keys := make([]kv, len(seg))
		for i, id := range seg {
			keys[i] = kv{h(P[id]), id}
		}
		sort.Slice(keys, func(i, j int) bool { return keys[i].k < keys[j].k })
		sorted := make([]int32, len(seg))
		for i, k := range keys {
			sorted[i] = k.id
		}
		copy(seg, sorted)
		start = end
		size *= 2
	}
	return ord
}

func hilbert(x, y uint32) uint64 {
	const n = 1 << 16
	var d uint64
	for s := uint32(n / 2); s > 0; s /= 2 {
		var rx, ry uint32
		if x&s != 0 {
			rx = 1
		}
		if y&s != 0 {
			ry = 1
		}
		d += uint64(s) * uint64(s) * uint64((3*rx)^ry)
		if ry == 0 {
			if rx == 1 {
				x = n - 1 - x
				y = n - 1 - y
			}
			x, y = y, x
		}
	}
	return d
}

func bounds(P []Point, ids []int32) (minx, miny, maxx, maxy float64) {
	minx, miny = P[ids[0]].X, P[ids[0]].Y
	maxx, maxy = minx, miny
	for _, i := range ids {
		p := P[i]
		if p.X < minx {
			minx = p.X
		}
		if p.X > maxx {
			maxx = p.X
		}
		if p.Y < miny {
			miny = p.Y
		}
		if p.Y > maxy {
			maxy = p.Y
		}
	}
	return
}

// Triangles returns all live real triangles.
func (m *Mesh) Triangles() []int32 {
	var out []int32
	for i := range m.V {
		t := int32(i)
		if m.V[t][0] != dead && m.V[t][2] != G {
			out = append(out, t)
		}
	}
	return out
}

// FindEdge returns a triangle and slot whose opposite edge is a->b
// (directed: a = V[i+1], b = V[i+2]), rotating around a.
func (m *Mesh) FindEdge(a, b int32) (int32, int) {
	t0 := m.VT[a]
	if t0 < 0 {
		return -1, -1
	}
	t := t0
	for n := 0; n < 1<<20; n++ {
		v := m.V[t]
		i := 0
		for v[i] != a {
			i++
		}
		if v[(i+1)%3] == b {
			return t, (i + 2) % 3
		}
		// next triangle counter-clockwise around a: across edge (a, v[i+2])
		t = m.N[t][(i+1)%3]
		if t == t0 {
			break
		}
	}
	return -1, -1
}
