// LZ77 parsing for the encoder: hash chains, distance-ring awareness, lazy
// matching and static-dictionary word matches (with all 121 transforms).
import type { Command } from "./writer.js";
import { NDBITS } from "./tables.js";
import { NUM_TRANSFORMS, transformWord } from "./dictionary.js";

export interface ParseOptions {
  window: number;
  chainDepth: number;
  lazy: number; // 0, 1 or 2 positions of lookahead
  dictionary: boolean;
  niceLen: number; // stop searching once a match this long is found
}

export const HASH_BITS = 17;
export const HASH_SIZE = 1 << HASH_BITS;
const MIN_MATCH = 4;

export function hash4(d: Uint8Array, i: number): number {
  const v = d[i] | (d[i + 1] << 8) | (d[i + 2] << 16) | (d[i + 3] << 24);
  return Math.imul(v, 0x1e35a7bd) >>> (32 - HASH_BITS);
}

// ---------------------------------------------------------------- dictionary index

/**
 * Bucket key: words of 5-7 output bytes are keyed by their first 5 bytes,
 * longer ones by their first 8 (so " the ..." words do not share one bucket).
 */
export function dictKey(d: Uint8Array, i: number, long: boolean): number {
  const a = d[i] | (d[i + 1] << 8) | (d[i + 2] << 16) | (d[i + 3] << 24);
  const b = long ? d[i + 4] | (d[i + 5] << 8) | (d[i + 6] << 16) | (d[i + 7] << 24) : d[i + 4];
  return ((Math.imul(a, 0x9e3779b1) ^ Math.imul(b + 1, 0x85ebca6b)) >>> 8) * 2 + (long ? 1 : 0);
}

interface DictIndex {
  bytes: Uint8Array; // concatenated transformed words
  off: Int32Array;
  olen: Uint8Array;
  wlen: Uint8Array;
  code: Int32Array; // (transform << NDBITS[len]) | index
  buckets: Map<number, [number, number]>;
}
let dictIndex: DictIndex | null = null;

/** Index every transformed dictionary word of >= 5 output bytes by its first 4 bytes. */
export function getDictIndex(): DictIndex {
  if (dictIndex) return dictIndex;
  const keys: number[] = [];
  const offs: number[] = [];
  const olens: number[] = [];
  const wlens: number[] = [];
  const codes: number[] = [];
  let bytes = new Uint8Array(1 << 23);
  let n = 0;
  const seen = new Set<number>();
  const tmp = new Uint8Array(64);
  for (let t = 0; t < NUM_TRANSFORMS; t++) {
    for (let len = 4; len <= 24; len++) {
      const count = 1 << NDBITS[len];
      for (let idx = 0; idx < count; idx++) {
        const ol = transformWord(tmp, 0, len, idx, t);
        if (ol < 5) continue;
        // skip outputs already reachable with a smaller code (same transform order => smaller distance)
        let h1 = 0x811c9dc5, h2 = ol;
        for (let k = 0; k < ol; k++) {
          h1 = Math.imul(h1 ^ tmp[k], 0x01000193);
          h2 = Math.imul(h2 + tmp[k], 0x9e3779b1) ^ (h2 >>> 15);
        }
        const key = (h1 >>> 0) * 2097152 + (h2 & 0x1fffff); // 53-bit fingerprint
        if (seen.has(key)) continue;
        seen.add(key);
        if (n + ol > bytes.length) {
          const b = new Uint8Array(bytes.length * 2);
          b.set(bytes);
          bytes = b;
        }
        bytes.set(tmp.subarray(0, ol), n);
        keys.push(dictKey(tmp, 0, ol >= 8));
        offs.push(n);
        olens.push(ol);
        wlens.push(len);
        codes.push((t << NDBITS[len]) | idx);
        n += ol;
      }
    }
  }
  // sort entries by key, then by output length descending
  const order = Array.from(keys.keys());
  order.sort((a, b) => keys[a] - keys[b] || olens[b] - olens[a] || codes[a] - codes[b]);
  const N = order.length;
  const off = new Int32Array(N), olen = new Uint8Array(N), wlen = new Uint8Array(N), code = new Int32Array(N);
  const buckets = new Map<number, [number, number]>();
  for (let i = 0; i < N; i++) {
    const e = order[i];
    off[i] = offs[e];
    olen[i] = olens[e];
    wlen[i] = wlens[e];
    code[i] = codes[e];
    const k = keys[e];
    const b = buckets.get(k);
    if (b) b[1] = i + 1;
    else buckets.set(k, [i, i + 1]);
  }
  dictIndex = { bytes: bytes.slice(0, n), off, olen, wlen, code, buckets };
  return dictIndex;
}

// ---------------------------------------------------------------- cost model (bits)

const LIT_BITS = 6; // rough cost of a literal (refined per meta-block later by entropy coding)
function log2i(x: number): number {
  return 31 - Math.clz32(x);
}
function explicitDistBits(d: number): number {
  return 5 + log2i(d + 3);
}
function lengthBits(copy: number): number {
  return copy < 10 ? 0 : log2i(copy - 6) - 1;
}

