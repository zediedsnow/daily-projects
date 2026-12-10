# galley: TeX's paragraph builder, reimplemented in Ruby

`galley` is a from-scratch Ruby reimplementation of the part of TeX that
turns a paragraph into lines. It follows parts 38–42 of `tex.web`
(§813–965) closely, pointer for pointer:

- **Knuth–Plass optimal line breaking**: the active list with delta nodes,
  fitness classes, adjacent and double-hyphen demerits, all three passes
  (`\pretolerance`, then `\tolerance` with hyphenation, then
  `\emergencystretch`), the "artificial demerits" fallback for overfull
  lines, `\looseness`, `\parshape`, `\hangindent`/`\hangafter`, and
  `\leftskip`/`\rightskip`.
- **Liang hyphenation**: plain TeX's `hyphen.tex` patterns in a trie, the
  `\hyphenation` exception dictionary, `\lefthyphenmin`/`\righthyphenmin`
  and `\uchyph`, and the rules for which words are eligible.
- **Ligature and kern reconstitution** (`reconstitute`, §905–918): when a
  hyphen lands inside a ligature, the word is rebuilt with discretionaries
  such as `dif{f-}{fi}{ffi}cult`.
- **TeX's inner loop** (`main_control`, §1034–1040): characters go through
  the font's lig/kern program with lookahead and boundary characters.
  This produces the `fi`/`ffl` ligatures, the `--`/`---` dashes, the
  ``` `` ```/`''` quotes and the kerns, plus the space factor and the empty
  discretionary TeX puts after an explicit hyphen.
- **TFM loading**: every fix_word is scaled with TeX's exact integer
  arithmetic, so all widths, kerns and font parameters are bit-identical.
- **Packaging and output**: `hpack`, with TeX's Underfull/Overfull/Tight/Loose
  reports and `\overfullrule`; `append_to_vlist` with `\baselineskip` and
  `\lineskip`; `\parskip`; and the interline club, widow and broken penalties.
- **TeX's diagnostics**: the `\tracingparagraphs=1` trace, `\showbox`
  dumps and `short_display`, written by a port of TeX's log printer
  (79-column wrapping, `^^` notation).
- **A PDF writer**: embeds the Computer Modern Type 1 fonts and places
  every glyph where TeX's `hlist_out` would, including TeX's cumulative
  glue rounding.

There are no dependencies beyond Ruby's standard library. It reads TeX
Live's `.tfm`, `.pfb` and `hyphen.tex` files as data. The real `tex` and
`pdftex` binaries are used only by the tests, as oracles.

![First fit vs Knuth–Plass](screenshot.png)

*`ruby examples/compare.rb`: the same text, fonts, hyphenation patterns
and justification, broken first-fit (left) and by the ported TeX algorithm
(right). Orange spaces sit on loose or tight lines, red spaces on lines
with badness ≥ 100. The top paragraph is the Grimms' "Frog King", the
example Knuth and Plass used in* Breaking Paragraphs into Lines *(1981).
The bottom one is the last paragraph of Darwin's* Origin of Species.*

## Why it's interesting

