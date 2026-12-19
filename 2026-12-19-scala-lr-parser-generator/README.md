# lathe: a Bison-compatible LALR(1) / canonical LR(1) parser generator in Scala

lathe is an LR parser generator written from scratch in Scala 3, with no dependencies. It reads Bison grammar files and builds LALR(1) tables with the DeRemer–Pennello algorithm and canonical LR(1) tables with Knuth's construction. Conflicts are resolved by precedence and associativity exactly as Bison does it, and default reductions are chosen with Bison's three policies. The tool also prints Bison-style reports in which every conflict comes with an example input, and it says when a conflict only exists because LALR merged states. It parses token streams with a driver that reproduces Bison's `yacc.c` skeleton step for step, and it can emit a standalone Scala parser with comb-compressed tables.

The goal was to produce **the same tables as GNU Bison 3.8.2, entry for entry**, and that held up:

| Grammar | Rules | Mode | States | Conflicts | Result vs. Bison |
|---|---:|---|---:|---|---|
| PostgreSQL `gram.y` (20k lines) | 3,505 | LALR, `most` and `accepting` | 6,620 | 0 | identical (2.7M action entries) |
| MySQL `sql_yacc.yy` (19k lines) | 3,371 | LALR, `most` and `accepting` | 5,908 | 37 s/r (`%expect 37`) | identical (3.7M action entries) |
| PHP `zend_language_parser.y` | 635 | LALR | 1,203 | 0 | identical |
| PHP | 635 | canonical LR(1) | 21,008 | 0 | identical: Bison 174 s, lathe 1.9 s |
| C11 (`examples/c11.y`) | 275 | LALR / canonical LR(1) | 480 / 2,624 | 2 / 7 s/r | identical |
| PostgreSQL PL/pgSQL, jsonpath | 255, 154 | LALR / canonical LR(1) | 336 / 1,481, 209 / 1,206 | 0 | identical |

"Identical" covers every state's kernel, every transition, the default reduction, the action for every token, the `%nonassoc` error entries, the lookahead sets after conflict resolution, and the conflict counts. The states are renumbered canonically on both sides before the comparison. On top of that, random sentences of each grammar (2,000 per LALR grammar, 1,000 per canonical one) parse with *the same reduction sequence and the same error position* in lathe's driver and in Bison's compiled C parser. That adds up to 14,000 sentences and 707,000 reductions ([results/real_grammar_traces.txt](results/real_grammar_traces.txt)).

The differential fuzzer did the rest of the testing. It ran **5,500 random grammars, each under 5 table configurations**. That came to 26,325 automata with 862,000 states, 1.2M conflicts and 197,900 parsed sentences. There were **0 unexplained mismatches**. Every canonical LR(1) automaton was also checked against a deliberately naive textbook LR(1) construction, and all 5,246 were identical.

The fuzzer also turned up something else: **a bug in Bison's `canonical-lr` mode.** Bison builds a wrong parser when a useless rule sits among the rules of a nonterminal. Its canonical-lr parser then rejects valid input, even for grammars without a single conflict. The full story is [below](#a-bison-bug-the-fuzzer-found).

## Why it's interesting

An LR parser generator looks like a textbook exercise. Making one that agrees with Bison on every table entry for PostgreSQL's grammar means getting every detail exactly right:

* **LALR(1) lookaheads by DeRemer & Pennello (1982).** The automaton is LR(0), and lookaheads come from the *reads* and *includes* relations over its nonterminal transitions. Both relations are closed with the SCC-collapsing `digraph` traversal, so each set is computed once, in time linear in the size of the relations. A state-merging LALR construction would give the same sets, but this way scales to PostgreSQL.
* **Canonical LR(1)** keeps a lookahead set per kernel item. The lookaheads of predicted nonterminals come from a small fixpoint over "left-corner" edges, rather than by enumerating one item per terminal. That is how PHP's 21,008-state automaton builds in under 2 seconds.
* **Bison's conflict resolution, including its quirks.** A rule's precedence is that of its *last terminal*, even if that terminal has no precedence. In that case the conflict stays unresolved. `%nonassoc` turns the entry into an explicit error. `%precedence` resolves nothing at equal levels. A reduce/reduce conflict goes to the earliest rule. Bison counts r/r conflicts as `reductions - 1` per token. After resolution, Bison silently **drops states that are no longer reachable** and does not count their conflicts. The fuzzer found that one in its first 300 grammars.
* **Default reductions** under `lr.default-reduction` = `most` (the reduction with the most lookaheads, but none in a state that shifts `error`), `consistent` or `accepting`. Bison also skips computing lookaheads in "consistent" states. The driver then reproduces *when* Bison reads a lookahead. A state with no explicit entries never reads one, even when its only option is to report an error. That is why the error positions match too.
* **Bison's grammar language, as real grammars use it.** It covers `%token` with string aliases and user token numbers (`%token END 0 "end of file"` renames `$end`), mid-rule actions (which become `$@N` nonterminals), `%prec`, `%empty`, named references, `%define`, `%code`, `%union`, `%destructor`, `%expect`, C++ comments inside actions, and stray `;` among declarations. Useless rules and nonterminals are removed the way Bison's `reduce.c` does it.

