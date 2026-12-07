// Low-level Brotli stream writer: turns commands + structural choices into bits.
// Everything the format allows is expressible here (block splits for all three
// categories, context modes and maps, NPOSTFIX/NDIRECT, simple and complex
// prefix codes, IMTF/RLE context maps, ring-buffer distance codes, dictionary
// references, uncompressed and metadata blocks) so a test can drive every path.
import { BitWriter } from "./bitwriter.js";
import { canonicalCodes, limitedHuffmanLengths } from "./huffman.js";
import {
  BLOCK_LEN_BASE, BLOCK_LEN_EXTRA, CODE_LENGTH_ORDER, CONTEXT_LUT, COPY_BASE, COPY_EXTRA,
  INSERT_BASE, INSERT_EXTRA,
} from "./tables.js";

export interface Command {
  ins: number; // literals before the copy
  copy: number; // copy length (0 only for a final insert-only command)
  dist: number; // backward distance, or a full dictionary distance (> max distance)
  /** Bytes produced by the copy part when it differs from `copy` (dictionary words with transforms). */
  out?: number;
  /** Chaos/testing: force this distance code instead of choosing one. */
  dcode?: number;
  /** Chaos/testing: false forbids the implicit-distance cells for code 0. */
  implicit?: boolean;
}

export interface BlockSplit {
  numTypes: number;
  types: number[]; // first must be 0
  lens: number[]; // symbol counts per block (sum = symbols in category)
}

export interface MetaBlockPlan {
  npostfix: number;
  ndirect: number;
  lit: BlockSplit;
  cmd: BlockSplit;
  dist: BlockSplit;
  contextModes: number[]; // per literal block type
  litCmap: Uint8Array; // 64 * lit.numTypes
  ntreesL: number;
  distCmap: Uint8Array; // 4 * dist.numTypes
  ntreesD: number;
  /** Optional source of randomness for equivalent encodings (tests only). */
  rng?: () => number;
}

/** Persistent state across meta-blocks: the distance ring. */
export class EncoderState {
  ring = [16, 15, 11, 4];
  idx = 3;
  last(k: number): number {
    return this.ring[(this.idx - k) & 3];
  }
  push(d: number): void {
    this.idx++;
    this.ring[this.idx & 3] = d;
  }
}

// ---------------------------------------------------------------- helpers

export function insertCode(len: number): number {
  let c = 23;
  while (INSERT_BASE[c] > len) c--;
  return c;
}
export function copyCode(len: number): number {
  let c = 23;
  while (COPY_BASE[c] > len) c--;
  return c;
}
export function blockLenCode(len: number): number {
  let c = 25;
  while (BLOCK_LEN_BASE[c] > len) c--;
  return c;
}
const EXPLICIT_CELL: number[][] = [
  [2, 3, 6],
  [4, 5, 8],
  [7, 9, 10],
];
export function commandSymbol(ic: number, cc: number, implicitZero: boolean): number {
  let cell: number;
  if (implicitZero) {
    if (ic >= 8 || cc >= 16) throw new Error("no implicit cell");
    cell = cc < 8 ? 0 : 1;
  } else cell = EXPLICIT_CELL[ic >> 3][cc >> 3];
  return (cell << 6) | ((ic & 7) << 3) | (cc & 7);
}

/** Explicit (non-ring) distance code: [code, extra bit count, extra value]. */
export function distanceCode(d: number, npostfix: number, ndirect: number): [number, number, number] {
  if (d <= ndirect) return [15 + d, 0, 0];
  const v = d - ndirect - 1;
  const lcode = v & ((1 << npostfix) - 1);
  const u = Math.floor(v / (1 << npostfix)) + 4;
  const ndistbits = 31 - Math.clz32(u) - 1;
  const prefix = (u >>> ndistbits) & 1;
  const hcode = 2 * (ndistbits - 1) + prefix;
  return [16 + ndirect + ((hcode << npostfix) | lcode), ndistbits, u - ((2 + prefix) << ndistbits)];
}

