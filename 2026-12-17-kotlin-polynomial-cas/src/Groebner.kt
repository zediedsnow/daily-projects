// Reduced Groebner bases over Q: fraction-free (primitive integer) reduction, Buchberger's algorithm
// with the Gebauer-Moeller pair criteria and the normal selection strategy, then interreduction.
package argand

import java.util.TreeMap

/** Polynomial with integer coefficients, terms sorted by a monomial order, descending. */
class GPoly(val m: Array<Mono>, val c: Array<BI>) {
    val lt get() = m[0]
    val lc get() = c[0]
    val isZero get() = m.isEmpty()
    val size get() = m.size
}

class GroebnerStats { var pairs = 0; var zeroReductions = 0; var gmPruned = 0; var reductionSteps = 0L; var basisMax = 0 }

class Groebner(val nv: Int, val order: Order) {
    val stats = GroebnerStats()
    private val desc = Comparator<Mono> { a, b -> order.compare(b, a) }

    fun fromMPoly(p: MPoly): GPoly {
        var l = ONE
        for (q in p.t.values) l = l / l.gcd(q.d) * q.d
        val entries = p.t.entries.sortedWith { a, b -> desc.compare(a.key, b.key) }
        return primitive(GPoly(entries.map { it.key }.toTypedArray(), entries.map { it.value.n * (l / it.value.d) }.toTypedArray()))
    }

    fun primitive(p: GPoly): GPoly {
        if (p.isZero) return p
        var g = ZERO
        for (x in p.c) { g = g.gcd(x); if (g == ONE) break }
        if (p.lc.signum() < 0) g = g.negate()
        return if (g == ONE) p else GPoly(p.m, Array(p.size) { p.c[it] / g })
    }

    /** Full fraction-free reduction of p by the basis polys (result primitive, positive lc). */
    fun reduce(p: GPoly, basis: List<GPoly>): GPoly {
        if (p.isZero) return p
        val todo = TreeMap<Mono, BI>(desc)
        for (i in 0 until p.size) todo[p.m[i]] = p.c[i]
        val doneM = ArrayList<Mono>(); val doneC = ArrayList<BI>()
        var steps = 0
        while (todo.isNotEmpty()) {
            val e = todo.firstEntry()
            val mon = e.key; val a = e.value
            var red: GPoly? = null
            for (g in basis) if (g.lt.divides(mon)) { if (red == null || g.size < red.size) red = g }
            if (red == null) { doneM.add(mon); doneC.add(a); todo.remove(mon); continue }
            stats.reductionSteps++
            val l = red.lc
            val gg = a.gcd(l)
            var mul = l / gg; var fac = a / gg
            if (mul.signum() < 0) { mul = mul.negate(); fac = fac.negate() }
            if (mul != ONE) {
                for (en in todo.entries) en.setValue(en.value * mul)
                for (i in doneC.indices) doneC[i] = doneC[i] * mul
            }
            val shift = mon / red.lt
            todo.remove(mon)
            for (i in 1 until red.size) {
                val mm = red.m[i] * shift
                val v = (todo[mm] ?: ZERO) - fac * red.c[i]
                if (v.signum() == 0) todo.remove(mm) else todo[mm] = v
            }
            if (++steps % 8 == 0) { // keep coefficients small
                var g = ZERO
                for (x in doneC) { g = g.gcd(x); if (g == ONE) break }
                if (g != ONE) for (x in todo.values) { g = g.gcd(x); if (g == ONE) break }
                if (g != ONE && g.signum() != 0) {
                    for (en in todo.entries) en.setValue(en.value / g)
                    for (i in doneC.indices) doneC[i] = doneC[i] / g
                }
            }
        }
        return primitive(GPoly(doneM.toTypedArray(), doneC.toTypedArray()))
    }

