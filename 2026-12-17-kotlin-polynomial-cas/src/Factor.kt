// Factorization in Z[x]: Yun squarefree decomposition, prime selection with degree-set pruning,
// quadratic multifactor Hensel lifting and Zassenhaus recombination.
package argand

import java.math.BigInteger
import java.util.BitSet
import java.util.Random

data class Factorization(val content: BI, val factors: List<Pair<ZPoly, Int>>) {
    fun expand(): ZPoly = factors.fold(ZPoly.one.times(content)) { acc, (f, e) -> acc * f.pow(e) }
}

object Stats {
    var primesTried = 0; var lifts = 0; var subsetsTried = 0; var degreePruned = 0; var cyclotomic = 0; var chosenPrime = 0L; var modFactors = 0
    fun reset() { primesTried = 0; lifts = 0; subsetsTried = 0; degreePruned = 0; cyclotomic = 0; chosenPrime = 0L; modFactors = 0 }
}

/** Yun's algorithm on a primitive polynomial with positive lc: list of (a_i, i), a_i squarefree, pairwise coprime. */
fun squarefree(f: ZPoly): List<Pair<ZPoly, Int>> {
    val out = ArrayList<Pair<ZPoly, Int>>()
    if (f.deg <= 0) return out
    val fp = f.derivative()
    val a0 = zgcd(f, fp)
    var b = f.divExact(a0)!!
    var c = fp.divExact(a0)!!
    var d = c - b.derivative()
    var i = 1
    while (b.deg > 0) {
        val a = zgcd(b, d)
        if (a.deg > 0) out.add(Pair(a, i))
        b = b.divExact(a)!!
        c = d.divExact(a)!!
        d = c - b.derivative()
        i++
    }
    return out
}

fun factor(f0: ZPoly): Factorization {
    require(!f0.isZero)
    var cont = f0.content(); if (f0.lc.signum() < 0) cont = cont.negate()
    val f = f0.divExactScalar(cont)
    val res = ArrayList<Pair<ZPoly, Int>>()
    for ((a, e) in squarefree(f)) for (g in factorSquarefree(a)) res.add(Pair(g, e))
    res.sortWith(compareBy<Pair<ZPoly, Int>>({ it.first.deg }, { it.second }).thenComparator { x, y -> cmpPoly(x.first, y.first) })
    return Factorization(cont, res)
}

private fun cmpPoly(a: ZPoly, b: ZPoly): Int {
    for (i in a.deg downTo 0) { val c = a[i].compareTo(b[i]); if (c != 0) return c }
    return 0
}

private val smallPrimes: List<Long> = run {
    val n = 20000; val s = BooleanArray(n + 1); val out = ArrayList<Long>()
    for (i in 2..n) if (!s[i]) { out.add(i.toLong()); var j = i.toLong() * i; while (j <= n) { s[j.toInt()] = true; j += i } }
    out.filter { it > 2 }
}

/** Factor a primitive squarefree polynomial with positive lc into irreducibles over Z. */
fun factorSquarefree(f0: ZPoly): List<ZPoly> {
    var f = f0
    val out = ArrayList<ZPoly>()
    if (f[0].signum() == 0) { out.add(ZPoly.x); f = f.divExact(ZPoly.x)!! }
    if (f.deg <= 0) return out
    if (f.deg == 1) { out.add(f.primitive()); return out }
    cyclotomicSplit(f)?.let { Stats.cyclotomic++; out.addAll(it); return out }
    val n = f.deg
    val b = f.lc
    // --- choose a prime: fewest modular factors among several candidates; intersect degree sets.
    var allowed: BitSet? = null
    var best: Pair<Long, Int>? = null
    var candidates = 0
    for (p in smallPrimes) {
        if (b.mod(BigInteger.valueOf(p)).signum() == 0) continue
        val F = Fp(p)
        val fm = F.monic(F.from(f))
        if (!F.isSquarefree(fm)) continue
        Stats.primesTried++
        val dd = F.ddf(fm)
        val degs = BitSet(n + 1); degs.set(0)
        var count = 0
        for ((g, d) in dd) {
            val k = (g.size - 1) / d
            count += k
            repeat(k) { val cur = degs.clone() as BitSet; var i = cur.nextSetBit(0); while (i >= 0) { if (i + d <= n) degs.set(i + d); i = cur.nextSetBit(i + 1) } }
        }
        if (allowed == null) allowed = degs else allowed.and(degs)
        if (best == null || count < best.second) best = Pair(p, count)
        if (count == 1 || allowed.cardinality() == 2) { // only {0, n}: irreducible
            if (count != 1) Stats.degreePruned++
            out.add(f); return out
        }
        if (++candidates >= 7) break
    }
    val p = best!!.first
    Stats.chosenPrime = p
    val F = Fp(p)
    val rnd = Random(p * 31 + n)
    val mods = F.factorSquarefree(F.monic(F.from(f)), rnd)
    Stats.modFactors = mods.size
    // --- coefficient bound and lifting modulus
    val B = b.abs() * TWO.pow(n) * (f.norm2Sq().sqrt() + ONE)
    val P = BigInteger.valueOf(p)
    var M = P
    while (M <= B.shiftLeft(1)) M *= M  // quadratic lifting: p, p^2, p^4, ...
    val lifted = hensel(f, mods, F, M)
    out.addAll(recombine(f, lifted, M, allowed!!))
    return out
}