## Build and run

You need a JDK (17+) and Scala 3 (`scalac`; tested with Scala 3.5.2 on OpenJDK 21). The tests also need `bison` (3.8.2), `gcc` and Python 3.

```bash
./build.sh                                   # -> lathe.jar (Scala runtime bundled; runs with plain java)
java -jar lathe.jar calc '2*(3+4)^2' '-2^2' '2^3^2'
java -jar lathe.jar report examples/ifelse.y          # Bison-style .output with conflict examples
java -jar lathe.jar report examples/mysterious.y      # an LALR-only conflict, explained
java -jar lathe.jar parse  examples/ifelse.y IF ID THEN ID = NUM ELSE ID = ID + NUM
java -jar lathe.jar stats  examples/c11.y             # LALR vs canonical LR(1) sizes and timings
java -jar lathe.jar gen    examples/calc.y -o Parser.scala   # standalone parser, compressed tables
java -jar lathe.jar sentences examples/c11.y 5 42     # random sentences of the language
```

`--lr=lalr|canonical-lr` and `--default=most|consistent|accepting` override the grammar's `%define lr.type` and `%define lr.default-reduction`. Large grammars want a deep stack: `java -Xss1g -jar lathe.jar ...`.

Tests:

```bash
python3 tests/fuzz_bison.py 3000 11               # random grammars vs Bison (tables + parse traces)
python3 tests/fuzz_bison.py 2000 12 --no-useless  # ... without useless rules: canonical-lr matches too
python3 tests/fuzz_bison.py 500 13 --big          # bigger grammars
tests/fetch_real_grammars.sh /tmp/real            # PostgreSQL, PL/pgSQL, jsonpath, PHP, MySQL
python3 tests/compare_bison.py examples/c11.y /tmp/real/*.y
python3 tests/compare_bison.py --modes=canonical-lr/accepting,canonical-lr/most examples/c11.y /tmp/real/php.y
tests/real_traces.sh examples/c11.y /tmp/real/*.y # lathe's driver vs Bison's C parser on random sentences
tests/codegen_test.sh examples/calc.y examples/c11.y  # generated Scala parser vs lathe's driver
tests/bison_bug_repro.sh                          # the Bison canonical-lr bug
```

## Sample output

The report for `examples/ifelse.y`, which has a dangling `else` and operators resolved by `%left` and `%nonassoc`:

```
State 14 conflicts: 1 shift/reduce
...
Conflicts

  State 14, on ELSE: shift/reduce (Bison picks shift)
    input:   IF ID THEN ID '=' ID • ELSE
    prefix:  IF expr THEN stmt • ELSE
    shift:   stmt: IF expr THEN stmt • ELSE stmt
    reduce:  stmt: IF expr THEN stmt •   [rule 1]
...
State 16

    4 expr: expr • '+' expr
    4 expr: expr '+' expr •  [$end, THEN, ELSE, '<', '+']
    5 expr: expr • '*' expr
    6 expr: expr • '<' expr

    '*'          shift, and go to state 12
    $default     reduce using rule 4 (expr)
    Conflict between rule 4 and token '<' resolved as reduce.
    Conflict between rule 4 and token '+' resolved as reduce.
    Conflict between rule 4 and token '*' resolved as shift.
```

The textbook grammar that is LR(1) but not LALR(1) (`examples/mysterious.y`). lathe builds the canonical automaton too, and it shows which input wants which reduction:

```
  State 4, on d: reduce/reduce (Bison picks reduce A: c)
    input:   a c • d
    prefix:  a c • d
    reduce:  A: c •   [rule 5]
    reduce:  B: c •   [rule 6]
    note:    LALR-only. Canonical LR(1) has no conflict here: it comes from merging states with the same core
             LR(1) reduces A: c only after:  a c • d
             LR(1) reduces B: c only after:  b c • d
```

The calculator demo. Its parser is built at startup from an embedded Bison grammar, and its semantic actions are Scala closures:

