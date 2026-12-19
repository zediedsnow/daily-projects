package lathe

import scala.collection.mutable

enum Assoc { case Undef, Left, Right, Nonassoc, Precedence }

/** A production. `src` is the 1-based index of the alternative in the grammar file
  * (0 for the augmented rule and for mid-rule action rules). */
final case class Rule(id: Int, lhs: Int, rhs: Array[Int], precSym: Int, src: Int, line: Int)

final class GrammarError(msg: String) extends Exception(msg)

/** A reduced, augmented context-free grammar.
  * Symbols 0 until nTerm are terminals (0 = $end, 1 = error); nonterminals follow, with
  * nTerm itself being $accept. Rule 0 is `$accept: start $end`. Useless rules and
  * nonterminals have already been removed (and are reported in `useless*`). */
final class Grammar(
    val names: Array[String],
    val nTerm: Int,
    val rules: Array[Rule],
    val prec: Array[Int],
    val assoc: Array[Assoc],
    val start: Int,
    val options: Map[String, String],
    val uselessRules: Seq[String],
    val uselessNonterms: Seq[String],
    val unusedTerms: Seq[String],
    val identifiers: Map[String, Int] = Map.empty
) {
  val nSym: Int = names.length
  val nNonterm: Int = nSym - nTerm
  inline def isTerm(s: Int): Boolean = s < nTerm
  val accept: Int = nTerm

  /** rules grouped by lhs */
  val rulesOf: Array[Array[Int]] = {
    val b = Array.fill(nSym)(mutable.ArrayBuffer[Int]())
    rules.foreach(r => b(r.lhs) += r.id)
    b.map(_.toArray)
  }

  /** item numbering: item = itemBase(rule) + dot */
  val itemBase: Array[Int] = {
    val a = new Array[Int](rules.length + 1)
    var k = 0
    for (r <- rules) { a(r.id) = k; k += r.rhs.length + 1 }
    a(rules.length) = k
    a
  }
  val nItems: Int = itemBase(rules.length)
  val itemRule: Array[Int] = {
    val a = new Array[Int](nItems)
    for (r <- rules; d <- 0 to r.rhs.length) a(itemBase(r.id) + d) = r.id
    a
  }
  inline def itemDot(i: Int): Int = i - itemBase(itemRule(i))
  /** symbol after the dot, or -1 if the item is complete */
  val afterDot: Array[Int] = Array.tabulate(nItems) { i =>
    val r = rules(itemRule(i)); val d = i - itemBase(r.id)
    if (d < r.rhs.length) r.rhs(d) else -1
  }

  val nullable: Array[Boolean] = {
    val n = new Array[Boolean](nSym)
    var changed = true
    while (changed) {
      changed = false
      for (r <- rules if !n(r.lhs) && r.rhs.forall(s => n(s))) { n(r.lhs) = true; changed = true }
    }
    n
  }

  /** FIRST sets over terminals, for every symbol */
  val first: Array[Bits] = {
    val f = Array.fill(nSym)(new Bits(nTerm))
    for (t <- 0 until nTerm) f(t).add(t)
    var changed = true
    while (changed) {
      changed = false
      for (r <- rules) {
        var k = 0
        var go = true
        while (go && k < r.rhs.length) {
          if (f(r.lhs).orWith(f(r.rhs(k)))) changed = true
          go = nullable(r.rhs(k)); k += 1
        }
      }
    }
    f
  }

  /** FIRST of rhs(from..) of rule r, plus whether that suffix is nullable */
  def firstOfSuffix(r: Int, from: Int): (Bits, Boolean) = {
    val rhs = rules(r).rhs
    val b = new Bits(nTerm)
    var k = from
    while (k < rhs.length) {
      b.orWith(first(rhs(k)))
      if (!nullable(rhs(k))) return (b, false)
      k += 1
    }
    (b, true)
  }

  /** Rule precedence level (0 if none) */
  def rulePrec(r: Int): Int = { val p = rules(r).precSym; if (p < 0) 0 else prec(p) }

  def ruleText(r: Int): String = {
    val rl = rules(r)
    names(rl.lhs) + ": " + (if (rl.rhs.isEmpty) "%empty" else rl.rhs.map(names(_)).mkString(" "))
  }

  /** Stable keys for rules: rule text, with "#k" appended to the k-th duplicate. */
  val ruleKey: Array[String] = {
    val seen = mutable.HashMap[String, Int]()
    rules.map { r =>
      val t = ruleText(r.id); val c = seen.getOrElse(t, 0) + 1; seen(t) = c
      if (c == 1) t else s"$t#$c"
    }
  }

  def itemText(i: Int): String = {
    val r = rules(itemRule(i)); val d = itemDot(i)
    val syms = r.rhs.map(names(_)).toBuffer
    syms.insert(d, "•")
    names(r.lhs) + ": " + syms.mkString(" ")
  }

  /** a symbol by its displayed name (a string alias if it has one) or by its identifier */
  def symbol(name: String): Option[Int] = { val i = names.indexOf(name); if (i >= 0) Some(i) else identifiers.get(name) }
}

