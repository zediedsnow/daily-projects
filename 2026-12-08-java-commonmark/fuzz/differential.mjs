// Differential fuzzer: random Markdown-ish documents rendered by quire (Java), by commonmark.js (the
// CommonMark reference implementation in JavaScript) and by markdown-it (an independent 0.31.2
// implementation). A document counts as agreeing if quire is byte-identical to commonmark.js, or -- where
// commonmark.js has a known spec deviation -- byte-identical to markdown-it. Anything else is
// delta-debugged to a minimal reproducer and printed.
//
//   cd fuzz && npm install && node differential.mjs [count] [seed]
import { spawnSync } from "node:child_process";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import path from "node:path";

const require = createRequire(import.meta.url);
const commonmark = require("commonmark");
const markdownIt = require("markdown-it")({ html: true, xhtmlOut: true });
const here = path.dirname(fileURLToPath(import.meta.url));
const classpath = path.join(here, "..", "build");

const COUNT = Number(process.argv[2] ?? 20000);
let seed = Number(process.argv[3] ?? 12345) >>> 0;
function rnd() { // xorshift32, reproducible
  seed ^= seed << 13; seed >>>= 0; seed ^= seed >>> 17; seed ^= seed << 5; seed >>>= 0;
  return seed / 4294967296;
}
const pick = (a) => a[Math.floor(rnd() * a.length)];

const linePrefixes = ["", "", "", "", "> ", ">", "- ", "* ", "+ ", "1. ", "2) ", "10. ", "  ", "    ", "\t", " - ",
  "# ", "## ", "###### ", "####### ", "   > ", "-\t", "1.\t", "> - ", "- > ", "  - ", "   ", "-   ", "5.  ", "0. ", "* * "];
const wholeLines = ["", "", "---", "***", "___", "===", "--", "- - -", "```", "````", "~~~", "``` js", "~~~ python {x}",
  "    code", "<div>", "</div>", "<!-- c", "-->", "<pre>", "</pre>", "<?php", "?>", "<!DOCTYPE html>", "<![CDATA[",
  "]]>", "<a href=\"x\">", "</span>", "<del>", "[foo]: /url \"title\"", "[foo]: <bar baz> 'single'", "[Foo bar]:",
  "  /next-line", "  (paren title)", "[x]: /u", "#", "# heading #", "Setext", "  ", "\t\t", "| a | b |", "<style>",
  "</style>", "<textarea>", "<script>", "</script>", "<custom-el attr=\"1\">", "<DIV class=\"x\"/>"];
const inlineBits = ["foo", "bar", "baz", " ", " ", " ", "  ", "*", "**", "***", "_", "__", "___", "`", "``", "```",
  "[", "]", "(", ")", "![", "](", "](/u)", "](/u \"t\")", "](<a b>)", "][foo]", "[]", "[foo]", "[Foo Bar]", "[x]",
  "<", ">", "<http://a.b/c?d=e&f>", "<a@b.co>", "<made:up>", "<span>", "</span>", "<a href='x'>", "<!-- c -->",
  "<?pi?>", "<!X y>", "<![CDATA[z]]>", "&amp;", "&copy;", "&#35;", "&#x22;", "&nbsp;", "&bogus;", "&#0;", "&#1234567;",
  "\\", "\\*", "\\_", "\\[", "\\`", "\\\\", "\\\n", "!", "?", ".", ",", "\"", "'", "é", "αβγ", "日本", "𝒜", "—", "“", "©", "∑",
  "a*b", "a_b", "1*2", "*a*", "_a_", "**a**", "__a__", "*(*a*)*", "_(_a_)_", "**foo*", "*foo**", "foo-_(bar)_",
  "http://x.y", "www.z.com", "\t", "#", "-", "+", "=", "~", "1.", "|", "\"t\"", "'t'", "(t)", "%20", "%zz", "a\u0301",
  "€", "+", "$"];
// Deliberately absent: astral symbols such as emoji, U+00A0 and U+2028. Both JS oracles misjudge those
// (see README, "Where the reference implementations deviate"), so here they would only add noise.

function genLine() {
  if (rnd() < 0.25) return pick(wholeLines);
  let s = "";
  const depth = rnd() < 0.3 ? 2 : 1;
  for (let i = 0; i < depth; i++) s += pick(linePrefixes);
  const k = 1 + Math.floor(rnd() * 8);
  for (let i = 0; i < k; i++) s += pick(inlineBits);
  if (rnd() < 0.1) s += "  ";
  return s;
}

function genDoc() {
  const n = 1 + Math.floor(rnd() * 8);
  const lines = [];
  for (let i = 0; i < n; i++) lines.push(genLine());
  return lines.join(pick(["\n", "\n", "\n", "\r\n", "\r"])) + (rnd() < 0.7 ? "\n" : "");
}

function reference(md) {
  return new commonmark.HtmlRenderer().render(new commonmark.Parser().parse(md));
}

function quire(docs, sourcepos = false) {
  const r = spawnSync("java", ["-cp", classpath, "quire.Main", "--batch", ...(sourcepos ? ["--sourcepos"] : [])], {
    input: docs.join("\0") + "\0", maxBuffer: 1 << 30, encoding: "utf8",
  });
  if (r.status !== 0) throw new Error("java failed: " + r.stderr);
  const out = r.stdout.split("\0");
  out.pop();
  return out;
}

