package argand

import kotlin.system.exitProcess
import kotlin.system.measureNanoTime

private fun usage(): Nothing {
    System.err.println(
        """
        argand - exact polynomial algebra

          argand factor  "<poly in one variable>"          factor over Q (irreducible factors in Z[x])
          argand roots   "<poly>" [digits]                  isolate + refine all real roots (default 30 digits)
          argand groebner [--order lex|grlex|grevlex] [--vars x,y,z] "<p1>" "<p2>" ...
                                                            reduced Groebner basis over Q
          argand eliminate [--vars x,y,z] "<p1>" "<p2>" ...  lex basis; factor the eliminant in the last
                                                            variable and list its real roots
          argand batch                                      machine protocol on stdin (used by the tests)
        """.trimIndent()
    ); exitProcess(2)
}

private fun showFactor(z: ZPoly, v: String, e: Int): String {
    val s = z.show(v)
    val body = if (z.c.count { it.signum() != 0 } > 1) "($s)" else s
    return if (e == 1) body else "$body^$e"
}

fun factorExpr(expr: String): Triple<Q, List<Pair<ZPoly, Int>>, String> {
    val (ps, vars) = parsePolys(listOf(expr))
    val p = ps[0]
    require(!p.isZero) { "cannot factor 0" }
    val v = vars[p.usedVars().firstOrNull() ?: 0]
    val (scale, z) = toUnivariate(p)
    val f = factor(z)
    return Triple(scale * Q.of(f.content), f.factors, v)
}

private fun cmdFactor(args: List<String>) {
    if (args.size != 1) usage()
    var res: Triple<Q, List<Pair<ZPoly, Int>>, String>? = null
    Stats.reset()
    val ns = measureNanoTime { res = factorExpr(args[0]) }
    val (c, fs, v) = res!!
    val parts = ArrayList<String>()
    if (c != Q.one || fs.isEmpty()) parts.add(if (c.n.signum() < 0 || c.d != ONE) "($c)" else c.toString())
    fs.forEach { (z, e) -> parts.add(showFactor(z, v, e)) }
    println(parts.joinToString(" * "))
    val how = buildList {
        if (Stats.chosenPrime != 0L) add("Zassenhaus mod p=${Stats.chosenPrime}: ${Stats.modFactors} modular factors, ${Stats.lifts} Hensel steps, ${Stats.subsetsTried} subsets tried")
        if (Stats.degreePruned > 0) add("${Stats.degreePruned} factor(s) proved irreducible by degree-set intersection")
        if (Stats.cyclotomic > 0) add("cyclotomic split")
        if (Stats.primesTried > 0) add("${Stats.primesTried} primes screened")
    }
    System.err.println("  ${fs.size} irreducible factor(s) in ${"%.1f".format(ns / 1e6)} ms" + (if (how.isEmpty()) "" else "; " + how.joinToString("; ")))
}

private fun cmdRoots(args: List<String>) {
    if (args.isEmpty() || args.size > 2) usage()
    val digits = args.getOrNull(1)?.toInt() ?: 30
    val (ps, _) = parsePolys(listOf(args[0]))
    val (_, z) = toUnivariate(ps[0])
    val roots = realRoots(z)
    val bits = (digits * 3.33).toInt() + 8
    for (r in roots) {
        val iso = if (r.exact) "exact" else "(${r.lo}, ${r.hi})"
        refine(r, bits)
        println("${formatRoot(r, digits).padStart(digits + 8)}   mult ${r.mult}   isolated in $iso")
    }
    System.err.println("  ${roots.size} distinct real root(s) of a degree-${z.deg} polynomial")
}

private fun parseOpts(args: List<String>): Triple<Order, List<String>?, List<String>> {
    var order = Order.GREVLEX; var vars: List<String>? = null
    val rest = ArrayList<String>()
    var i = 0
    while (i < args.size) {
        when (args[i]) {
            "--order" -> { order = Order.parse(args[i + 1]); i += 2 }
            "--vars" -> { vars = args[i + 1].split(",").map { it.trim() }; i += 2 }
            else -> { rest.add(args[i]); i++ }
        }
    }
    return Triple(order, vars, rest)
}