/** Reader for the Bison/Yacc grammar file format (declarations, %% rules %% epilogue). */
object GrammarReader {
  private enum K { case Id, Char, Str, Dir, Colon, Pipe, Semi, Action, Tag, Num, Sep, Bracket, Eof }
  private final case class T(k: K, text: String, line: Int)

  private def lex(src: String): Vector[T] = {
    val out = Vector.newBuilder[T]
    var i = 0; var line = 1
    val n = src.length
    def peek(o: Int) = if (i + o < n) src.charAt(i + o) else '\u0000'
    var section = 0
    while (i < n) {
      val c = src.charAt(i)
      if (c == '\n') { line += 1; i += 1 }
      else if (c.isWhitespace) i += 1
      else if (c == '/' && peek(1) == '*') {
        i += 2; while (i < n && !(src.charAt(i) == '*' && peek(1) == '/')) { if (src.charAt(i) == '\n') line += 1; i += 1 }; i += 2
      } else if (c == '/' && peek(1) == '/') { while (i < n && src.charAt(i) != '\n') i += 1 }
      else if (c == '%' && peek(1) == '%') {
        out += T(K.Sep, "%%", line); i += 2; section += 1
        if (section == 2) i = n // epilogue: ignored
      } else if (c == '%' && peek(1) == '{') {
        i += 2; while (i < n && !(src.charAt(i) == '%' && peek(1) == '}')) { if (src.charAt(i) == '\n') line += 1; i += 1 }; i += 2
      } else if (c == '%' && (peek(1).isLetter || peek(1) == '_')) {
        val s = i; i += 1
        while (i < n && (src.charAt(i).isLetterOrDigit || "_-".contains(src.charAt(i)))) i += 1
        out += T(K.Dir, src.substring(s, i), line)
      } else if (c == '{') {
        val (txt, ni, nl) = balanced(src, i, line); out += T(K.Action, txt, line); i = ni; line = nl
      } else if (c == '<') {
        val s = i; var depth = 0
        while (i < n && { val ch = src.charAt(i); if (ch == '<') depth += 1 else if (ch == '>') depth -= 1; depth > 0 }) i += 1
        i += 1; out += T(K.Tag, src.substring(s, i), line)
      } else if (c == '[') {
        val s = i; while (i < n && src.charAt(i) != ']') i += 1; i += 1; out += T(K.Bracket, src.substring(s, i), line)
      } else if (c == '\'') {
        val s = i; i += 1
        while (i < n && src.charAt(i) != '\'') { if (src.charAt(i) == '\\') i += 1; i += 1 }
        i += 1; out += T(K.Char, src.substring(s, i), line)
      } else if (c == '"') {
        val s = i; i += 1
        while (i < n && src.charAt(i) != '"') { if (src.charAt(i) == '\\') i += 1; i += 1 }
        i += 1; out += T(K.Str, src.substring(s, i), line)
      } else if (c == ':') { out += T(K.Colon, ":", line); i += 1 }
      else if (c == '|') { out += T(K.Pipe, "|", line); i += 1 }
      else if (c == ';') { out += T(K.Semi, ";", line); i += 1 }
      else if (c == '=') { i += 1 }
      else if (c.isDigit || (c == '-' && peek(1).isDigit)) {
        val s = i; i += 1; while (i < n && src.charAt(i).isDigit) i += 1; out += T(K.Num, src.substring(s, i), line)
      } else if (c.isLetter || c == '_' || c == '.' || c == '$' || c == '@') {
        val s = i; i += 1
        while (i < n && (src.charAt(i).isLetterOrDigit || "_.-".contains(src.charAt(i)))) i += 1
        while (i > s + 1 && src.charAt(i - 1) == '-') i -= 1
        out += T(K.Id, src.substring(s, i), line)
      } else throw new GrammarError(s"line $line: unexpected character '$c'")
    }
    out += T(K.Eof, "", line)
    out.result()
  }

