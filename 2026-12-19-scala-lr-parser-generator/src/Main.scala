package lathe

import java.nio.file.{Files, Paths}
import scala.jdk.CollectionConverters.*

object Main {
  final case class Opts(lr: Option[String] = None, default: Option[String] = None)

  def tablesFor(g: Grammar, o: Opts): Tables = {
    val lr = o.lr.orElse(g.options.get("lr.type")).getOrElse("lalr")
    val dflt = o.default.orElse(g.options.get("lr.default-reduction")).getOrElse(if (lr == "lalr") "most" else "accepting")
    if (!Set("most", "consistent", "accepting")(dflt)) throw new GrammarError(s"invalid lr.default-reduction '$dflt'")
    new Tables(Automaton.build(g, lr), dflt)
  }

  def tokenize(g: Grammar, words: Seq[String]): IndexedSeq[Int] = words.toIndexedSeq.map { w =>
    val name = if (w.length == 1 && !w.head.isLetterOrDigit) s"'$w'" else w
    g.symbol(name).filter(g.isTerm).getOrElse(throw new GrammarError(s"unknown token '$w'"))
  }

  private def read(p: String) = new String(Files.readAllBytes(Paths.get(p)), "UTF-8")
  private def write(p: String, s: String) = Files.write(Paths.get(p), s.getBytes("UTF-8"))

  def main(args: Array[String]): Unit = {
    System.setOut(new java.io.PrintStream(new java.io.FileOutputStream(java.io.FileDescriptor.out), true, "UTF-8"))
    // deep recursion in the digraph traversal: run on a thread with a large stack
    var code = 0
    val th = new Thread(null, () => code = run(args), "lathe", 1L << 30)
    th.start(); th.join()
    System.exit(code)
  }

  def run(argv: Array[String]): Int = {
    var o = Opts()
    val args = argv.filter { a =>
      if (a.startsWith("--lr=")) { o = o.copy(lr = Some(a.drop(5))); false }
      else if (a.startsWith("--default=")) { o = o.copy(default = Some(a.drop(10))); false }
      else true
    }
    try {
      args.toList match {
        case "report" :: file :: rest =>
          val g = GrammarReader.parseFile(file)
          val t = tablesFor(g, o)
          val canon = if (t.a.kind == "lalr") Some(new Tables(Automaton.canonical(g), "accepting")) else None
          val out = Report.human(t, canon)
          rest match { case List("-o", p) => write(p, out); case _ => print(out) }
          summary(t, canon); 0
        case "dump" :: file :: Nil =>
          print(Report.dump(tablesFor(GrammarReader.parseFile(file), o))); 0
        case "parse" :: file :: words =>
          val g = GrammarReader.parseFile(file)
          val t = tablesFor(g, o)
          val toks = tokenize(g, words)
          new Parser(t).parseTree(toks, words.toIndexedSeq) match {
            case Right(tree) => print(Parser.showTree(g, tree)); 0
            case Left(e)     => println(e.describe(g)); 1
          }
        case "trace" :: file :: words =>
          val g = GrammarReader.parseFile(file)
          println(new Parser(tablesFor(g, o)).trace(tokenize(g, words))); 0
        case "batch" :: list :: Nil => batch(list); 0
        case "bisonize" :: file :: dir :: n :: Nil => Bisonize.run(GrammarReader.parseFile(file), o, dir, n.toInt); 0
        case "sentences" :: file :: n :: seed :: Nil =>
          val g = GrammarReader.parseFile(file)
          Sentences.generate(g, n.toInt, seed.toLong).foreach(s => println(s.map(g.names(_)).mkString(" "))); 0
        case "stats" :: files => files.foreach(stats(_, o.lr.contains("lalr"))); 0
        case "calc" :: exprs => exprs.foreach(e => println(s"$e = ${Calc.eval(e)}")); 0
        case "gen" :: file :: "-o" :: out :: Nil =>
          val g = GrammarReader.parseFile(file)
          write(out, Codegen.scala(tablesFor(g, o), Paths.get(file).getFileName.toString)); println(s"wrote $out"); 0
        case _ =>
          System.err.println(
            """usage: lathe <command> [--lr=lalr|canonical-lr] [--default=most|consistent|accepting]
              |  report FILE.y [-o FILE.output]   Bison-style report, conflicts with example inputs
              |  dump   FILE.y                    canonical table dump (used by the differential tests)
              |  parse  FILE.y TOKEN...           parse a token sequence and print the tree
              |  trace  FILE.y TOKEN...           print the reduction sequence like the test harness
              |  stats  FILE.y...                 LR(0)/LALR/canonical LR(1) sizes, conflicts and timings
              |  gen    FILE.y -o Parser.scala    emit a standalone Scala parser (compressed tables)
              |  calc   EXPR...                   demo: calculator built on lathe at runtime
              |  sentences FILE.y N SEED          N random sentences of the language, half of them mutated
              |  batch  LIST                      test harness: 'grammar dump [sentences traces]' per line""".stripMargin)
          2
      }
    } catch {
      case e: GrammarError => System.err.println("lathe: " + e.getMessage); 1
    }
  }

