// Exact real root isolation (Descartes' rule of signs with bisection, Collins-Akritas style)
// and refinement by bisection on dyadic rationals. Every root is certified: an isolating interval
// with exactly one root, or an exact dyadic root.
package argand

import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode

/** Dyadic rational num / 2^k. */
data class Dy(val num: BI, val k: Int) : Comparable<Dy> {
    override fun compareTo(other: Dy): Int {
        val m = maxOf(k, other.k)
        return num.shiftLeft(m - k).compareTo(other.num.shiftLeft(m - other.k))
    }
    fun neg() = Dy(num.negate(), k)
    fun toBigDecimal(mc: MathContext): BigDecimal = BigDecimal(num).divide(BigDecimal(TWO.pow(k)), mc)
    override fun toString(): String {
        var n = num; var e = k
        while (e > 0 && !n.testBit(0)) { n = n.shiftRight(1); e-- }
        return if (e == 0) "$n" else "$n/${TWO.pow(e)}"
    }
}

/** An isolated real root: either exact (lo == hi) or the unique root in the open interval (lo, hi). */
data class RealRoot(var lo: Dy, var hi: Dy, val poly: ZPoly, val mult: Int) {
    val exact get() = lo.compareTo(hi) == 0
}

/** Sign of p(a / 2^k), computed exactly in integers. */
fun signAt(p: ZPoly, x: Dy): Int {
    var r = ZERO
    var pw = ONE
    // homogenised Horner from the top: sum p_i a^i 2^{k(n-i)}
    val n = p.deg
    val base = TWO.pow(x.k)
    val pows = Array(n + 1) { ONE }
    for (i in 1..n) { pw *= base; pows[i] = pw }
    for (i in n downTo 0) r = r * x.num + p[i] * pows[n - i]
    return r.signum()
}

private fun variations(p: ZPoly): Int {
    var v = 0; var last = 0
    for (a in p.c) { val s = a.signum(); if (s != 0) { if (last != 0 && s != last) v++; last = s } }
    return v
}

/** Isolate the roots of a squarefree polynomial in (0, 2^K) (none at 0 assumed). */
private fun isolatePositive(f: ZPoly, K: Int, out: MutableList<Pair<Dy, Dy>>) {
    val n = f.deg
    // g(x) = f(2^K x): roots of g in (0,1)
    val g = ZPoly.raw(Array(n + 1) { f[it].shiftLeft(K * it) }).primitive()
    data class Job(val q: ZPoly, val c: BI, val k: Int)
    val stack = ArrayDeque<Job>()
    stack.addLast(Job(g, ZERO, 0))
    while (stack.isNotEmpty()) {
        val (q, c, k) = stack.removeLast()
        val v = variations(q.reverse().shift1())
        if (v == 0) continue
        if (v == 1) { out.add(Pair(Dy(c, k - K), Dy(c + ONE, k - K))); continue }
        // left half: qL(x) = 2^n q(x/2)
        val qL = ZPoly.raw(Array(n + 1) { q[it].shiftLeft(n - it) }).primitive()
        val qR = qL.shift1()
        if (qR[0].signum() == 0) { // midpoint is an exact root
            val mid = Dy(c.shiftLeft(1) + ONE, k + 1 - K)
            out.add(Pair(mid, mid))
        }
        // qR keeps its factor x when the midpoint is a root: that root sits on the open interval's
        // boundary, and reverse() drops the zero so Descartes counts only interior roots.
        stack.addLast(Job(qR, c.shiftLeft(1) + ONE, k + 1))
        stack.addLast(Job(qL, c.shiftLeft(1), k + 1))
    }
}

private fun normDy(d: Dy): Dy {
    // allow negative k (scale up) by converting to k >= 0 form
    return if (d.k >= 0) d else Dy(d.num.shiftLeft(-d.k), 0)
}

