package lathe

import scala.collection.mutable

/** A deterministic LR automaton with a lookahead set for every possible reduction.
  *
  * kernel(s)   - sorted kernel items of state s
  * kla(s)      - lookaheads of each kernel item (canonical LR(1) only, else null)
  * tSym/tTo    - outgoing transitions, sorted by symbol (terminals first)
  * reds(s)     - rules that can be reduced in s, ascending
  * la(s)(k)    - lookahead terminals for reds(s)(k) */
final class Automaton(
    val g: Grammar,
    val kind: String,
    val kernel: Array[Array[Int]],
    val kla: Array[Array[Bits]],
    val tSym: Array[Array[Int]],
    val tTo: Array[Array[Int]],
    val reds: Array[Array[Int]],
    val la: Array[Array[Bits]],
    val accessSym: Array[Int]
) {
  val nStates: Int = kernel.length

  def goto(s: Int, sym: Int): Int = {
    val a = tSym(s)
    var lo = 0; var hi = a.length - 1
    while (lo <= hi) {
      val m = (lo + hi) >>> 1
      if (a(m) == sym) return tTo(s)(m) else if (a(m) < sym) lo = m + 1 else hi = m - 1
    }
    -1
  }

  /** the state reached from 0 by `$accept: start • $end` then $end */
  lazy val acceptState: Int = goto(goto(0, g.start), 0)

  /** LR(0) core of each state (the kernel items), as a key */
  def coreKey(s: Int): String = kernel(s).mkString(",")

  /** a shortest sequence of symbols leading from state 0 to every state (BFS) */
  lazy val shortestPath: Array[List[Int]] = {
    val pred = Array.fill(nStates)(-1); val via = Array.fill(nStates)(-1)
    val seen = new Array[Boolean](nStates); seen(0) = true
    val q = mutable.Queue(0)
    while (q.nonEmpty) {
      val s = q.dequeue()
      for (k <- tSym(s).indices) { val t = tTo(s)(k); if (!seen(t)) { seen(t) = true; pred(t) = s; via(t) = tSym(s)(k); q += t } }
    }
    Array.tabulate(nStates) { s => var p = List.empty[Int]; var c = s; while (c != 0) { p = via(c) :: p; c = pred(c) }; p }
  }
}

object Automaton {
  private final class Key(val a: Array[Long]) {
    override def hashCode: Int = java.util.Arrays.hashCode(a)
    override def equals(o: Any): Boolean = o match { case k: Key => java.util.Arrays.equals(a, k.a); case _ => false }
  }

  /** nonterminals whose rules are predicted when B is after the dot (left corners of B, reflexive) */
  private def leftCorners(g: Grammar): Array[Array[Int]] = {
    Array.tabulate(g.nSym) { b =>
      if (g.isTerm(b)) Array.empty[Int]
      else {
        val seen = mutable.LinkedHashSet(b); val st = mutable.Stack(b)
        while (st.nonEmpty) {
          val x = st.pop()
          for (r <- g.rulesOf(x)) { val rhs = g.rules(r).rhs; if (rhs.nonEmpty && !g.isTerm(rhs(0)) && seen.add(rhs(0))) st.push(rhs(0)) }
        }
        seen.toArray.sorted
      }
    }
  }

  // ------------------------------------------------------------------ LR(0)

  final class LR0(val g: Grammar, val kernel: Array[Array[Int]], val closure: Array[Array[Int]],
                  val tSym: Array[Array[Int]], val tTo: Array[Array[Int]], val reds: Array[Array[Int]], val access: Array[Int])

  def lr0(g: Grammar): LR0 = {
    val lc = leftCorners(g)
    val kernels = mutable.ArrayBuffer[Array[Int]]()
    val closures = mutable.ArrayBuffer[Array[Int]]()
    val tS = mutable.ArrayBuffer[Array[Int]](); val tT = mutable.ArrayBuffer[Array[Int]]()
    val access = mutable.ArrayBuffer[Int]()
    val index = mutable.HashMap[Key, Int]()
    def state(k: Array[Int], sym: Int): Int = {
      val key = new Key(k.map(_.toLong))
      index.getOrElseUpdate(key, { kernels += k; access += sym; kernels.length - 1 })
    }
    state(Array(g.itemBase(0)), -1)
    val inClosure = new Bits(g.nItems)
    val ntSeen = new Bits(g.nSym)
    var s = 0
    while (s < kernels.length) {
      val k = kernels(s)
      // closure
      val items = mutable.ArrayBuffer[Int]() ++ k
      k.foreach(inClosure.add)
      for (i <- k) {
        val b = g.afterDot(i)
        if (b >= 0 && !g.isTerm(b)) for (c <- lc(b) if !ntSeen.contains(c)) {
          ntSeen.add(c); for (r <- g.rulesOf(c)) { val it = g.itemBase(r); if (!inClosure.contains(it)) { inClosure.add(it); items += it } }
        }
      }
      val cl = items.toArray.sorted
      cl.foreach(inClosure.remove); java.util.Arrays.fill(ntSeen.words, 0L)
      closures += cl
      // successors, by symbol
      val bySym = mutable.TreeMap[Int, mutable.ArrayBuffer[Int]]()
      for (i <- cl) { val x = g.afterDot(i); if (x >= 0) bySym.getOrElseUpdate(x, mutable.ArrayBuffer()) += (i + 1) }
      val syms = bySym.keys.toArray
      val tos = syms.map(x => state(bySym(x).toArray.sorted, x))
      tS += syms; tT += tos
      s += 1
    }
    val reds = closures.toArray.map(cl => cl.filter(i => g.afterDot(i) < 0).map(g.itemRule).sorted)
    new LR0(g, kernels.toArray, closures.toArray, tS.toArray, tT.toArray, reds, access.toArray)
  }

