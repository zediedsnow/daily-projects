package lathe

import scala.collection.mutable

object Report {

  /** Canonical, numbering-independent text form of the tables, for differential tests against
    * Bison's XML report (states renumbered by BFS over transitions sorted by symbol name). */
  def dump(t: Tables): String = {
    val a = t.a; val g = t.g
    val sb = new StringBuilder
    for (r <- g.rules.indices) sb ++= s"rule ${g.ruleKey(r)}\n"
    for (r <- g.uselessRules) sb ++= s"useless-rule $r\n"
    for (n <- g.uselessNonterms) sb ++= s"useless-nonterminal $n\n"
    // canonical numbering
    val num = Array.fill(a.nStates)(-1); val order = mutable.ArrayBuffer[Int]()
    num(0) = 0; order += 0
    var i = 0
    def enabledTrans(s: Int) = a.tSym(s).indices.filter(k => t.enabled(s)(k)).map(k => (g.names(a.tSym(s)(k)), a.tTo(s)(k))).sortBy(_._1)
    while (i < order.length) {
      val s = order(i)
      for ((_, to) <- enabledTrans(s) if num(to) < 0) { num(to) = order.length; order += to }
      i += 1
    }
    sb ++= s"automaton states=${t.nReachable} reachable=${order.length} sr=${t.srCount} rr=${t.rrCount} resolved=${t.resolutions.count(r => t.reachable(r.state))}\n"
    for (s <- order) {
      sb ++= s"state ${num(s)}\n"
      sb ++= "  kernel " + a.kernel(s).map(it => g.ruleKey(g.itemRule(it)) + "@" + g.itemDot(it)).sorted.mkString(" | ") + "\n"
      sb ++= "  go " + enabledTrans(s).map { case (n, to) => s"$n>${num(to)}" }.mkString(" ") + "\n"
      sb ++= "  default " + (if (s == t.acceptState) "accept" else if (t.defaultRed(s) >= 0) g.ruleKey(t.defaultRed(s)) else "-") + "\n"
      if (s != t.acceptState) {
        // YYUNDEF is Bison's reserved undefined-token; its XML report never lists it
        val acts = (0 until g.nTerm).filter(g.names(_) != "YYUNDEF").flatMap { tok =>
          val x = t.action(s, tok)
          if (Act.isShift(x)) Some(g.names(tok) -> s"s${num(x)}")
          else if (Act.isReduce(x)) Some(g.names(tok) -> s"r ${g.ruleKey(Act.rule(x))}")
          else None
        }.sortBy(_._1)
        sb ++= "  act " + acts.map { case (k, v) => s"$k=$v" }.mkString(" ; ") + "\n"
      }
      sb ++= "  err " + t.nonassocErrors(s).map(g.names(_)).sorted.mkString(" ") + "\n"
      if (t.la(s) != null)
        for (k <- a.reds(s).indices)
          sb ++= s"  la ${g.ruleKey(a.reds(s)(k))} {" + t.la(s)(k).toList.map(g.names(_)).sorted.mkString(" ") + "}\n"
    }
    sb.toString
  }

  /** every canonical LR(1) state as one line of kernel items with their lookaheads, sorted */
  def lr1Sets(a: Automaton): String = {
    val g = a.g
    val lines = (0 until a.nStates).map { s =>
      a.kernel(s).indices.map { j =>
        val it = a.kernel(s)(j)
        g.ruleKey(g.itemRule(it)) + "@" + g.itemDot(it) + "{" + a.kla(s)(j).toList.map(g.names(_)).sorted.mkString(",") + "}"
      }.sorted.mkString(" | ")
    }
    lines.sorted.mkString("", "\n", "\n")
  }

  /** shortest terminal string derivable from each symbol */
  def shortestYields(g: Grammar): Array[List[Int]] = {
    val len = Array.fill(g.nSym)(Int.MaxValue); val via = Array.fill(g.nSym)(-1)
    for (x <- 0 until g.nTerm) len(x) = 1
    var ch = true
    while (ch) {
      ch = false
      for (r <- g.rules if r.id != 0) {
        var l = 0L; for (s <- r.rhs) l += len(s)
        if (l < len(r.lhs)) { len(r.lhs) = l.toInt; via(r.lhs) = r.id; ch = true }
      }
    }
    val memo = new Array[List[Int]](g.nSym)
    def y(x: Int): List[Int] =
      if (g.isTerm(x)) List(x)
      else { if (memo(x) == null) memo(x) = g.rules(via(x)).rhs.toList.flatMap(y); memo(x) }
    Array.tabulate(g.nSym)(x => if (x == g.accept) Nil else y(x))
  }

