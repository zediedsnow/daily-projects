// Brotli decoder (RFC 7932), written from the spec.
import {
  BLOCK_LEN_BASE, BLOCK_LEN_EXTRA, CELL_COPY_BASE, CELL_INSERT_BASE, CODE_LENGTH_ORDER,
  CONTEXT_LUT, COPY_BASE, COPY_EXTRA, INSERT_BASE, INSERT_EXTRA, NDBITS,
} from "./tables.js";
import { BrotliError, buildDecodeTable, singleSymbolTable, type DecodeTable } from "./huffman.js";
import { NUM_TRANSFORMS, transformWord } from "./dictionary.js";

/** Peek table for code-length-code lengths (§3.5): 4 bits in -> [length consumed, value]. */
const CLC_LEN = [2, 2, 2, 3, 2, 2, 2, 4, 2, 2, 2, 3, 2, 2, 2, 4];
const CLC_VAL = [0, 4, 3, 2, 0, 4, 3, 1, 0, 4, 3, 2, 0, 4, 3, 5];

export interface DecodeStats {
  metaBlocks: number;
  uncompressedBlocks: number;
  metadataBlocks: number;
  commands: number;
  literals: number;
  dictionaryRefs: number;
  transformsUsed: Set<number>;
  blockSwitches: number;
  wbits: number;
  contextModes: Set<number>;
  npostfix: Set<number>;
  ndirect: Set<number>;
}

class BlockCategory {
  numTypes = 1;
  typeCode: DecodeTable | null = null;
  lenCode: DecodeTable | null = null;
  type = 0;
  last = 1; // second-to-last type, as in the RFC ring of two
  remaining = 1 << 24;
}

export class Decoder {
  private data: Uint8Array;
  private pos = 0;
  private bb = 0; // bit buffer
  private bc = 0; // bits in buffer
  private out: Uint8Array;
  private outLen = 0;
  private dist = [16, 15, 11, 4]; // ring of last distances; dist[distIdx & 3] is most recent
  private distIdx = 3;
  private windowSize = 0;
  stats: DecodeStats = {
    metaBlocks: 0, uncompressedBlocks: 0, metadataBlocks: 0, commands: 0, literals: 0,
    dictionaryRefs: 0, transformsUsed: new Set(), blockSwitches: 0, wbits: 0,
    contextModes: new Set(), npostfix: new Set(), ndirect: new Set(),
  };

  constructor(data: Uint8Array, sizeHint = 0) {
    this.data = data;
    this.out = new Uint8Array(Math.max(1024, sizeHint || data.length * 4));
  }

  // ------------------------------------------------------------ bit input
  private refill(): void {
    while (this.bc <= 24) {
      const byte = this.pos < this.data.length ? this.data[this.pos] : 0;
      this.pos++;
      this.bb = (this.bb | (byte << this.bc)) >>> 0;
      this.bc += 8;
    }
  }
  private bits(n: number): number {
    if (n === 0) return 0;
    if (this.bc < n) this.refill();
    const v = this.bb & ((1 << n) - 1);
    this.bb >>>= n;
    this.bc -= n;
    return v;
  }
  private checkOverrun(): void {
    if ((this.pos - this.data.length) * 8 > this.bc) throw new BrotliError("unexpected end of stream");
  }
  private bitsUsedInByte(): number {
    return this.bc & 7;
  }
  /** Skip to the next byte boundary; padding bits must be zero. */
  private alignToByte(): void {
    const k = this.bc & 7;
    if (k && this.bits(k) !== 0) throw new BrotliError("nonzero padding bits");
  }
  private sym(t: DecodeTable): number {
    if (this.bc < 15) this.refill();
    const e = t.table[this.bb & ((1 << t.root) - 1)];
    if (e >= 0) {
      const l = e & 15;
      this.bb >>>= l;
      this.bc -= l;
      return e >> 4;
    }
    // canonical slow path for codes longer than the root table
    let code = 0, first = 0, index = 0;
    for (let len = 1; len <= 15; len++) {
      code |= this.bits(1);
      const c = t.count[len];
      if (code - c < first) return t.symbols[index + (code - first)];
      index += c;
      first += c;
      first <<= 1;
      code <<= 1;
    }
    throw new BrotliError("invalid prefix code");
  }

