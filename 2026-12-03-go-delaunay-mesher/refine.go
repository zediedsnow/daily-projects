package main

// Ruppert / Chew-style Delaunay refinement on a constrained Delaunay mesh.
//
// Two rules, applied until neither fires:
//  1. A subsegment whose diametral circle contains a visible vertex is
//     "encroached" and is split (at its midpoint, or on a power-of-two
//     concentric shell around an input vertex, which stops sharp input
//     corners from splitting each other forever).
//  2. A triangle with a small angle (or too much area) gets its circumcenter
//     inserted, unless that circumcenter would encroach a subsegment, in
//     which case the subsegment is split instead.
// For angle bounds up to ~20.7 degrees termination is guaranteed; in
// practice 30-34 degrees works on most inputs.

import (
	"container/heap"
	"math"
)

type Refiner struct {
	m         *Mesh
	IsInput   []bool
	VSeg      []int32 // input segment a Steiner vertex lies on, or -1
	InputSegs [][2]int32
	segsAt    map[int32][]int32

	SinMin     float64
	MaxArea    float64
	MaxAdded   int
	OffCenters bool

	encQ []encItem
	badQ badHeap

	Added, SegSplits, Skipped int
}

type encItem struct {
	k     uint64
	force bool
}

type badItem struct {
	t     int32
	v     [3]int32
	tries int
	score float64 // sine of the smallest angle: worst triangles first
}

type badHeap []badItem

func (h badHeap) Len() int           { return len(h) }
func (h badHeap) Less(i, j int) bool { return h[i].score < h[j].score }
func (h badHeap) Swap(i, j int)      { h[i], h[j] = h[j], h[i] }
func (h *badHeap) Push(x any)        { *h = append(*h, x.(badItem)) }
func (h *badHeap) Pop() any {
	old := *h
	it := old[len(old)-1]
	*h = old[:len(old)-1]
	return it
}

func (r *Refiner) pushBad(t int32) {
	if bad, s := r.quality(t); bad {
		heap.Push(&r.badQ, badItem{t, r.m.V[t], 0, s})
	}
}

func NewRefiner(m *Mesh, inputSegs [][2]int32) *Refiner {
	r := &Refiner{m: m, InputSegs: inputSegs, segsAt: map[int32][]int32{}}
	r.IsInput = make([]bool, len(m.P))
	r.VSeg = make([]int32, len(m.P))
	for i := range m.P {
		r.IsInput[i] = true
		r.VSeg[i] = -1
	}
	for i, s := range inputSegs {
		r.segsAt[s[0]] = append(r.segsAt[s[0]], int32(i))
		r.segsAt[s[1]] = append(r.segsAt[s[1]], int32(i))
	}
	return r
}

func dist(a, b Point) float64 { return math.Hypot(a.X-b.X, a.Y-b.Y) }

func encroaches(a, b, p Point) bool {
	return (a.X-p.X)*(b.X-p.X)+(a.Y-p.Y)*(b.Y-p.Y) < 0
}

func (r *Refiner) addVertex(p Point, seg int32) int32 {
	v := r.m.AddPoint(p)
	r.IsInput = append(r.IsInput, false)
	r.VSeg = append(r.VSeg, seg)
	r.Added++
	return v
}

// encroached checks the apexes of the in-domain triangles on both sides.
func (r *Refiner) encroached(a, b int32) bool {
	m := r.m
	found := false
	for _, d := range [2][2]int32{{a, b}, {b, a}} {
		t, i := m.FindEdge(d[0], d[1])
		if t < 0 {
			continue
		}
		found = true
		apex := m.V[t][i]
		if apex >= 0 && m.In[t] && encroaches(m.P[a], m.P[b], m.P[apex]) {
			return true
		}
	}
	return !found
}

func (r *Refiner) quality(t int32) (bad bool, score float64) {
	m := r.m
	v := m.V[t]
	a, b, c := m.P[v[0]], m.P[v[1]], m.P[v[2]]
	la, lb, lc := dist(b, c), dist(c, a), dist(a, b)
	area2 := math.Abs((b.X-a.X)*(c.Y-a.Y) - (b.Y-a.Y)*(c.X-a.X))
	lmin := math.Min(la, math.Min(lb, lc))
	// sin(min angle) = lmin / (2R),  R = la*lb*lc / (2*area2)
	s := lmin * area2 / (la * lb * lc)
	if r.MaxArea > 0 && area2/2 > r.MaxArea {
		return true, s
	}
	return s < r.SinMin, s
}

