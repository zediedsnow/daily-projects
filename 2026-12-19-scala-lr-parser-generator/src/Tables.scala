package lathe

import scala.collection.mutable

/** Parse actions. Encoded in an Int: >=0 shift to that state, Reduce(r) = -2 - r, Error = -1. */
object Act {
  final val Error = -1
  inline def reduce(r: Int): Int = -2 - r
  inline def isShift(a: Int): Boolean = a >= 0
  inline def isReduce(a: Int): Boolean = a <= -2
  inline def rule(a: Int): Int = -2 - a
}

final case class Conflict(state: Int, token: Int, kind: String, shift: Boolean, rules: List[Int], chosen: String)
final case class Resolution(state: Int, token: Int, rule: Int, how: String) // how: shift / reduce / error

/** Action and goto tables with Bison's conflict resolution and default reductions. */
final class Tables(val a: Automaton, val defaultMode: String) {
  val g: Grammar = a.g
  private val nS = a.nStates
  val acceptState: Int = a.acceptState

  /** a state needs no lookahead (Bison's "consistent") */
  val consistent: Array[Boolean] = Array.tabulate(nS) { s =>
    val rp = a.reds(s)
    val shifts = a.tSym(s).exists(g.isTerm)
    !(rp.length > 1 || (rp.length == 1 && shifts) || (rp.length == 1 && rp(0) != 0 && defaultMode == "accepting"))
  }

  /** lookaheads after precedence resolution (null in consistent states, which compute none) */
  val la: Array[Array[Bits]] = Array.tabulate(nS)(s => if (consistent(s)) null else a.la(s).map(_.copy))
  /** transitions that survive conflict resolution */
  val enabled: Array[Array[Boolean]] = a.tSym.map(x => Array.fill(x.length)(true))
  val nonassocErrors: Array[mutable.ArrayBuffer[Int]] = Array.fill(nS)(mutable.ArrayBuffer[Int]())
  val resolutions = mutable.ArrayBuffer[Resolution]()
  val conflicts = mutable.ArrayBuffer[Conflict]()

  private def shiftIndex(s: Int, t: Int): Int = {
    val i = java.util.Arrays.binarySearch(a.tSym(s), t); if (i >= 0 && enabled(s)(i)) i else -1
  }

  // ---- precedence/associativity resolution (Bison conflicts.c) ----
  for (s <- 0 until nS if la(s) != null) {
    val lookaheadSet = new Bits(g.nTerm)
    for (t <- a.tSym(s) if g.isTerm(t)) lookaheadSet.add(t)
    for (i <- a.reds(s).indices) {
      val r = a.reds(s)(i)
      val ps = g.rules(r).precSym
      if (ps >= 0 && g.prec(ps) != 0 && la(s)(i).intersects(lookaheadSet)) {
        val redprec = g.prec(ps)
        for (t <- 0 until g.nTerm if la(s)(i).contains(t) && lookaheadSet.contains(t) && g.prec(t) != 0) {
          def flushShift(): Unit = { lookaheadSet.remove(t); val j = java.util.Arrays.binarySearch(a.tSym(s), t); enabled(s)(j) = false }
          def flushReduce(): Unit = la(s)(i).remove(t)
          if (g.prec(t) < redprec) { flushShift(); resolutions += Resolution(s, t, r, "reduce") }
          else if (g.prec(t) > redprec) { flushReduce(); resolutions += Resolution(s, t, r, "shift") }
          else g.assoc(t) match {
            case Assoc.Right => flushReduce(); resolutions += Resolution(s, t, r, "shift")
            case Assoc.Left => flushShift(); resolutions += Resolution(s, t, r, "reduce")
            case Assoc.Nonassoc => flushShift(); flushReduce(); nonassocErrors(s) += t; resolutions += Resolution(s, t, r, "error")
            case _ => // %precedence: equal levels resolve nothing
          }
        }
      }
    }
  }

