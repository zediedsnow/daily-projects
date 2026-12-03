package main

// Constrained Delaunay triangulation: segment recovery and domain carving.
//
// A segment a-b that is not already an edge is inserted by walking along it,
// deleting every triangle it crosses, and re-triangulating the two
// "pseudo-polygons" on either side with Anglada's recursive algorithm, which
// produces exactly the constrained Delaunay triangulation of the cavity.
// Vertices lying exactly on the segment (as decided by exact Orient) split it.

func (m *Mesh) InsertSegment(a, b int32, id int32) {
	if a == b {
		return
	}
	if t, _ := m.FindEdge(a, b); t >= 0 {
		m.Segs[ekey(a, b)] = id
		return
	}
	pa, pb := m.P[a], m.P[b]
	onSeg := func(u int32) bool {
		pu := m.P[u]
		return (pu.X-pa.X)*(pb.X-pa.X)+(pu.Y-pa.Y)*(pb.Y-pa.Y) > 0
	}
	// Find the triangle around a through which the segment leaves.
	var t0 int32 = -1
	var i0 int
	start := m.VT[a]
	t := start
	for {
		v := m.V[t]
		i := 0
		for v[i] != a {
			i++
		}
		if v[2] != G {
			u, w := v[(i+1)%3], v[(i+2)%3]
			ou := Orient(pa, m.P[u], pb)
			ow := Orient(pa, m.P[w], pb)
			if ou == 0 && onSeg(u) {
				m.InsertSegment(a, u, id)
				m.InsertSegment(u, b, id)
				return
			}
			if ow == 0 && onSeg(w) {
				m.InsertSegment(a, w, id)
				m.InsertSegment(w, b, id)
				return
			}
			if ou > 0 && ow < 0 {
				t0, i0 = t, i
				break
			}
		}
		t = m.N[t][(i+1)%3]
		if t == start {
			panic("segment start not found (segment leaves the hull?)")
		}
	}
	v := m.V[t0]
	right := []int32{v[(i0+1)%3]}
	left := []int32{v[(i0+2)%3]}
	lv, rv := left[0], right[0]
	crossed := []int32{t0}
	cur := m.N[t0][i0]
	for {
		crossed = append(crossed, cur)
		cv := m.V[cur]
		var x int32
		for _, y := range cv {
			if y != lv && y != rv {
				x = y
			}
		}
		if x == b {
			break
		}
		if x == G {
			panic("segment crosses the hull")
		}
		o := Orient(pa, pb, m.P[x])
		if o == 0 {
			// exactly on the segment: nothing has been modified yet
			m.InsertSegment(a, x, id)
			m.InsertSegment(x, b, id)
			return
		}
		var replaced int32
		if o > 0 {
			left = append(left, x)
			replaced, lv = lv, x
		} else {
			right = append(right, x)
			replaced, rv = rv, x
		}
		j := 0
		for cv[j] != replaced {
			j++
		}
		cur = m.N[cur][j]
	}
	m.retriangulate(crossed, func(emit func(a, b, c int32)) {
		triangulatePseudo(m, a, b, left, emit)
		rr := make([]int32, len(right))
		for i := range right {
			rr[i] = right[len(right)-1-i]
		}
		triangulatePseudo(m, b, a, rr, emit)
	})
	m.Segs[ekey(a, b)] = id
}

// triangulatePseudo triangulates the polygon a -> chain... -> b where every
// chain vertex lies left of a->b, choosing at each step the chain vertex
// whose circle through a and b contains no other chain vertex.
func triangulatePseudo(m *Mesh, a, b int32, chain []int32, emit func(a, b, c int32)) {
	if len(chain) == 0 {
		return
	}
	ci := 0
	for i := 1; i < len(chain); i++ {
		if InCircle(m.P[a], m.P[b], m.P[chain[ci]], m.P[chain[i]]) > 0 {
			ci = i
		}
	}
	c := chain[ci]
	emit(a, b, c)
	triangulatePseudo(m, a, c, chain[:ci], emit)
	triangulatePseudo(m, c, b, chain[ci+1:], emit)
}

// retriangulate deletes the triangles in old and replaces them with the
// triangles produced by gen, stitching all adjacencies.
func (m *Mesh) retriangulate(old []int32, gen func(emit func(a, b, c int32))) {
	inOld := map[int32]bool{}
	for _, t := range old {
		inOld[t] = true
	}
	outside := map[[2]int32]int32{}
	for _, t := range old {
		for i := 0; i < 3; i++ {
			nb := m.N[t][i]
			if !inOld[nb] {
				outside[[2]int32{m.V[t][(i+1)%3], m.V[t][(i+2)%3]}] = nb
			}
		}
	}
	for _, t := range old {
		m.kill(t)
	}
	var nts []int32
	gen(func(a, b, c int32) { nts = append(nts, m.newTri(a, b, c)) })
	m.linkAll(nts)
	for _, t := range nts {
		for i := 0; i < 3; i++ {
			x, y := m.V[t][(i+1)%3], m.V[t][(i+2)%3]
			if nb, ok := outside[[2]int32{x, y}]; ok {
				m.N[t][i] = nb
				if k := m.edgeIndex(nb, x, y); k >= 0 {
					m.N[nb][k] = t
				}
			}
		}
		for _, x := range m.V[t] {
			m.VT[x] = t
		}
		m.last = t
	}
}

// Carve marks triangles inside the domain: everything not reachable from
// the convex hull or a hole seed without crossing a constrained segment.
// If carveHull is false only the hole seeds are eaten.
func (m *Mesh) Carve(holes []Point, carveHull bool) {
	for i := range m.V {
		m.In[i] = m.V[i][0] != dead && m.V[i][2] != G
	}
	var stack []int32
	eat := func(t int32) {
		if m.V[t][2] == G || !m.In[t] {
			return
		}
		m.In[t] = false
		stack = append(stack, t)
	}
	if carveHull {
		for i := range m.V {
			t := int32(i)
			if m.V[t][0] != dead && m.V[t][2] == G {
				if _, ok := m.Segs[ekey(m.V[t][0], m.V[t][1])]; !ok {
					eat(m.N[t][2])
				}
			}
		}
	}
	for _, h := range holes {
		t, _ := m.Locate(h)
		eat(t)
	}
	for len(stack) > 0 {
		t := stack[len(stack)-1]
		stack = stack[:len(stack)-1]
		for i := 0; i < 3; i++ {
			a, b := m.V[t][(i+1)%3], m.V[t][(i+2)%3]
			if _, ok := m.Segs[ekey(a, b)]; ok {
				continue
			}
			eat(m.N[t][i])
		}
	}
}
