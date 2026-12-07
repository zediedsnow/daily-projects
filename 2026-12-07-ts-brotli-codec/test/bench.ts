// Compression ratio and speed versus gzip -9 and libbrotli (Node's zlib).
import { brotliCompressSync, brotliDecompressSync, gzipSync, constants as C } from "node:zlib";
import { compress } from "../src/encoder.js";
import { Decoder } from "../src/decoder.js";
import { corpus } from "./corpus.js";

const QS = [1, 5, 9, 11];
const skip = new Set(["empty", "1 byte", "zeros 1M", "dictionary.bin"]);
const rows: string[] = [];
const tot: Record<string, number> = {};
const add = (k: string, v: number) => (tot[k] = (tot[k] ?? 0) + v);
let encMs: Record<number, number> = {}, encBytes = 0;
let decMs = 0, decNodeMs = 0, decBytes = 0;

const header = ["file", "size", "gzip -9", ...QS.map((q) => `q${q} libbrotli / ours`)];
rows.push(`| ${header.join(" | ")} |`, `|${header.map(() => "---").join("|")}|`);
for (const { name, data } of corpus()) {
  if (skip.has(name)) continue;
  const gz = gzipSync(data, { level: 9 }).length;
  add("raw", data.length);
  add("gz", gz);
  const cells = [name, String(data.length), String(gz)];
  encBytes += data.length;
  for (const q of QS) {
    const ref = brotliCompressSync(data, { params: { [C.BROTLI_PARAM_QUALITY]: q, [C.BROTLI_PARAM_SIZE_HINT]: data.length } }).length;
    const t0 = performance.now();
    const ours = compress(data, { quality: q });
    encMs[q] = (encMs[q] ?? 0) + performance.now() - t0;
    if (Buffer.compare(brotliDecompressSync(ours), data) !== 0) throw new Error(`roundtrip failed ${name} q${q}`);
    add(`ref${q}`, ref);
    add(`our${q}`, ours.length);
    const pct = ((ours.length / ref - 1) * 100).toFixed(1);
    cells.push(`${ref} / **${ours.length}** (${ours.length <= ref ? "" : "+"}${pct}%)`);
    if (q === 11) {
      // decode speed on libbrotli's q11 stream
      const s = brotliCompressSync(data, { params: { [C.BROTLI_PARAM_QUALITY]: 11 } });
      for (let r = 0; r < 3; r++) {
        let t = performance.now();
        new Decoder(s).decode();
        decMs += performance.now() - t;
        t = performance.now();
        brotliDecompressSync(s);
        decNodeMs += performance.now() - t;
        decBytes += data.length;
      }
    }
  }
  rows.push(`| ${cells.join(" | ")} |`);
  console.error(`  ${name} done`);
}
const totCells = ["**total**", String(tot.raw), String(tot.gz)];
for (const q of QS) totCells.push(`${tot[`ref${q}`]} / **${tot[`our${q}`]}** (${((tot[`our${q}`] / tot[`ref${q}`] - 1) * 100).toFixed(1)}%)`);
rows.push(`| ${totCells.join(" | ")} |`);
console.log(rows.join("\n"));
console.log();
for (const q of QS) console.log(`encode q${q}: ${(encBytes / 1e3 / encMs[q]).toFixed(2)} MB/s`);
console.log(`decode: ours ${(decBytes / 1e3 / decMs).toFixed(0)} MB/s, libbrotli (native C via Node) ${(decBytes / 1e3 / decNodeMs).toFixed(0)} MB/s`);