```
$ java -jar lathe.jar calc '2*(3+4)^2' '-2^2' '2^3^2' '7 % 4 - 10/4' '(1+2'
2*(3+4)^2 = 98
-2^2 = -4
2^3^2 = 512
7 % 4 - 10/4 = 0.5
(1+2 = error: syntax error at token 5 ($end): expected one of '+', '-', '*', '/', '%', '^', ')'
```

The fuzzer, on 3,000 random grammars ([results/fuzz_3000_default.txt](results/fuzz_3000_default.txt)):

```
grammars: 3000 (seed 11)
  automata                         13940
  automata identical               13110
  both rejected                    1060
  states                           363467
  sr conflicts                     202570
  rr conflicts                     196157
  sentences                        106808
  traces identical                 106199
  LR(1) automata vs textbook       2788
  LR(1) identical to textbook      2788
  bison canonical-lr not canonical 830
    ... in grammars with useless rules 830
    ... re-run without them        628
    ... cured by deleting the useless rules 628
  canonical traces differing       609
  valid sentences only bison rejects 346
  mismatches                       0
```

All 830 automata that differ from Bison are canonical-lr ones, and the 609 traces that differ come from those grammars. They are the Bison bug described next. Every LALR automaton is identical, every parse trace on LALR tables is identical, and every canonical LR(1) automaton equals the textbook construction. "Both rejected" counts grammars that Bison and lathe both refuse, for example because the start symbol derives no sentence. With `--no-useless`, all 10,000 of 10,000 automata are identical, canonical-lr included ([results/fuzz_2000_no_useless.txt](results/fuzz_2000_no_useless.txt)).

## A Bison bug the fuzzer found

Bison 3.8.2's `%define lr.type canonical-lr` does not always build the canonical LR(1) automaton. The smallest case the fuzzer and a delta-debugging pass found is [`examples/bison-canonical-bug.y`](examples/bison-canonical-bug.y):

```
%define lr.type canonical-lr
%token A B C D
%%
s: A D | n ;
n: C ;
x: B ;        /* useless: x is unreachable */
n: A n ;
```

The grammar is LR(1), with no conflicts at all. `A C` is in the language (`s → n → A n → A C`), and yet:

```
$ tests/bison_bug_repro.sh
bison canonical-lr  AD:accepted C:accepted AC:REJECTED AAC:REJECTED
bison ielr          AD:accepted C:accepted AC:accepted AAC:accepted
bison lalr          AD:accepted C:accepted AC:accepted AAC:accepted
lathe canonical-lr  AD:accepted C:accepted AC:accepted AAC:accepted
lathe lalr          AD:accepted C:accepted AC:accepted AAC:accepted
bison's canonical-lr state for 'n: C .' after 'A':
       3 n: C .  [$end]
       3 n: C .  []
```

Bison's automaton contains a state `n: C . []` with an *empty* lookahead set. It is reached after `A`, so the parser can't reduce `C` and reports a syntax error. The trigger is the useless rule placed *between* the rules of `n`. Delete it, or move it after the last rule of `n`, and Bison's tables come out right. This suggests that Bison renumbers rules after removing useless ones (useless rules go to the end) and that the canonical-lr code still uses the old numbering somewhere. IELR and LALR are not affected.

The fuzzer measures how much this matters:

* All 830 differing canonical automata (and 253 more in the `--big` run) come from grammars with useless rules.
* Deleting the useless rules and re-running Bison made its automaton identical to the textbook LR(1) automaton in every case where the fuzzer could do that: 628 of 628, and 165 of 165 in the `--big` run.
* 346 sentences that are in L(G) (checked with an Earley recognizer) are accepted by the true canonical LR(1) parser but rejected by Bison's.

## How it works

```
grammar.y ─▶ GrammarReader ─▶ Grammar ─▶ Automaton.lalr       (LR(0) + DeRemer–Pennello)
             (Bison syntax,    (reduced,   Automaton.canonical (Knuth LR(1), lookahead per kernel item)
              aliases,          augmented,         │
              mid-rules)        FIRST/nullable)    ▼
                                         Tables (Bison's precedence resolution, unreachable-state
                                                 pruning, default reductions, conflict counts)
                                                   │
                       ┌───────────────┬───────────┴──────┬────────────────────┐
                       ▼               ▼                  ▼                    ▼
                    Parser          Report.human       Report.dump          Codegen
                (yacc.c-exact    (.output-style,     (canonical form     (standalone Scala,
                 driver, trees,   examples, LALR-     for the tests)      comb-packed pact/
                 traces)          only diagnosis)                         table/check/pgoto)
```