  /** states still reachable once resolution has disabled transitions (Bison drops the rest) */
  val reachable: Array[Boolean] = {
    val r = new Array[Boolean](nS); r(0) = true
    val st = mutable.Stack(0)
    while (st.nonEmpty) {
      val s = st.pop()
      for (k <- a.tSym(s).indices if enabled(s)(k) && !r(a.tTo(s)(k))) { r(a.tTo(s)(k)) = true; st.push(a.tTo(s)(k)) }
    }
    r
  }
  val nReachable: Int = reachable.count(identity)

  // ---- remaining conflicts, and the explicit action rows ----
  /** explicit actions per state: token -> action (shift/reduce/Error for %nonassoc) */
  val row: Array[Array[Int]] = Array.fill(nS)(Array.fill(g.nTerm)(Act.Error))
  val defaultRed: Array[Int] = Array.fill(nS)(-1)
  /** token rows hold an explicit entry */
  val explicit: Array[Bits] = Array.fill(nS)(new Bits(g.nTerm))
  var srCount = 0
  var rrCount = 0

  for (s <- 0 until nS) {
    val act = row(s)
    val reds = a.reds(s)
    if (la(s) != null) {
      for (i <- reds.indices.reverse) la(s)(i).foreach(t => act(t) = Act.reduce(reds(i)))
      // conflict accounting
      val shiftSet = new Bits(g.nTerm)
      for (k <- a.tSym(s).indices if g.isTerm(a.tSym(s)(k)) && enabled(s)(k)) shiftSet.add(a.tSym(s)(k))
      for (t <- 0 until g.nTerm) {
        val rs = reds.indices.filter(i => la(s)(i).contains(t)).map(reds).toList
        val sh = shiftSet.contains(t)
        if (rs.nonEmpty && (sh || rs.length > 1) && reachable(s)) {
          if (sh) srCount += 1
          if (rs.length > 1) rrCount += rs.length - 1
          conflicts += Conflict(s, t, if (sh && rs.length > 1) "shift/reduce+reduce/reduce" else if (sh) "shift/reduce" else "reduce/reduce",
            sh, rs, if (sh) "shift" else s"reduce ${g.ruleKey(rs.head)}")
        }
      }
    }
    for (k <- a.tSym(s).indices if g.isTerm(a.tSym(s)(k)) && enabled(s)(k)) act(a.tSym(s)(k)) = a.tTo(s)(k)
    for (t <- nonassocErrors(s)) act(t) = Act.Error
    // ---- default reduction (Bison tables.c action_row) ----
    val shiftsError = a.tSym(s).indices.exists(k => a.tSym(s)(k) == 1 && enabled(s)(k))
    val nodefault = shiftsError || (defaultMode != "most" && !consistent(s))
    if (reds.nonEmpty && !nodefault) {
      if (consistent(s)) defaultRed(s) = reds(0)
      else {
        var max = 0
        for (r <- reds) {
          var c = 0; var t = 0
          while (t < g.nTerm) { if (act(t) == Act.reduce(r)) c += 1; t += 1 }
          if (c > max) { max = c; defaultRed(s) = r }
        }
      }
    }
    for (t <- 0 until g.nTerm) {
      val x = act(t)
      val isExplicit =
        if (x == Act.Error) defaultRed(s) >= 0 && nonassocErrors(s).contains(t)
        else !(defaultRed(s) >= 0 && x == Act.reduce(defaultRed(s)))
      if (isExplicit) explicit(s).add(t)
    }
  }

  /** the action Bison's parser takes in state s on token t */
  def action(s: Int, t: Int): Int =
    if (explicit(s).contains(t)) row(s)(t) else if (defaultRed(s) >= 0) Act.reduce(defaultRed(s)) else Act.Error

  /** state whose action does not depend on the lookahead (the parser does not read one) */
  def needsNoLookahead(s: Int): Boolean = explicit(s).isEmpty

  def gotoNT(s: Int, nt: Int): Int = a.goto(s, nt)
}
