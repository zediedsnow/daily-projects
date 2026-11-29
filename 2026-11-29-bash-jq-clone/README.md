# sift: a jq clone in pure Bash

`sift` is a JSON processor that runs the **jq language** (jq 1.7). It is a
single 2,600-line Bash 5 script and runs **no external commands**: no `sed`,
no `awk`, no `bc`, no subprocess helpers. The JSON parser, the jq lexer and
parser, the generator/backtracking evaluator, path expressions, regular
expressions, date functions and **IEEE-754 double-precision arithmetic** are all
plain Bash.

```console
$ PATH= ./sift '.users | map(select(.age > 28) | .name)' <<< '{"users":[{"name":"ann","age":31},{"name":"bob","age":27}]}'
[
  "ann"
]
```

It is tested against real `jq` byte for byte. The final run covered **4,659
differential cases** (hand-written probes, a random program fuzzer, a
random-double fuzzer and CLI checks) with zero mismatches. Thousands more ran
during development.

## Why it's interesting

* **Generators and backtracking without coroutines.** jq programs produce
  streams of values (`.[] | select(...)`, `range`, `recurse`, `,`). Bash has
  no closures, no generators and no data structures beyond flat arrays. sift
  evaluates every AST node onto an output stack and returns a status for
  errors, and outputs produced before an error are kept. That gives jq's
  streaming semantics (`[.[] | try error catch .]`,
  `(1, error("x"), 2) // 3`) and the same order of nested loops as jq
  (`.[][0,1]` iterates the key in the outer loop; `a + b` iterates `b`
  outermost).
* **Infinite generators work.** Every evaluation takes an *output budget*.
  `first(range(1e9))`, `limit(5; repeat(…))`, `isempty`, `any(gen; cond)` and
  `label $out | foreach range(1e9) as $i (…; …; if … then ., break $out …)`
  finish at once. When an operator needs more input than it asked for, it
  re-runs its source with a 4× larger budget. That is safe because jq
  evaluation is pure.
* **Real IEEE-754 binary64 in Bash.** jq does arithmetic in doubles, so
  `0.1 + 0.2` prints `0.30000000000000004` and `1/3` prints
  `0.3333333333333333`. sift emulates this on 64-bit integers. Addition,
  subtraction, multiplication, division and `sqrt` keep three guard bits and
  a sticky bit and round half-to-even. Results are correctly rounded,
  including subnormals and overflow. Decimal input is converted exactly, using
  Clinger's fast path when it applies and big rationals otherwise. Output uses
  the **shortest digit string that reads back to the same double** (like
  dtoa). A fuzzer of random bit-pattern doubles agrees with jq on every case.
* **jq 1.7's number-literal rules.** Literals keep their text the way
  decNumber does (`1.50` stays `1.50`, `1e2` becomes `1E+2`,
  `100000000000000000001` passes through) until arithmetic turns them into
  doubles.
* **Path expressions.** `path(..)`, `paths`, `del`, `to_entries`, `|=`, `+=`,
  `//=`, `getpath/setpath/delpaths`, `pick` and slice assignment all use a
  shadow path that is tracked next to every value. Values that did not come
  from a path raise jq's exact `Invalid path expression …` errors. `|=` uses
  jq 1.7's rule that an empty update deletes the path, with all deletions
  applied at the end.
* **Error messages match jq**, including the 11-character truncation in
  `object ({"aaaaaaaaa...) and number (1) cannot be added`.
* **158 builtins.** About 100 are written in jq itself (`map`, `paths`, `walk`,
  `tostream`, `fromstream`, `sub`, `gsub`, `capture`, …), as in jq's own
  `builtin.jq`. Each one is parsed the first time it is used, so startup takes
  about 20 ms.

## Usage

```
sift [OPTIONS] FILTER [FILES...]

  -n  null input    -r  raw output     -j  join output    -a  ASCII output
  -c  compact       -s  slurp          -R  raw input      -S  sort keys
  -e  exit status   --tab  --indent N  -f FILE
  --arg NAME VALUE  --argjson NAME JSON  --args …  --jsonargs …
```

Requires only Bash ≥ 5.0. Run it directly with `./sift`, or copy it anywhere
on your `PATH`.

## Sample session (real output)

```console
$ cat orders.json
{"orders":[{"id":1,"customer":"ann","items":[{"sku":"A1","qty":2,"price":9.99},{"sku":"B7","qty":1,"price":24.5}]},
{"id":2,"customer":"bob","items":[{"sku":"A1","qty":5,"price":9.99}]},
{"id":3,"customer":"ann","items":[{"sku":"C3","qty":1,"price":0.1},{"sku":"C4","qty":2,"price":0.1}]}]}

$ ./sift '.orders | group_by(.customer) | map({customer: .[0].customer, total: (map(.items[] | .qty * .price) | add)})' orders.json
[
  {
    "customer": "ann",
    "total": 44.78000000000001
  },
  {
    "customer": "bob",
    "total": 49.95
  }
]
# jq prints exactly the same, binary floating-point quirk included

$ ./sift -r '.orders[] | "\(.id)\t\(.customer)\t\(.items | map(.sku) | join(","))"' orders.json
1	ann	A1,B7
2	bob	A1
3	ann	C3,C4

$ ./sift -c 'paths(type == "number")' <<< '{"a":[1,{"b":2}],"c":3}'
["a",0]
["a",1,"b"]
["c"]

$ ./sift -nc '[limit(8; [0,1] | recurse([.[1], add]) | .[0])], (0.1 + 0.2), (1e300 * 1e300), ([3,1,2] | sort_by(-.))'
[0,1,1,2,3,5,8,13]
0.30000000000000004
1.7976931348623157e+308
[3,2,1]

$ ./sift -n '"2024-02-29T12:00:00Z" | fromdate | . + 86400 | todate'
"2024-03-01T12:00:00Z"

$ ./sift -nc '"The year 1987 and 2024" | [scan("\\d{4}") | tonumber] | add'
4011

$ ./sift -c '.a.b |= . + 1 | del(.x) | to_entries' <<< '{"a":{"b":41},"x":0}'
[{"key":"a","value":{"b":42}}]

$ ./sift -nc 'try error({code: 42}) catch .code, (label $out | range(10) | if . > 2 then break $out else . end)'
42
0
1
2

$ ./sift '.[0]' <<< '{"a": 1}'; echo "exit=$?"
sift: error (at <stdin>:0): Cannot index object with number
exit=5
```