**LALR(1).** The LR(0) automaton is built from kernels. Closures use precomputed left corners, so a nonterminal's rules are added once per state. For every nonterminal transition (p, A), `DR` is the set of terminals shifted after it. *reads* links (p, A) to (r, C) when C is nullable, and *includes* links (p, A) to (p′, B) when there is a rule `B → β A γ` with γ nullable and p′ reaching p by β. Two `digraph` passes compute Read and then Follow. The lookahead of a reduction is the union of Follow over its *lookback* transitions.

**Canonical LR(1).** A state is its sorted kernel items plus one lookahead bitset per item, hashed as a single `Long[]`. To close a state, lathe computes a lookahead set per predicted nonterminal by worklist propagation along edges `C → D δ`, each carrying FIRST(δ) and "δ is nullable". Successor kernels inherit lookaheads directly.

**Tables.** Precedence resolution is a port of the logic in Bison's `conflicts.c`, applied in the same order. It flushes shifts, flushes lookaheads, and records `%nonassoc` errors. Then the states that are still reachable through enabled transitions are kept. Action rows follow Bison's `tables.c`: reductions fill the row from the last rule to the first, so the earliest rule wins; shifts override them; then come the explicit errors and the default-reduction choice. The driver asks for a lookahead only in states with explicit entries, which is what makes `ERR n` (the number of tokens the lexer handed out) match Bison.

**Code generation.** `lathe gen` packs the action rows and goto columns with first-fit comb packing. This gives Bison-style `pact/defact/table/check/pgoto/defgoto` arrays, stored as zig-zag varint string literals so that big grammars don't hit the JVM's 64 KB method limit. The emitted object has a generic `parse[V]` with shift and reduce callbacks. `tests/codegen_test.sh` checks it against the in-memory driver.

### Testing

* **`tests/fuzz_bison.py`** writes random grammars: expression-style rules, ε-rules, mid-rule actions, `%prec`, `%left/%right/%nonassoc/%precedence` levels, char-literal tokens, duplicate rules, useless and unproductive symbols. Each one is rendered under 5 configurations and run through `bison --xml`. The XML report is turned into the same canonical text that `lathe dump` prints, and the two are compared exactly. For one configuration per grammar it also compiles Bison's C parser with tracing actions and compares reduction sequences on derived and mutated sentences. Grammars where some A ⇒⁺ A are skipped for traces, since both parsers can loop forever on them. Grammars with hidden left recursion overflow the stack in both parsers at Bison's `YYMAXDEPTH` (10000), and both report it.
* **`tests/oracles.py`** has the naive references: a Dragon-Book LR(1) construction with one item per terminal, and an Earley recognizer to decide membership in L(G).
* **`tests/compare_bison.py`** and **`tests/real_traces.sh`** do the same checks on real grammars. `lathe bisonize` writes a version of the grammar that has only tracing actions, so Bison's parser can be compiled without the project's headers. Its tables are those of the original, since lathe's tables for the original were compared with Bison's directly.

## Limitations

* No IELR(1) (`%define lr.type ielr` is rejected) and no GLR.
* Semantic actions in the grammar file are skipped. lathe is a table builder and Scala runtime, not a C code generator. In `lathe calc` and generated parsers, actions are Scala callbacks keyed by rule.
* The runtime stops at the first syntax error. The `error` token is handled in table construction (no default reductions in states that shift `error`), but there is no error-recovery loop.
* Canonical LR(1) for PostgreSQL's grammar does not fit in a few GB of heap. LALR is the right choice there anyway.

## Files

| File | What |
|---|---|
| `src/Grammar.scala` | Bison grammar reader (aliases, `$end` renaming, mid-rules, precedence), useless-symbol reduction, nullable/FIRST, item numbering |
| `src/Automaton.scala` | LR(0), DeRemer–Pennello LALR(1) with the `digraph` SCC traversal, canonical LR(1) |
| `src/Tables.scala` | Bison's precedence/associativity resolution, unreachable-state pruning, conflict counts, default reductions, action rows |
| `src/Parser.scala` | table-driven driver matching `yacc.c`, parse trees, traces |
| `src/Report.scala` | `.output`-style report with example inputs and the LALR-only diagnosis, canonical dump, LR(1) item sets |
| `src/Codegen.scala` | standalone Scala parser with comb-compressed tables |
| `src/Main.scala` | CLI, random sentence generator, `bisonize` test helper, calculator demo |
| `tests/` | the Bison fuzzer, naive oracles, real-grammar comparisons, codegen test, bug reproducer |
| `examples/` | C11, calculator, dangling-else, LALR-only and Bison-bug grammars, with lathe's reports |
| `results/` | fuzz runs, real-grammar table and trace comparisons, bug reproduction output |
