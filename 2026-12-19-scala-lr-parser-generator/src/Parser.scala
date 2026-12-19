package lathe

import scala.collection.mutable

sealed trait Tree { def sym: Int }
final case class Leaf(sym: Int, text: String, pos: Int) extends Tree
final case class Node(sym: Int, rule: Int, kids: Vector[Tree]) extends Tree

/** pos: index of the offending token; fetched: how many tokens the lexer had delivered ($end included) */
final case class ParseError(pos: Int, token: Int, state: Int, expected: List[Int], overflow: Boolean = false, fetched: Int = 0) {
  def describe(g: Grammar): String =
    s"syntax error at token ${pos + 1} (${g.names(token)}): expected one of ${expected.map(g.names(_)).mkString(", ")}"
}

/** The table-driven LR driver, step for step like Bison's yacc.c skeleton: it does not read a
  * lookahead in states whose action is fixed, and it accepts on entering the final state. */
final class Parser(val t: Tables) {
  private val g = t.g

  /** Run on a token stream (without $end). `onReduce(rule, kids)` builds semantic values. */
  def run[V](tokens: IndexedSeq[Int], shiftValue: Int => V, onReduce: (Int, IndexedSeq[V]) => V,
             maxDepth: Int = Int.MaxValue): Either[ParseError, V] = {
    var states = new Array[Int](64); var values = new Array[AnyRef](64); var sp = 0
    states(0) = 0
    var pos = 0
    var la = -1
    var fetched = 0
    while (true) {
      val s = states(sp)
      if (s == t.acceptState) return Right(values(sp - 1).asInstanceOf[V])
      val act =
        if (t.needsNoLookahead(s)) { if (t.defaultRed(s) >= 0) Act.reduce(t.defaultRed(s)) else Act.Error }
        else {
          if (la < 0) { la = if (pos < tokens.length) tokens(pos) else 0; fetched += 1 }
          t.action(s, la)
        }
      if (Act.isShift(act)) {
        sp += 1
        if (sp >= maxDepth) return Left(ParseError(pos, la, s, Nil, overflow = true))
        if (sp == states.length) { states = java.util.Arrays.copyOf(states, sp * 2); values = java.util.Arrays.copyOf(values, sp * 2) }
        states(sp) = act; values(sp) = if (la == 0) null else shiftValue(pos).asInstanceOf[AnyRef]
        if (la != 0) pos += 1
        la = -1
      } else if (Act.isReduce(act)) {
        val r = Act.rule(act)
        val n = g.rules(r).rhs.length
        val kids = new Array[AnyRef](n)
        System.arraycopy(values, sp - n + 1, kids, 0, n)
        sp -= n
        val v = onReduce(r, scala.collection.immutable.ArraySeq.unsafeWrapArray(kids).asInstanceOf[IndexedSeq[V]])
        val to = t.gotoNT(states(sp), g.rules(r).lhs)
        sp += 1
        if (sp >= maxDepth) return Left(ParseError(pos, la, s, Nil, overflow = true))
        if (sp == states.length) { states = java.util.Arrays.copyOf(states, sp * 2); values = java.util.Arrays.copyOf(values, sp * 2) }
        states(sp) = to; values(sp) = v.asInstanceOf[AnyRef]
      } else {
        val exp = (0 until g.nTerm).filter(x => t.action(s, x) != Act.Error).toList
        return Left(ParseError(pos, if (la < 0) (if (pos < tokens.length) tokens(pos) else 0) else la, s, exp, fetched = fetched))
      }
    }
    throw new IllegalStateException
  }

  /** Bison-style trace: reductions by source alternative (mid-rule actions as m<k>), then ACC or ERR n
    * where n is the number of tokens the lexer has delivered, counting $end. */
  def trace(tokens: IndexedSeq[Int]): String = {
    val sb = new StringBuilder
    val res = run[Unit](tokens, _ => (), (r, _) => {
      val rl = g.rules(r)
      if (r != 0) {
        if (sb.nonEmpty) sb += ' '
        if (rl.src > 0) sb ++= rl.src.toString else sb ++= "m" + g.names(rl.lhs).stripPrefix("$@")
      }
    }, maxDepth = 10000)
    if (res.left.exists(_.overflow)) return "OVERFLOW"
    if (sb.nonEmpty) sb += ' '
    res match {
      case Right(_) => sb ++= "ACC"
      case Left(e)  => sb ++= "ERR " + e.fetched
    }
    sb.toString
  }

  def parseTree(tokens: IndexedSeq[Int], texts: IndexedSeq[String]): Either[ParseError, Tree] =
    run[Tree](tokens, i => Leaf(tokens(i), texts(i), i), (r, kids) => Node(g.rules(r).lhs, r, kids.toVector))
}

object Parser {
  def showTree(g: Grammar, t: Tree): String = {
    val sb = new StringBuilder
    def go(t: Tree, indent: String, last: Boolean, root: Boolean): Unit = {
      val branch = if (root) "" else if (last) "└─ " else "├─ "
      t match {
        case Leaf(s, txt, _) =>
          val nm = g.names(s)
          sb ++= indent + branch + (if (txt == nm || s"'$txt'" == nm) nm else s"$nm \"$txt\"") + "\n"
        case Node(s, _, kids) =>
          sb ++= indent + branch + g.names(s) + (if (kids.isEmpty) " (ε)" else "") + "\n"
          val ni = if (root) "" else indent + (if (last) "   " else "│  ")
          kids.zipWithIndex.foreach { case (k, i) => go(k, ni, i == kids.length - 1, false) }
      }
    }
    go(t, "", true, true)
    sb.toString
  }
}