/** Which ring codes (0..15) yield distance d. */
export function ringCodes(st: EncoderState, d: number): number[] {
  const out: number[] = [];
  const l1 = st.last(0), l2 = st.last(1);
  const cand = [
    l1, l2, st.last(2), st.last(3), l1 - 1, l1 + 1, l1 - 2, l1 + 2, l1 - 3, l1 + 3,
    l2 - 1, l2 + 1, l2 - 2, l2 + 2, l2 - 3, l2 + 3,
  ];
  for (let c = 0; c < 16; c++) if (cand[c] === d) out.push(c);
  return out;
}

export function writeVarLenUint8(w: BitWriter, v: number): void {
  if (v === 0) {
    w.bits(1, 0);
    return;
  }
  w.bits(1, 1);
  const n = 31 - Math.clz32(v);
  w.bits(3, n);
  w.bits(n, v - (1 << n));
}

export function writeWbits(w: BitWriter, wbits: number): void {
  if (wbits === 16) w.bits(1, 0);
  else if (wbits === 17) w.bits(7, 1);
  else if (wbits > 17) w.bits(4, 1 | ((wbits - 17) << 1));
  else w.bits(7, 1 | ((wbits - 8) << 4));
}

// value -> [bits, length] for code-length-code lengths (inverse of the §3.5 table)
const CLC_ENC: [number, number][] = [[0, 2], [7, 4], [3, 3], [2, 2], [1, 2], [15, 4]];

/** A prefix code ready for writing: per-symbol (bit-reversed) codes and lengths. */
export interface PrefixCode {
  lengths: Uint8Array;
  codes: Uint16Array;
}

function alphabetBits(size: number): number {
  let b = 0;
  while (1 << b < size) b++;
  return b;
}

/**
 * Choose and write a prefix code for histogram `hist` over `size` symbols.
 * Returns the code the data must then be written with.
 */
export function writePrefixCode(w: BitWriter, hist: ArrayLike<number>, size: number, rng?: () => number): PrefixCode {
  const used: number[] = [];
  for (let i = 0; i < size; i++) if (hist[i] > 0) used.push(i);
  if (used.length === 0) used.push(0);
  const forceComplex = rng && used.length >= 2 && rng() < 0.3;
  if (used.length <= 4 && !forceComplex) {
    used.sort((a, b) => hist[b] - hist[a] || a - b);
    const lengths = new Uint8Array(size);
    const n = used.length;
    let order = used.slice();
    let treeSelect = 0;
    if (n === 2) { lengths[order[0]] = 1; lengths[order[1]] = 1; }
    else if (n === 3) { lengths[order[0]] = 1; lengths[order[1]] = 2; lengths[order[2]] = 2; }
    else if (n === 4) {
      const f = order.map((s) => hist[s]);
      const flat = 2 * (f[0] + f[1] + f[2] + f[3]);
      const skew = f[0] + 2 * f[1] + 3 * (f[2] + f[3]);
      treeSelect = rng ? (rng() < 0.5 ? 1 : 0) : skew < flat ? 1 : 0;
      if (treeSelect) { lengths[order[0]] = 1; lengths[order[1]] = 2; lengths[order[2]] = 3; lengths[order[3]] = 3; }
      else for (const s of order) lengths[s] = 2;
    }
    if (rng && n === 2) order = rng() < 0.5 ? order : [order[1], order[0]];
    if (rng && n === 3) order = rng() < 0.5 ? order : [order[0], order[2], order[1]];
    w.bits(2, 1);
    w.bits(2, n - 1);
    const ab = alphabetBits(size);
    for (const s of order) w.bits(ab, s);
    if (n === 4) w.bits(1, treeSelect);
    return { lengths, codes: canonicalCodes(lengths) };
  }
  const h = new Float64Array(size);
  for (let i = 0; i < size; i++) h[i] = hist[i];
  if (used.length < 2) h[used[0] === 0 ? 1 : 0] = 1; // complex codes need two symbols
  const lengths = limitedHuffmanLengths(h, 15);
  writeComplexLengths(w, lengths, rng);
  return { lengths, codes: canonicalCodes(lengths) };
}