func (r *Refiner) segsOf(x int32) []int32 {
	if r.IsInput[x] {
		return r.segsAt[x]
	}
	if r.VSeg[x] >= 0 {
		return []int32{r.VSeg[x]}
	}
	return nil
}

// sharpCorner: the triangle's shortest edge joins two segment vertices that
// sit on the same concentric shell around a shared input corner. Splitting
// such triangles cannot terminate when the corner angle is small (Shewchuk),
// so they are left alone.
func (r *Refiner) sharpCorner(t int32) bool {
	m := r.m
	v := m.V[t]
	best, bi := math.Inf(1), 0
	for i := 0; i < 3; i++ {
		l := dist(m.P[v[(i+1)%3]], m.P[v[(i+2)%3]])
		if l < best {
			best, bi = l, i
		}
	}
	u, w := v[(bi+1)%3], v[(bi+2)%3]
	for _, s1 := range r.segsOf(u) {
		for _, s2 := range r.segsOf(w) {
			if s1 == s2 {
				continue
			}
			a, b := r.InputSegs[s1], r.InputSegs[s2]
			var z int32 = -1
			switch {
			case a[0] == b[0] || a[0] == b[1]:
				z = a[0]
			case a[1] == b[0] || a[1] == b[1]:
				z = a[1]
			}
			if z < 0 || z == u || z == w {
				continue
			}
			du, dw := dist(m.P[z], m.P[u]), dist(m.P[z], m.P[w])
			if math.Abs(du-dw) <= 1e-9*math.Max(du, dw) {
				return true
			}
		}
	}
	return false
}

func (r *Refiner) consider(nts []int32) {
	m := r.m
	for _, t := range nts {
		if m.V[t][0] == dead {
			continue
		}
		for i := 0; i < 3; i++ {
			a, b := m.V[t][(i+1)%3], m.V[t][(i+2)%3]
			if a >= 0 && b >= 0 {
				if _, ok := m.Segs[ekey(a, b)]; ok {
					r.encQ = append(r.encQ, encItem{ekey(a, b), false})
				}
			}
		}
		if m.V[t][2] != G && m.In[t] {
			r.pushBad(t)
		}
	}
}

func (r *Refiner) splitSegment(a, b int32) {
	m := r.m
	k := ekey(a, b)
	parent := m.Segs[k]
	pa, pb := m.P[a], m.P[b]
	L := dist(pa, pb)
	if L <= 1e-12*(math.Abs(pa.X)+math.Abs(pa.Y)+math.Abs(pb.X)+math.Abs(pb.Y)+1e-300) {
		r.Skipped++
		return
	}
	t := 0.5
	ia, ib := r.IsInput[a] && len(r.segsAt[a]) > 1, r.IsInput[b] && len(r.segsAt[b]) > 1
	if ia != ib {
		// concentric shells: split at a power-of-two distance from the corner
		d := math.Exp2(math.Round(math.Log2(0.5 * L)))
		t = d / L
		if ib {
			t = 1 - t
		}
	}
	p := Point{pa.X + t*(pb.X-pa.X), pa.Y + t*(pb.Y-pa.Y)}
	if t == 0.5 {
		p = Point{0.5*pa.X + 0.5*pb.X, 0.5*pa.Y + 0.5*pb.Y}
	}
	if p == pa || p == pb {
		r.Skipped++
		return
	}
	var seeds []int32
	for _, d := range [2][2]int32{{a, b}, {b, a}} {
		if tt, _ := m.FindEdge(d[0], d[1]); tt >= 0 {
			seeds = append(seeds, tt)
		}
	}
	v := r.addVertex(p, parent)
	nts := m.insertAt(v, seeds, a, b)
	delete(m.Segs, k)
	m.Segs[ekey(a, v)] = parent
	m.Segs[ekey(v, b)] = parent
	r.SegSplits++
	r.consider(nts)
}

