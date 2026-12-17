// Rationals, monomials, monomial orders, sparse multivariate polynomials over Q, and an expression parser.
package argand

import java.math.BigInteger

class Q private constructor(val n: BI, val d: BI) : Comparable<Q> {
    companion object {
        fun of(n: BI, d: BI = ONE): Q {
            require(d.signum() != 0)
            var g = n.gcd(d); if (d.signum() < 0) g = g.negate()
            return if (g == ONE) Q(n, d) else Q(n / g, d / g)
        }
        fun of(n: Long) = Q(BigInteger.valueOf(n), ONE)
        val zero = Q(ZERO, ONE)
        val one = Q(ONE, ONE)
    }
    val isZero get() = n.signum() == 0
    operator fun plus(o: Q) = of(n * o.d + o.n * d, d * o.d)
    operator fun minus(o: Q) = of(n * o.d - o.n * d, d * o.d)
    operator fun times(o: Q) = of(n * o.n, d * o.d)
    operator fun div(o: Q) = of(n * o.d, d * o.n)
    operator fun unaryMinus() = Q(n.negate(), d)
    override fun compareTo(other: Q) = (n * other.d).compareTo(other.n * d)
    override fun equals(other: Any?) = other is Q && n == other.n && d == other.d
    override fun hashCode() = n.hashCode() * 31 + d.hashCode()
    override fun toString() = if (d == ONE) n.toString() else "$n/$d"
}

class Mono(val e: IntArray) {
    val deg: Int = e.sum()
    private val h = e.contentHashCode()
    override fun equals(other: Any?) = other is Mono && e.contentEquals(other.e)
    override fun hashCode() = h
    operator fun times(o: Mono) = Mono(IntArray(e.size) { e[it] + o.e[it] })
    fun divides(o: Mono): Boolean { for (i in e.indices) if (e[i] > o.e[i]) return false; return true }
    operator fun div(o: Mono) = Mono(IntArray(e.size) { e[it] - o.e[it] })
    fun lcm(o: Mono) = Mono(IntArray(e.size) { maxOf(e[it], o.e[it]) })
    fun coprime(o: Mono): Boolean { for (i in e.indices) if (e[i] > 0 && o.e[i] > 0) return false; return true }
    fun show(vars: List<String>): String =
        e.indices.filter { e[it] > 0 }.joinToString("*") { if (e[it] == 1) vars[it] else "${vars[it]}^${e[it]}" }
}

enum class Order : Comparator<Mono> {
    LEX {
        override fun compare(a: Mono, b: Mono): Int {
            for (i in a.e.indices) if (a.e[i] != b.e[i]) return a.e[i].compareTo(b.e[i])
            return 0
        }
    },
    GRLEX {
        override fun compare(a: Mono, b: Mono): Int = if (a.deg != b.deg) a.deg.compareTo(b.deg) else LEX.compare(a, b)
    },
    GREVLEX {
        override fun compare(a: Mono, b: Mono): Int {
            if (a.deg != b.deg) return a.deg.compareTo(b.deg)
            for (i in a.e.indices.reversed()) if (a.e[i] != b.e[i]) return b.e[i].compareTo(a.e[i])
            return 0
        }
    };
    companion object { fun parse(s: String) = valueOf(s.uppercase()) }
}

/** Sparse polynomial over Q in a fixed number of variables. */
class MPoly(val nv: Int, val t: Map<Mono, Q>) {
    companion object {
        fun const(nv: Int, c: Q) = MPoly(nv, if (c.isZero) emptyMap() else mapOf(Mono(IntArray(nv)) to c))
        fun variable(nv: Int, i: Int) = MPoly(nv, mapOf(Mono(IntArray(nv) { if (it == i) 1 else 0 }) to Q.one))
    }
    operator fun plus(o: MPoly): MPoly {
        val r = HashMap(t)
        for ((m, c) in o.t) { val s = (r[m] ?: Q.zero) + c; if (s.isZero) r.remove(m) else r[m] = s }
        return MPoly(nv, r)
    }
    operator fun unaryMinus() = MPoly(nv, t.mapValues { -it.value })
    operator fun minus(o: MPoly) = this + (-o)
    operator fun times(o: MPoly): MPoly {
        val r = HashMap<Mono, Q>()
        for ((m1, c1) in t) for ((m2, c2) in o.t) {
            val m = m1 * m2; val s = (r[m] ?: Q.zero) + c1 * c2
            if (s.isZero) r.remove(m) else r[m] = s
        }
        return MPoly(nv, r)
    }
    fun pow(k: Int): MPoly { var r = const(nv, Q.one); repeat(k) { r *= this }; return r }
    val isZero get() = t.isEmpty()
    fun isConstant() = t.keys.all { it.deg == 0 }
    fun usedVars(): Set<Int> = t.keys.flatMap { m -> m.e.indices.filter { m.e[it] > 0 } }.toSet()

    fun show(vars: List<String>, order: Order = Order.GREVLEX): String {
        if (t.isEmpty()) return "0"
        val sb = StringBuilder()
        for ((m, c) in t.entries.sortedWith { a, b -> order.compare(b.key, a.key) }) {
            val neg = c.n.signum() < 0; val a = if (neg) -c else c
            if (sb.isEmpty()) { if (neg) sb.append("-") } else sb.append(if (neg) " - " else " + ")
            val ms = m.show(vars)
            if (ms.isEmpty()) sb.append(a) else { if (a != Q.one) sb.append(a).append("*"); sb.append(ms) }
        }
        return sb.toString()
    }
}

