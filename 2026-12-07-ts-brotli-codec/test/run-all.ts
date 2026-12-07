// Full verification suite. Node's zlib (libbrotli, Google's C reference
// implementation) is the oracle for every check.
//   1. decoder: Node-compressed streams across qualities/windows/modes
//   2. chaos:   structurally random streams from our writer, decoded by both
//   3. encoder: our streams must round-trip through Node and through us
//   4. corrupt: mutated streams must be accepted/rejected exactly like Node
import { brotliCompressSync, brotliDecompressSync, constants as C } from "node:zlib";
import { Decoder } from "../src/decoder.js";
import { BrotliError } from "../src/huffman.js";
import { compress } from "../src/encoder.js";
import { corpus, fuzzInput } from "./corpus.js";
import { mulberry32, runChaos } from "./chaos.js";

const quick = process.argv.includes("--quick");
const only = process.argv.find((a) => a.startsWith("--only="))?.slice(7);
let failures = 0;

function same(a: Uint8Array, b: Uint8Array): boolean {
  return a.length === b.length && Buffer.compare(Buffer.from(a.buffer, a.byteOffset, a.length), Buffer.from(b.buffer, b.byteOffset, b.length)) === 0;
}
function nodeCompress(d: Uint8Array, q: number, lgwin = 22, mode = C.BROTLI_MODE_GENERIC): Uint8Array {
  return new Uint8Array(brotliCompressSync(d, {
    params: { [C.BROTLI_PARAM_QUALITY]: q, [C.BROTLI_PARAM_LGWIN]: lgwin, [C.BROTLI_PARAM_MODE]: mode, [C.BROTLI_PARAM_SIZE_HINT]: d.length },
  }));
}
const time = (t0: number) => `${((performance.now() - t0) / 1000).toFixed(1)} s`;

function decoderSuite(): void {
  const t0 = performance.now();
  let streams = 0, bytes = 0, dictRefs = 0, switches = 0;
  const transforms = new Set<number>(), modes = new Set<number>(), npost = new Set<number>(), ndir = new Set<number>();
  const check = (name: string, data: Uint8Array, s: Uint8Array) => {
    streams++;
    const d = new Decoder(s);
    let out: Uint8Array | null = null;
    try { out = d.decode(); } catch (e) { /* reported below */ }
    if (!out || !same(out, data)) {
      failures++;
      console.log(`  FAIL decoder ${name}`);
      return;
    }
    bytes += data.length;
    dictRefs += d.stats.dictionaryRefs;
    switches += d.stats.blockSwitches;
    d.stats.transformsUsed.forEach((t) => transforms.add(t));
    d.stats.contextModes.forEach((t) => modes.add(t));
    d.stats.npostfix.forEach((t) => npost.add(t));
    d.stats.ndirect.forEach((t) => ndir.add(t));
  };
  for (const { name, data } of corpus()) {
    if (quick && data.length > 1 << 20) continue;
    for (let q = 0; q <= 11; q++) check(`${name} q${q}`, data, nodeCompress(data, q));
    for (const lgwin of [10, 16, 24]) for (const q of [1, 6, 11]) check(`${name} q${q} w${lgwin}`, data, nodeCompress(data, q, lgwin));
    for (const mode of [C.BROTLI_MODE_TEXT, C.BROTLI_MODE_FONT]) for (const q of [5, 11]) check(`${name} q${q} mode${mode}`, data, nodeCompress(data, q, 22, mode));
  }
  const rng = mulberry32(7);
  const nf = quick ? 500 : 3000;
  for (let i = 0; i < nf; i++) {
    const data = fuzzInput(rng);
    const q = Math.floor(rng() * 12), w = 10 + Math.floor(rng() * 15);
    check(`fuzz#${i} q${q} w${w}`, data, nodeCompress(data, q, w, Math.floor(rng() * 3)));
  }
  console.log(`decoder: ${streams} libbrotli streams decoded byte-exact (${(bytes / 1e6).toFixed(1)} MB), ` +
    `${dictRefs} dictionary refs using ${transforms.size}/121 transforms, ${switches} block switches, ` +
    `context modes {${[...modes].sort()}}, NPOSTFIX {${[...npost].sort()}}, NDIRECT {${[...ndir].sort((a, b) => a - b)}}  [${time(t0)}]`);
}