  def summary(t: Tables, canon: Option[Tables]): Unit = {
    val msg = new StringBuilder(s"${t.a.kind}: ${t.nReachable} states")
    if (t.srCount > 0) msg ++= s", ${t.srCount} shift/reduce"
    if (t.rrCount > 0) msg ++= s", ${t.rrCount} reduce/reduce"
    canon.foreach(c => msg ++= s"; canonical LR(1): ${c.nReachable} states, ${c.srCount} s/r, ${c.rrCount} r/r")
    System.err.println(msg)
  }

  def stats(file: String, skipCanonical: Boolean): Unit = {
    val t0 = System.nanoTime()
    val g = GrammarReader.parseFile(file)
    val t1 = System.nanoTime()
    val l = new Tables(Automaton.lalr(g), "most")
    val t2 = System.nanoTime()
    val c = if (skipCanonical) null else new Tables(Automaton.canonical(g), "accepting")
    val t3 = System.nanoTime()
    def ms(a: Long, b: Long) = f"${(b - a) / 1e6}%.1f ms"
    println(s"$file: ${g.nTerm} terminals, ${g.nNonterm} nonterminals, ${g.rules.length} rules")
    println(s"  LALR(1):          ${l.nReachable} states, ${l.srCount} s/r, ${l.rrCount} r/r conflicts  (${ms(t1, t2)})")
    if (c != null) println(s"  canonical LR(1):  ${c.nReachable} states, ${c.srCount} s/r, ${c.rrCount} r/r conflicts  (${ms(t2, t3)})")
  }

  /** each line: grammar dumpOut [sentences traceOut]; options come from the grammar's %define */
  def batch(list: String): Unit = {
    for (line <- read(list).linesIterator if line.trim.nonEmpty) {
      val parts0 = line.trim.split("\\s+")
      val lr1 = parts0(0) == "LR1"
      val parts = if (lr1) parts0.tail else parts0
      try {
        if (lr1) {
          val a = Automaton.canonical(GrammarReader.parseFile(parts(0)))
          write(parts(1), Report.lr1Sets(a))
        } else {
        val g = GrammarReader.parseFile(parts(0))
        val t = tablesFor(g, Opts())
        write(parts(1), Report.dump(t))
        if (parts.length >= 4) {
          val p = new Parser(t)
          val sents = Files.readAllLines(Paths.get(parts(2))).asScala
          write(parts(3), sents.map(s => p.trace(tokenize(g, s.trim.split("\\s+").filter(_.nonEmpty).toSeq))).mkString("", "\n", "\n"))
        }
        }
      } catch {
        case e: GrammarError => write(parts(1), "error " + e.getMessage + "\n")
      }
    }
  }
}

/** Test support: rewrite a grammar into a self-contained Bison file whose C parser prints its
  * reductions, plus random sentences and lathe's own traces for them (see tests/real_traces.sh). */