  // ------------------------------------------------------------ output
  private ensure(n: number): void {
    if (this.outLen + n > this.out.length) {
      let size = this.out.length * 2;
      while (size < this.outLen + n) size *= 2;
      const b = new Uint8Array(size);
      b.set(this.out.subarray(0, this.outLen));
      this.out = b;
    }
  }

  // ------------------------------------------------------------ headers
  private readWbits(): number {
    if (this.bits(1) === 0) return 16;
    const n = this.bits(3);
    if (n !== 0) return 17 + n;
    const m = this.bits(3);
    if (m === 1) throw new BrotliError("large-window brotli not supported");
    return m === 0 ? 17 : 8 + m;
  }
  private varLenUint8(): number {
    if (this.bits(1) === 0) return 0;
    const n = this.bits(3);
    if (n === 0) return 1;
    return (1 << n) + this.bits(n);
  }

  /** Read a prefix code over an alphabet of `size` symbols (§3.4, §3.5). */
  private readPrefixCode(size: number): DecodeTable {
    const hskip = this.bits(2);
    if (hskip === 1) {
      let abits = 0;
      while (1 << abits < size) abits++;
      const nsym = this.bits(2) + 1;
      const syms: number[] = [];
      for (let i = 0; i < nsym; i++) {
        const s = this.bits(abits);
        if (s >= size) throw new BrotliError("simple code symbol out of range");
        if (syms.includes(s)) throw new BrotliError("duplicate symbol in simple code");
        syms.push(s);
      }
      if (nsym === 1) return singleSymbolTable(syms[0]);
      const lengths = new Uint8Array(size);
      if (nsym === 2) {
        lengths[syms[0]] = 1;
        lengths[syms[1]] = 1;
      } else if (nsym === 3) {
        lengths[syms[0]] = 1;
        lengths[syms[1]] = 2;
        lengths[syms[2]] = 2;
      } else if (this.bits(1) === 0) {
        for (const s of syms) lengths[s] = 2;
      } else {
        lengths[syms[0]] = 1;
        lengths[syms[1]] = 2;
        lengths[syms[2]] = 3;
        lengths[syms[3]] = 3;
      }
      return buildDecodeTable(lengths, size);
    }
    // complex prefix code: first the code-length code
    const clcLengths = new Uint8Array(18);
    let space = 32;
    let numCodes = 0;
    for (let i = hskip; i < 18; i++) {
      if (this.bc < 4) this.refill();
      const peek = this.bb & 15;
      const l = CLC_LEN[peek];
      this.bb >>>= l;
      this.bc -= l;
      const v = CLC_VAL[peek];
      clcLengths[CODE_LENGTH_ORDER[i]] = v;
      if (v !== 0) {
        space -= 32 >> v;
        numCodes++;
        if (space <= 0) break;
      }
    }
    if (numCodes !== 1 && space !== 0) throw new BrotliError("invalid code length code");
    const clc = buildDecodeTable(clcLengths, 18);
    // then the symbol code lengths
    const lengths = new Uint8Array(size);
    let symbol = 0;
    let prevLen = 8;
    let repeat = 0;
    let repeatLen = 0;
    let sp = 32768;
    while (symbol < size && sp > 0) {
      const c = this.sym(clc);
      if (c < 16) {
        repeat = 0;
        lengths[symbol++] = c;
        if (c !== 0) {
          prevLen = c;
          sp -= 32768 >> c;
        }
      } else {
        const extra = c === 16 ? 2 : 3;
        const newLen = c === 16 ? prevLen : 0;
        if (repeatLen !== newLen) {
          repeat = 0;
          repeatLen = newLen;
        }
        const old = repeat;
        if (repeat > 0) repeat = (repeat - 2) << extra;
        repeat += this.bits(extra) + 3;
        const delta = repeat - old;
        if (symbol + delta > size) throw new BrotliError("code length repeat overflows alphabet");
        for (let k = 0; k < delta; k++) lengths[symbol++] = repeatLen;
        if (repeatLen !== 0) sp -= delta << (15 - repeatLen);
      }
    }
    if (sp !== 0) throw new BrotliError("incomplete or oversubscribed prefix code");
    return buildDecodeTable(lengths, size);
  }

