package main

// Robust geometric predicates.
//
// orient2d and incircle are evaluated first with an ordinary floating-point
// formula plus a forward error bound (Shewchuk's "stage A" filter). Only when
// the result is too close to zero to trust do we fall back to exact
// evaluation with floating-point expansions: sums of non-overlapping doubles
// whose exact total is the true value of the determinant. Every product is
// split exactly with a fused multiply-add, every sum with Knuth's TwoSum, so
// no information is ever rounded away.
//
// Explicit float64(...) conversions are used where Go would otherwise be
// allowed to fuse a multiply and an add, which would break the error bounds.

import "math"

const epsilon = 1.1102230246251565e-16 // 2^-53

var (
	ccwErrBoundA = (3.0 + 16.0*epsilon) * epsilon
	iccErrBoundA = (10.0 + 96.0*epsilon) * epsilon
)

// Counters (for the stats printed by the CLI).
var (
	orientCalls, orientExact     int
	incircleCalls, incircleExact int
)

func twoSum(a, b float64) (x, y float64) {
	x = a + b
	bv := x - a
	av := x - bv
	br := b - bv
	ar := a - av
	y = ar + br
	return
}

func fastTwoSum(a, b float64) (x, y float64) {
	x = a + b
	bv := x - a
	y = b - bv
	return
}

func twoDiff(a, b float64) (x, y float64) {
	x = a - b
	bv := a - x
	av := x + bv
	br := bv - b
	ar := a - av
	y = ar + br
	return
}

func twoProduct(a, b float64) (x, y float64) {
	x = float64(a * b)
	y = math.FMA(a, b, -x)
	return
}

// An expansion is stored in increasing order of magnitude, zeros removed.
type expansion []float64

func diffExp(a, b float64) expansion {
	x, y := twoDiff(a, b)
	return compact(expansion{y, x})
}

func compact(e expansion) expansion {
	out := e[:0]
	for _, v := range e {
		if v != 0 {
			out = append(out, v)
		}
	}
	return out
}

// grow adds a single double to an expansion (Shewchuk's GROW-EXPANSION with
// zero elimination).
func grow(e expansion, b float64) expansion {
	h := make(expansion, 0, len(e)+1)
	q := b
	for _, enow := range e {
		var hh float64
		q, hh = twoSum(q, enow)
		if hh != 0 {
			h = append(h, hh)
		}
	}
	if q != 0 || len(h) == 0 {
		h = append(h, q)
	}
	return h
}

func addExp(e, f expansion) expansion {
	if len(e) == 0 {
		return append(expansion(nil), f...)
	}
	h := e
	for _, v := range f {
		h = grow(h, v)
	}
	return h
}

func negExp(e expansion) expansion {
	h := make(expansion, len(e))
	for i, v := range e {
		h[i] = -v
	}
	return h
}

// scale multiplies an expansion by a double (SCALE-EXPANSION, zero-eliminating).
func scale(e expansion, b float64) expansion {
	if len(e) == 0 || b == 0 {
		return nil
	}
	h := make(expansion, 0, 2*len(e))
	q, hh := twoProduct(e[0], b)
	if hh != 0 {
		h = append(h, hh)
	}
	for i := 1; i < len(e); i++ {
		p1, p0 := twoProduct(e[i], b)
		sum, h1 := twoSum(q, p0)
		if h1 != 0 {
			h = append(h, h1)
		}
		var h2 float64
		q, h2 = fastTwoSum(p1, sum)
		if h2 != 0 {
			h = append(h, h2)
		}
	}
	if q != 0 || len(h) == 0 {
		h = append(h, q)
	}
	return h
}

func mulExp(e, f expansion) expansion {
	var acc expansion
	for _, v := range f {
		acc = addExp(acc, scale(e, v))
	}
	return acc
}

func signExp(e expansion) int {
	for i := len(e) - 1; i >= 0; i-- {
		if e[i] > 0 {
			return 1
		} else if e[i] < 0 {
			return -1
		}
	}
	return 0
}