object Bisonize {
  def run(g: Grammar, o: Main.Opts, dir: String, n: Int): Unit = {
    val t = Main.tablesFor(g, o)
    val lr = t.a.kind
    def tk(x: Int) = if (x == 0) "TK_END" else if (x == 1) "error" else s"TK_$x"
    def sym(x: Int) = if (g.isTerm(x)) tk(x) else if (g.names(x).startsWith("$@")) "mid_" + g.names(x).drop(2) else s"n_$x"
    val sb = new StringBuilder
    sb ++= "%{\n#include <stdio.h>\n#include <setjmp.h>\nint yylex(void); void yyerror(const char*);\n"
    sb ++= "static char obuf[1<<24]; static int olen; static jmp_buf bail;\n"
    sb ++= "#define T(k) (olen += sprintf(obuf+olen, olen ? \" %d\" : \"%d\", k))\n"
    sb ++= "#define M(k) (olen += sprintf(obuf+olen, olen ? \" m%d\" : \"m%d\", k))\n%}\n"
    sb ++= s"%define lr.type $lr\n%define lr.default-reduction ${t.defaultMode}\n"
    sb ++= "%token TK_END 0\n"
    sb ++= "%token " + (2 until g.nTerm).map(tk).mkString(" ") + "\n"
    for (lv <- (1 to g.prec.max).toList) {
      val ts = (2 until g.nTerm).filter(g.prec(_) == lv)
      if (ts.nonEmpty) {
        val d = g.assoc(ts.head) match { case Assoc.Left => "%left"; case Assoc.Right => "%right"; case Assoc.Nonassoc => "%nonassoc"; case _ => "%precedence" }
        sb ++= d + " " + ts.map(tk).mkString(" ") + "\n"
      }
    }
    sb ++= s"%start ${sym(g.start)}\n%%\n"
    for (r <- g.rules.drop(1)) {
      val act = if (r.src > 0) s"{ T(${r.src}); }" else s"{ M(${g.names(r.lhs).drop(2)}); }"
      val prec = if (r.precSym >= 0) " %prec " + tk(r.precSym) else ""
      sb ++= s"${sym(r.lhs)}: ${if (r.rhs.isEmpty) "%empty" else r.rhs.map(sym).mkString(" ")}$prec $act;\n"
    }
    sb ++= "%%\nstatic int toks[1<<20]; static int ntok, ipos, lexcalls;\n"
    sb ++= "int yylex(void) { lexcalls++; return ipos < ntok ? toks[ipos++] : 0; }\n"
    sb ++= "void yyerror(const char *s) { (void)s; longjmp(bail, 1); }\n"
    sb ++= "static const int code[] = {0, 256" + (2 until g.nTerm).map(x => ", " + tk(x)).mkString + "};\n"
    sb ++= "int main(void) {\n  static char line[1<<22];\n  while (fgets(line, sizeof line, stdin)) {\n    ntok = 0;\n"
    sb ++= "    for (char *w = strtok(line, \" \\n\"); w; w = strtok(NULL, \" \\n\")) toks[ntok++] = code[atoi(w)];\n"
    sb ++= "    olen = 0; obuf[0] = 0; ipos = 0; lexcalls = 0;\n"
    sb ++= "    if (setjmp(bail)) { printf(\"%s%sERR %d\\n\", obuf, olen ? \" \" : \"\", lexcalls); continue; }\n"
    sb ++= "    int r = yyparse();\n    if (r == 2) printf(\"OVERFLOW\\n\"); else printf(\"%s%sACC\\n\", obuf, olen ? \" \" : \"\");\n  }\n  return 0;\n}\n"
    java.nio.file.Files.createDirectories(java.nio.file.Paths.get(dir))
    def w(name: String, text: String) = java.nio.file.Files.write(java.nio.file.Paths.get(dir, name), text.getBytes("UTF-8"))
    w("b.y", "%code top {\n#include <string.h>\n#include <stdlib.h>\n}\n" + sb.toString)
    val sents = Sentences.generate(g, n, 11).filterNot(_.contains(1))
    w("sent.txt", sents.map(_.mkString(" ")).mkString("", "\n", "\n"))
    val p = new Parser(t)
    w("lathe.txt", sents.map(s => p.trace(s.toIndexedSeq)).mkString("", "\n", "\n"))
  }
}

