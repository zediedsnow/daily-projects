package lathe

/** A small fixed-capacity bit set over Ints, used for terminal sets and rule sets. */
final class Bits(val words: Array[Long]) {
  def this(n: Int) = this(new Array[Long]((n + 63) >>> 6))

  inline def add(i: Int): Unit = words(i >>> 6) |= (1L << (i & 63))
  inline def remove(i: Int): Unit = words(i >>> 6) &= ~(1L << (i & 63))
  inline def contains(i: Int): Boolean = (words(i >>> 6) & (1L << (i & 63))) != 0

  /** this |= o; returns true if this changed. */
  def orWith(o: Bits): Boolean = {
    var changed = false
    var k = 0
    while (k < words.length) {
      val nw = words(k) | o.words(k)
      if (nw != words(k)) { words(k) = nw; changed = true }
      k += 1
    }
    changed
  }

  def intersects(o: Bits): Boolean = {
    var k = 0
    while (k < words.length) { if ((words(k) & o.words(k)) != 0) return true; k += 1 }
    false
  }

  def isEmpty: Boolean = {
    var k = 0
    while (k < words.length) { if (words(k) != 0) return false; k += 1 }
    true
  }

  def count: Int = { var c = 0; var k = 0; while (k < words.length) { c += java.lang.Long.bitCount(words(k)); k += 1 }; c }

  def copy: Bits = new Bits(words.clone())

  def foreach(f: Int => Unit): Unit = {
    var k = 0
    while (k < words.length) {
      var w = words(k)
      while (w != 0) {
        val b = java.lang.Long.numberOfTrailingZeros(w)
        f((k << 6) + b)
        w &= w - 1
      }
      k += 1
    }
  }

  def toList: List[Int] = { val b = List.newBuilder[Int]; foreach(b += _); b.result() }

  override def equals(o: Any): Boolean = o match {
    case b: Bits => java.util.Arrays.equals(words, b.words)
    case _       => false
  }
  override def hashCode: Int = java.util.Arrays.hashCode(words)
}