private fun cmdGroebner(args: List<String>) {
    val (order, given, exprs) = parseOpts(args)
    if (exprs.isEmpty()) usage()
    val (ps, vars) = parsePolys(exprs, given)
    var out: Pair<List<MPoly>, GroebnerStats>? = null
    val ns = measureNanoTime { out = groebner(ps, order) }
    val (gb, st) = out!!
    gb.forEach { println(it.show(vars, order)) }
    System.err.println("  ${gb.size} polynomials ($order, vars ${vars.joinToString(",")}); ${st.pairs} S-pairs reduced, " +
        "${st.zeroReductions} to zero, ${st.gmPruned} pruned by Gebauer-Moeller, ${"%.1f".format(ns / 1e6)} ms")
}

private fun cmdEliminate(args: List<String>) {
    val (_, given, exprs) = parseOpts(args)
    val (ps, vars) = parsePolys(exprs, given)
    val (gb, _) = groebner(ps, Order.LEX)
    println("lex Groebner basis (${vars.joinToString(" > ")}):")
    gb.forEach { println("  " + it.show(vars, Order.LEX)) }
    val last = vars.size - 1
    val elim = gb.firstOrNull { p -> p.usedVars().all { it == last } && !p.isConstant() }
    if (elim == null) { println("no univariate eliminant in ${vars[last]} (ideal not zero-dimensional or inconsistent)"); return }
    val (_, z) = toUnivariate(elim)
    val f = factor(z)
    println("eliminant in ${vars[last]} factors as:")
    f.factors.forEach { (g, e) -> println("  " + showFactor(g, vars[last], e)) }
    val roots = realRoots(z)
    println("real values of ${vars[last]}:")
    for (r in roots) { refine(r, 110); println("  " + formatRoot(r, 30)) }
}

/** One request per line; one response line each. */
private fun cmdBatch() {
    val out = System.out.bufferedWriter()
    while (true) {
        val line = readLine() ?: break
        if (line.isBlank()) continue
        val f = line.split('\t')
        val resp = try {
            when (f[0]) {
                "F" -> {
                    val (c, fs, _) = factorExpr(f[1])
                    (listOf(c.toString()) + fs.map { (z, e) -> z.toList().joinToString(",") + "^" + e }).joinToString("|")
                }
                "R" -> {
                    val digits = f[1].toInt()
                    val (ps, _) = parsePolys(listOf(f[2]))
                    val roots = realRoots(toUnivariate(ps[0]).second)
                    roots.forEach { refine(it, (digits * 3.33).toInt() + 8) }
                    (listOf(roots.size.toString()) + roots.map { formatRoot(it, digits) + ":" + it.mult }).joinToString("|")
                }
                "G" -> {
                    val vars = f[2].split(",")
                    val (ps, _) = parsePolys(f[3].split(";"), vars)
                    val (gb, _) = groebner(ps, Order.parse(f[1]))
                    gb.joinToString(";") { it.show(vars, Order.parse(f[1])) }
                }
                else -> "ERR unknown command"
            }
        } catch (e: Throwable) { "ERR ${e.javaClass.simpleName}: ${e.message}" }
        out.write(resp); out.newLine(); out.flush()
    }
}

fun main(argv: Array<String>) {
    if (argv.isEmpty()) usage()
    val rest = argv.drop(1)
    try {
        when (argv[0]) {
            "factor" -> cmdFactor(rest)
            "roots" -> cmdRoots(rest)
            "groebner" -> cmdGroebner(rest)
            "eliminate" -> cmdEliminate(rest)
            "batch" -> cmdBatch()
            else -> usage()
        }
    } catch (e: IllegalArgumentException) { System.err.println("error: ${e.message}"); exitProcess(1) }
}