  private readBlockLength(t: DecodeTable): number {
    const c = this.sym(t);
    return BLOCK_LEN_BASE[c] + this.bits(BLOCK_LEN_EXTRA[c]);
  }

  private readContextMap(size: number, ntrees: number): Uint8Array {
    const map = new Uint8Array(size);
    if (ntrees < 2) return map;
    const rlemax = this.bits(1) ? this.bits(4) + 1 : 0;
    const code = this.readPrefixCode(ntrees + rlemax);
    let i = 0;
    while (i < size) {
      const s = this.sym(code);
      if (s === 0) map[i++] = 0;
      else if (s <= rlemax) {
        const run = (1 << s) + this.bits(s);
        if (i + run > size) throw new BrotliError("context map run overflows");
        i += run; // zeros already
      } else map[i++] = s - rlemax;
    }
    if (this.bits(1)) {
      // inverse move-to-front
      const mtf = new Uint8Array(256);
      for (let k = 0; k < 256; k++) mtf[k] = k;
      for (let k = 0; k < size; k++) {
        const idx = map[k];
        const v = mtf[idx];
        map[k] = v;
        for (let j = idx; j > 0; j--) mtf[j] = mtf[j - 1];
        mtf[0] = v;
      }
    }
    return map;
  }

  private readBlockCategory(): BlockCategory {
    const c = new BlockCategory();
    c.numTypes = this.varLenUint8() + 1;
    if (c.numTypes >= 2) {
      c.typeCode = this.readPrefixCode(c.numTypes + 2);
      c.lenCode = this.readPrefixCode(26);
      c.remaining = this.readBlockLength(c.lenCode);
    }
    return c;
  }

  private switchBlock(c: BlockCategory): void {
    const t = this.sym(c.typeCode!);
    let next: number;
    if (t === 0) next = c.last;
    else if (t === 1) next = c.type + 1;
    else next = t - 2;
    if (next >= c.numTypes) next -= c.numTypes;
    c.last = c.type;
    c.type = next;
    c.remaining = this.readBlockLength(c.lenCode!);
    this.stats.blockSwitches++;
  }

  // ------------------------------------------------------------ main loop
  decode(): Uint8Array {
    const wbits = this.readWbits();
    this.stats.wbits = wbits;
    this.windowSize = (1 << wbits) - 16;
    for (;;) {
      const isLast = this.bits(1);
      if (isLast && this.bits(1)) break; // ISLASTEMPTY
      const mnibbles = this.bits(2);
      if (mnibbles === 3) {
        // metadata block
        if (this.bits(1) !== 0) throw new BrotliError("reserved bit set");
        const skipBytes = this.bits(2);
        let skipLen = 0;
        for (let i = 0; i < skipBytes; i++) {
          const b = this.bits(8);
          if (i + 1 === skipBytes && skipBytes > 1 && b === 0) throw new BrotliError("exuberant metadata length");
          skipLen |= b << (8 * i);
        }
        if (skipBytes) skipLen += 1;
        this.alignToByte();
        // bytes are now taken from the buffer: drain whole bytes held in bb first
        for (let i = 0; i < skipLen; i++) this.bits(8);
        this.checkOverrun();
        this.stats.metadataBlocks++;
        if (isLast) break;
        continue;
      }
      const nibbles = mnibbles + 4;
      let mlen = 0;
      for (let i = 0; i < nibbles; i++) {
        const nib = this.bits(4);
        if (i + 1 === nibbles && nibbles > 4 && nib === 0) throw new BrotliError("exuberant MLEN nibble");
        mlen |= nib << (4 * i);
      }
      mlen = (mlen >>> 0) + 1;
      this.stats.metaBlocks++;
      if (!isLast && this.bits(1)) {
        // uncompressed meta-block
        this.alignToByte();
        this.ensure(mlen);
        for (let i = 0; i < mlen; i++) this.out[this.outLen++] = this.bits(8);
        this.checkOverrun();
        this.stats.uncompressedBlocks++;
        continue;
      }
      this.decodeCompressed(mlen);
      this.checkOverrun();
      if (isLast) break;
    }
    // final padding must be zero
    this.alignToByte();
    this.checkOverrun();
    return this.out.slice(0, this.outLen);
  }

