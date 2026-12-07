// Structural fuzzer: random LZ77 "programs" written with random but legal
// stream structure (block splits in all categories, context modes/maps,
// NPOSTFIX/NDIRECT, simple/complex codes, IMTF/RLE, ring-buffer codes,
// dictionary words with every transform, uncompressed + metadata blocks).
// Each stream must decode, in Node's native libbrotli AND in our decoder, to
// exactly the bytes the program describes.
import { brotliDecompressSync } from "node:zlib";
import { BitWriter } from "../src/bitwriter.js";
import {
  EncoderState, writeMetaBlock, writeMetadata, writeUncompressed, writeLastEmpty, writeWbits,
  ringCodes, type BlockSplit, type Command, type MetaBlockCounts, type MetaBlockPlan,
} from "../src/writer.js";
import { Decoder } from "../src/decoder.js";
import { transformedWord, NUM_TRANSFORMS } from "../src/dictionary.js";
import { NDBITS } from "../src/tables.js";

export function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

interface Case {
  stream: Uint8Array;
  data: Uint8Array;
  dictRefs: number;
  transforms: Set<number>;
}

export function chaosCase(seed: number): Case {
  const rng = mulberry32(seed);
  const ri = (n: number) => Math.floor(rng() * n);
  const geo = (mean: number) => Math.floor(-Math.log(1 - rng()) * mean);
  const wbits = 10 + ri(15);
  const window = (1 << wbits) - 16;
  const big = rng() < 0.1;
  const total = big ? 20000 + ri(150000) : ri(rng() < 0.5 ? 300 : 6000);
  const style = ri(3); // 0 random bytes, 1 small alphabet, 2 text-ish
  const alpha = "etaoin shrdlucmfwypvbgkqjxz,.\n";
  const lit = () => (style === 0 ? ri(256) : style === 1 ? 97 + ri(4) : alpha.charCodeAt(ri(alpha.length)));
  const data = new Uint8Array(total + 64);
  let pos = 0;
  const w = new BitWriter();
  writeWbits(w, wbits);
  const st = new EncoderState();
  let dictRefs = 0;
  const transforms = new Set<number>();
  const randSplit = (count: number): BlockSplit => {
    if (rng() < 0.4) return { numTypes: 1, types: [0], lens: [count] };
    const numTypes = rng() < 0.85 ? 2 + ri(6) : 2 + ri(255);
    const types = [0], lens: number[] = [];
    let left = Math.max(count, 1);
    while (left > 0) {
      const l = Math.min(left, 1 + (rng() < 0.05 ? ri(20000) : geo(Math.max(1, count / 6))));
      lens.push(l);
      left -= l;
      if (left > 0) types.push(ri(numTypes));
    }
    return { numTypes, types, lens };
  };
  const randCmap = (size: number, ntrees: number): Uint8Array => {
    const m = new Uint8Array(size);
    const zeroBias = rng();
    for (let i = 0; i < size; i++) m[i] = rng() < zeroBias ? 0 : ri(ntrees);
    if (ntrees > 1 && rng() < 0.3) for (let i = 0; i < size; i++) m[i] = (i >> ri(3)) % ntrees; // structured runs
    return m;
  };
  while (pos < total) {
    const kind = rng();
    if (kind < 0.07) {
      const n = rng() < 0.3 ? 0 : 1 + geo(rng() < 0.1 ? 3000 : 20);
      writeMetadata(w, Uint8Array.from({ length: n }, () => ri(256)));
      continue;
    }
    const mlen = Math.min(total - pos, 1 + geo(rng() < 0.2 ? 30000 : 2000));
    if (kind < 0.15) {
      for (let i = 0; i < mlen; i++) data[pos + i] = lit();
      writeUncompressed(w, data.subarray(pos, pos + mlen));
      pos += mlen;
      continue;
    }
    // compressed meta-block: generate a command program
    const start = pos;
    const end = start + mlen;
    const cmds: Command[] = [];
    // track a shadow ring to sometimes aim at ring codes
    const shadow = new EncoderState();
    shadow.ring = st.ring.slice();
    shadow.idx = st.idx;
    while (pos < end) {
      let ins = rng() < 0.3 ? 0 : 1 + geo(rng() < 0.03 ? 8000 : 6);
      if (pos === 0 && ins === 0) ins = 1;
      ins = Math.min(ins, end - pos);
      for (let i = 0; i < ins; i++) data[pos + i] = lit();
      pos += ins;
      if (pos === end) {
        cmds.push({ ins, copy: 0, dist: 0 });
        break;
      }
      const maxd = Math.min(window, pos);
      const room = end - pos;
      if (rng() < 0.15) {
        // dictionary word with a random transform
        const len = 4 + ri(21);
        const idx = ri(1 << NDBITS[len]);
        const t = rng() < 0.5 ? ri(NUM_TRANSFORMS) : ri(12);
        const word = transformedWord(len, idx, t);
        if (word.length <= room) {
          data.set(word, pos);
          cmds.push({ ins, copy: len, dist: maxd + 1 + ((t << NDBITS[len]) | idx), out: word.length });
          pos += word.length;
          dictRefs++;
          transforms.add(t);
          continue;
        }
      }
      if (room < 2) {
        // cannot copy: extend insert instead
        const extra = room;
        for (let i = 0; i < extra; i++) data[pos + i] = lit();
        pos += extra;
        cmds.push({ ins: ins + extra, copy: 0, dist: 0 });
        break;
      }
      let dist = 0;
      if (rng() < 0.35) {
        const cands = [shadow.last(0), shadow.last(1), shadow.last(2), shadow.last(3), shadow.last(0) + ri(7) - 3, shadow.last(1) + ri(7) - 3];
        dist = cands[ri(cands.length)];
      }
      if (!(dist >= 1 && dist <= maxd)) dist = 1 + (rng() < 0.5 ? Math.min(maxd - 1, geo(30)) : ri(maxd));
      const copy = Math.min(room, 2 + (rng() < 0.03 ? ri(30000) : geo(8)));
      for (let i = 0; i < copy; i++) data[pos + i] = data[pos + i - dist];
      cmds.push({ ins, copy, dist });
      // mirror ring update approximately (exact ring resolved by the writer)
      if (ringCodes(shadow, dist)[0] !== 0) shadow.push(dist);
      pos += copy;
    }
    const npostfix = ri(4);
    const ndirect = ri(16) << npostfix;
    const isLast = pos === total && rng() < 0.7;
    const makePlan = (c: MetaBlockCounts): MetaBlockPlan => {
      const lit = randSplit(c.literals), cmd = randSplit(c.commands), dist = randSplit(c.distances);
      const ntreesL = rng() < 0.3 ? 1 : 1 + ri(rng() < 0.9 ? 12 : 256);
      const ntreesD = rng() < 0.4 ? 1 : 1 + ri(rng() < 0.9 ? 8 : 256);
      return {
        npostfix, ndirect, lit, cmd, dist,
        contextModes: Array.from({ length: lit.numTypes }, () => ri(4)),
        ntreesL, litCmap: randCmap(64 * lit.numTypes, ntreesL),
        ntreesD, distCmap: randCmap(4 * dist.numTypes, ntreesD),
        rng,
      };
    };
    writeMetaBlock(w, data, start, mlen, cmds, { npostfix, ndirect, rng }, makePlan, st, window, isLast);
    if (isLast) return { stream: w.finish(), data: data.slice(0, pos), dictRefs, transforms };
  }
  writeLastEmpty(w);
  return { stream: w.finish(), data: data.slice(0, pos), dictRefs, transforms };
}