// Orient returns +1 if a, b, c are in counter-clockwise order, -1 if
// clockwise and 0 if exactly collinear.
func Orient(a, b, c Point) int {
	orientCalls++
	detleft := float64((a.X - c.X) * (b.Y - c.Y))
	detright := float64((a.Y - c.Y) * (b.X - c.X))
	det := detleft - detright
	errbound := ccwErrBoundA * (math.Abs(detleft) + math.Abs(detright))
	if det > errbound {
		return 1
	}
	if -det > errbound {
		return -1
	}
	orientExact++
	return orientExactSign(a, b, c)
}

func orientExactSign(a, b, c Point) int {
	acx, acy := diffExp(a.X, c.X), diffExp(a.Y, c.Y)
	bcx, bcy := diffExp(b.X, c.X), diffExp(b.Y, c.Y)
	return signExp(addExp(mulExp(acx, bcy), negExp(mulExp(acy, bcx))))
}

// InCircle returns +1 if d lies strictly inside the circle through the
// counter-clockwise triangle a, b, c, -1 if strictly outside, 0 if on it.
func InCircle(a, b, c, d Point) int {
	incircleCalls++
	adx, ady := a.X-d.X, a.Y-d.Y
	bdx, bdy := b.X-d.X, b.Y-d.Y
	cdx, cdy := c.X-d.X, c.Y-d.Y
	bdxcdy, cdxbdy := float64(bdx*cdy), float64(cdx*bdy)
	alift := float64(adx*adx) + float64(ady*ady)
	cdxady, adxcdy := float64(cdx*ady), float64(adx*cdy)
	blift := float64(bdx*bdx) + float64(bdy*bdy)
	adxbdy, bdxady := float64(adx*bdy), float64(bdx*ady)
	clift := float64(cdx*cdx) + float64(cdy*cdy)
	det := float64(alift*(bdxcdy-cdxbdy)) + float64(blift*(cdxady-adxcdy)) + float64(clift*(adxbdy-bdxady))
	permanent := (math.Abs(bdxcdy)+math.Abs(cdxbdy))*alift +
		(math.Abs(cdxady)+math.Abs(adxcdy))*blift +
		(math.Abs(adxbdy)+math.Abs(bdxady))*clift
	errbound := iccErrBoundA * permanent
	if det > errbound {
		return 1
	}
	if -det > errbound {
		return -1
	}
	incircleExact++
	return incircleExactSign(a, b, c, d)
}

func incircleExactSign(a, b, c, d Point) int {
	adx, ady := diffExp(a.X, d.X), diffExp(a.Y, d.Y)
	bdx, bdy := diffExp(b.X, d.X), diffExp(b.Y, d.Y)
	cdx, cdy := diffExp(c.X, d.X), diffExp(c.Y, d.Y)
	bc := addExp(mulExp(bdx, cdy), negExp(mulExp(cdx, bdy)))
	ca := addExp(mulExp(cdx, ady), negExp(mulExp(adx, cdy)))
	ab := addExp(mulExp(adx, bdy), negExp(mulExp(bdx, ady)))
	alift := addExp(mulExp(adx, adx), mulExp(ady, ady))
	blift := addExp(mulExp(bdx, bdx), mulExp(bdy, bdy))
	clift := addExp(mulExp(cdx, cdx), mulExp(cdy, cdy))
	det := addExp(addExp(mulExp(alift, bc), mulExp(blift, ca)), mulExp(clift, ab))
	return signExp(det)
}

// Naive versions, used only to demonstrate why the robust ones matter.
func OrientNaive(a, b, c Point) int {
	det := float64((a.X-c.X)*(b.Y-c.Y)) - float64((a.Y-c.Y)*(b.X-c.X))
	switch {
	case det > 0:
		return 1
	case det < 0:
		return -1
	}
	return 0
}

func InCircleNaive(a, b, c, d Point) int {
	adx, ady := a.X-d.X, a.Y-d.Y
	bdx, bdy := b.X-d.X, b.Y-d.Y
	cdx, cdy := c.X-d.X, c.Y-d.Y
	det := (adx*adx+ady*ady)*(bdx*cdy-cdx*bdy) + (bdx*bdx+bdy*bdy)*(cdx*ady-adx*cdy) + (cdx*cdx+cdy*cdy)*(adx*bdy-bdx*ady)
	switch {
	case det > 0:
		return 1
	case det < 0:
		return -1
	}
	return 0
}
