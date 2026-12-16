# yarrow — a YAML 1.2 parser in PHP, written straight from the spec grammar

Yarrow is a complete YAML 1.2.2 parser, loader and dumper in plain PHP with no
dependencies and no extensions beyond `mbstring` and `ctype`. The parser is a production-by-production port of
the 211 grammar rules in chapters 5–9 of the YAML 1.2.2 specification. Every rule
takes the spec's context parameters `n` (indentation) and `c` (block-in, block-out,
flow-in, flow-out, block-key, flow-key) and is named after its production.

```
$ php tests/suite.php
402/402 passed (0 failed) in 0.05s; composed values equal in.json for 279/279
```

## Why it's interesting

YAML looks simple, but its grammar is one of the hardest in common use. Indentation is
a parameter of almost every rule. The same characters mean different things in six
contexts: `-`, `?` and `:` start a plain scalar only when followed by a "safe" character,
and which characters are safe depends on whether you are inside brackets. Implicit keys
can't be known until you reach a `:` up to 1024 characters later. There are five scalar
styles with three different line-folding rules. Many widely used YAML parsers fail parts
of the official [yaml-test-suite](https://github.com/yaml/yaml-test-suite).

Instead of a hand-tuned tokenizer, Yarrow ports the grammar itself, keeping each
production and its parameters. Correctness then comes down to two things: reading the
productions faithfully, and the places where the spec's grammar is a CFG but
recursive descent behaves like a PEG (see *How it works*).

## Results

| Check | Result |
|---|---|
| Official yaml-test-suite (data-2022-01-17, the latest release): exact event stream for every valid case, rejection for every error case | **402 / 402** |
| Composed values equal the suite's `in.json` | **279 / 279** |
| Suite documents dumped by Yarrow and loaded back unchanged | **510 / 510** |
| Generated YAML streams (random trees written in random spec-valid presentations, 43 MB), events equal to the ones the generator recorded while writing | **100,000 / 100,000** |
| Random PHP values → `Dumper` → `Loader` give identical values (strict types, NaN, ±INF, −0.0, invalid UTF-8 via `!!binary`) | **100,000 / 100,000** |
| Byte-mutated suite inputs: each one parses or raises `ParseError`, with no PHP warnings, crashes or slow cases | **100,000 inputs, 0 crashes, slowest 1.9 ms** |
| Second opinion: [eemeli/yaml](https://github.com/eemeli/yaml) 2.9.1 on the same generated streams | agrees on 18,685 / 20,000 |

The `yaml` npm package is one of the most conformant YAML parsers around (it scores
400/402 on the suite with the same harness). That makes it a useful independent
check on the 6.6% of generated streams where it and Yarrow disagree.
`tests/minimize.php` shrinks a disagreeing input by deleting lines and characters
for as long as Yarrow still accepts it and the oracle still disagrees.
I minimized a random sample of 150 of the 1,315 disagreements. All 150 reduce to seven
small shapes:

| Minimal input | Count | Yarrow | eemeli/yaml | Who is right |
|---|---|---|---|---|
| `- x: 1`<br>`  [y]: 2` | 99 | a map with a flow-sequence key | rejects it ("Map comment with trailing content") | **Yarrow.** A flow collection is a valid implicit key (productions 193 and 155). The package accepts `[y]: 2` at column 0 but not in an indented mapping, even with default options. This is a bug in the package. |
| `! {}` | 23 | tag `<!>` | tag `<tag:yaml.org,2002:map>` | A representation difference: the package resolves the non-specific tag at the event level. |
| `?`<br>` :` | 14 | the key is the mapping `{null: null}` | `:` is the value of `?` | **Yarrow.** An explicit value must sit at the same indentation as its `?` (production 191). |
| `\|1` followed by a 1-space line, top-level | 5 | content indentation 0 | indentation 1 | **Yarrow, per the grammar.** The top-level node has n = −1 (production 207), and the indicator counts from n. The dumper never writes this form. |
| `!%21` | 5 | tag `!!` | tag `!%21` | **Yarrow.** Shorthand tag suffixes are %-decoded. The suite checks this for named handles (6CK3), and the package decodes those but not `!`. |
| `!<!>` | 3 | tag `!` | rejects it | Yarrow is lenient about what a verbatim tag contains. |
| `:`<br>` ! :` | 1 | `!` tags the key | `!` tags the mapping | **Yarrow.** Properties on the same line as an implicit key belong to the key (suite 9KAX). |

## Build and run

Requires PHP ≥ 8.2 with `mbstring` and `ctype` (both standard); nothing to install.

```sh
php bin/yarrow check  file.yaml        # validate; errors with line, column and a caret
php bin/yarrow json   file.yaml        # YAML -> JSON, one line per document
php bin/yarrow events file.yaml        # the event stream, in yaml-test-suite format
php bin/yarrow fmt    file.yaml        # re-emit normalised YAML
php bin/yarrow from-json < data.json   # JSON -> YAML

sh tests/run-all.sh                    # suite + fuzz + round trip + mutation (~1 min)
sh tests/oracle/setup.sh && php tests/fuzz.php 20000 --oracle=tests/oracle/oracle.js
php tests/minimize.php tests/oracle/oracle.js some-disagreement.yaml
php tests/bench.php
```

As a library:

```php
require 'src/autoload.php';
use Yarrow\Yaml;

$config = Yaml::parse(file_get_contents('config.yaml'));   // arrays; pass true for stdClass maps
$docs   = Yaml::parseAll($stream);                          // one value per document
echo Yaml::dump(['name' => 'x', 'list' => [1, 2.5, null]]);
```

## Sample output

```
$ cat sample.yaml
invoice: &id 34843
tags: [a, !!str 12, {k: v}]
note: >
  folded
  text
ref: *id

$ php bin/yarrow json sample.yaml
{"invoice":34843,"tags":["a","12",{"k":"v"}],"note":"folded text\n","ref":34843}

$ php bin/yarrow events sample.yaml
+STR
+DOC
+MAP
=VAL :invoice
=VAL &id :34843
=VAL :tags
+SEQ []
=VAL :a
=VAL <tag:yaml.org,2002:str> :12
+MAP {}
=VAL :k
=VAL :v
-MAP
-SEQ
=VAL :note
=VAL >folded text\n
=VAL :ref
=ALI *id
-MAP
-DOC
-STR

$ printf 'a: 1\nb: [x, y\nc: 3\n' | php bin/yarrow check
<stdin>:3:1: Flow sequence "[" opened at line 2, column 4 is not closed (or its content is not indented enough)
  c: 3
  ^

$ printf '{"name": "x", "list": [1, 2.5, null, true], "text": "two\\nlines\\n", "key: odd": "#hash", "empty": {}}' | php bin/yarrow from-json
name: x
list:
- 1
- 2.5
- null
- true
text: |
  two
  lines
"key: odd": "#hash"
empty: {}
```

`examples/config.yaml` shows the YAML 1.2 corners: `yes` is a string, `0o755` is an
octal int, and `<<` is an ordinary key because 1.2 has no merge keys.

Performance (`php tests/bench.php`, PHP 8.3, one core): a realistic 2.07 MB stream of
4,000 Kubernetes-style documents parses at **1.5 MB/s**. Adversarial shapes stay polynomial;
2,000-deep `[[[…]]]`, for example, parses in 0.35 s:

```
realistic: 2.07 MB, 220002 events: parse 1.37s (1.52 MB/s), load 1.48s, round trip identical
nested flow [[[...]]]        n=500 0.026s  n=1000 0.089s  n=2000 0.348s
nested flow {a: {a: ...}}    n=500 0.011s  n=1000 0.035s  n=2000 0.140s
long plain line              n=500 0.001s  n=1000 0.001s  n=2000 0.003s
flow seq of pairs            n=500 0.007s  n=1000 0.015s  n=2000 0.032s
unclosed flow                n=500 0.010s  n=1000 0.019s  n=2000 0.042s
many anchors+aliases         n=500 0.015s  n=1000 0.033s  n=2000 0.065s
```

## How it works

**Grammar as code (`src/Parser.php`).** Each production is a method. For example,
`[187] l+block-mapping(n)` is `lBlockMapping(int $n, ?array $props)`, and
`[126] ns-plain-first(c)` is `nsPlainFirst(int $c)`. A method either succeeds, advancing
the cursor and appending events, or fails and leaves both untouched. Callers save
`(position, event count)` before each alternative and roll back on failure, so
backtracking is just truncating the event list. The output is the same event stream
libyaml and the test suite use (`+MAP`, `=VAL`, `=ALI`, …).

**Where the CFG differs from recursive descent.** The spec's grammar is a context-free grammar, so an
alternative that matches can still be the wrong one. Three places needed real
alternation instead of first-match:
- `c-ns-properties` can span a line break (`!!map` then `&a key: v` on the next line).
  The one-property parse is tried as a separate alternative when the longer one
  leaves the rest unparseable (suite 9KAX).
- In flow collections, an entry such as `&a [x]: y` first matches as "properties
  plus empty scalar". Each flow-entry alternative is accepted only if a `,` or a
  closing bracket can follow it (suite X38W).
- The explicit `?` and `:` indicators must not be followed by a non-space, which the
  1.2.2 text states only in a comment (suite 2EBW).

**Document markers.** `c-forbidden` (`---` or `...` at column 0) is computed up front
as a set of positions. The character reader treats those positions as end of input,
so no scalar, comment or block can run into the next document. Only the stream-level
rules look past them.

**Memoization.** During backtracking, a flow collection can be parsed as an implicit
key (flow-key context) and again as a node (flow-in context). Results are memoized per
(position, kind, n, c), which keeps nested `[[[…]]]` polynomial instead of
exponential. Rolling back events uses `array_pop` rather than `array_splice`;
`array_splice` reindexes the whole event array, which made the first version quadratic
(47 s on the 2 MB benchmark, now 1.4 s).

**Scalar content (`src/Scalar.php`).** The grammar decides where a scalar ends. A
separate pass then builds its value: plain and single-quoted line folding (one break
becomes a space, k empty lines become k newlines), double-quoted escapes including
escaped line breaks that keep the whitespace before them, block-scalar
indentation auto-detection (with the spec's "leading empty line is more indented"
error), and strip/clip/keep chomping.

**Loading (`src/Loader.php`).** Events are composed into PHP values using the YAML 1.2
core schema: `null`/`~`, `true`/`false` only, decimal/`0o`/`0x` ints, floats with
`.inf`/`.nan`. The loader also handles the explicit standard tags (`!!str`, `!!int`,
`!!float`, `!!bool`, `!!null`, `!!binary`), aliases, duplicate-key detection, and
rejects recursive aliases that PHP values cannot represent.

**Dumping (`src/Dumper.php`).** A string is written plain only when the core schema
would read it back as the same string, and only if it can't be mistaken for an
indicator, comment, document marker or key. Multi-line strings become literal block
scalars with the right chomping indicator, plus an indentation indicator when they
start with a space. Everything else is double-quoted, and invalid UTF-8 becomes
`!!binary`.

**Testing (`tests/`).**
- `Generator.php` builds a random node tree with tags, anchors and aliases. It then
  writes the tree choosing at random among every presentation the spec allows at each
  point: block, compact and flow collections; implicit and explicit keys; flow pairs;
  all five scalar styles with line folding, escapes, escaped breaks, indentation
  indicators and chomping; comments; directives; and document markers. While writing,
  it records the events the text must produce.
- `fuzz.php` checks Yarrow against those recorded events and, optionally, against the
  oracle.
- `minimize.php` is the delta-debugger behind the disagreement table above.
- What these tests caught during development: an `array_splice` performance cliff
  (`bench.php`); keys like `NULL` or `0o17` dumped unquoted, and top-level literals
  that needed an indentation indicator (`roundtrip.php`); and block scalars ending at
  end of file, where the oracle's `x\n` was right. Four failures were bugs in the
  generator itself, each caught because the parser and the generator disagreed.

## Limitations

- Characters are checked at the byte level. Non-ASCII bytes are accepted as content
  without checking them against `c-printable` code point by code point.
- YAML 1.1 behaviour (`yes`/`no` booleans, `<<` merge keys, sexagesimal numbers) is
  deliberately absent; 1.2 dropped it.
- Error messages report the furthest position the parser reached, plus a hint for
  unclosed quotes and brackets. They don't name the production that failed.
