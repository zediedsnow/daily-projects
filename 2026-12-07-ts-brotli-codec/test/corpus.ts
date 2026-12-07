// Test corpus: public system files that exist on a typical Linux box plus
// synthetic edge cases. Missing files are skipped.
import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { mulberry32 } from "./chaos.js";

const root = join(dirname(fileURLToPath(import.meta.url)), "../..");

export const FILES: [string, string][] = [
  ["GPL-3 (text)", "/usr/share/common-licenses/GPL-3"],
  ["Apache-2.0 (text)", "/usr/share/common-licenses/Apache-2.0"],
  ["argparse.py", "/usr/lib/python3.12/argparse.py"],
  ["typing.py", "/usr/lib/python3.12/typing.py"],
  ["mime.xml", "/etc/ImageMagick-6/mime.xml"],
  ["lib.es5.d.ts", join(root, "node_modules/typescript/lib/lib.es5.d.ts")],
  ["lib.dom.d.ts", join(root, "node_modules/typescript/lib/lib.dom.d.ts")],
  ["ls (ELF)", "/usr/bin/ls"],
  ["tar (ELF)", "/usr/bin/tar"],
  ["dictionary.bin", join(root, "data/dictionary.bin")],
  ["icon.png", "/usr/share/icons/hicolor/512x512/apps/display-im6.q16.png"],
];

export interface Sample {
  name: string;
  data: Uint8Array;
}

export function synthetic(): Sample[] {
  const rng = mulberry32(42);
  const random = Uint8Array.from({ length: 300000 }, () => Math.floor(rng() * 256));
  const zeros = new Uint8Array(1 << 20);
  const pattern = Uint8Array.from({ length: 200000 }, (_, i) => "abcabd"[i % 6].charCodeAt(0));
  const words = "the of and to in is was for that with as on by at from this which be or an are".split(" ");
  let text = "";
  while (text.length < 200000) text += words[Math.floor(rng() * words.length)] + (rng() < 0.1 ? ".\n" : " ");
  const utf8 = new TextEncoder().encode("Γειά σου Κόσμε · こんにちは世界 · Привет мир · 你好，世界 · ".repeat(3000));
  return [
    { name: "empty", data: new Uint8Array(0) },
    { name: "1 byte", data: Uint8Array.of(65) },
    { name: "random 300K", data: random },
    { name: "zeros 1M", data: zeros },
    { name: "period-6 200K", data: pattern },
    { name: "word salad 200K", data: new TextEncoder().encode(text) },
    { name: "multilingual UTF-8", data: utf8 },
  ];
}

export function corpus(): Sample[] {
  const out: Sample[] = [];
  for (const [name, path] of FILES) if (existsSync(path)) out.push({ name, data: new Uint8Array(readFileSync(path)) });
  return out.concat(synthetic());
}

/** Random fuzz input of a random flavour. */
export function fuzzInput(rng: () => number): Uint8Array {
  const n = Math.floor(rng() < 0.5 ? rng() * 200 : rng() * 20000);
  const kind = Math.floor(rng() * 5);
  const out = new Uint8Array(n);
  const alpha = Math.max(1, Math.floor(rng() * 256));
  for (let i = 0; i < n; i++) {
    if (kind === 0) out[i] = Math.floor(rng() * 256);
    else if (kind === 1) out[i] = Math.floor(rng() * alpha);
    else if (kind === 2 && i > 8 && rng() < 0.9) out[i] = out[i - 1 - Math.floor(rng() * Math.min(i - 1, 64))];
    else if (kind === 3) out[i] = 32 + Math.floor(rng() * 95);
    else out[i] = rng() < 0.7 ? 0 : Math.floor(rng() * 256);
  }
  return out;
}
