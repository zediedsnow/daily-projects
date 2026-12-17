// Polynomials over the prime field F_p (p < 2^31), dense LongArray low -> high.
// Includes distinct-degree and Cantor-Zassenhaus equal-degree factorization.
package argand

import java.math.BigInteger
import java.util.Random

class Fp(val p: Long) {
    private val P: BigInteger = BigInteger.valueOf(p)

    fun norm(a: LongArray): LongArray {
        var n = a.size
        while (n > 0 && a[n - 1] == 0L) n--
        return if (n == a.size) a else a.copyOf(n)
    }

    fun from(z: ZPoly): LongArray = norm(LongArray(z.c.size) { z.c[it].mod(P).toLong() })
    fun toZ(a: LongArray): ZPoly = ZPoly.of(a.map { BigInteger.valueOf(it) })

    fun inv(a: Long): Long = BigInteger.valueOf(a).modInverse(P).toLong()
    fun md(a: Long): Long { val r = a % p; return if (r < 0) r + p else r }

    fun add(a: LongArray, b: LongArray): LongArray =
        norm(LongArray(maxOf(a.size, b.size)) { md((if (it < a.size) a[it] else 0) + (if (it < b.size) b[it] else 0)) })
    fun sub(a: LongArray, b: LongArray): LongArray =
        norm(LongArray(maxOf(a.size, b.size)) { md((if (it < a.size) a[it] else 0) - (if (it < b.size) b[it] else 0)) })
    fun scale(a: LongArray, k: Long): LongArray = norm(LongArray(a.size) { a[it] * k % p })

    fun mul(a: LongArray, b: LongArray): LongArray {
        if (a.isEmpty() || b.isEmpty()) return LongArray(0)
        val r = LongArray(a.size + b.size - 1)
        // accumulate with delayed reduction: each product < 2^62, so reduce after every add
        for (i in a.indices) {
            val x = a[i]; if (x == 0L) continue
            for (j in b.indices) { r[i + j] = (r[i + j] + x * b[j]) % p }
        }
        return norm(r)
    }

    /** Returns (quotient, remainder). */
    fun divRem(a: LongArray, b: LongArray): Pair<LongArray, LongArray> {
        require(b.isNotEmpty())
        if (a.size < b.size) return Pair(LongArray(0), a)
        val r = a.copyOf()
        val db = b.size - 1
        val il = inv(b[db])
        val q = LongArray(a.size - db)
        for (i in q.indices.reversed()) {
            val t = r[i + db] * il % p
            q[i] = t
            if (t == 0L) continue
            for (j in 0..db) r[i + j] = md(r[i + j] - t * b[j] % p)
        }
        return Pair(norm(q), norm(r.copyOf(db)))
    }
    fun rem(a: LongArray, b: LongArray): LongArray = divRem(a, b).second

    fun monic(a: LongArray): LongArray = if (a.isEmpty() || a.last() == 1L) a else scale(a, inv(a.last()))

    fun gcd(a0: LongArray, b0: LongArray): LongArray {
        var a = a0; var b = b0
        while (b.isNotEmpty()) { val r = rem(a, b); a = b; b = r }
        return monic(a)
    }

    /** Extended Euclid: returns (s, t) with s*a + t*b = 1 (a, b coprime), deg s < deg b, deg t < deg a. */
    fun xgcd(a: LongArray, b: LongArray): Pair<LongArray, LongArray> {
        var r0 = a; var r1 = b
        var s0 = longArrayOf(1); var s1 = LongArray(0)
        var t0 = LongArray(0); var t1 = longArrayOf(1)
        while (r1.isNotEmpty()) {
            val (q, r) = divRem(r0, r1)
            r0 = r1; r1 = r
            val s2 = sub(s0, mul(q, s1)); s0 = s1; s1 = s2
            val t2 = sub(t0, mul(q, t1)); t0 = t1; t1 = t2
        }
        require(r0.size == 1) { "not coprime" }
        val k = inv(r0[0])
        return Pair(scale(s0, k), scale(t0, k))
    }

    fun mulMod(a: LongArray, b: LongArray, f: LongArray): LongArray = rem(mul(a, b), f)

    fun powMod(base: LongArray, e: BigInteger, f: LongArray): LongArray {
        var r = longArrayOf(1); var b = rem(base, f)
        for (i in e.bitLength() - 1 downTo 0) {
            r = mulMod(r, r, f)
            if (e.testBit(i)) r = mulMod(r, b, f)
        }
        return r
    }

    fun derivative(a: LongArray): LongArray = norm(LongArray(maxOf(0, a.size - 1)) { (it + 1).toLong() % p * a[it + 1] % p })

    fun isSquarefree(a: LongArray): Boolean = gcd(a, derivative(a)).size == 1

    /** Distinct-degree factorization of a monic squarefree f: list of (product of all degree-d irreducibles, d). */
    fun ddf(f0: LongArray): List<Pair<LongArray, Int>> {
        val out = ArrayList<Pair<LongArray, Int>>()
        var f = f0
        val x = longArrayOf(0, 1)
        var h = x
        var d = 0
        while (f.size - 1 >= 2 * (d + 1)) {
            d++
            h = powMod(h, P, f)
            val g = gcd(f, sub(h, x))
            if (g.size > 1) {
                out.add(Pair(g, d))
                f = divRem(f, g).first
                h = rem(h, f)
            }
        }
        if (f.size > 1) out.add(Pair(monic(f), f.size - 1))
        return out
    }

    /** Cantor-Zassenhaus equal-degree splitting of g (product of distinct monic irreducibles of degree d). */
    fun edf(g: LongArray, d: Int, rnd: Random): List<LongArray> {
        val n = g.size - 1
        if (n == d) return listOf(monic(g))
        val e = P.pow(d).subtract(BigInteger.ONE).shiftRight(1)
        while (true) {
            val a = norm(LongArray(n) { (rnd.nextLong() and Long.MAX_VALUE) % p })
            if (a.size <= 1) continue
            var b = gcd(g, a)
            if (b.size == 1) {
                val w = sub(powMod(a, e, g), longArrayOf(1))
                b = gcd(g, w)
            }
            if (b.size > 1 && b.size < g.size) {
                return edf(b, d, rnd) + edf(divRem(g, b).first, d, rnd)
            }
        }
    }

    /** Full factorization of a monic squarefree polynomial into monic irreducibles. */
    fun factorSquarefree(f: LongArray, rnd: Random): List<LongArray> =
        ddf(f).flatMap { (g, d) -> edf(g, d, rnd) }
}