func circumcenter(a, b, c Point) Point {
	bx, by := b.X-a.X, b.Y-a.Y
	cx, cy := c.X-a.X, c.Y-a.Y
	d := 2 * (bx*cy - by*cx)
	b2, c2 := bx*bx+by*by, cx*cx+cy*cy
	return Point{a.X + (cy*b2-by*c2)/d, a.Y + (bx*c2-cx*b2)/d}
}

// steinerPoint returns the circumcenter, or Üngör's off-center when the
// circumcenter is farther from the shortest edge than needed: the point on
// that edge's bisector whose triangle with the edge has (just over) the
// target minimum angle. Off-centers produce noticeably fewer Steiner points.
func (r *Refiner) steinerPoint(v [3]int32) Point {
	m := r.m
	cc := circumcenter(m.P[v[0]], m.P[v[1]], m.P[v[2]])
	if !r.OffCenters {
		return cc
	}
	best, bi := math.Inf(1), 0
	for i := 0; i < 3; i++ {
		l := dist(m.P[v[(i+1)%3]], m.P[v[(i+2)%3]])
		if l < best {
			best, bi = l, i
		}
	}
	p, q := m.P[v[(bi+1)%3]], m.P[v[(bi+2)%3]]
	mid := Point{(p.X + q.X) / 2, (p.Y + q.Y) / 2}
	dcc := dist(mid, cc)
	// 0.475 instead of 0.5 (as in Triangle) keeps the new triangle safely
	// above the bound, so round-off cannot make it bad again.
	h := 0.475 * best / math.Tan(0.5*math.Asin(r.SinMin))
	if dcc <= h || dcc == 0 {
		return cc
	}
	f := h / dcc
	return Point{mid.X + f*(cc.X-mid.X), mid.Y + f*(cc.Y-mid.Y)}
}

func (r *Refiner) Run() {
	m := r.m
	for k := range m.Segs {
		r.encQ = append(r.encQ, encItem{k, false})
	}
	for _, t := range m.Triangles() {
		if m.In[t] {
			r.pushBad(t)
		}
	}
	for {
		if r.MaxAdded > 0 && r.Added >= r.MaxAdded {
			return
		}
		if n := len(r.encQ); n > 0 {
			e := r.encQ[n-1]
			r.encQ = r.encQ[:n-1]
			if _, ok := m.Segs[e.k]; !ok {
				continue
			}
			a, b := unkey(e.k)
			if e.force || r.encroached(a, b) {
				r.splitSegment(a, b)
			}
			continue
		}
		if len(r.badQ) == 0 {
			return
		}
		it := heap.Pop(&r.badQ).(badItem)
		t := it.t
		if m.V[t] != it.v || !m.In[t] {
			continue
		}
		if bad, _ := r.quality(t); !bad {
			continue
		}
		if r.sharpCorner(t) {
			r.Skipped++
			continue
		}
		v := m.V[t]
		c := r.steinerPoint(v)
		if math.IsNaN(c.X) || math.IsInf(c.X, 0) || math.IsNaN(c.Y) || math.IsInf(c.Y, 0) {
			r.Skipped++
			continue
		}
		m.last = t
		loc, dup := m.Locate(c)
		if dup >= 0 {
			r.Skipped++
			continue
		}
		var enc []uint64
		if m.V[loc][2] == G || !m.In[loc] {
			for k := range m.Segs {
				a, b := unkey(k)
				if encroaches(m.P[a], m.P[b], c) {
					enc = append(enc, k)
				}
			}
			if len(enc) == 0 {
				r.Skipped++
				continue
			}
		} else {
			cav, bnd := m.cavity(c, []int32{loc}, -3, -3)
			for _, e := range bnd {
				if e.a < 0 || e.b < 0 {
					continue
				}
				k := ekey(e.a, e.b)
				if _, ok := m.Segs[k]; ok && encroaches(m.P[e.a], m.P[e.b], c) {
					enc = append(enc, k)
				}
			}
			if len(enc) == 0 {
				nv := r.addVertex(c, -1)
				r.consider(m.fill(nv, cav, bnd))
				continue
			}
		}
		for _, k := range enc {
			r.encQ = append(r.encQ, encItem{k, true})
		}
		if it.tries++; it.tries < 16 {
			heap.Push(&r.badQ, it)
		} else {
			r.Skipped++
		}
	}
}