/** Recursive-descent parser: + - * / ^ (or **), parentheses, integers, decimals-free rationals, implicit 2x. */
class Parser(private val s: String, private val vars: MutableList<String>, private val fixedVars: Boolean) {
    private var i = 0

    // Parse into an AST first so the variable count is known before building polynomials.
    private sealed class Ast {
        class Num(val v: BI) : Ast()
        class Var(val name: String) : Ast()
        class Bin(val op: Char, val a: Ast, val b: Ast) : Ast()
        class Neg(val a: Ast) : Ast()
        class Pow(val a: Ast, val k: Int) : Ast()
    }

    private fun ws() { while (i < s.length && s[i].isWhitespace()) i++ }
    private fun peek(): Char? { ws(); return if (i < s.length) s[i] else null }
    private fun err(msg: String): Nothing = throw IllegalArgumentException("parse error at ${i}: $msg in \"$s\"")

    private fun expr(): Ast {
        var a = term()
        while (true) {
            when (peek()) { '+' -> { i++; a = Ast.Bin('+', a, term()) }; '-' -> { i++; a = Ast.Bin('-', a, term()) }; else -> return a }
        }
    }
    private fun term(): Ast {
        var a = unary()
        while (true) {
            val c = peek()
            if (c == '*' && !(i + 1 < s.length && s[i + 1] == '*')) { i++; a = Ast.Bin('*', a, unary()) }
            else if (c == '/') { i++; a = Ast.Bin('/', a, unary()) }
            else if (c != null && (c.isLetter() || c == '(')) a = Ast.Bin('*', a, power()) // implicit
            else return a
        }
    }
    private fun unary(): Ast = when (peek()) { '-' -> { i++; Ast.Neg(unary()) }; '+' -> { i++; unary() }; else -> power() }
    private fun power(): Ast {
        val a = atom()
        ws()
        if (i < s.length && (s[i] == '^' || s.startsWith("**", i))) {
            i += if (s[i] == '^') 1 else 2
            ws(); val st = i
            while (i < s.length && s[i].isDigit()) i++
            if (st == i) err("expected integer exponent")
            return Ast.Pow(a, s.substring(st, i).toInt())
        }
        return a
    }
    private fun atom(): Ast {
        val c = peek() ?: err("unexpected end")
        if (c == '(') { i++; val e = expr(); if (peek() != ')') err("expected )"); i++; return e }
        if (c.isDigit()) { val st = i; while (i < s.length && s[i].isDigit()) i++; return Ast.Num(BI(s.substring(st, i))) }
        if (c.isLetter() || c == '_') {
            val st = i; while (i < s.length && (s[i].isLetterOrDigit() || s[i] == '_')) i++
            val name = s.substring(st, i)
            if (name !in vars) { if (fixedVars) err("unknown variable $name"); vars.add(name) }
            return Ast.Var(name)
        }
        err("unexpected '$c'")
    }

    private fun build(a: Ast, nv: Int): MPoly = when (a) {
        is Ast.Num -> MPoly.const(nv, Q.of(a.v))
        is Ast.Var -> MPoly.variable(nv, vars.indexOf(a.name))
        is Ast.Neg -> -build(a.a, nv)
        is Ast.Pow -> build(a.a, nv).pow(a.k)
        is Ast.Bin -> {
            val x = build(a.a, nv); val y = build(a.b, nv)
            when (a.op) {
                '+' -> x + y; '-' -> x - y; '*' -> x * y
                else -> { if (!y.isConstant() || y.isZero) err("division only by nonzero constants"); x * MPoly.const(nv, Q.one / y.t.values.first()) }
            }
        }
    }

    fun parseAst(): Any { val e = expr(); if (peek() != null) err("trailing input"); return e }
    fun buildPoly(ast: Any, nv: Int): MPoly = build(ast as Ast, nv)
}

/** Parse several expressions sharing one variable list. */
fun parsePolys(exprs: List<String>, givenVars: List<String>? = null): Pair<List<MPoly>, List<String>> {
    val vars = givenVars?.toMutableList() ?: mutableListOf()
    val parsers = exprs.map { Parser(it, vars, givenVars != null) }
    val asts = parsers.map { it.parseAst() }
    if (givenVars == null) vars.sort()
    val nv = maxOf(vars.size, 1)
    if (vars.isEmpty()) vars.add("x")
    return Pair(parsers.indices.map { parsers[it].buildPoly(asts[it], nv) }, vars)
}

/** Convert a polynomial in <= 1 variable to (rational content, primitive integer polynomial). */
fun toUnivariate(p: MPoly): Pair<Q, ZPoly> {
    require(p.usedVars().size <= 1) { "expected a univariate polynomial" }
    val v = p.usedVars().firstOrNull() ?: 0
    var l = ONE
    for (c in p.t.values) l = l / l.gcd(c.d) * c.d
    val deg = p.t.keys.maxOfOrNull { it.e[v] } ?: 0
    val arr = Array(deg + 1) { ZERO }
    for ((m, c) in p.t) arr[m.e[v]] = c.n * (l / c.d)
    val z = ZPoly.raw(arr)
    return Pair(Q.of(ONE, l), z)
}