  /** a {...} block, skipping strings, chars and comments inside */
  private def balanced(src: String, start: Int, line0: Int): (String, Int, Int) = {
    var i = start; var depth = 0; var line = line0; val n = src.length
    while (i < n) {
      val c = src.charAt(i)
      if (c == '\n') line += 1
      if (c == '{') depth += 1
      else if (c == '}') { depth -= 1; if (depth == 0) return (src.substring(start, i + 1), i + 1, line) }
      else if (c == '"' || c == '\'') {
        i += 1; while (i < n && src.charAt(i) != c) { if (src.charAt(i) == '\\') i += 1; i += 1 }
      } else if (c == '/' && i + 1 < n && src.charAt(i + 1) == '/') {
        while (i + 1 < n && src.charAt(i + 1) != '\n') i += 1
      } else if (c == '/' && i + 1 < n && src.charAt(i + 1) == '*') {
        i += 2; while (i + 1 < n && !(src.charAt(i) == '*' && src.charAt(i + 1) == '/')) { if (src.charAt(i) == '\n') line += 1; i += 1 }; i += 1
      }
      i += 1
    }
    throw new GrammarError(s"line $line0: unterminated action")
  }

  def parseFile(path: String): Grammar =
    parse(new String(java.nio.file.Files.readAllBytes(java.nio.file.Paths.get(path)), "UTF-8"))