  // ------------------------------------------------------------------ LALR(1) by DeRemer & Pennello

  /** the SCC-collapsing digraph traversal from DeRemer & Pennello (1982) */
  private def digraph(n: Int, rel: Array[Array[Int]], f: Array[Bits]): Unit = {
    val N = new Array[Int](n)
    val stack = new Array[Int](n); var sp = 0
    val Inf = Int.MaxValue
    def traverse(x: Int): Unit = {
      stack(sp) = x; sp += 1
      val d = sp; N(x) = d
      for (y <- rel(x)) {
        if (N(y) == 0) traverse(y)
        if (N(y) < N(x)) N(x) = N(y)
        f(x).orWith(f(y))
      }
      if (N(x) == d) {
        var top = -1
        while (top != x) { sp -= 1; top = stack(sp); N(top) = Inf; if (top != x) f(top) = f(x).copy }
      }
    }
    for (x <- 0 until n if N(x) == 0) traverse(x)
  }

  def lalr(g: Grammar): Automaton = {
    val a = lr0(g)
    val nS = a.kernel.length
    // index the nonterminal transitions (p, A)
    val ntFrom = mutable.ArrayBuffer[Int](); val ntSym = mutable.ArrayBuffer[Int](); val ntTo = mutable.ArrayBuffer[Int]()
    val ntIdx = mutable.HashMap[Long, Int]()
    for (p <- 0 until nS; k <- a.tSym(p).indices if !g.isTerm(a.tSym(p)(k))) {
      ntIdx((p.toLong << 32) | a.tSym(p)(k)) = ntFrom.length
      ntFrom += p; ntSym += a.tSym(p)(k); ntTo += a.tTo(p)(k)
    }
    val nx = ntFrom.length
    def gotoOf(p: Int, x: Int): Int = { val i = java.util.Arrays.binarySearch(a.tSym(p), x); if (i < 0) -1 else a.tTo(p)(i) }
    // DR and reads
    val F = Array.tabulate(nx) { x =>
      val b = new Bits(g.nTerm); val r = ntTo(x)
      for (t <- a.tSym(r) if g.isTerm(t)) b.add(t)
      b
    }
    val reads = Array.tabulate(nx) { x =>
      val r = ntTo(x)
      a.tSym(r).filter(c => !g.isTerm(c) && g.nullable(c)).map(c => ntIdx((r.toLong << 32) | c))
    }
    digraph(nx, reads, F)
    // includes and lookback
    val includes = Array.fill(nx)(mutable.ArrayBuffer[Int]())
    val lookback = mutable.HashMap[Long, mutable.ArrayBuffer[Int]]() // (state, rule) -> transitions
    for (x <- 0 until nx; r <- g.rulesOf(ntSym(x))) {
      val rhs = g.rules(r).rhs
      var q = ntFrom(x)
      var k = 0
      val path = new Array[Int](rhs.length)
      while (k < rhs.length) { path(k) = q; q = gotoOf(q, rhs(k)); k += 1 }
      lookback.getOrElseUpdate((q.toLong << 32) | r, mutable.ArrayBuffer()) += x
      k = rhs.length - 1
      var nullableTail = true
      while (k >= 0 && nullableTail) {
        val s = rhs(k)
        if (!g.isTerm(s)) includes(ntIdx((path(k).toLong << 32) | s)) += x
        nullableTail = g.nullable(s)
        k -= 1
      }
    }
    digraph(nx, includes.map(_.toArray), F)
    val la = Array.tabulate(nS) { s =>
      a.reds(s).map { r =>
        val b = new Bits(g.nTerm)
        lookback.get((s.toLong << 32) | r).foreach(_.foreach(x => b.orWith(F(x))))
        b
      }
    }
    new Automaton(g, "lalr", a.kernel, null, a.tSym, a.tTo, a.reds, la, a.access)
  }

  // ------------------------------------------------------------------ canonical LR(1) (Knuth 1965)