function eq(a: Uint8Array, b: Uint8Array): boolean {
  return a.length === b.length && Buffer.compare(Buffer.from(a.buffer, a.byteOffset, a.length), Buffer.from(b.buffer, b.byteOffset, b.length)) === 0;
}

export function runChaos(n: number, seed0 = 1, log = console.log): { ok: number; fail: number; bytes: number; dict: number; transforms: number; streams: number } {
  let ok = 0, fail = 0, bytes = 0, dict = 0;
  const transforms = new Set<number>();
  for (let s = seed0; s < seed0 + n; s++) {
    let c: Case;
    try {
      c = chaosCase(s);
    } catch (e) {
      log(`seed ${s}: generator error ${e}`);
      fail++;
      continue;
    }
    let node: Uint8Array | null = null, mine: Uint8Array | null = null, err = "";
    try { node = new Uint8Array(brotliDecompressSync(c.stream)); } catch (e) { err += ` node: ${(e as Error).message}`; }
    try { mine = new Decoder(c.stream).decode(); } catch (e) { err += ` ours: ${(e as Error).message}`; }
    if (node && mine && eq(node, c.data) && eq(mine, c.data)) {
      ok++;
      bytes += c.data.length;
      dict += c.dictRefs;
      for (const t of c.transforms) transforms.add(t);
    } else {
      fail++;
      if (fail <= 10) log(`seed ${s}: FAIL len=${c.data.length} stream=${c.stream.length} node=${node ? eq(node, c.data) : "err"} ours=${mine ? eq(mine, c.data) : "err"}${err}`);
    }
  }
  return { ok, fail, bytes, dict, transforms: transforms.size, streams: n };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const n = +(process.argv[2] ?? 2000);
  const seed = +(process.argv[3] ?? 1);
  const t0 = Date.now();
  const r = runChaos(n, seed);
  console.log(`chaos: ${r.ok}/${r.streams} streams OK, ${r.bytes} bytes, ${r.dict} dictionary refs, ${r.transforms}/121 transforms, ${((Date.now() - t0) / 1000).toFixed(1)} s`);
  if (r.fail) process.exit(1);
}