  def parse(src: String): Grammar = {
    val toks = lex(src)
    var p = 0
    def cur = toks(p)
    def next(): T = { val t = toks(p); p += 1; t }

    // symbol table, in order of first appearance
    val order = mutable.LinkedHashMap[String, Int]()
    val isToken = mutable.HashSet[String]()
    val declaredNterm = mutable.HashSet[String]()
    val aliasOf = mutable.HashMap[String, String]() // "string" -> token name
    val precOf = mutable.HashMap[String, Int]()
    val assocOf = mutable.HashMap[String, Assoc]()
    val options = mutable.LinkedHashMap[String, String]()
    var startName: Option[String] = None
    var level = 0
    val rename = mutable.HashMap[String, String]()   // %token END 0  makes END another name for $end
    val display = mutable.HashMap[String, String]()  // identifier -> "string alias"
    def see(name0: String): String = { val name = rename.getOrElse(name0, name0); if (!order.contains(name)) order(name) = order.size; name }
    def symName(t: T): String = t.k match {
      case K.Str => aliasOf.getOrElse(t.text, { isToken += t.text; see(t.text) })
      case _     => see(t.text)
    }
    see("$end"); see("error"); isToken += "$end"; isToken += "error"

    // ---- declarations ----
    while (cur.k != K.Sep && cur.k != K.Eof) {
      val d = next()
      if (d.k == K.Semi) {} else
      if (d.k != K.Dir) throw new GrammarError(s"line ${d.line}: expected a declaration, found '${d.text}'")
      d.text match {
        case "%token" =>
          var last: String = null
          while (cur.k == K.Tag || cur.k == K.Id || cur.k == K.Char || cur.k == K.Num || cur.k == K.Str) {
            val t = next()
            t.k match {
              case K.Id | K.Char => last = see(t.text); isToken += last
              case K.Num if t.text == "0" && last != null && last != "$end" =>
                order.remove(last); isToken -= last; rename(last) = "$end"; last = "$end"
              case K.Str if last != null => aliasOf(t.text) = last; display(last) = t.text
              case K.Str => val nm = see(t.text); isToken += nm
              case _ =>
            }
          }
        case "%left" | "%right" | "%nonassoc" | "%precedence" =>
          level += 1
          val a = d.text match {
            case "%left" => Assoc.Left; case "%right" => Assoc.Right
            case "%nonassoc" => Assoc.Nonassoc; case _ => Assoc.Precedence
          }
          while (cur.k == K.Tag || cur.k == K.Id || cur.k == K.Char || cur.k == K.Num || cur.k == K.Str) {
            val t = next()
            if (t.k == K.Id || t.k == K.Char || t.k == K.Str) {
              val nm = symName(t); isToken += nm
              if (precOf.contains(nm)) throw new GrammarError(s"line ${t.line}: precedence redeclared for $nm")
              precOf(nm) = level; assocOf(nm) = a
            }
          }
        case "%start" => startName = Some(see(next().text))
        case "%nterm" =>
          while (cur.k == K.Tag || cur.k == K.Id) { val t = next(); if (t.k == K.Id) declaredNterm += see(t.text) }
        case "%type" =>
          while (cur.k == K.Tag || cur.k == K.Id || cur.k == K.Char || cur.k == K.Str) next()
        case "%define" =>
          val name = next().text
          val value =
            if (cur.line == d.line && (cur.k == K.Id || cur.k == K.Str || cur.k == K.Action)) {
              val v = next().text; v.stripPrefix("\"").stripSuffix("\"").stripPrefix("{").stripSuffix("}").trim
            } else ""
          options(name) = value
        case _ => // %union, %code, %expect, %destructor, ...: skip up to the next declaration
          while (cur.k != K.Eof && cur.k != K.Sep && cur.k != K.Dir) next()
      }
    }
    if (cur.k != K.Sep) throw new GrammarError("missing %% before the rules")
    next()

    // ---- rules ----
    case class RawRule(lhs: String, rhs: Vector[String], prec: Option[String], src: Int, line: Int)
    val raw = mutable.ArrayBuffer[RawRule]()
    var midCount = 0
    var srcCount = 0
    while (cur.k != K.Sep && cur.k != K.Eof) {
      val lhsT = next()
      if (lhsT.k != K.Id) throw new GrammarError(s"line ${lhsT.line}: expected a rule, found '${lhsT.text}'")
      val lhs = see(lhsT.text)
      if (cur.k == K.Bracket) next()
      if (cur.k != K.Colon) throw new GrammarError(s"line ${lhsT.line}: expected ':' after $lhs")
      next()
      var more = true
      while (more) {
        // one alternative
        val items = mutable.ArrayBuffer[Either[String, Unit]]() // Left(symbol) | Right(action)
        var prec: Option[String] = None
        var line = cur.line
        var go = true
        while (go) {
          cur.k match {
            case K.Id if toks(p + 1).k == K.Colon || (toks(p + 1).k == K.Bracket && toks(p + 2).k == K.Colon) => go = false
            case K.Id | K.Char | K.Str => items += Left(symName(next()))
            case K.Bracket | K.Tag => next()
            case K.Action => next(); items += Right(())
            case K.Dir =>
              val d = next()
              d.text match {
                case "%prec"  => prec = Some(symName(next()))
                case "%empty" =>
                case "%dprec" | "%merge" | "%expect" | "%expect-rr" => next()
                case other    => throw new GrammarError(s"line ${d.line}: unexpected $other in rule")
              }
            case _ => go = false
          }
        }
        // mid-rule actions become fresh empty nonterminals $@n
        val rhs = items.zipWithIndex.flatMap {
          case (Left(s), _) => Some(s)
          case (Right(()), k) if k < items.length - 1 =>
            midCount += 1; val m = see("$@" + midCount)
            raw += RawRule(m, Vector.empty, None, 0, line); Some(m)
          case _ => None
        }
        srcCount += 1
        raw += RawRule(lhs, rhs.toVector, prec, srcCount, line)
        cur.k match {
          case K.Pipe => next()
          case K.Semi => next(); more = false
          case _      => more = false
        }
      }
    }

    // ---- classify and number symbols ----
    val hasRules = raw.map(_.lhs).toSet
    for (nm <- order.keys if !isToken(nm) && !hasRules(nm) && !nm.startsWith("'"))
      if (raw.exists(_.rhs.contains(nm)) || startName.contains(nm))
        throw new GrammarError(s"symbol $nm is used, but is not defined as a token and has no rules")
    for (nm <- order.keys if nm.startsWith("'")) isToken += nm
    for (nm <- hasRules if isToken(nm)) throw new GrammarError(s"rule given for $nm, which is a token")
    if (raw.isEmpty) throw new GrammarError("no rules in the input grammar")

    val termNames = order.keys.filter(isToken).toVector // $end, error first by construction
    val ntNames = "$accept" +: order.keys.filter(nm => hasRules(nm) || declaredNterm(nm)).filterNot(isToken).toVector
    val startNm = startName.getOrElse(raw.find(_.src != 0).getOrElse(raw.head).lhs)
    if (!hasRules(startNm)) throw new GrammarError(s"the start symbol $startNm has no rules")

    // ---- remove useless rules and nonterminals (as Bison's reduce.c) ----
    val tset = termNames.toSet
    val productive = mutable.HashSet[String]()
    var ch = true
    while (ch) {
      ch = false
      for (r <- raw if !productive(r.lhs) && r.rhs.forall(s => tset(s) || productive(s))) { productive += r.lhs; ch = true }
    }
    if (!productive(startNm)) throw new GrammarError(s"start symbol $startNm does not derive any sentence")
    val usefulRule = raw.map(r => r.rhs.forall(s => tset(s) || productive(s))).toArray
    val reachable = mutable.HashSet[String](startNm)
    ch = true
    while (ch) {
      ch = false
      for ((r, k) <- raw.zipWithIndex if usefulRule(k) && reachable(r.lhs); s <- r.rhs if !tset(s) && !reachable(s)) { reachable += s; ch = true }
    }
    val keep = raw.indices.map(k => usefulRule(k) && reachable(raw(k).lhs)).toArray
    val uselessNts = ntNames.tail.filter(nm => !(productive(nm) && reachable(nm)))
    val ntKept = "$accept" +: ntNames.tail.filter(nm => productive(nm) && reachable(nm))

    val inames = (termNames ++ ntKept).toArray
    val idx = inames.zipWithIndex.toMap
    val names = inames.map(n => display.getOrElse(n, n))
    val nTerm = termNames.length
    val prec = inames.map(nm => precOf.getOrElse(nm, 0))
    val assoc = inames.map(nm => assocOf.getOrElse(nm, Assoc.Undef))
    val start = idx(startNm)
    val rules = mutable.ArrayBuffer[Rule](Rule(0, nTerm, Array(start, 0), -1, 0, 0))
    for ((r, k) <- raw.zipWithIndex if keep(k)) {
      val rhs = r.rhs.map(idx).toArray
      val ps = r.prec match {
        case Some(nm) => idx(nm)
        case None     => rhs.lastIndexWhere(_ < nTerm) match { case -1 => -1; case j => rhs(j) }
      }
      rules += Rule(rules.length, idx(r.lhs), rhs, ps, r.src, r.line)
    }
    def rawText(r: RawRule) = r.lhs + ": " + (if (r.rhs.isEmpty) "%empty" else r.rhs.map(n => display.getOrElse(n, n)).mkString(" "))
    val usedTerms = rules.flatMap(_.rhs).toSet
    new Grammar(names, nTerm, rules.toArray, prec, assoc, start, options.toMap,
      raw.indices.filterNot(keep).map(k => rawText(raw(k))), uselessNts,
      termNames.drop(2).filterNot(nm => usedTerms(idx(nm))).map(n => display.getOrElse(n, n)),
      idx ++ rename.map { case (k, v) => k -> idx(v) })
  }
}