// Two commonmark.js 0.31.2 deviations, checked mechanically rather than waved through:
//  A. a paragraph made only of link reference definitions, followed by a "---"/"===" line, is left behind
//     as an empty <p></p> (its content is emptied by the setext check but never unlinked);
//  B. a document ending in a bare CR gets an extra empty line (only a final LF is discounted);
//  C. only spaces, not tabs, may follow a link reference definition (spec: "spaces or tabs"; markdown-it
//     shares this bug). Checked by turning line-final tabs into spaces and re-rendering.
// cmark (C) sides with quire on all three.
function explainedDeviation(md, out) {
  const fixA = (html) => html.split("<p></p>\n").join("");
  let ref = reference(md);
  if (md.endsWith("\r")) {
    const alt = reference(md.slice(0, -1) + "\n");
    if (out === alt || out === fixA(alt)) return "B";
  }
  if (out === fixA(ref)) return "A";
  const spaced = md.replace(/\t+(?=\r\n|\n|\r|$)/g, (t) => " ".repeat(t.length));
  if (spaced !== md && (out === reference(spaced) || out === fixA(reference(spaced)))) return "C";
  return null;
}
const agrees = (md, out) => out === reference(md) || out === markdownIt.render(md) || explainedDeviation(md, out) !== null;

// Delta debugging over code points: shrink a failing input while quire still disagrees with both.
function minimize(md) {
  let cur = Array.from(md);
  for (let chunk = Math.max(1, cur.length >> 1); chunk >= 1; chunk = chunk >> 1) {
    let changed = true;
    while (changed) {
      changed = false;
      const cands = [];
      for (let i = 0; i < cur.length; i += chunk) cands.push(cur.slice(0, i).concat(cur.slice(i + chunk)));
      const strs = cands.map((c) => c.join(""));
      const outs = quire(strs);
      for (let i = 0; i < cands.length; i++) {
        if (!agrees(strs[i], outs[i])) { cur = cands[i]; changed = true; break; }
      }
    }
  }
  return cur.join("");
}

const docs = [];
for (let i = 0; i < COUNT; i++) docs.push(genDoc());
const t0 = Date.now();
const got = [];
for (let i = 0; i < docs.length; i += 5000) got.push(...quire(docs.slice(i, i + 5000)));
const failures = [];
let crashes = 0, sameAsCm = 0, sameAsMdit = 0;
const explained = { A: 0, B: 0, C: 0 };
for (let i = 0; i < docs.length; i++) {
  if (got[i].startsWith("QUIRE-CRASH")) crashes++;
  let why;
  if (got[i] === reference(docs[i])) sameAsCm++;
  else if ((why = explainedDeviation(docs[i], got[i]))) explained[why]++;
  else if (got[i] === markdownIt.render(docs[i])) sameAsMdit++;
  else failures.push(docs[i]);
}
console.log(`${docs.length} random documents in ${((Date.now() - t0) / 1000).toFixed(1)} s, ${crashes} crashes`);
console.log(`  ${sameAsCm} byte-identical to commonmark.js`);
console.log(`  ${explained.A} differ only by commonmark.js's stray empty <p></p> (deviation A)`);
console.log(`  ${explained.B} differ only by commonmark.js's extra line after a final CR (deviation B)`);
console.log(`  ${explained.C} differ only by commonmark.js rejecting tabs after a reference definition (deviation C)`);
console.log(`  ${sameAsMdit} otherwise differ from commonmark.js but are byte-identical to markdown-it`);
console.log(`  ${failures.length} unexplained`);

// Second pass: source positions. commonmark.js can annotate every block with data-sourcepos; compare
// those too, on every document whose plain HTML already matched commonmark.js.
const posRenderer = new commonmark.HtmlRenderer({ sourcepos: true });
const posDocs = docs.filter((d, i) => got[i] === reference(d));
const posGot = [];
for (let i = 0; i < posDocs.length; i += 5000) posGot.push(...quire(posDocs.slice(i, i + 5000), true));
const posFail = posDocs.filter((d, i) => posGot[i] !== posRenderer.render(new commonmark.Parser().parse(d)));
console.log(`  sourcepos: ${posDocs.length - posFail.length}/${posDocs.length} byte-identical data-sourcepos output`);
for (const d of posFail.slice(0, 3)) {
  console.log("---- sourcepos differs:", JSON.stringify(d));
  console.log("  commonmark.js:", JSON.stringify(posRenderer.render(new commonmark.Parser().parse(d))));
  console.log("  quire:        ", JSON.stringify(quire([d], true)[0]));
}

const seen = new Set();
for (const f of failures.slice(0, 40)) {
  const m = minimize(f);
  if (seen.has(m)) continue;
  seen.add(m);
  console.log("---- minimal differing input:", JSON.stringify(m));
  console.log("  commonmark.js:", JSON.stringify(reference(m)));
  console.log("  markdown-it:  ", JSON.stringify(markdownIt.render(m)));
  console.log("  quire:        ", JSON.stringify(quire([m])[0]));
  if (seen.size >= 12) break;
}
process.exit(failures.length === 0 && posFail.length === 0 ? 0 : 1);