/** RLE-code the code lengths with symbols 16/17 and write them (§3.5). */
function writeComplexLengths(w: BitWriter, lengths: Uint8Array, rng?: () => number): void {
  let last = lengths.length - 1;
  while (last >= 0 && lengths[last] === 0) last--;
  const syms: number[] = [];
  const extras: number[] = [];
  let prev = 8;
  let i = 0;
  const bijective = (count: number, base: number, sym: number) => {
    // count >= 3; digits of (count - 2) in bijective base `base`, most significant first
    let s = count - 2;
    const digits: number[] = [];
    while (s > 0) {
      const d = ((s - 1) % base) + 1;
      digits.push(d);
      s = (s - d) / base;
    }
    for (let k = digits.length - 1; k >= 0; k--) {
      syms.push(sym);
      extras.push(digits[k] - 1);
    }
  };
  while (i <= last) {
    const v = lengths[i];
    let run = 1;
    while (i + run <= last && lengths[i + run] === v) run++;
    const useRle = !rng || rng() < 0.8;
    if (v === 0) {
      if (run >= 3 && useRle) bijective(run, 8, 17);
      else for (let k = 0; k < run; k++) { syms.push(0); extras.push(0); }
    } else {
      let r = run;
      if (v !== prev) {
        syms.push(v); extras.push(0);
        prev = v;
        r--;
      }
      if (r >= 3 && useRle) bijective(r, 4, 16);
      else for (let k = 0; k < r; k++) { syms.push(v); extras.push(0); }
    }
    i += run;
  }
  const hist = new Float64Array(18);
  for (const s of syms) hist[s]++;
  const clc = limitedHuffmanLengths(hist, 5);
  let nz = 0;
  for (let k = 0; k < 18; k++) if (clc[k]) nz++;
  let hskip = 0;
  if (clc[1] === 0 && clc[2] === 0) hskip = clc[3] === 0 ? 3 : 2;
  if (rng && hskip > 0 && rng() < 0.3) hskip = rng() < 0.5 || hskip === 2 ? 0 : 2;
  w.bits(2, hskip);
  if (nz === 1) {
    // Single code-length symbol: all 18 entries are sent and it decodes with zero bits.
    for (let k = hskip; k < 18; k++) {
      const [b, l] = CLC_ENC[clc[CODE_LENGTH_ORDER[k]]];
      w.bits(l, b);
    }
    for (let k = 0; k < syms.length; k++) w.bits(syms[k] === 16 ? 2 : syms[k] === 17 ? 3 : 0, extras[k]);
    return;
  }
  let lastK = 17;
  while (clc[CODE_LENGTH_ORDER[lastK]] === 0) lastK--;
  for (let k = hskip; k <= lastK; k++) {
    const [b, l] = CLC_ENC[clc[CODE_LENGTH_ORDER[k]]];
    w.bits(l, b);
  }
  const codes = canonicalCodes(clc);
  for (let k = 0; k < syms.length; k++) {
    const s = syms[k];
    w.bits(clc[s], codes[s]);
    if (s === 16) w.bits(2, extras[k]);
    else if (s === 17) w.bits(3, extras[k]);
  }
}

