// RFC 7932 static dictionary and word transforms (§8, Appendix A/B).
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { DICTIONARY_SIZE, DOFFSET, NDBITS } from "./tables.js";
import { TRANSFORMS } from "./transforms.js";

const here = dirname(fileURLToPath(import.meta.url));
// dist/src/dictionary.js -> ../../data, src/dictionary.ts -> ../data
function loadDictionary(): Uint8Array {
  for (const rel of ["../../data/dictionary.bin", "../data/dictionary.bin"]) {
    try {
      const b = readFileSync(join(here, rel));
      if (b.length !== DICTIONARY_SIZE) throw new Error(`dictionary.bin has ${b.length} bytes, want ${DICTIONARY_SIZE}`);
      return new Uint8Array(b.buffer, b.byteOffset, b.length);
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code !== "ENOENT") throw e;
    }
  }
  throw new Error("data/dictionary.bin not found");
}
export const DICTIONARY = loadDictionary();

export const NUM_TRANSFORMS = TRANSFORMS.length; // 121

interface Transform {
  prefix: Uint8Array;
  type: number;
  suffix: Uint8Array;
}
const latin1 = (s: string) => Uint8Array.from(s, (c) => c.charCodeAt(0));
export const TRANSFORM_TABLE: Transform[] = TRANSFORMS.map(([p, t, s]) => ({ prefix: latin1(p), type: t, suffix: latin1(s) }));

export const T_IDENTITY = 0;
export const T_UPPERCASE_FIRST = 10;
export const T_UPPERCASE_ALL = 11;

/** Brotli's deliberately crude "uppercase" for one UTF-8-ish character; returns its byte step. */
function toUpper(buf: Uint8Array, i: number): number {
  const c = buf[i];
  if (c < 0xc0) {
    if (c >= 0x61 && c <= 0x7a) buf[i] = c ^ 32;
    return 1;
  }
  if (c < 0xe0) {
    buf[i + 1] ^= 32;
    return 2;
  }
  buf[i + 2] ^= 5;
  return 3;
}

const scratch = new Uint8Array(64);

/**
 * Write transform `t` of dictionary word (len, index) into `out` at `pos`.
 * Returns number of bytes written. `out` must have room for len + 20 bytes.
 */
export function transformWord(out: Uint8Array, pos: number, len: number, index: number, t: number): number {
  const tr = TRANSFORM_TABLE[t];
  const wordStart = DOFFSET[len] + index * len;
  let n = 0;
  scratch.set(tr.prefix, 0);
  n = tr.prefix.length;
  let start = wordStart;
  let wlen = len;
  if (tr.type >= 1 && tr.type <= 9) wlen -= tr.type;
  else if (tr.type >= 12) {
    const skip = tr.type - 11;
    start += skip;
    wlen -= skip;
  }
  if (wlen < 0) wlen = 0;
  const wpos = n;
  for (let i = 0; i < wlen; i++) scratch[n++] = DICTIONARY[start + i];
  if (tr.type === T_UPPERCASE_FIRST) {
    toUpper(scratch, wpos);
  } else if (tr.type === T_UPPERCASE_ALL) {
    let i = wpos;
    let left = wlen;
    while (left > 0) {
      const step = toUpper(scratch, i);
      i += step;
      left -= step;
    }
  }
  scratch.set(tr.suffix, n);
  n += tr.suffix.length;
  out.set(scratch.subarray(0, n), pos);
  return n;
}

/** Convenience: transformed word as a fresh array. */
export function transformedWord(len: number, index: number, t: number): Uint8Array {
  const buf = new Uint8Array(64);
  const n = transformWord(buf, 0, len, index, t);
  return buf.slice(0, n);
}

export function wordCount(len: number): number {
  return len >= 4 && len <= 24 ? 1 << NDBITS[len] : 0;
}
