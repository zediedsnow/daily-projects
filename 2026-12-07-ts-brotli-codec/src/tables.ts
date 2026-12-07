// Constant tables from RFC 7932 (Brotli Compressed Data Format).

/** Insert length codes 0..23: [extra bits, base]. (RFC 7932 §5) */
export const INSERT_EXTRA = new Uint8Array([0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 12, 14, 24]);
export const INSERT_BASE = new Uint32Array([
  0, 1, 2, 3, 4, 5, 6, 8, 10, 14, 18, 26, 34, 50, 66, 98, 130, 194, 322, 578, 1090, 2114, 6210, 22594,
]);
/** Copy length codes 0..23: [extra bits, base]. */
export const COPY_EXTRA = new Uint8Array([0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 24]);
export const COPY_BASE = new Uint32Array([
  2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 18, 22, 30, 38, 54, 70, 102, 134, 198, 326, 582, 1094, 2118,
]);

/**
 * The 704-symbol insert-and-copy alphabet is 11 cells of 64 symbols. Each cell
 * fixes an 8-wide range of insert codes and of copy codes; the first two cells
 * also mean "reuse the last distance" without coding a distance symbol.
 */
export const CELL_INSERT_BASE = [0, 0, 0, 0, 8, 8, 0, 16, 8, 16, 16];
export const CELL_COPY_BASE = [0, 8, 0, 8, 0, 8, 16, 0, 16, 8, 16];

/** Block count codes 0..25: extra bits and base (RFC 7932 §6). */
export const BLOCK_LEN_EXTRA = new Uint8Array([2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 7, 8, 9, 10, 11, 12, 13, 24]);
export const BLOCK_LEN_BASE = new Uint32Array([
  1, 5, 9, 13, 17, 25, 33, 41, 49, 65, 81, 97, 113, 145, 177, 209, 241, 305, 369, 497, 753, 1265, 2289, 4337, 8433, 16625,
]);

/** Order in which code length code lengths are transmitted (§3.5). */
export const CODE_LENGTH_ORDER = [1, 2, 3, 4, 0, 5, 17, 6, 16, 7, 8, 9, 10, 11, 12, 13, 14, 15];

/** Literal context lookup tables (§7.1). */
function buildLut0(): Uint8Array {
  const t = new Uint8Array(256);
  const lo = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 4, 0, 0, 4, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    8, 12, 16, 12, 12, 20, 12, 16, 24, 28, 12, 12, 32, 12, 36, 12,
    44, 44, 44, 44, 44, 44, 44, 44, 44, 44, 32, 32, 24, 40, 28, 12,
    12, 48, 52, 52, 52, 48, 52, 52, 52, 48, 52, 52, 52, 52, 52, 48,
    52, 52, 52, 52, 52, 48, 52, 52, 52, 52, 52, 24, 12, 28, 12, 12,
    12, 56, 60, 60, 60, 56, 60, 60, 60, 56, 60, 60, 60, 60, 60, 56,
    60, 60, 60, 60, 60, 56, 60, 60, 60, 60, 60, 24, 12, 28, 12, 0,
  ];
  t.set(lo);
  for (let i = 128; i < 192; i++) t[i] = i & 1;
  for (let i = 192; i < 256; i++) t[i] = 2 + (i & 1);
  return t;
}
function buildLut1(): Uint8Array {
  const t = new Uint8Array(256);
  const lo = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1,
    1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1,
    1, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
    3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 1, 1, 1, 1, 0,
  ];
  t.set(lo);
  for (let i = 224; i < 256; i++) t[i] = 2;
  return t;
}
function buildLut2(): Uint8Array {
  const t = new Uint8Array(256);
  for (let i = 0; i < 256; i++) {
    t[i] = i === 0 ? 0 : i < 16 ? 1 : i < 64 ? 2 : i < 128 ? 3 : i < 192 ? 4 : i < 240 ? 5 : i < 255 ? 6 : 7;
  }
  return t;
}
export const LUT0 = buildLut0();
export const LUT1 = buildLut1();
export const LUT2 = buildLut2();

export const CONTEXT_LSB6 = 0;
export const CONTEXT_MSB6 = 1;
export const CONTEXT_UTF8 = 2;
export const CONTEXT_SIGNED = 3;

/**
 * For each context mode, two 256-entry tables whose OR (p1 table, p2 table)
 * gives the 6-bit literal context id. 4 modes * 512 bytes.
 */
export const CONTEXT_LUT = (() => {
  const t = new Uint8Array(4 * 512);
  for (let i = 0; i < 256; i++) {
    t[0 * 512 + i] = i & 0x3f;
    t[1 * 512 + i] = i >> 2;
    t[2 * 512 + i] = LUT0[i];
    t[2 * 512 + 256 + i] = LUT1[i];
    t[3 * 512 + i] = LUT2[i] << 3;
    t[3 * 512 + 256 + i] = LUT2[i];
  }
  return t;
})();

export function literalContext(mode: number, p1: number, p2: number): number {
  const b = mode << 9;
  return CONTEXT_LUT[b + p1] | CONTEXT_LUT[b + 256 + p2];
}

/** Static dictionary: bits of word index per word length 0..24 (§8). */
export const NDBITS = new Uint8Array([0, 0, 0, 0, 10, 10, 11, 11, 10, 10, 10, 10, 10, 9, 9, 8, 7, 7, 8, 7, 7, 6, 6, 5, 5]);
export const DOFFSET = (() => {
  const o = new Uint32Array(25);
  for (let l = 4; l < 24; l++) o[l + 1] = o[l] + l * (NDBITS[l] ? 1 << NDBITS[l] : 0);
  return o;
})();
export const DICTIONARY_SIZE = 122784;