/** Write a context map (§7.3) choosing IMTF/RLE by trying the options. */
export function writeContextMap(w: BitWriter, map: Uint8Array, ntrees: number, rng?: () => number): void {
  writeVarLenUint8(w, ntrees - 1);
  if (ntrees < 2) return;
  let best: BitWriter | null = null;
  const options: [boolean, number][] = [];
  for (const imtf of [false, true]) for (const rle of [0, 1, 2, 3, 4, 5, 6, 8, 16]) options.push([imtf, rle]);
  const tryList = rng ? [options[Math.floor(rng() * options.length)]] : options;
  for (const [imtf, rlemaxCap] of tryList) {
    const tw = new BitWriter(256);
    let vals = map;
    if (imtf) {
      vals = new Uint8Array(map.length);
      const mtf: number[] = [];
      for (let k = 0; k < 256; k++) mtf.push(k);
      for (let k = 0; k < map.length; k++) {
        const idx = mtf.indexOf(map[k]);
        vals[k] = idx;
        mtf.splice(idx, 1);
        mtf.unshift(map[k]);
      }
    }
    // longest zero run decides useful RLEMAX
    let maxRun = 0;
    for (let k = 0, r = 0; k < vals.length; k++) {
      r = vals[k] === 0 ? r + 1 : 0;
      if (r > maxRun) maxRun = r;
    }
    const rlemax = Math.min(rlemaxCap, maxRun >= 2 ? 31 - Math.clz32(maxRun) : 0);
    const syms: number[] = [];
    const extra: number[] = [];
    for (let k = 0; k < vals.length; ) {
      if (vals[k] !== 0) {
        syms.push(vals[k] + rlemax); extra.push(0); k++;
        continue;
      }
      let r = 0;
      while (k + r < vals.length && vals[k + r] === 0) r++;
      k += r;
      while (r > 0) {
        if (r < 2 || rlemax === 0) { syms.push(0); extra.push(0); r--; continue; }
        const kk = Math.min(rlemax, 31 - Math.clz32(r));
        const len = Math.min(r, (2 << kk) - 1);
        syms.push(kk); extra.push(len - (1 << kk));
        r -= len;
      }
    }
    const size = ntrees + rlemax;
    const hist = new Float64Array(size);
    for (const s of syms) hist[s]++;
    if (rlemax > 0) { tw.bits(1, 1); tw.bits(4, rlemax - 1); } else tw.bits(1, 0);
    const code = writePrefixCode(tw, hist, size, rng);
    for (let k = 0; k < syms.length; k++) {
      const s = syms[k];
      tw.bits(code.lengths[s], code.codes[s]);
      if (s > 0 && s <= rlemax) tw.bits(s, extra[k]);
    }
    tw.bits(1, imtf ? 1 : 0);
    if (!best || tw.bitLength < best.bitLength) best = tw;
  }
  w.append(best!);
}

// ---------------------------------------------------------------- meta-block

interface SwitchInfo {
  typeSyms: number[]; // per block j >= 1
  lenCodes: number[]; // per block j >= 0
  lenExtra: number[];
}
function switchInfo(s: BlockSplit, rng?: () => number): SwitchInfo {
  const typeSyms: number[] = [0];
  const lenCodes: number[] = [];
  const lenExtra: number[] = [];
  let last = 1, cur = 0;
  for (let j = 0; j < s.types.length; j++) {
    const len = s.lens[j];
    const c = blockLenCode(len);
    lenCodes.push(c);
    lenExtra.push(len - BLOCK_LEN_BASE[c]);
    if (j === 0) continue;
    const t = s.types[j];
    const opts: number[] = [];
    if (t === last) opts.push(0);
    if (t === (cur + 1) % s.numTypes) opts.push(1);
    opts.push(t + 2);
    typeSyms.push(rng ? opts[Math.floor(rng() * opts.length)] : opts[0]);
    last = cur;
    cur = t;
  }
  return { typeSyms, lenCodes, lenExtra };
}

class BlockCursor {
  j = 0;
  left: number;
  constructor(public split: BlockSplit) {
    this.left = split.lens[0] ?? 0;
  }
  /** Advance to the next symbol; returns the block index that the symbol uses and whether a switch happened. */
  next(): boolean {
    if (this.left === 0) {
      this.j++;
      this.left = this.split.lens[this.j];
      this.left--;
      return true;
    }
    this.left--;
    return false;
  }
  get type(): number {
    return this.split.types[this.j];
  }
}

