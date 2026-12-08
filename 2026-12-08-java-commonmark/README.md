# quire: a CommonMark 0.31.2 parser in Java

A from-scratch Markdown parser and HTML renderer that implements the full [CommonMark 0.31.2 spec](https://spec.commonmark.org/0.31.2/).
It is plain Java with **zero dependencies** (about 2,000 lines, JDK 17+) and handles:

- **All 652 spec examples**, compared byte for byte with no HTML normalization.
- **1,000,000 random documents**, differentially fuzzed against commonmark.js (the JavaScript reference implementation). 999,750 come out byte-identical. Every one of the other 250 is either a mechanically checked commonmark.js bug, where C cmark agrees with quire, or byte-identical to markdown-it. Unexplained differences: **0**. Crashes: **0**.
- **`data-sourcepos` line/column positions** for every block, byte-identical to commonmark.js on all 999,750 comparable documents.
- **27 adversarial inputs** (cmark's pathological suite plus extras) that all run in linear time at 160k characters, including 80,000-deep nested lists on one line.
- **57 MB/s** parse + render, faster than commonmark.js (42 MB/s) and markdown-it (32 MB/s) and about 74% of the speed of C cmark-gfm (78 MB/s).

![showcase.md on the left, quire's rendering on the right](screenshot.png)

## Why this is interesting

Markdown looks like a regex job. It isn't. CommonMark has 652 examples because the rules interact:

- **Emphasis** is not matched greedily. `*foo**bar**baz*` is `<em>foo<strong>bar</strong>baz</em>`, but `*foo**bar*` is `<em>foo**bar</em>`.
  Whether a run of `*` or `_` can open or close depends on the Unicode categories of the characters on both sides ("left-/right-flanking").
  Matching uses a delimiter stack and the "rule of 3": a run that can both open and close can't pair with another one if their lengths sum to a multiple of 3, unless both lengths are.
- **Links resolve late**: `[foo]` might be a reference to a definition further down the document. Definitions can sit in the middle of a list item, and their labels match under Unicode case folding (`[ẞ]` finds `[SS]`). Links may not contain links, but images may.
- **Block structure** is decided line by line against a chain of open containers (block quotes, list items, fenced code).
  The spec is full of trapdoors: lazy continuation lines, tabs that are partly consumed by a list marker (a tab counts as 1–4 columns), list tightness decided by blank lines between *descendants*, and HTML blocks with 7 different start and end conditions.
- **Robustness**: a naive implementation goes quadratic on input like `[a](b[a](b[a](b…` or ``e`e``e```…``, and an attacker can use that as a denial of service. Quire guards every rescan (see "How it works").

## Build and run

```sh
./build.sh                                  # javac + jar, nothing else needed
java -jar quire.jar README.md               # Markdown -> HTML (stdin if no file)
java -jar quire.jar --sourcepos doc.md      # add data-sourcepos="line:col-line:col" to blocks
java -jar quire.jar --ast doc.md            # print the syntax tree
java -jar quire.jar --spec spec/spec.txt    # run the spec examples (-v shows failures)
java -jar quire.jar --pathological          # adversarial-input scaling table
java -jar quire.jar --bench spec/spec.txt   # throughput
./test.sh                                   # all of the above, plus the fuzzer if Node is installed
```

From Java: `String html = quire.Main.toHtml(markdown);` or
`new HtmlRenderer().render(new Parser().parse(markdown))` if you want the AST.

The differential fuzzer needs Node and the two reference implementations, which are dev-only:

```sh
cd fuzz && npm install && node differential.mjs 100000 3   # count, seed
```

## Sample output

The spec suite:

```
$ java -jar quire.jar --spec spec/spec.txt
  Tabs                                      11/ 11
  Backslash escapes                         13/ 13
  ...
  Emphasis and strong emphasis             132/132
  Links                                     90/ 90
  ...
652/652 spec examples pass (exact byte comparison, no normalization)
```

The syntax tree:

```
$ printf '> - *a* [b](/c "t")\n>\n> 2. `x`\n' | java -jar quire.jar --ast
document [1:1-3:8]
  block_quote [1:1-3:8]
    list [1:3-1:19] bullet='-' tight
      item [1:3-1:19]
        paragraph [1:5-1:19]
          emph
            text "a"
          text " "
          link dest="/c" title="t"
            text "b"
    list [3:3-3:8] ordered start=2 delim='.' tight
      item [3:3-3:8]
        paragraph [3:6-3:8]
          code "x"
```

One differential fuzzing run (10 seeds × 100k documents were run; totals are at the top of this README):

```
$ node differential.mjs 100000 3
100000 random documents in 8.4 s, 0 crashes
  99978 byte-identical to commonmark.js
  15 differ only by commonmark.js's stray empty <p></p> (deviation A)
  5 differ only by commonmark.js's extra line after a final CR (deviation B)
  2 differ only by commonmark.js rejecting tabs after a reference definition (deviation C)
  0 otherwise differ from commonmark.js but are byte-identical to markdown-it
  0 unexplained
  sourcepos: 99978/99978 byte-identical data-sourcepos output
```

Adversarial inputs. A fitted exponent of 1 means linear and 2 means quadratic:

```
$ java -jar quire.jar --pathological
case                                    n=10k      n=40k     n=160k   exponent k in t ~ n^k
nested strong emph                     13.4ms    120.1ms    298.5ms    1.12
many emph openers, no closers           2.9ms      7.0ms     39.3ms    0.94
pattern [ (](                          10.4ms     19.0ms     89.6ms    0.78
nested brackets                         0.8ms      3.1ms     15.7ms    1.10
backticks of every length               1.3ms      2.1ms      5.5ms    0.53
unclosed links                          4.8ms     18.8ms     76.7ms    1.00
unclosed <!--                           7.7ms     15.4ms     82.5ms    0.86
many link ref definitions               2.7ms     10.9ms     39.6ms    0.97
deeply nested list items                2.2ms      8.7ms     33.4ms    0.99
tag with many attributes                0.6ms      1.4ms      4.6ms    0.73
...                                    (27 cases in total)
all cases scale (near-)linearly: every exponent < 1.5 (a quadratic case would show ~2.0)
```

Throughput on the 205 KB spec document (same machine, single thread, after warm-up):

| implementation | MB/s |
|---|---|
| cmark-gfm (C, via Python binding) | 77.5 |
| **quire (Java)** | **57.1** |
| commonmark.js 0.31.2 | 42.2 |
| markdown-it 14.1.0 | 31.6 |

## How it works

```
src/quire/
  Parser.java        phase 1: block structure, line by line
  InlineParser.java  phase 2: inline content of paragraphs and headings
  HtmlRenderer.java  AST -> HTML in exactly the spec's output format
  Node.java          doubly linked AST + iterative walker
  Text.java          entities, backslash escapes, URI encoding, label case folding, Unicode classes
  entities.txt       the 2,125 HTML5 named character references
  Main.java          CLI: render, --ast, --spec, --pathological, --bench, --batch (for the fuzzer)
fuzz/differential.mjs  three-way differential fuzzer with delta-debugging minimizer
spec/spec.txt          CommonMark 0.31.2 spec (CC BY-SA 4.0, John MacFarlane), the test oracle
```

**Phase 1, blocks.** The parser keeps the chain of currently open blocks. For each line it:

1. walks the open containers and asks each one whether the line continues it. A block quote wants `>`; a list item wants indentation of at least marker width + padding, measured in columns, so tabs expand to the next multiple of 4 and can be *partially* consumed.
2. tries the block starts in spec order: block quote, ATX heading, fence, the 7 HTML block kinds, setext underline, thematic break, list item, indented code.
3. treats the leftover text as a lazy paragraph continuation, if one applies, or adds it to the deepest open leaf.

Blocks are finalized when they close. Paragraphs peel off leading link reference definitions at that point. Lists decide tight vs. loose from the source lines of their items and children. Every block records `line:col-line:col` positions.

**Phase 2, inlines.** A single left-to-right scan emits text, code spans, autolinks, raw HTML and entities. Runs of `*` and `_` become provisional text nodes on a **delimiter stack**, tagged can-open/can-close by the flanking rules (Unicode whitespace = Zs + tab/LF/FF/CR; punctuation = Unicode P\* or S\*, per 0.31).
`[` and `![` go on a **bracket stack**. At `]` the parser tries an inline link `(dest "title")`, then a full, collapsed or shortcut reference. On a match it wraps the nodes in a link, runs *process emphasis* on only the delimiters inside it, and deactivates earlier `[` openers so links can't nest.
At the end, *process emphasis* pairs closers with the nearest compatible opener (rule of 3), turns pairs into `<em>`/`<strong>` and trims the delimiter text nodes. An `openers_bottom` table per (char, can-open, length mod 3) keeps that linear.

**Linear-time guards.** These are what the `--pathological` table measures:

| input that goes quadratic naively | guard |
|---|---|
| ``e`e``e```…`` (backtick runs of every length) | every maximal backtick run is indexed once, by length; finding a closer is a binary search |
| `<!--<!--<!--…`, `<?`, `<![CDATA[`, `<!A` | when a search for `-->` (etc.) fails from position p, it fails from every later position: remembered |
| `[a](b[a](b…` | balanced parentheses in a destination are capped at 32 levels, as in cmark |
| `- - - - … a` (one 80k-deep line) | a failed thematic-break scan remembers where it hit a foreign character, so later list markers on the line skip the rescan |
| thousands of `[x]: /u` lines | definitions are consumed by offset in one shared scan, not by repeated `substring` |
| 100k nesting levels | the AST walker is iterative and the thematic-break check is hand-written, because Java regex group loops recurse per repetition and overflowed the stack |

**The fuzzer.** It builds documents from Markdown-significant fragments: list and quote prefixes, fences, all 7 HTML block openers, reference definitions, delimiter runs, brackets, entities, escapes, tabs, CR/LF/CRLF endings and non-ASCII text. Quire renders a batch of 5,000 in one JVM call (`--batch`, NUL-separated). Each output is compared with commonmark.js; where that differs, with the three known deviations below; and where that also differs, with markdown-it. Then it re-renders with source positions and compares those too.
Any document left over is delta-debugged, code point by code point, down to a minimal reproducer. That is how the bugs below were found.

## Bugs the fuzzer found in quire (all fixed)

- Java's `String.isBlank()` treats U+2028 as whitespace, so a paragraph containing only U+2028 vanished. Quire now uses the spec's definition: spaces, tabs and line endings only.
- Trailing blank lines inside an unclosed `<pre>`/`<!--`/`<?` HTML block at the end of the document were trimmed. They are content.
- The "first word" of a code-fence info string was split on Java whitespace rather than the reference's set (`&nbsp;` in the info string).
- A paragraph's `data-sourcepos` start line did not move past the reference definitions peeled off its front.
- Two performance bugs, found by the pathological suite, are covered in the guards table above.

## Where the reference implementations deviate

These are the cases where quire disagrees with commonmark.js on purpose. For each one, C cmark (via cmark-gfm) gives quire's answer:

- **A.** `[x]: /u` followed by `---` leaves an empty `<p></p>` in commonmark.js. The setext-heading check empties the paragraph but never unlinks it.
- **B.** commonmark.js turns a final bare `\r` into an extra empty line, because only a final `\n` is discounted.
- **C.** The spec allows "spaces or tabs" after a link reference definition. commonmark.js and markdown-it accept only spaces.
- **Astral symbols.** Both JS implementations classify punctuation one UTF-16 unit at a time, so emoji (category So, which counts as punctuation since 0.31) are misjudged: `😀**o*` should give `😀*<em>o</em>`. They do handle `€` correctly.
- **NBSP and U+2028 at paragraph edges.** JS `String.trim()` removes them, but the spec only strips spaces and tabs.

The fuzz alphabet leaves out emoji, NBSP and U+2028 because both oracles get those wrong. A–C are detected mechanically: the fuzzer re-renders a transformed input with commonmark.js and checks that the result matches.

## Limitations

- CommonMark only: no GFM tables, strikethrough, task lists or autolinked bare URLs. The showcase's last line demonstrates this.
- No "safe" mode: raw HTML passes through as the spec requires. Don't render untrusted input into a page without a sanitizer.
- The 32-level limit on nested parentheses in a link destination is allowed by the spec ("at least three levels"), but it is a limit.
