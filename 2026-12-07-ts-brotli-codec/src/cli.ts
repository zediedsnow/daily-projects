#!/usr/bin/env node
// bramble: command-line Brotli compressor / decompressor / stream inspector.
import { readFileSync, writeFileSync } from "node:fs";
import { compress, type EncodeStats } from "./encoder.js";
import { Decoder } from "./decoder.js";

const MODE_NAMES = ["LSB6", "MSB6", "UTF8", "Signed"];

function usage(): never {
  console.error(`usage:
  bramble c [-q 0..11] [-w 10..24] <in> [out]   compress (default q9, out = in.br)
  bramble d <in.br> [out]                       decompress
  bramble info <in.br>                          describe a Brotli stream`);
  process.exit(2);
}

const args = process.argv.slice(2);
const cmd = args.shift();
if (!cmd) usage();
let quality = 9, lgwin = 22;
const pos: string[] = [];
for (let i = 0; i < args.length; i++) {
  if (args[i] === "-q") quality = +args[++i];
  else if (args[i] === "-w") lgwin = +args[++i];
  else pos.push(args[i]);
}
if (pos.length < 1) usage();
const input = new Uint8Array(readFileSync(pos[0]));

if (cmd === "c") {
  const t0 = performance.now();
  const st = {} as EncodeStats;
  const out = compress(input, { quality, lgwin }, st);
  const ms = performance.now() - t0;
  writeFileSync(pos[1] ?? pos[0] + ".br", out);
  console.log(`${input.length} -> ${out.length} bytes (${((100 * out.length) / Math.max(1, input.length)).toFixed(2)}%, ` +
    `${((8 * out.length) / Math.max(1, input.length)).toFixed(3)} bits/byte) q${quality} in ${ms.toFixed(0)} ms; ` +
    `${st.commands} commands, ${st.dictionaryRefs} dictionary words, ${st.metaBlocks} meta-blocks`);
} else if (cmd === "d") {
  const t0 = performance.now();
  const out = new Decoder(input).decode();
  writeFileSync(pos[1] ?? pos[0].replace(/\.br$/, "") + (pos[0].endsWith(".br") ? "" : ".out"), out);
  console.log(`${input.length} -> ${out.length} bytes in ${(performance.now() - t0).toFixed(0)} ms`);
} else if (cmd === "info") {
  const d = new Decoder(input);
  const out = d.decode();
  const s = d.stats;
  console.log(`window          2^${s.wbits} - 16 bytes
output          ${out.length} bytes from ${input.length} (${((8 * input.length) / Math.max(1, out.length)).toFixed(3)} bits/byte)
meta-blocks     ${s.metaBlocks} (${s.uncompressedBlocks} uncompressed) + ${s.metadataBlocks} metadata
commands        ${s.commands}
literals        ${s.literals} (${((100 * s.literals) / Math.max(1, out.length)).toFixed(1)}% of output)
dictionary      ${s.dictionaryRefs} word references, ${s.transformsUsed.size} distinct transforms
block switches  ${s.blockSwitches}
context modes   ${[...s.contextModes].map((m) => MODE_NAMES[m]).join(", ") || "-"}
NPOSTFIX        ${[...s.npostfix].join(", ") || "-"}   NDIRECT ${[...s.ndirect].join(", ") || "-"}`);
} else usage();