export interface MetaBlockCounts {
  literals: number;
  commands: number;
  distances: number;
}

export function singleSplit(count: number): BlockSplit {
  return { numTypes: 1, types: [0], lens: [count] };
}

export interface MetaBlockCounts {
  literals: number;
  commands: number;
  distances: number;
}

/**
 * Resolve each command's distance coding against the ring and the
 * implicit-cell rules. Returns per command: symbol, distance symbol (-1 = none),
 * and extra bits. Mutates the ring state.
 */
interface Resolved {
  cmdSym: number;
  insExtraN: number; insExtra: number;
  copyExtraN: number; copyExtra: number;
  dsym: number; dExtraN: number; dExtra: number; cid: number;
}

export function resolveCommands(
  data: Uint8Array, cmds: Command[], start: number, mlen: number, window: number,
  plan: { npostfix: number; ndirect: number; rng?: () => number }, st: EncoderState,
): Resolved[] {
  const out: Resolved[] = [];
  let pos = start;
  const end = start + mlen;
  const rng = plan.rng;
  for (const c of cmds) {
    const ic = insertCode(c.ins);
    pos += c.ins;
    const r: Resolved = {
      cmdSym: 0, insExtraN: INSERT_EXTRA[ic], insExtra: c.ins - INSERT_BASE[ic],
      copyExtraN: 0, copyExtra: 0, dsym: -1, dExtraN: 0, dExtra: 0, cid: 0,
    };
    if (pos === end) {
      // meta-block ends after the insert: copy part is never read
      const cc = 0;
      r.cmdSym = commandSymbol(ic, cc, ic < 8);
      r.copyExtraN = COPY_EXTRA[cc];
      out.push(r);
      break;
    }
    if (c.copy < 2) throw new Error("copy length must be >= 2");
    const cc = copyCode(c.copy);
    r.copyExtraN = COPY_EXTRA[cc];
    r.copyExtra = c.copy - COPY_BASE[cc];
    const maxDist = Math.min(window, pos);
    const isDict = c.dist > maxDist;
    let dcode: number;
    let extraN = 0, extra = 0;
    if (c.dcode !== undefined) {
      dcode = c.dcode;
      if (dcode >= 16) [, extraN, extra] = distanceCode(c.dist, plan.npostfix, plan.ndirect);
    } else {
      const rc = isDict ? [] : ringCodes(st, c.dist);
      if (rc.length && (!rng || rng() < 0.85)) {
        dcode = rng ? rc[Math.floor(rng() * rc.length)] : rc[0];
      } else {
        [dcode, extraN, extra] = distanceCode(c.dist, plan.npostfix, plan.ndirect);
      }
    }
    const canImplicit = dcode === 0 && ic < 8 && cc < 16 && c.implicit !== false && (!rng || rng() < 0.7);
    r.cmdSym = commandSymbol(ic, cc, canImplicit);
    if (!canImplicit) {
      r.dsym = dcode;
      r.dExtraN = extraN;
      r.dExtra = extra;
      r.cid = c.copy > 4 ? 3 : c.copy - 2;
    }
    if (!isDict && dcode !== 0) st.push(c.dist);
    pos += c.out ?? c.copy;
    out.push(r);
  }
  if (pos !== end) throw new Error(`commands cover ${pos - start} bytes, meta-block has ${mlen}`);
  return out;
}

/**
 * Write one compressed meta-block. `cmds` must exactly cover data[start, start+mlen).
 */