function chaosSuite(): void {
  const t0 = performance.now();
  const n = quick ? 2000 : 20000;
  const r = runChaos(n, 1, (s) => console.log("  " + s));
  failures += r.fail;
  console.log(`chaos: ${r.ok}/${r.streams} random-structure streams decode identically in libbrotli and here ` +
    `(${(r.bytes / 1e6).toFixed(1)} MB, ${r.dict} dictionary refs, ${r.transforms}/121 transforms)  [${time(t0)}]`);
}

function encoderSuite(): void {
  const t0 = performance.now();
  let streams = 0;
  const check = (name: string, data: Uint8Array, q: number) => {
    streams++;
    const s = compress(data, { quality: q });
    let ok = false;
    try { ok = same(new Uint8Array(brotliDecompressSync(s)), data) && same(new Decoder(s).decode(), data); } catch { ok = false; }
    if (!ok) {
      failures++;
      console.log(`  FAIL encoder ${name} q${q}`);
    }
  };
  for (const { name, data } of corpus()) {
    for (const q of [0, 1, 3, 5, 7, 9, 10, 11]) {
      if (q >= 10 && data.length > (quick ? 1 << 18 : 1 << 21)) continue;
      check(name, data, q);
    }
  }
  const rng = mulberry32(99);
  const nf = quick ? 300 : 2000;
  for (let i = 0; i < nf; i++) check(`fuzz#${i}`, fuzzInput(rng), Math.floor(rng() * 12));
  console.log(`encoder: ${streams} of our streams round-trip through libbrotli and our decoder  [${time(t0)}]`);
}

function corruptSuite(): void {
  const t0 = performance.now();
  const rng = mulberry32(1234);
  const ri = (n: number) => Math.floor(rng() * n);
  const n = quick ? 3000 : 30000;
  let agree = 0, bothErr = 0, bothOk = 0, crashes = 0;
  const bases: Uint8Array[] = [];
  for (let i = 0; i < 60; i++) {
    const d = fuzzInput(rng);
    bases.push(i % 2 ? nodeCompress(d, ri(12), 10 + ri(15)) : compress(d, { quality: ri(12) }));
  }
  for (let i = 0; i < n; i++) {
    const s = bases[ri(bases.length)].slice();
    const m = ri(4);
    let x: Uint8Array = s;
    if (m === 0 || s.length < 2) for (let k = 1 + ri(3); k > 0; k--) x[ri(x.length)] ^= 1 << ri(8);
    else if (m === 1) x = s.subarray(0, ri(s.length));
    else if (m === 2) x[ri(x.length)] = ri(256);
    else {
      x = new Uint8Array(s.length + 1 + ri(4));
      x.set(s);
      for (let k = s.length; k < x.length; k++) x[k] = ri(256);
    }
    let a: Uint8Array | null = null, b: Uint8Array | null = null;
    try { a = new Uint8Array(brotliDecompressSync(x)); } catch { a = null; }
    try { b = new Decoder(x).decode(); } catch (e) {
      if (!(e instanceof BrotliError)) crashes++;
      b = null;
    }
    if ((a === null && b === null) || (a && b && same(a, b))) {
      agree++;
      if (a) bothOk++; else bothErr++;
    } else if (n - agree <= 10 + (i - agree)) {
      if (i - agree < 10) console.log(`  disagree #${i}: mutation ${m}, libbrotli ${a ? "ok " + a.length : "error"}, ours ${b ? "ok " + b.length : "error"}`);
    }
  }
  failures += n - agree + crashes;
  console.log(`corrupt: ${agree}/${n} mutated streams handled exactly like libbrotli (${bothErr} rejected by both, ${bothOk} accepted with identical output), ${crashes} non-BrotliError crashes  [${time(t0)}]`);
}

const suites: [string, () => void][] = [["decoder", decoderSuite], ["chaos", chaosSuite], ["encoder", encoderSuite], ["corrupt", corruptSuite]];
for (const [name, fn] of suites) if (!only || only === name) fn();
console.log(failures === 0 ? "ALL PASS" : `${failures} FAILURES`);
process.exit(failures ? 1 : 0);
