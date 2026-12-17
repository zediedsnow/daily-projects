// Dense univariate polynomials over Z (and over Z/mZ for big m), coefficients low -> high.
package argand

import java.math.BigInteger

typealias BI = BigInteger

val ZERO: BI = BigInteger.ZERO
val ONE: BI = BigInteger.ONE
val TWO: BI = BigInteger.TWO

class ZPoly private constructor(val c: Array<BI>) {
    companion object {
        fun of(coeffs: List<BI>): ZPoly = ZPoly(trim(coeffs.toTypedArray()))
        fun of(vararg coeffs: Long): ZPoly = of(coeffs.map { BI.valueOf(it) })
        fun raw(a: Array<BI>): ZPoly = ZPoly(trim(a))
        val zero = ZPoly(arrayOf())
        val one = ZPoly(arrayOf(ONE))
        val x = ZPoly(arrayOf(ZERO, ONE))
        fun monomial(coef: BI, deg: Int): ZPoly = raw(Array(deg + 1) { if (it == deg) coef else ZERO })
        private fun trim(a: Array<BI>): Array<BI> {
            var n = a.size
            while (n > 0 && a[n - 1].signum() == 0) n--
            return if (n == a.size) a else a.copyOf(n).requireNoNulls()
        }
    }

    val deg: Int get() = c.size - 1
    val isZero: Boolean get() = c.isEmpty()
    val lc: BI get() = if (c.isEmpty()) ZERO else c[c.size - 1]
    operator fun get(i: Int): BI = if (i in c.indices) c[i] else ZERO

    operator fun plus(o: ZPoly): ZPoly = raw(Array(maxOf(c.size, o.c.size)) { this[it] + o[it] })
    operator fun minus(o: ZPoly): ZPoly = raw(Array(maxOf(c.size, o.c.size)) { this[it] - o[it] })
    operator fun unaryMinus(): ZPoly = ZPoly(Array(c.size) { c[it].negate() })
    fun times(k: BI): ZPoly = if (k.signum() == 0) zero else ZPoly(Array(c.size) { c[it] * k })
    operator fun times(o: ZPoly): ZPoly {
        if (isZero || o.isZero) return zero
        if (minOf(c.size, o.c.size) > 48) return karatsuba(this, o)
        val r = Array(c.size + o.c.size - 1) { ZERO }
        for (i in c.indices) {
            val a = c[i]; if (a.signum() == 0) continue
            for (j in o.c.indices) r[i + j] = r[i + j] + a * o.c[j]
        }
        return raw(r)
    }

    fun shift(k: Int): ZPoly = if (isZero) zero else ZPoly(Array(c.size + k) { if (it < k) ZERO else c[it - k] })
    fun slice(from: Int, to: Int): ZPoly = raw(Array(maxOf(0, minOf(to, c.size) - from)) { c[from + it] })

    fun pow(e: Int): ZPoly {
        var r = one; var b = this; var k = e
        while (k > 0) { if (k and 1 == 1) r *= b; k = k shr 1; if (k > 0) b *= b }
        return r
    }

    fun derivative(): ZPoly = raw(Array(maxOf(0, c.size - 1)) { c[it + 1] * BI.valueOf((it + 1).toLong()) })

    fun content(): BI { var g = ZERO; for (a in c) { g = g.gcd(a); if (g == ONE) break }; return g }

    /** Primitive part with positive leading coefficient. */
    fun primitive(): ZPoly {
        if (isZero) return zero
        var g = content(); if (lc.signum() < 0) g = g.negate()
        return if (g == ONE) this else ZPoly(Array(c.size) { c[it] / g })
    }

    fun divExactScalar(k: BI): ZPoly = ZPoly(Array(c.size) { c[it] / k })

    /** Evaluate at an integer. */
    fun eval(x: BI): BI { var r = ZERO; for (i in c.indices.reversed()) r = r * x + c[i]; return r }

    /** Exact division over Z; returns null if o does not divide this in Z[x]. */
    fun divExact(o: ZPoly): ZPoly? {
        require(!o.isZero)
        if (isZero) return zero
        if (deg < o.deg) return null
        val r = c.copyOf()
        val q = Array(deg - o.deg + 1) { ZERO }
        val l = o.lc
        for (i in q.indices.reversed()) {
            val top = r[i + o.deg]
            if (top.signum() == 0) continue
            val qr = top.divideAndRemainder(l)
            if (qr[1].signum() != 0) return null
            q[i] = qr[0]
            for (j in o.c.indices) r[i + j] = r[i + j] - qr[0] * o.c[j]
        }
        for (i in 0 until o.deg) if (r[i].signum() != 0) return null
        return raw(q)
    }