  /** a Bison-style .output report, with example inputs for every conflict and a note when a
    * LALR conflict does not exist in the canonical LR(1) automaton */
  def human(t: Tables, canonical: Option[Tables]): String = {
    val a = t.a; val g = t.g
    val sb = new StringBuilder
    if (g.uselessNonterms.nonEmpty) sb ++= "Nonterminals useless in grammar\n\n" + g.uselessNonterms.map("    " + _).mkString("\n") + "\n\n"
    if (g.unusedTerms.nonEmpty) sb ++= "Terminals unused in grammar\n\n" + g.unusedTerms.map("    " + _).mkString("\n") + "\n\n"
    if (g.uselessRules.nonEmpty) sb ++= "Rules useless in grammar\n\n" + g.uselessRules.map("    " + _).mkString("\n") + "\n\n"
    val yields = shortestYields(g)
    if (t.conflicts.nonEmpty) {
      val byState = t.conflicts.groupBy(_.state).toSeq.sortBy(_._1)
      for ((s, cs) <- byState) {
        val sr = cs.count(_.shift); val rr = cs.map(_.rules.length - 1).sum
        sb ++= s"State $s conflicts:" + (if (sr > 0) s" $sr shift/reduce" else "") + (if (sr > 0 && rr > 0) "," else "") + (if (rr > 0) s" $rr reduce/reduce" else "") + "\n"
      }
      sb ++= "\n"
    }
    sb ++= "Grammar\n\n"
    var prevLhs = -1
    for (r <- g.rules) {
      val lhs = if (r.lhs == prevLhs) " " * g.names(r.lhs).length + "|" else g.names(r.lhs) + ":"
      sb ++= f"${r.id}%5d $lhs ${if (r.rhs.isEmpty) "%empty" else r.rhs.map(g.names(_)).mkString(" ")}\n"
      if (r.lhs != prevLhs) prevLhs = r.lhs
    }
    sb ++= "\n"
    // conflicts with examples
    if (t.conflicts.nonEmpty) {
      sb ++= "Conflicts\n\n"
      val canonConf: Set[(String, Int)] = canonical.map { ct =>
        // a conflict exists before resolution if two actions apply: recompute from raw lookaheads
        (0 until ct.a.nStates).flatMap { s =>
          val shifts = ct.a.tSym(s).filter(g.isTerm).toSet
          (0 until g.nTerm).filter { tok =>
            val n = ct.a.reds(s).indices.count(i => ct.a.la(s)(i).contains(tok)); n > 1 || (n == 1 && shifts(tok))
          }.map(tok => (ct.a.coreKey(s), tok))
        }.toSet
      }.getOrElse(Set.empty)
      for (c <- t.conflicts) {
        val path = a.shortestPath(c.state)
        val ex = path.flatMap(yields(_)).map(g.names(_)).mkString(" ")
        sb ++= s"  State ${c.state}, on ${g.names(c.token)}: ${c.kind} (Bison picks ${c.chosen})\n"
        sb ++= s"    input:   ${if (ex.isEmpty) "" else ex + " "}• ${g.names(c.token)}\n"
        sb ++= s"    prefix:  ${path.map(g.names(_)).mkString(" ")} • ${g.names(c.token)}\n"
        if (c.shift)
          for (it <- a.kernel(c.state) ++ closureItems(t, c.state) if g.afterDot(it) == c.token) sb ++= s"    shift:   ${g.itemText(it)}\n"
        for (r <- c.rules) sb ++= s"    reduce:  ${g.itemText(g.itemBase(r) + g.rules(r).rhs.length)}   [rule $r]\n"
        if (canonical.isDefined && a.kind == "lalr" && !canonConf((a.coreKey(c.state), c.token))) {
          sb ++= "    note:    LALR-only. Canonical LR(1) has no conflict here: it comes from merging states with the same core\n"
          // show, for each competing reduction, an input whose own LR(1) state wants it
          val ca = canonical.get.a
          val cy = yields
          for (r <- c.rules) {
            val st = (0 until ca.nStates).find(s => ca.coreKey(s) == a.coreKey(c.state) && { val i = ca.reds(s).indexOf(r); i >= 0 && ca.la(s)(i).contains(c.token) })
            st.foreach { s => sb ++= s"             LR(1) reduces ${g.ruleText(r)} only after:  ${ca.shortestPath(s).flatMap(cy(_)).map(g.names(_)).mkString(" ")} • ${g.names(c.token)}\n" }
          }
        }
        sb ++= "\n"
      }
    }
    for (s <- 0 until a.nStates) {
      sb ++= s"State $s\n\n"
      val items = a.kernel(s) ++ closureItems(t, s)
      for (it <- items) {
        val r = g.itemRule(it)
        val laTxt =
          if (g.afterDot(it) < 0 && t.la(s) != null) {
            val k = a.reds(s).indexOf(r)
            "  [" + t.la(s)(k).toList.map(g.names(_)).mkString(", ") + "]"
          } else ""
        sb ++= f"$r%5d ${g.itemText(it)}$laTxt\n"
      }
      sb ++= "\n"
      if (s == t.acceptState) sb ++= "    $default  accept\n"
      else {
        for (k <- a.tSym(s).indices if g.isTerm(a.tSym(s)(k)) && t.enabled(s)(k))
          sb ++= f"    ${g.names(a.tSym(s)(k))}%-12s shift, and go to state ${a.tTo(s)(k)}\n"
        for (tok <- t.nonassocErrors(s)) sb ++= f"    ${g.names(tok)}%-12s error (nonassociative)\n"
        for (tok <- 0 until g.nTerm if t.explicit(s).contains(tok) && Act.isReduce(t.row(s)(tok)))
          sb ++= f"    ${g.names(tok)}%-12s reduce using rule ${Act.rule(t.row(s)(tok))} (${g.names(g.rules(Act.rule(t.row(s)(tok))).lhs)})\n"
        if (t.la(s) != null)
          for (k <- a.reds(s).indices; tok <- t.la(s)(k).toList if Act.rule(t.row(s)(tok)) != a.reds(s)(k) || !Act.isReduce(t.row(s)(tok)))
            if (!t.nonassocErrors(s).contains(tok))
              sb ++= f"    ${g.names(tok)}%-12s [reduce using rule ${a.reds(s)(k)} (${g.names(g.rules(a.reds(s)(k)).lhs)})]\n"
        for (k <- a.tSym(s).indices if !g.isTerm(a.tSym(s)(k)))
          sb ++= f"    ${g.names(a.tSym(s)(k))}%-12s go to state ${a.tTo(s)(k)}\n"
        if (t.defaultRed(s) >= 0) sb ++= s"    $$default     reduce using rule ${t.defaultRed(s)} (${g.names(g.rules(t.defaultRed(s)).lhs)})\n"
      }
      for (rs <- t.resolutions if rs.state == s)
        sb ++= s"    Conflict between rule ${rs.rule} and token ${g.names(rs.token)} resolved as ${if (rs.how == "error") "an error" else rs.how}.\n"
      sb ++= "\n"
    }
    sb.toString
  }

  /** non-kernel items of a state: rules predicted from the kernel */
  def closureItems(t: Tables, s: Int): Array[Int] = {
    val g = t.g
    val seen = mutable.LinkedHashSet[Int]()
    val st = mutable.Stack[Int]()
    for (it <- t.a.kernel(s)) { val b = g.afterDot(it); if (b >= 0 && !g.isTerm(b) && seen.add(b)) st.push(b) }
    while (st.nonEmpty) {
      val b = st.pop()
      for (r <- g.rulesOf(b)) { val rhs = g.rules(r).rhs; if (rhs.nonEmpty && !g.isTerm(rhs(0)) && seen.add(rhs(0))) st.push(rhs(0)) }
    }
    seen.toArray.flatMap(b => g.rulesOf(b).map(g.itemBase(_))).sorted
  }
}