  def canonical(g: Grammar): Automaton = {
    // prediction edges between nonterminals: for C -> D delta, (C, D, FIRST(delta), nullable(delta))
    case class Edge(to: Int, first: Bits, prop: Boolean)
    val edges = Array.tabulate(g.nSym) { c =>
      if (g.isTerm(c)) Array.empty[Edge]
      else g.rulesOf(c).flatMap { r =>
        val rhs = g.rules(r).rhs
        if (rhs.nonEmpty && !g.isTerm(rhs(0))) { val (f, n) = g.firstOfSuffix(r, 1); Some(Edge(rhs(0), f, n)) } else None
      }
    }
    // FIRST(beta) and nullable(beta) for every item's remainder after the symbol after the dot
    val tailFirst = new Array[Bits](g.nItems); val tailNull = new Array[Boolean](g.nItems)
    for (i <- 0 until g.nItems if g.afterDot(i) >= 0) {
      val (f, n) = g.firstOfSuffix(g.itemRule(i), g.itemDot(i) + 1); tailFirst(i) = f; tailNull(i) = n
    }
    val words = (g.nTerm + 63) >>> 6
    val kernels = mutable.ArrayBuffer[Array[Int]](); val klas = mutable.ArrayBuffer[Array[Bits]]()
    val access = mutable.ArrayBuffer[Int]()
    val index = mutable.HashMap[Key, Int]()
    def state(items: Array[Int], las: Array[Bits], sym: Int): Int = {
      val arr = new Array[Long](items.length * (1 + words))
      var k = 0
      for (j <- items.indices) { arr(k) = items(j); k += 1; System.arraycopy(las(j).words, 0, arr, k, words); k += words }
      index.getOrElseUpdate(new Key(arr), { kernels += items; klas += las; access += sym; kernels.length - 1 })
    }
    state(Array(g.itemBase(0)), Array(new Bits(g.nTerm)), -1)
    val tS = mutable.ArrayBuffer[Array[Int]](); val tT = mutable.ArrayBuffer[Array[Int]]()
    val redsB = mutable.ArrayBuffer[Array[Int]](); val laB = mutable.ArrayBuffer[Array[Bits]]()
    val ntLA = new Array[Bits](g.nSym)
    var s = 0
    while (s < kernels.length) {
      val k = kernels(s); val kl = klas(s)
      // lookaheads of predicted nonterminals, by fixpoint over prediction edges
      val touched = mutable.ArrayBuffer[Int]()
      val work = mutable.Queue[Int]()
      def contribute(b: Int, f: Bits): Unit = {
        if (ntLA(b) == null) { ntLA(b) = new Bits(g.nTerm); touched += b; ntLA(b).orWith(f); work += b }
        else if (ntLA(b).orWith(f)) work += b
      }
      for (j <- k.indices) {
        val i = k(j); val b = g.afterDot(i)
        if (b >= 0 && !g.isTerm(b)) {
          val f = tailFirst(i).copy; if (tailNull(i)) f.orWith(kl(j)); contribute(b, f)
        }
      }
      while (work.nonEmpty) {
        val c = work.dequeue()
        for (e <- edges(c)) { val f = e.first.copy; if (e.prop) f.orWith(ntLA(c)); contribute(e.to, f) }
      }
      // closure items with lookaheads
      val items = mutable.ArrayBuffer[(Int, Bits)]()
      for (j <- k.indices) items += ((k(j), kl(j)))
      for (b <- touched; r <- g.rulesOf(b)) items += ((g.itemBase(r), ntLA(b)))
      val sorted = items.sortBy(_._1)
      // reductions
      val rr = sorted.filter(p => g.afterDot(p._1) < 0)
      redsB += rr.map(p => g.itemRule(p._1)).toArray
      laB += rr.map(_._2.copy).toArray
      // successors
      val bySym = mutable.TreeMap[Int, mutable.ArrayBuffer[(Int, Bits)]]()
      for ((i, l) <- sorted) { val x = g.afterDot(i); if (x >= 0) bySym.getOrElseUpdate(x, mutable.ArrayBuffer()) += ((i + 1, l)) }
      val syms = bySym.keys.toArray
      val tos = syms.map { x => val v = bySym(x); state(v.map(_._1).toArray, v.map(_._2.copy).toArray, x) }
      tS += syms; tT += tos
      touched.foreach(b => ntLA(b) = null)
      s += 1
    }
    new Automaton(g, "canonical-lr", kernels.toArray, klas.toArray, tS.toArray, tT.toArray, redsB.toArray, laB.toArray, access.toArray)
  }

  def build(g: Grammar, kind: String): Automaton = kind match {
    case "lalr" => lalr(g)
    case "canonical-lr" => canonical(g)
    case other => throw new GrammarError(s"unsupported lr.type '$other' (use lalr or canonical-lr)")
  }
}