/** Lift each monic modular factor u_i to a monic factor mod M (M = p^(2^k)). */
private fun hensel(f: ZPoly, mods: List<LongArray>, F: Fp, M: BI): List<ZPoly> {
    val P = BigInteger.valueOf(F.p)
    val bm = F.from(ZPoly.of(listOf(f.lc)))
    return mods.indices.map { i ->
        var h = F.toZ(mods[i])
        var rest = bm
        for (j in mods.indices) if (j != i) rest = F.mul(rest, mods[j])
        var g = F.toZ(rest)
        val (s0, t0) = F.xgcd(rest, mods[i])
        var s = F.toZ(s0); var t = F.toZ(t0)
        var m = P
        while (m < M) {
            val res = henselStep(f, g, h, s, t, m)
            g = res[0]; h = res[1]; s = res[2]; t = res[3]
            m *= m
            Stats.lifts++
        }
        h.mod(M)
    }
}

private fun mulM(a: ZPoly, b: ZPoly, m: BI) = (a * b).mod(m)

/** Division by a monic polynomial h modulo m. */
private fun divRemMonic(a: ZPoly, h: ZPoly, m: BI): Pair<ZPoly, ZPoly> {
    val r = Array(a.c.size) { a[it].mod(m) }
    val dh = h.deg
    if (a.deg < dh) return Pair(ZPoly.zero, a.mod(m))
    val q = Array(a.deg - dh + 1) { ZERO }
    for (i in q.indices.reversed()) {
        val t = r[i + dh]
        q[i] = t
        if (t.signum() == 0) continue
        for (j in 0..dh) r[i + j] = (r[i + j] - t * h[j]).mod(m)
    }
    return Pair(ZPoly.raw(q), ZPoly.raw(r.copyOf(dh).requireNoNulls()))
}

/** von zur Gathen & Gerhard Alg. 15.10: lift f = g h, s g + t h = 1 from mod m to mod m^2 (h monic). */
private fun henselStep(f: ZPoly, g: ZPoly, h: ZPoly, s: ZPoly, t: ZPoly, m: BI): List<ZPoly> {
    val m2 = m * m
    val e = (f - g * h).mod(m2)
    val (q, r) = divRemMonic(mulM(s, e, m2), h, m2)
    val gs = (g + t * e + q * g).mod(m2)
    val hs = (h + r).mod(m2)
    val bb = (s * gs + t * hs - ZPoly.one).mod(m2)
    val (c, d) = divRemMonic(mulM(s, bb, m2), hs, m2)
    val ss = (s - d).mod(m2)
    val ts = (t - t * bb - c * gs).mod(m2)
    return listOf(gs, hs, ss, ts)
}

/** Zassenhaus recombination over subsets of increasing size, with constant-term and degree-set filters. */
private fun recombine(f0: ZPoly, lifted: List<ZPoly>, M: BI, allowed: BitSet): List<ZPoly> {
    var f = f0
    val out = ArrayList<ZPoly>()
    var T = lifted.toMutableList()
    var s = 1
    while (2 * s <= T.size) {
        var found = false
        val idx = IntArray(s) { it }
        loop@ while (true) {
            val degSum = idx.sumOf { T[it].deg }
            if (allowed.get(degSum) || degSum == 0) {
                Stats.subsetsTried++
                val b = f.lc
                // constant-term test first (cheap): b * prod u_i(0) must divide b * f(0)
                var c0 = b.mod(M)
                for (i in idx) c0 = (c0 * T[i][0]).mod(M)
                if (c0 > M.shiftRight(1)) c0 -= M
                val ok0 = c0.signum() != 0 && (b * f[0]).mod(c0.abs()).signum() == 0
                if (ok0) {
                    var g = ZPoly.of(listOf(b))
                    for (i in idx) g = mulM(g, T[i], M)
                    val gp = g.symmetricMod(M).primitive()
                    val q = f.divExact(gp)
                    if (q != null) {
                        out.add(gp)
                        f = q
                        val sel = idx.toSet()
                        T = T.filterIndexed { i, _ -> i !in sel }.toMutableList()
                        found = true
                        break@loop
                    }
                }
            }
            // next combination
            var k = s - 1
            while (k >= 0 && idx[k] == T.size - s + k) k--
            if (k < 0) break
            idx[k]++
            for (j in k + 1 until s) idx[j] = idx[j - 1] + 1
        }
        if (!found) s++
    }
    if (f.deg > 0) out.add(f.primitive())
    return out
}

private val phiCache = HashMap<Int, ZPoly>()

/** The d-th cyclotomic polynomial: (x^d - 1) / prod over proper divisors e of Phi_e. */
fun cyclotomic(d: Int): ZPoly = phiCache.getOrPut(d) {
    var q = ZPoly.monomial(ONE, d) - ZPoly.one
    for (e in 1 until d) if (d % e == 0) q = q.divExact(cyclotomic(e))!!
    q
}

/** x^n - 1 = prod_{d | n} Phi_d and x^n + 1 = prod_{d | 2n, d not | n} Phi_d (each Phi_d irreducible). */
private fun cyclotomicSplit(f: ZPoly): List<ZPoly>? {
    val n = f.deg
    if (n < 2 || f.lc != ONE || f.c.count { it.signum() != 0 } != 2 || f[0].abs() != ONE || n > 5000) return null
    val ds = if (f[0] == ONE.negate()) (1..n).filter { n % it == 0 } else (1..2 * n).filter { (2 * n) % it == 0 && n % it != 0 }
    return ds.map { cyclotomic(it) }
}
