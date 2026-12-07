// Canonical prefix codes: fast table decoding and length-limited code construction.

export const ROOT_BITS = 10;
export const MAX_CODE_LENGTH = 15;

export class BrotliError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = "BrotliError";
  }
}

/**
 * A decoding table for a canonical prefix code. Codes of length <= root bits
 * resolve with one lookup on the next (bit-reversed) input bits; longer ones
 * fall back to a canonical bit-at-a-time walk (puff style).
 */
export interface DecodeTable {
  root: number;
  /** entry = symbol << 4 | length, or -1 for "longer than root" */
  table: Int32Array;
  count: Uint16Array; // codes per length
  symbols: Uint16Array; // symbols in canonical order
}

function reverseBits(v: number, n: number): number {
  let r = 0;
  for (let i = 0; i < n; i++) {
    r = (r << 1) | (v & 1);
    v >>>= 1;
  }
  return r;
}

/** Build a table from code lengths. The caller guarantees a complete (Kraft = 1) code or a single symbol. */
export function buildDecodeTable(lengths: ArrayLike<number>, n: number): DecodeTable {
  const count = new Uint16Array(MAX_CODE_LENGTH + 1);
  let maxLen = 0;
  for (let s = 0; s < n; s++) {
    const l = lengths[s];
    if (l) {
      count[l]++;
      if (l > maxLen) maxLen = l;
    }
  }
  const offs = new Uint16Array(MAX_CODE_LENGTH + 2);
  for (let l = 1; l <= MAX_CODE_LENGTH; l++) offs[l + 1] = offs[l] + count[l];
  const total = offs[MAX_CODE_LENGTH + 1];
  const symbols = new Uint16Array(total);
  for (let s = 0; s < n; s++) if (lengths[s]) symbols[offs[lengths[s]]++] = s;
  const root = Math.min(ROOT_BITS, maxLen);
  const table = new Int32Array(1 << root);
  if (total === 1) {
    // Degenerate one-symbol code: decodes with zero bits.
    table.fill(symbols[0] << 4);
    return { root: 0, table, count, symbols };
  }
  table.fill(-1);
  let code = 0;
  let k = 0;
  for (let l = 1; l <= maxLen; l++) {
    for (let i = 0; i < count[l]; i++, k++) {
      if (l <= root) {
        const rev = reverseBits(code, l);
        const entry = (symbols[k] << 4) | l;
        for (let j = rev; j < 1 << root; j += 1 << l) table[j] = entry;
      }
      code++;
    }
    code <<= 1;
  }
  return { root, table, count, symbols };
}

/** One-symbol code used when a single symbol is transmitted. */
export function singleSymbolTable(sym: number): DecodeTable {
  const count = new Uint16Array(MAX_CODE_LENGTH + 1);
  return { root: 0, table: Int32Array.of(sym << 4), count, symbols: Uint16Array.of(sym) };
}

// ---------------------------------------------------------------- encoding side

/**
 * Optimal length-limited Huffman code lengths via package-merge
 * (Larmore & Hirschberg). Returns lengths with sum 2^-l == 1 whenever at least
 * two symbols have nonzero frequency.
 */
export function limitedHuffmanLengths(freqs: ArrayLike<number>, maxLen: number): Uint8Array {
  const n = freqs.length;
  const lengths = new Uint8Array(n);
  const syms: number[] = [];
  for (let i = 0; i < n; i++) if (freqs[i] > 0) syms.push(i);
  if (syms.length === 0) return lengths;
  if (syms.length === 1) {
    lengths[syms[0]] = 1;
    return lengths;
  }
  if (syms.length > 1 << maxLen) throw new Error("too many symbols for length limit");
  syms.sort((a, b) => freqs[a] - freqs[b] || a - b);
  const m = syms.length;
  // Items are packages: weight + multiset of leaves (stored as counts per leaf via linked arrays).
  // Represent each package by its weight and a list of child packages / leaves; count leaf usage at end.
  type Node = { w: number; leaf: number; a: Node | null; b: Node | null };
  const leaves: Node[] = syms.map((s) => ({ w: freqs[s], leaf: s, a: null, b: null }));
  let prev: Node[] = leaves.slice();
  for (let level = 1; level < maxLen; level++) {
    const pk: Node[] = [];
    for (let i = 0; i + 1 < prev.length; i += 2) pk.push({ w: prev[i].w + prev[i + 1].w, leaf: -1, a: prev[i], b: prev[i + 1] });
    // merge leaves and packages (both sorted)
    const merged: Node[] = [];
    let i = 0, j = 0;
    while (i < leaves.length || j < pk.length) {
      if (j >= pk.length || (i < leaves.length && leaves[i].w <= pk[j].w)) merged.push(leaves[i++]);
      else merged.push(pk[j++]);
    }
    prev = merged;
  }
  // Take the first 2m-2 items; each leaf occurrence adds one to its code length.
  const take = 2 * m - 2;
  const stack: Node[] = [];
  for (let i = 0; i < take; i++) stack.push(prev[i]);
  while (stack.length) {
    const nd = stack.pop()!;
    if (nd.leaf >= 0) lengths[nd.leaf]++;
    else {
      stack.push(nd.a!);
      stack.push(nd.b!);
    }
  }
  return lengths;
}

/** Canonical codes (MSB-first values) for given lengths, returned bit-reversed for LSB-first writing. */
export function canonicalCodes(lengths: ArrayLike<number>): Uint16Array {
  const n = lengths.length;
  const count = new Uint16Array(MAX_CODE_LENGTH + 1);
  for (let i = 0; i < n; i++) if (lengths[i]) count[lengths[i]]++;
  const next = new Uint16Array(MAX_CODE_LENGTH + 2);
  let code = 0;
  for (let l = 1; l <= MAX_CODE_LENGTH; l++) {
    code = (code + count[l - 1]) << 1;
    next[l] = code;
  }
  // fix: standard algorithm uses count[0] = 0
  const codes = new Uint16Array(n);
  for (let i = 0; i < n; i++) {
    const l = lengths[i];
    if (l) codes[i] = reverseBits(next[l]++, l);
  }
  return codes;
}
