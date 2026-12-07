/** LSB-first bit writer into a growable byte buffer. */
export class BitWriter {
  buf: Uint8Array;
  len = 0; // whole bytes flushed
  private acc = 0;
  private n = 0; // bits in acc (< 8 after each write)

  constructor(cap = 1 << 16) {
    this.buf = new Uint8Array(cap);
  }

  private grow(extra: number): void {
    if (this.len + extra <= this.buf.length) return;
    let size = this.buf.length * 2;
    while (size < this.len + extra) size *= 2;
    const b = new Uint8Array(size);
    b.set(this.buf.subarray(0, this.len));
    this.buf = b;
  }

  /** Write the low `count` bits of `value` (count <= 24). */
  bits(count: number, value: number): void {
    if (count === 0) return;
    this.acc |= (value & ((1 << count) - 1)) << this.n;
    this.n += count;
    if (this.n >= 8) {
      this.grow(4);
      while (this.n >= 8) {
        this.buf[this.len++] = this.acc & 0xff;
        this.acc >>>= 8;
        this.n -= 8;
      }
    }
  }

  /** Total bits written so far. */
  get bitLength(): number {
    return this.len * 8 + this.n;
  }

  /** Pad with zero bits to a byte boundary. */
  align(): void {
    if (this.n > 0) this.bits(8 - this.n, 0);
  }

  /** Append raw bytes; the writer must be byte aligned. */
  bytes(data: Uint8Array): void {
    if (this.n !== 0) throw new Error("bytes() needs byte alignment");
    this.grow(data.length);
    this.buf.set(data, this.len);
    this.len += data.length;
  }

  /** Append the bits of another writer. */
  append(other: BitWriter): void {
    const full = other.len;
    if (this.n === 0) {
      this.bytes(other.buf.subarray(0, full));
    } else {
      for (let i = 0; i < full; i++) this.bits(8, other.buf[i]);
    }
    if (other.n) this.bits(other.n, other.acc);
  }

  finish(): Uint8Array {
    this.align();
    return this.buf.slice(0, this.len);
  }
}
