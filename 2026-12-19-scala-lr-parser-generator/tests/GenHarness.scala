// Reads sentences (token names, one sentence per line) and prints the reduction trace of the
// lathe-generated GeneratedParser, in the same format as `lathe trace`.
object GenHarness {
  def main(args: Array[String]): Unit = {
    import GeneratedParser.*
    for (line <- scala.io.Source.stdin.getLines()) {
      val words = line.trim.split("\\s+").filter(_.nonEmpty)
      val toks = words.map(w => tokenCode(if (w.length == 1 && !w.head.isLetterOrDigit) s"'$w'" else w)).toIndexedSeq
      val sb = new StringBuilder
      val res = parse[Unit](toks, _ => (), (r, _) => if (r != 0) {
        if (sb.nonEmpty) sb += ' '
        sb ++= (if (ruleSrc(r) > 0) ruleSrc(r).toString else "m" + ruleNames(r).takeWhile(_ != ':').stripPrefix("$@"))
      })
      if (sb.nonEmpty) sb += ' '
      res match {
        case Right(_) => sb ++= "ACC"
        case Left(e)  => sb ++= "ERR " + e.tokensRead
      }
      println(sb)
    }
  }
}