/** Random sentences: depth-bounded random derivations, then single-token mutations of them. */
object Sentences {
  def generate(g: Grammar, n: Int, seed: Long): Seq[Seq[Int]] = {
    val rnd = new scala.util.Random(seed)
    val yields = Report.shortestYields(g)
    // shortest-yield alternative of every nonterminal, to terminate derivations
    val len = yields.map(_.length)
    val best = Array.tabulate(g.nSym)(x => if (g.isTerm(x) || x == g.accept) -1 else g.rulesOf(x).minBy(r => g.rules(r).rhs.map(s => len(s).toLong).sum))
    def derive(x: Int, depth: Int, budget: Array[Int], out: scala.collection.mutable.ArrayBuffer[Int]): Unit =
      if (g.isTerm(x)) out += x
      else if (depth > 40 || budget(0) <= 0) out ++= yields(x)
      else {
        val r = g.rulesOf(x)(rnd.nextInt(g.rulesOf(x).length)); budget(0) -= 1
        g.rules(r).rhs.foreach(derive(_, depth + 1, budget, out))
      }
    val terms = (2 until g.nTerm).toVector
    val base = (0 until (n + 1) / 2).map { _ => val o = scala.collection.mutable.ArrayBuffer[Int](); derive(g.start, 0, Array(5 + rnd.nextInt(60)), o); o.toVector }
    val muts = (0 until n / 2).map { _ =>
      val s = base(rnd.nextInt(base.length)).toBuffer
      rnd.nextInt(3) match {
        case 0 if s.nonEmpty => s.remove(rnd.nextInt(s.length))
        case 1 if terms.nonEmpty => s.insert(rnd.nextInt(s.length + 1), terms(rnd.nextInt(terms.length)))
        case _ if s.nonEmpty && terms.nonEmpty => s(rnd.nextInt(s.length)) = terms(rnd.nextInt(terms.length))
        case _ =>
      }
      s.toVector
    }
    base ++ muts
  }
}

/** Demo: an expression calculator whose parser lathe builds at startup from a Bison grammar. */
object Calc {
  val grammar: String =
    """%token NUM
      |%left '+' '-'
      |%left '*' '/' '%'
      |%precedence NEG
      |%right '^'
      |%%
      |input: exp ;
      |exp: exp '+' exp | exp '-' exp | exp '*' exp | exp '/' exp | exp '%' exp
      |   | '-' exp %prec NEG | exp '^' exp | '(' exp ')' | NUM ;
      |""".stripMargin
  lazy val g: Grammar = GrammarReader.parse(grammar)
  lazy val parser = new Parser(new Tables(Automaton.lalr(g), "most"))

  def eval(src: String): String = {
    val words = "\\d+(\\.\\d+)?|\\S".r.findAllIn(src).toVector
    words.find(w => !w.head.isDigit && g.symbol(s"'$w'").isEmpty) match {
      case Some(w) => return s"error: bad character '$w'"
      case None =>
    }
    val toks = words.map(w => if (w.head.isDigit) g.symbol("NUM").get else g.symbol(s"'$w'").get)
    parser.run[BigDecimal](toks, i => if (words(i).head.isDigit) BigDecimal(words(i)) else BigDecimal(0), (r, v) =>
      g.rules(r).src match {
        case 1 => v(0)
        case 2 => v(0) + v(2); case 3 => v(0) - v(2); case 4 => v(0) * v(2)
        case 5 => v(0)(java.math.MathContext.DECIMAL64) / v(2); case 6 => v(0) % v(2)
        case 7 => -v(1); case 8 => v(0).pow(v(2).toIntExact); case 9 => v(1); case 10 => v(0)
        case _ => v(0)
      }) match {
      case Right(x) => x.underlying.stripTrailingZeros.toPlainString
      case Left(e)  => "error: " + e.describe(g)
    }
  }
}