/** Bits saved by a match versus coding its bytes as literals. */
function score(outLen: number, copy: number, distBits: number): number {
  return outLen * LIT_BITS - (7 + distBits + lengthBits(copy));
}

// ---------------------------------------------------------------- parser

export function parse(data: Uint8Array, opt: ParseOptions): Command[] {
  const n = data.length;
  const cmds: Command[] = [];
  const head = new Int32Array(HASH_SIZE).fill(-1);
  const prev = new Int32Array(Math.max(n, 1));
  const ring = [16, 15, 11, 4];
  let ridx = 3;
  const dict = opt.dictionary ? getDictIndex() : null;
  let insertFrom = 0; // next position to add to the hash chains
  const addUpTo = (end: number) => {
    const lim = Math.min(end, n - 3);
    for (; insertFrom < lim; insertFrom++) {
      const h = hash4(data, insertFrom);
      prev[insertFrom] = head[h];
      head[h] = insertFrom;
    }
  };

  // best match at position i: returns [score, len(out), copy, dist] in scratch
  let bScore = 0, bOut = 0, bCopy = 0, bDist = 0;
  const findBest = (i: number): void => {
    bScore = 0; bOut = 0; bCopy = 0; bDist = 0;
    const maxLen = n - i;
    if (maxLen < 2) return;
    const maxDist = Math.min(opt.window, i);
    // 1. distance ring (cheap codes)
    for (let k = 0; k < 4; k++) {
      const d = ring[(ridx - k) & 3];
      if (d > maxDist) continue;
      let l = 0;
      const s = i - d;
      while (l < maxLen && data[s + l] === data[i + l]) l++;
      if (l >= 2) {
        const sc = score(l, l, k === 0 ? 0 : 2);
        if (sc > bScore) { bScore = sc; bOut = l; bCopy = l; bDist = d; }
      }
    }
    // 2. hash chain
    if (maxLen >= MIN_MATCH) {
      addUpTo(i);
      let j = head[hash4(data, i)];
      let depth = opt.chainDepth;
      let bestLen = bOut;
      while (j >= 0 && depth-- > 0) {
        const d = i - j;
        if (d > maxDist) break;
        if (data[j + bestLen] === data[i + bestLen] || bestLen < MIN_MATCH) {
          let l = 0;
          while (l < maxLen && data[j + l] === data[i + l]) l++;
          if (l >= MIN_MATCH) {
            const sc = score(l, l, explicitDistBits(d));
            if (sc > bScore) { bScore = sc; bOut = l; bCopy = l; bDist = d; }
            if (l > bestLen) bestLen = l;
            if (l >= opt.niceLen) break;
          }
        }
        j = prev[j];
      }
    }
    // 3. static dictionary
    if (dict && maxLen >= 5 && bOut < 40) {
      for (const long of [true, false]) {
        if (long && maxLen < 8) continue;
        const b = dict.buckets.get(dictKey(data, i, long));
        if (!b) continue;
        let tries = 0;
        for (let e = b[0]; e < b[1] && tries < 256; e++, tries++) {
          const ol = dict.olen[e];
          if (ol > maxLen || ol <= bOut) continue;
          const o = dict.off[e];
          let k = 0;
          while (k < ol && dict.bytes[o + k] === data[i + k]) k++;
          if (k !== ol) continue;
          const dd = maxDist + 1 + dict.code[e];
          const sc = score(ol, dict.wlen[e], explicitDistBits(dd));
          if (sc > bScore) { bScore = sc; bOut = ol; bCopy = dict.wlen[e]; bDist = dd; }
        }
      }
    }
  };

  let i = 0;
  let litStart = 0;
  while (i < n) {
    findBest(i);
    if (bScore <= 0) {
      i++;
      continue;
    }
    // lazy evaluation: prefer a better match starting 1 or 2 bytes later
    if (opt.lazy > 0) {
      let s0 = bScore, o0 = bOut, c0 = bCopy, d0 = bDist;
      let shift = 0;
      for (let k = 1; k <= opt.lazy && i + k < n; k++) {
        findBest(i + k);
        if (bScore > s0 + k * LIT_BITS * 0.9 + 1) {
          s0 = bScore; o0 = bOut; c0 = bCopy; d0 = bDist;
          shift = k;
        }
      }
      i += shift;
      bScore = s0; bOut = o0; bCopy = c0; bDist = d0;
    }
    const maxDist = Math.min(opt.window, i);
    const cmd: Command = { ins: i - litStart, copy: bCopy, dist: bDist };
    if (bDist > maxDist) cmd.out = bOut; // dictionary word
    else if (bDist !== ring[ridx & 3]) {
      ridx++;
      ring[ridx & 3] = bDist;
    }
    cmds.push(cmd);
    i += bOut;
    litStart = i;
  }
  if (litStart < n || cmds.length === 0) cmds.push({ ins: n - litStart, copy: 0, dist: 0 });
  return cmds;
}