export function writeMetaBlock(
  w: BitWriter, data: Uint8Array, start: number, mlen: number, cmds: Command[],
  dparams: { npostfix: number; ndirect: number; rng?: () => number },
  makePlan: (counts: MetaBlockCounts, syms: { cmd: Uint16Array; dist: Uint16Array }) => MetaBlockPlan,
  st: EncoderState, window: number, isLast: boolean,
): void {
  const res = resolveCommands(data, cmds, start, mlen, window, dparams, st);
  let literals = 0, distances = 0;
  for (let k = 0; k < res.length; k++) {
    literals += cmds[k].ins;
    if (res[k].dsym >= 0) distances++;
  }
  const cmdSyms = new Uint16Array(res.length);
  const distSyms = new Uint16Array(distances);
  for (let k = 0, q = 0; k < res.length; k++) {
    cmdSyms[k] = res[k].cmdSym;
    if (res[k].dsym >= 0) distSyms[q++] = res[k].dsym;
  }
  const plan = makePlan({ literals, commands: res.length, distances }, { cmd: cmdSyms, dist: distSyms });
  if (plan.npostfix !== dparams.npostfix || plan.ndirect !== dparams.ndirect) throw new Error("plan/dparams mismatch");
  const rng = plan.rng;
  // pass 1: histograms
  const litHist: Float64Array[] = [];
  for (let i = 0; i < plan.ntreesL; i++) litHist.push(new Float64Array(256));
  const cmdHist: Float64Array[] = [];
  for (let i = 0; i < plan.cmd.numTypes; i++) cmdHist.push(new Float64Array(704));
  const distAlpha = 16 + plan.ndirect + (48 << plan.npostfix);
  const distHist: Float64Array[] = [];
  for (let i = 0; i < plan.ntreesD; i++) distHist.push(new Float64Array(distAlpha));

  const walk = (emit: boolean, codes?: {
    lit: PrefixCode[]; cmd: PrefixCode[]; dist: PrefixCode[];
    sw: [SwitchInfo, PrefixCode, PrefixCode][];
  }) => {
    const L = new BlockCursor(plan.lit), I = new BlockCursor(plan.cmd), D = new BlockCursor(plan.dist);
    const swWrite = (cat: number, cur: BlockCursor) => {
      const [info, tcode, lcode] = codes!.sw[cat];
      const j = cur.j;
      const ts = info.typeSyms[j];
      w.bits(tcode.lengths[ts], tcode.codes[ts]);
      const lc = info.lenCodes[j];
      w.bits(lcode.lengths[lc], lcode.codes[lc]);
      w.bits(BLOCK_LEN_EXTRA[lc], info.lenExtra[j]);
    };
    let pos = start;
    for (let k = 0; k < res.length; k++) {
      const r = res[k];
      const c = cmds[k];
      if (I.next() && emit) swWrite(1, I);
      const ct = I.type;
      if (emit) {
        const pc = codes!.cmd[ct];
        w.bits(pc.lengths[r.cmdSym], pc.codes[r.cmdSym]);
        w.bits(r.insExtraN, r.insExtra);
        w.bits(r.copyExtraN, r.copyExtra);
      } else cmdHist[ct][r.cmdSym]++;
      for (let q = 0; q < c.ins; q++) {
        if (L.next() && emit) swWrite(0, L);
        const lt = L.type;
        const p1 = pos > 0 ? data[pos - 1] : 0;
        const p2 = pos > 1 ? data[pos - 2] : 0;
        const lb = plan.contextModes[lt] << 9;
        const ctx = CONTEXT_LUT[lb + p1] | CONTEXT_LUT[lb + 256 + p2];
        const tree = plan.litCmap[64 * lt + ctx];
        const b = data[pos];
        if (emit) {
          const pc = codes!.lit[tree];
          w.bits(pc.lengths[b], pc.codes[b]);
        } else litHist[tree][b]++;
        pos++;
      }
      if (r.dsym >= 0) {
        if (D.next() && emit) swWrite(2, D);
        const tree = plan.distCmap[4 * D.type + r.cid];
        if (emit) {
          const pc = codes!.dist[tree];
          w.bits(pc.lengths[r.dsym], pc.codes[r.dsym]);
          w.bits(r.dExtraN, r.dExtra);
        } else distHist[tree][r.dsym]++;
      }
      pos += c.out ?? c.copy;
    }
    return { lits: L, cmdsC: I, dists: D };
  };
  walk(false);

  // header
  w.bits(1, isLast ? 1 : 0);
  if (isLast) w.bits(1, 0);
  const m = mlen - 1;
  const nibbles = m < 1 << 16 ? 4 : m < 1 << 20 ? 5 : 6;
  w.bits(2, nibbles - 4);
  for (let i = 0; i < nibbles; i++) w.bits(4, (m >>> (4 * i)) & 15);
  if (!isLast) w.bits(1, 0);

  const sw: [SwitchInfo, PrefixCode, PrefixCode][] = [];
  for (const split of [plan.lit, plan.cmd, plan.dist]) {
    writeVarLenUint8(w, split.numTypes - 1);
    const info = switchInfo(split, rng);
    if (split.numTypes >= 2) {
      const th = new Float64Array(split.numTypes + 2);
      const lh = new Float64Array(26);
      for (let j = 1; j < info.typeSyms.length; j++) th[info.typeSyms[j]]++;
      for (const c of info.lenCodes) lh[c]++;
      const tcode = writePrefixCode(w, th, split.numTypes + 2, rng);
      const lcode = writePrefixCode(w, lh, 26, rng);
      w.bits(lcode.lengths[info.lenCodes[0]], lcode.codes[info.lenCodes[0]]);
      w.bits(BLOCK_LEN_EXTRA[info.lenCodes[0]], info.lenExtra[0]);
      sw.push([info, tcode, lcode]);
    } else {
      sw.push([info, { lengths: new Uint8Array(1), codes: new Uint16Array(1) }, { lengths: new Uint8Array(1), codes: new Uint16Array(1) }]);
    }
  }
  w.bits(2, plan.npostfix);
  w.bits(4, plan.ndirect >> plan.npostfix);
  for (let i = 0; i < plan.lit.numTypes; i++) w.bits(2, plan.contextModes[i]);
  writeContextMap(w, plan.litCmap, plan.ntreesL, rng);
  writeContextMap(w, plan.distCmap, plan.ntreesD, rng);
  const lit = litHist.map((h) => writePrefixCode(w, h, 256, rng));
  const cmd = cmdHist.map((h) => writePrefixCode(w, h, 704, rng));
  const dist = distHist.map((h) => writePrefixCode(w, h, distAlpha, rng));
  walk(true, { lit, cmd, dist, sw });
}

/** Uncompressed meta-block (never the last one). */
export function writeUncompressed(w: BitWriter, data: Uint8Array): void {
  const m = data.length - 1;
  const nibbles = m < 1 << 16 ? 4 : m < 1 << 20 ? 5 : 6;
  w.bits(1, 0);
  w.bits(2, nibbles - 4);
  for (let i = 0; i < nibbles; i++) w.bits(4, (m >>> (4 * i)) & 15);
  w.bits(1, 1);
  w.align();
  w.bytes(data);
}

/** Metadata meta-block carrying `payload` (skipped by decoders). */
export function writeMetadata(w: BitWriter, payload: Uint8Array): void {
  w.bits(1, 0);
  w.bits(2, 3);
  w.bits(1, 0);
  const n = payload.length;
  if (n === 0) w.bits(2, 0);
  else {
    const m = n - 1;
    const nb = m < 256 ? 1 : m < 65536 ? 2 : 3;
    w.bits(2, nb);
    for (let i = 0; i < nb; i++) w.bits(8, (m >>> (8 * i)) & 255);
  }
  w.align();
  w.bytes(payload);
}

export function writeLastEmpty(w: BitWriter): void {
  w.bits(2, 3);
}