No other processes are started. `strace -f -e trace=execve ./sift …` shows
one successful `execve`, for `bash` itself.

## Testing

Every test compares sift with the real `jq` binary on stdout and exit status.

```console
$ tests/compat.sh                      # 212 curated semantics probes + regressions
212 passed, 0 failed
$ tests/cli.sh                         # flags, I/O modes, exit codes
47 passed, 0 failed
$ tests/fuzz.py 21 1000 > f.txt && tests/compat.sh f.txt          # random jq programs
1000 passed, 0 failed
$ tests/fuzz.py 23 1000 --floats > g.txt && tests/compat.sh g.txt # … with float data
1000 passed, 0 failed
$ tests/floats.py 25 400 > h.txt && tests/compat.sh h.txt         # random doubles, + - * / sqrt
400 passed, 0 failed
```

The program fuzzer (`tests/fuzz.py`) generates programs from a grammar that
covers paths, `?`, generators, `reduce`/`foreach`, assignment operators,
destructuring, string interpolation, formats (`@csv @tsv @sh @uri @html
@base64 …`), `try`/`catch`, `label`/`break`, user-defined functions with
closure and `$value` parameters, and about 70 builtins. The inputs are random
JSON values that include Unicode and control characters. During development
it found several real semantic subtleties:

* `.[]?` and `.a?` suppress errors only from that one indexing step, not from
  the expression before it (`(error("x"))[]?` still fails).
* `if`, `reduce`, `foreach`, `try` and `label` are expressions in jq 1.7, not
  terms. You can't index them directly (`if … end[0]` is a syntax error), and
  they can't be object values without parentheses.
* Errors in the left side of `a // b` propagate in jq 1.7.
* `"\(a)\(b)"` uses the same lazy nested-loop order as `+`, which changes what
  comes out before an error.
* Object slice keys need both `start` and `end`; otherwise you get "Array/string
  slice indices must be integers".

Two jq 1.7.0 bugs are deliberately **not** reproduced: `repeat(f)` and
`foreach` with a multi-valued `init` both misbehave in that release. sift
follows the documented semantics, and the fuzzer avoids those two forms.

## How it works

| Stage | Technique |
|---|---|
| **Heap** | Every JSON value is an integer id. Types, scalars and lengths live in indexed arrays. Children and keys live in associative arrays (`C[id:i]`, `K[id:i]`, `KI[id:key]` for O(1) key lookup in insertion order). Values are immutable, so sharing is free. |
| **JSON reader** | A 2 KiB sliding window over the input. Bash `strlen`s a variable on every substring operation, so a small window keeps parsing linear. `\u` escapes and surrogate pairs are decoded to UTF-8 by hand, and NUL is stored as the overlong `C0 80`. |
| **Parser** | Recursive descent with precedence climbing for jq's operator table (`\|` < `,` < `//` < assignment < `or` < `and` < comparison < `+ -` < `* / %`), plus string interpolation, formats, destructuring patterns, `def` with closure and `$` parameters, `reduce`/`foreach`/`label`/`try`. |
| **Evaluator** | `ev NODE INPUT ENV PATH BUDGET` pushes outputs to a per-depth output stack. One stack per nesting depth avoids Bash's O(n) linked-list slicing. A fast path computes single-valued expressions such as `.x`, `. * 2` and `length` with no stack traffic. Closures are frames in an environment chain, so recursion, shadowing and higher-order builtins all work. |
| **Ordering** | Sorting and grouping use order-preserving binary *collation keys*: type tag, sign, exponent and digit-complemented mantissa, and escaped, terminated strings. Comparisons are then single byte-string `[[ > ]]` tests in a stable merge sort. |
| **Numbers** | Integers up to 2^53 use native arithmetic. Everything else goes through the binary64 emulator: decimal to binary through exact big rationals (with 9-digit-limb bignums on digit strings), and binary to decimal through the shortest round-trip search over exact interval bounds. |
| **Regex** | Oniguruma-style patterns are translated onto Bash's POSIX ERE (`\d`, `(?<name>…)`, `(?:…)`). Match offsets are found by anchored re-matching, and offsets are reported in codepoints. |
| **Dates** | `gmtime`, `mktime`, `todate` and `fromdate` use Howard Hinnant's civil-date algorithms. `strftime` uses Bash's own `printf '%(…)T'`. |

### Known limitations

* It is Bash, so expect roughly 50–100 KB/s of JSON and milliseconds per
  operation. That is fine for config files and API responses, but it is not
  meant for gigabyte logs.
* Regular expressions are POSIX ERE underneath. That means leftmost-longest
  alternation, no lookaround and no lazy quantifiers.
* Error *wording* from the JSON parser (for `fromjson` and `tonumber` on bad
  input) is simpler than jq's.
* Not implemented: modules (`import`/`include`), `--stream`/`--seq`, colour
  output (`-C`), `input_line_number` tracking, and the libm functions beyond
  `sqrt`, `floor`, `ceil`, `round`, `trunc` and `fabs`.