    private fun spoly(f: GPoly, g: GPoly): GPoly {
        val L = f.lt.lcm(g.lt)
        val sf = L / f.lt; val sg = L / g.lt
        val gc = f.lc.gcd(g.lc)
        val af = g.lc / gc; val ag = f.lc / gc
        val map = TreeMap<Mono, BI>(desc)
        for (i in 1 until f.size) map.merge(f.m[i] * sf, f.c[i] * af, BI::add)
        for (i in 1 until g.size) map.merge(g.m[i] * sg, (g.c[i] * ag).negate(), BI::add)
        val es = map.entries.filter { it.value.signum() != 0 }
        return GPoly(es.map { it.key }.toTypedArray(), es.map { it.value }.toTypedArray())
    }

    private data class Pair2(val i: Int, val j: Int, val lcm: Mono)

    fun basis(input: List<GPoly>): List<GPoly> {
        val all = ArrayList<GPoly>()
        val G = LinkedHashSet<Int>()
        var B = ArrayList<Pair2>()

        fun update(h: Int) {
            val hp = all[h]
            // C: new pairs (h, g)
            var C = G.map { Pair2(it, h, all[it].lt.lcm(hp.lt)) }.toMutableList()
            val D = ArrayList<Pair2>()
            while (C.isNotEmpty()) {
                val p = C.removeAt(C.size - 1)
                val g1 = all[p.i]
                if (g1.lt.coprime(hp.lt) || (C.none { it.lcm.divides(p.lcm) } && D.none { it.lcm.divides(p.lcm) })) D.add(p)
                else stats.gmPruned++
            }
            val E = D.filter { val ok = !all[it.i].lt.coprime(hp.lt); if (!ok) stats.gmPruned++; ok }
            val Bn = ArrayList<Pair2>()
            for (p in B) {
                val L = p.lcm
                if (hp.lt.divides(L) && all[p.i].lt.lcm(hp.lt) != L && all[p.j].lt.lcm(hp.lt) != L) { stats.gmPruned++; continue }
                Bn.add(p)
            }
            Bn.addAll(E)
            B = Bn
            G.removeIf { hp.lt.divides(all[it].lt) }
            G.add(h)
            stats.basisMax = maxOf(stats.basisMax, G.size)
        }

        for (f in input) {
            if (f.isZero) continue
            val r = reduce(f, G.map { all[it] })
            if (r.isZero) continue
            all.add(r); update(all.size - 1)
        }
        while (B.isNotEmpty()) {
            // normal strategy: smallest lcm first
            var bi = 0
            for (k in 1 until B.size) if (order.compare(B[k].lcm, B[bi].lcm) < 0) bi = k
            val p = B[bi]; B[bi] = B[B.size - 1]; B.removeAt(B.size - 1)
            stats.pairs++
            val h = reduce(spoly(all[p.i], all[p.j]), G.map { all[it] })
            if (h.isZero) { stats.zeroReductions++; continue }
            all.add(h); update(all.size - 1)
        }
        // minimal + reduced basis
        var gb = G.map { all[it] }
        gb = gb.filterIndexed { i, g -> gb.indices.none { j -> j != i && gb[j].lt.divides(g.lt) && (gb[j].lt != g.lt || j < i) } }
        val out = gb.indices.map { i -> reduce(gb[i], gb.filterIndexed { j, _ -> j != i }) }
        return out.sortedWith { a, b -> desc.compare(a.lt, b.lt) }
    }

    /** Monic rational form for printing. */
    fun toMPoly(p: GPoly): MPoly {
        val l = p.lc
        return MPoly(nv, (0 until p.size).associate { p.m[it] to Q.of(p.c[it], l) })
    }
}

fun groebner(polys: List<MPoly>, order: Order): Pair<List<MPoly>, GroebnerStats> {
    val nv = polys.first().nv
    val g = Groebner(nv, order)
    val gb = g.basis(polys.map { g.fromMPoly(it) })
    return Pair(gb.map { g.toMPoly(it) }, g.stats)
}