    /** Pseudo-remainder: lc(o)^(deg-deg o+1) * this mod o. */
    fun prem(o: ZPoly): ZPoly {
        var r = this
        val d = o.deg; val l = o.lc
        while (!r.isZero && r.deg >= d) {
            val t = r.lc; val s = r.deg - d
            r = r.times(l) - o.times(t).shift(s)
        }
        return r
    }

    /** Taylor shift: p(x + 1). */
    fun shift1(): ZPoly {
        val a = c.copyOf()
        val n = a.size
        for (i in 0 until n) for (j in n - 2 downTo i) a[j] = a[j] + a[j + 1]
        return raw(a)
    }

    fun reverse(): ZPoly = raw(Array(c.size) { c[c.size - 1 - it] })
    fun norm1(): BI = c.fold(ZERO) { s, a -> s + a.abs() }
    fun norm2Sq(): BI = c.fold(ZERO) { s, a -> s + a * a }
    fun maxNorm(): BI = c.fold(ZERO) { s, a -> s.max(a.abs()) }

    /** Reduce coefficients into the symmetric range (-m/2, m/2]. */
    fun symmetricMod(m: BI): ZPoly {
        val half = m.shiftRight(1)
        return raw(Array(c.size) { var v = c[it].mod(m); if (v > half) v -= m; v })
    }
    fun mod(m: BI): ZPoly = raw(Array(c.size) { c[it].mod(m) })

    override fun equals(other: Any?): Boolean = other is ZPoly && c.contentEquals(other.c)
    override fun hashCode(): Int = c.contentHashCode()

    fun toList(): List<BI> = c.toList()
    override fun toString(): String = show("x")

    fun show(v: String): String {
        if (isZero) return "0"
        val sb = StringBuilder()
        for (i in c.indices.reversed()) {
            val a = c[i]; if (a.signum() == 0) continue
            val neg = a.signum() < 0; val m = a.abs()
            if (sb.isEmpty()) { if (neg) sb.append("-") } else sb.append(if (neg) " - " else " + ")
            val mono = when (i) { 0 -> ""; 1 -> v; else -> "$v^$i" }
            if (mono.isEmpty()) sb.append(m) else { if (m != ONE) sb.append(m).append("*"); sb.append(mono) }
        }
        return sb.toString()
    }
}

private fun karatsuba(a: ZPoly, b: ZPoly): ZPoly {
    val n = maxOf(a.c.size, b.c.size); val h = n / 2
    val a0 = a.slice(0, h); val a1 = a.slice(h, n); val b0 = b.slice(0, h); val b1 = b.slice(h, n)
    val z0 = a0 * b0; val z2 = a1 * b1
    val z1 = (a0 + a1) * (b0 + b1) - z0 - z2
    return z0 + z1.shift(h) + z2.shift(2 * h)
}

/** GCD in Z[x] via the primitive PRS; result primitive with positive lc (or zero). */
fun zgcd(a0: ZPoly, b0: ZPoly): ZPoly {
    if (a0.isZero) return b0.primitive()
    if (b0.isZero) return a0.primitive()
    var a = a0.primitive(); var b = b0.primitive()
    if (a.deg < b.deg) { val t = a; a = b; b = t }
    // quick modular test: a constant gcd mod a good prime proves the gcd over Z is 1.
    if (coprimeModular(a, b)) return ZPoly.one
    while (!b.isZero) {
        val r = a.prem(b)
        a = b; b = if (r.isZero) r else r.primitive()
    }
    return a.primitive()
}

/** Sufficient test for coprimality: gcd mod p has degree 0 for a prime not dividing both lcs. */
private fun coprimeModular(a: ZPoly, b: ZPoly): Boolean {
    for (p in longArrayOf(2147483629L, 2147483587L)) {
        val P = BI.valueOf(p)
        if (a.lc.mod(P).signum() == 0 || b.lc.mod(P).signum() == 0) continue
        val g = Fp(p).gcd(Fp(p).from(a), Fp(p).from(b))
        return g.size == 1
    }
    return false
}