TeX's line breaker is one of the most influential algorithms in
typesetting. Instead of filling each line greedily, it treats the whole
paragraph as a shortest-path problem over all feasible breakpoints, so a
better break at the end can change the first line. Knuth tuned the
details over years: the badness approximation, the four fitness classes,
the delta-node trick that avoids overflow, the second pass that
hyphenates only if needed, and the overfull fallback ("readers who seek
to 'improve' TeX should therefore think thrice"). Most reimplementations
reproduce the idea. This one reproduces the behaviour, down to every
feasible break TeX considers and every ligature it rebuilds around a
hyphen.

## Verification

The tests do not check against my reading of the algorithm. They check
against TeX itself, and every comparison is byte for byte.

| Test | Oracle | Result |
|---|---|---|
| `test/tex_diff.rb` | `tex` (Knuth's TeX 3.141592653, plain format) | **20,000 / 20,000** random paragraphs give a byte-identical log: the complete `\tracingparagraphs` trace, every over/underfull box report and the full `\showbox` of the result |
| `test/hyphenation_diff.rb` | `\showhyphens` | **299,137 / 299,137** words hyphenated identically (274,926 English words, 20,000 pseudo-words and 5,000 capitalised variants; 232,292 contain at least one hyphen) |
| `test/pdftex_pixels.rb` | `pdftex` | 5 paragraph settings rendered at 300 dpi: **0–2 pixels** out of 51,000–127,000 ink pixels differ, all anti-aliasing noise from coordinate rounding |

Each random paragraph in `tex_diff.rb` mixes ligature-heavy words
(*affluent, baffling, shelfful*), capitals and punctuation (which change
the space factor), quotes, `--` and `---`, explicit hyphens, `\-`, `~`
ties, `{\it …\/}`/`{\bf …}`/`{\sl …}`/`{\tt …}`, and 2–3 paragraph
boxes. Each also randomizes the parameters: `\hsize` from 50pt to 420pt,
`\pretolerance` (including −1), `\tolerance` up to 10000, `\looseness` ±2,
`\emergencystretch`, all the penalties and demerits, hyphen minimums,
`\uchyph`, `\parindent`, `\hbadness`, `\hfuzz`, ragged `\rightskip`,
`\leftskip`, `\parfillskip`, `\hangindent`/`\hangafter` and `\parshape`.

Last full run:

```
$ ruby test/tex_diff.rb 20000 4
20000/20000 paragraphs byte-identical to TeX (seed 4, 314.2 s)
  coverage: 10936 needed a second pass, 1873 an emergency pass, 5065 had overfull lines; 23381702 trace lines (@...) and 821301 discretionaries compared

$ ruby test/hyphenation_diff.rb words.txt
299137 words from words.txt + pseudo-words
299137/299137 words hyphenated identically (232292 with at least one hyphen, 64.2 s)

$ ruby test/pdftex_pixels.rb
frog-king.tex  hsize=200pt                                   51641 ink pixels, 2 differ from pdfTeX
frog-king.tex  hsize=150pt  right_skip=0pt plus 40pt         51923 ink pixels, 0 differ from pdfTeX
darwin.tex     hsize=300pt                                  120426 ink pixels, 1 differ from pdfTeX
darwin.tex     hsize=120pt  tolerance=1000                  127416 ink pixels, 0 differ from pdfTeX
darwin.tex     hsize=250pt  looseness=1                     121375 ink pixels, 2 differ from pdfTeX
```

Three bugs turned up along the way, and the oracle caught each one at once:

- TeX Live's `tex` stores glue ratios as C `double`s, not `float`s. Two
  glue-set values printed one unit apart in the fifth decimal.
- Plain TeX never sets `\hyphenchar\tentt=-1`. That is LaTeX, so plain
  TeX does hyphenate typewriter type.
- `\looseness`, `\hangindent` and `\parshape` reset after every
  paragraph (`normal_paragraph`).

The only other mismatches found were TeX input quirks in the test
generator itself. For example, in `\parfillskip=0pt plus 1fil life` TeX
reads `fil l` as `fill` and eats the first letter of the paragraph.

## Build and run

You need Ruby ≥ 3.1 and a TeX Live installation, which provides the font
metrics, Type 1 fonts and `hyphen.tex`. On Debian or Ubuntu, `apt install
ruby texlive-base` is enough. The tests also need the `tex`, `pdftex`,
`pdftoppm` and `kpsewhich` binaries.

```sh
# typeset a file to PDF (blank lines separate paragraphs)
bin/galley --hsize 300pt -o darwin.pdf examples/darwin.tex

# TeX's own diagnostics
bin/galley --hsize 200pt --trace examples/frog-king.tex     # \tracingparagraphs=1
bin/galley --hsize 200pt --showbox examples/frog-king.tex   # \showbox

# any parameter, or first-fit breaking for comparison
bin/galley --set tolerance=1000 --set right_skip="0pt plus 30pt" -o ragged.pdf examples/darwin.tex
bin/galley --greedy --hsize 200pt -o greedy.pdf examples/darwin.tex

# the comparison page above
ruby examples/compare.rb

# verification against TeX
ruby test/tex_diff.rb 2000          # cases [seed] [batch]
ruby test/hyphenation_diff.rb /path/to/wordlist.txt
ruby test/pdftex_pixels.rb
```

The input language is a small plain-TeX subset: text, blank lines or
`\par`, `{groups}`, `\rm \it \bf \sl \tt`, `\-`, `\/`, `~`, `\ ` and `%`
comments. Fonts are plain TeX's (`cmr10`, `cmti10`, `cmbx10`, `cmsl10`,
`cmtt10`). `GALLEY_TFM` and `GALLEY_PATTERNS` override where the font
metrics and patterns are read from.

Speed: about 120 paragraphs of the 219-word Darwin paragraph per second,
including both passes and hyphenation, or roughly 27,000 words/s in
plain Ruby.

## Sample output

`bin/galley --hsize 200pt --trace examples/frog-king.tex` prints the same
trace `tex` writes to its log. The first pass finds no feasible solution
within `\pretolerance=100`. The second pass hyphenates the words and
reports every feasible break, with its badness `b`, penalty `p` and
demerits `d`. Each `@@n` line is an active node: its line number, fitness
class (`.0` very loose to `.3` tight) and total demerits.

```
@firstpass
[]\tenrm In olden times when wishing still helped
@ via @@0 b=5 p=0 d=225
@@1: line 1.2 t=225 -> @@0
...
@secondpass
[]\tenrm In olden times when wish-ing still helped
@ via @@0 b=5 p=0 d=225
@@1: line 1.2 t=225 -> @@0
one, there lived a king whose daugh-ters were
@ via @@1 b=3 p=0 d=169
@@2: line 2.2 t=394 -> @@1
all beau-ti-ful; and the youngest was so beau-
@\discretionary via @@2 b=18 p=50 d=3284
@@3: line 3.1- t=3678 -> @@2
ti-
@\discretionary via @@2 b=0 p=50 d=2600
@@4: line 3.2- t=2994 -> @@2
ful that the sun it-self, which has seen so
@ via @@3 b=195 p=0 d=42025
@@5: line 4.0 t=45703 -> @@3
```

## How it works

| File | What it ports |
|---|---|
| `lib/galley/tfm.rb` | `read_font_info` (§560–576): fix_word scaling, lig/kern programs, boundary characters |
| `lib/galley/builder.rb` | the tokenizer (states `new_line`/`mid_line`/`skip_blanks`) and `main_control`'s character loop (§1034–1044) |
| `lib/galley/linebreak.rb` | `line_break`, `try_break`, `post_line_break`, `hyphenate`, `reconstitute` (§813–918), plus a first-fit breaker for comparison |
| `lib/galley/patterns.rb` | Liang pattern trie and exception dictionary (§919–941) |
| `lib/galley/pack.rb` | `hpack` with its reports, `vpack`, `append_to_vlist` (§649–679) |
| `lib/galley/show.rb` | `print_scaled`, `short_display`, `show_box` and the log's line wrapping (§57–198) |
| `lib/galley/pdf.rb` | `hlist_out`-style glyph placement and Type 1 font embedding |

The port keeps TeX's data structures. Nodes are linked through `link`
fields, so code like "splice the post-break list in before node `r`"
translates line for line. The active list is a circular list whose head
doubles as `last_active`. Delta nodes between active nodes store the six
width differences (natural, stretch in pt/fil/fill/filll, shrink). As
`try_break` walks the list it rebuilds each candidate line's width from
these differences, never from absolute positions. TeX's `goto`s become a
few `catch`/`throw`s and explicit state machines: `main_control`'s
ligature loop is an eight-state machine, and `reconstitute` has its
`continue`/`done` labels.

All arithmetic stays in integer scaled points (1pt = 65536sp), with
Pascal's truncating division where it matters. This covers the badness
approximation `(r³ + 2¹⁷) / 2¹⁸` with `r ≈ 297·t/s`, `xn_over_d` for the
space factor, and `round_decimals` for dimensions read from the input.
The only floating-point value is the glue ratio, exactly as in TeX.

## Limitations

This is the paragraph builder, not all of TeX. There are no macros, no
math mode, no `\discretionary{}{}{}` with arbitrary contents, no
`\vadjust` or inserts, and no page builder: the CLI just fills each page
with lines. Only plain TeX's five text fonts are supported, with patterns
for one language.