/** Isolate all real roots of a squarefree integer polynomial. Returns sorted (lo, hi) pairs. */
fun isolateSquarefree(f0: ZPoly): List<Pair<Dy, Dy>> {
    var f = f0
    val out = ArrayList<Pair<Dy, Dy>>()
    if (f.deg <= 0) return out
    if (f[0].signum() == 0) { out.add(Pair(Dy(ZERO, 0), Dy(ZERO, 0))); f = f.divExact(ZPoly.x)!! }
    if (f.deg <= 0) return out
    // Cauchy bound: |root| < 1 + max|a_i| / |a_n| <= 2^K
    val ratio = f.c.dropLast(1).fold(ZERO) { m, a -> m.max(a.abs()) } / f.lc.abs()
    val K = ratio.bitLength() + 1
    val pos = ArrayList<Pair<Dy, Dy>>(); isolatePositive(f, K, pos)
    val fneg = ZPoly.raw(Array(f.deg + 1) { if (it % 2 == 1) f[it].negate() else f[it] })
    val neg = ArrayList<Pair<Dy, Dy>>(); isolatePositive(fneg, K, neg)
    for ((a, b) in pos) out.add(Pair(normDy(a), normDy(b)))
    for ((a, b) in neg) out.add(Pair(normDy(b).neg(), normDy(a).neg()))
    out.sortWith { x, y -> x.first.compareTo(y.first) }
    return out
}

/** All distinct real roots of an integer polynomial, with multiplicities. */
fun realRoots(f: ZPoly): List<RealRoot> {
    val pf = f.primitive()
    val roots = ArrayList<RealRoot>()
    for ((a, e) in squarefree(pf)) for ((lo, hi) in isolateSquarefree(a)) roots.add(RealRoot(lo, hi, a, e))
    // Intervals of different squarefree factors may overlap: refine until all are pairwise disjoint,
    // so the sorted order is certified.
    var bits = 0
    while (true) {
        roots.sortWith { x, y -> x.lo.compareTo(y.lo) }
        val bad = HashSet<Int>()
        for (i in 0 until roots.size - 1) if (roots[i].hi > roots[i + 1].lo) { bad.add(i); bad.add(i + 1) }
        if (bad.isEmpty()) return roots
        bits++
        for (i in bad) refine(roots[i], bits)
    }
}

private fun mid(a: Dy, b: Dy): Dy {
    val m = maxOf(a.k, b.k)
    return reduce(Dy(a.num.shiftLeft(m - a.k) + b.num.shiftLeft(m - b.k), m + 1))
}
private fun reduce(d: Dy): Dy {
    var n = d.num; var k = d.k
    while (k > 0 && n.signum() != 0 && !n.testBit(0)) { n = n.shiftRight(1); k-- }
    return Dy(n, k)
}

/** Refine an isolating interval until its width is below 2^-bits. */
fun refine(r: RealRoot, bits: Int) {
    if (r.exact) return
    val p = r.poly; val dp = p.derivative()
    // signs just inside the open interval (an endpoint may itself be a root of p only if it came from
    // another factor's isolation; within one squarefree factor it is handled via p')
    var sLo = signAt(p, r.lo).let { if (it == 0) signAt(dp, r.lo) else it }
    while (true) {
        val w = Dy(r.hi.num.shiftLeft(maxOf(r.hi.k, r.lo.k) - r.hi.k) - r.lo.num.shiftLeft(maxOf(r.hi.k, r.lo.k) - r.lo.k), maxOf(r.hi.k, r.lo.k))
        if (w.num.bitLength() - w.k < -bits) return
        val m = mid(r.lo, r.hi)
        val s = signAt(p, m)
        if (s == 0) { r.lo = m; r.hi = m; return }
        if (s == sLo) { r.lo = m } else r.hi = m
    }
}

fun formatRoot(r: RealRoot, digits: Int): String {
    val mc = MathContext(digits + 10, RoundingMode.HALF_EVEN)
    val v = if (r.exact) r.lo.toBigDecimal(mc) else mid(r.lo, r.hi).toBigDecimal(mc)
    return v.round(MathContext(digits, RoundingMode.HALF_EVEN)).toString()
}