  /** Bytes of input consumed (after decode()). */
  get consumed(): number {
    return this.pos - (this.bc >> 3);
  }

  private decodeCompressed(mlen: number): void {
    const L = this.readBlockCategory();
    const I = this.readBlockCategory();
    const D = this.readBlockCategory();
    const npostfix = this.bits(2);
    const ndirect = this.bits(4) << npostfix;
    this.stats.npostfix.add(npostfix);
    this.stats.ndirect.add(ndirect);
    const postfixMask = (1 << npostfix) - 1;
    const modes = new Uint8Array(L.numTypes);
    for (let i = 0; i < L.numTypes; i++) {
      modes[i] = this.bits(2);
      this.stats.contextModes.add(modes[i]);
    }
    const ntreesL = this.varLenUint8() + 1;
    const cmapL = this.readContextMap(64 * L.numTypes, ntreesL);
    const ntreesD = this.varLenUint8() + 1;
    const cmapD = this.readContextMap(4 * D.numTypes, ntreesD);
    const litCodes: DecodeTable[] = [];
    for (let i = 0; i < ntreesL; i++) litCodes.push(this.readPrefixCode(256));
    const cmdCodes: DecodeTable[] = [];
    for (let i = 0; i < I.numTypes; i++) cmdCodes.push(this.readPrefixCode(704));
    const distAlphabet = 16 + ndirect + (48 << npostfix);
    const distCodes: DecodeTable[] = [];
    for (let i = 0; i < ntreesD; i++) distCodes.push(this.readPrefixCode(distAlphabet));

    const end = this.outLen + mlen;
    this.ensure(mlen + 32);
    let out = this.out;
    let p1 = this.outLen > 0 ? out[this.outLen - 1] : 0;
    let p2 = this.outLen > 1 ? out[this.outLen - 2] : 0;
    let litBase = 64 * L.type;
    let lutBase = modes[L.type] << 9;
    const st = this.stats;

    while (this.outLen < end) {
      if (this.pos > this.data.length + 8) this.checkOverrun();
      if (I.remaining === 0) this.switchBlock(I);
      I.remaining--;
      const cmd = this.sym(cmdCodes[I.type]);
      const cell = cmd >> 6;
      const insCode = CELL_INSERT_BASE[cell] + ((cmd >> 3) & 7);
      const copyCode = CELL_COPY_BASE[cell] + (cmd & 7);
      const insLen = INSERT_BASE[insCode] + this.bits(INSERT_EXTRA[insCode]);
      const copyLen = COPY_BASE[copyCode] + this.bits(COPY_EXTRA[copyCode]);
      st.commands++;
      if (this.outLen + insLen > end) throw new BrotliError("insert length exceeds meta-block");
      for (let k = 0; k < insLen; k++) {
        if (L.remaining === 0) {
          this.switchBlock(L);
          litBase = 64 * L.type;
          lutBase = modes[L.type] << 9;
        }
        L.remaining--;
        const ctx = CONTEXT_LUT[lutBase + p1] | CONTEXT_LUT[lutBase + 256 + p2];
        const lit = this.sym(litCodes[cmapL[litBase + ctx]]);
        out[this.outLen++] = lit;
        p2 = p1;
        p1 = lit;
      }
      st.literals += insLen;
      if (this.outLen === end) break;

      // distance
      let distance: number;
      let dcode: number;
      if (cell < 2) {
        dcode = 0;
      } else {
        if (D.remaining === 0) this.switchBlock(D);
        D.remaining--;
        const cid = copyLen > 4 ? 3 : copyLen - 2;
        dcode = this.sym(distCodes[cmapD[4 * D.type + cid]]);
      }
      const ring = this.dist;
      const di = this.distIdx;
      if (dcode < 16) {
        const last = ring[di & 3];
        const last2 = ring[(di - 1) & 3];
        switch (dcode) {
          case 0: distance = last; break;
          case 1: distance = last2; break;
          case 2: distance = ring[(di - 2) & 3]; break;
          case 3: distance = ring[(di - 3) & 3]; break;
          case 4: distance = last - 1; break;
          case 5: distance = last + 1; break;
          case 6: distance = last - 2; break;
          case 7: distance = last + 2; break;
          case 8: distance = last - 3; break;
          case 9: distance = last + 3; break;
          case 10: distance = last2 - 1; break;
          case 11: distance = last2 + 1; break;
          case 12: distance = last2 - 2; break;
          case 13: distance = last2 + 2; break;
          case 14: distance = last2 - 3; break;
          default: distance = last2 + 3; break;
        }
        if (distance <= 0) throw new BrotliError("invalid distance from ring buffer");
      } else if (dcode < 16 + ndirect) {
        distance = dcode - 15;
      } else {
        const x = dcode - ndirect - 16;
        const ndistbits = 1 + (x >> (npostfix + 1));
        const hcode = x >> npostfix;
        const lcode = x & postfixMask;
        const offset = ((2 + (hcode & 1)) << ndistbits) - 4;
        distance = ((offset + this.bits(ndistbits)) << npostfix) + lcode + ndirect + 1;
      }

      const maxDistance = Math.min(this.windowSize, this.outLen);
      if (distance > maxDistance) {
        // static dictionary reference
        if (copyLen < 4 || copyLen > 24) throw new BrotliError("invalid dictionary word length");
        const wordId = distance - maxDistance - 1;
        const nbits = NDBITS[copyLen];
        const index = wordId & ((1 << nbits) - 1);
        const t = wordId >>> nbits;
        if (t >= NUM_TRANSFORMS) throw new BrotliError("invalid dictionary transform");
        if (this.outLen + 40 > out.length) {
          this.ensure(40);
          out = this.out;
        }
        const n = transformWord(out, this.outLen, copyLen, index, t);
        if (this.outLen + n > end) throw new BrotliError("dictionary word exceeds meta-block");
        this.outLen += n;
        st.dictionaryRefs++;
        st.transformsUsed.add(t);
      } else {
        if (dcode !== 0) {
          this.distIdx = di + 1;
          ring[(di + 1) & 3] = distance;
        }
        if (this.outLen + copyLen > end) throw new BrotliError("copy length exceeds meta-block");
        let src = this.outLen - distance;
        let dst = this.outLen;
        if (distance >= copyLen) out.copyWithin(dst, src, src + copyLen);
        else for (let k = 0; k < copyLen; k++) out[dst++] = out[src++];
        this.outLen += copyLen;
      }
      p1 = this.outLen > 0 ? out[this.outLen - 1] : 0;
      p2 = this.outLen > 1 ? out[this.outLen - 2] : 0;
    }
  }
}

export function decompress(data: Uint8Array): Uint8Array {
  return new Decoder(data).decode();
}
