# warden: a symbolic CTL model checker in Haskell

warden takes a small concurrent system, such as a mutual-exclusion protocol, dining philosophers or a puzzle, and proves or refutes temporal-logic properties about **every** possible execution.
When a property fails, it prints the execution that breaks it: a finite path for safety bugs, or a *lasso* (a path that ends in a loop repeated forever) for liveness bugs.

It is written from scratch in plain Haskell (GHC 9.4, boot libraries only, about 2,300 lines):

- **Its own BDD package**: reduced ordered binary decision diagrams with hash-consing in unboxed arrays, a computed-table cache, relational product (`∃x. f ∧ g` in one pass) and order-preserving renaming.
- **A modelling language** with finite-domain variables, arrays, constants, `define` macros, parameterised guarded-command rules and bounded `forall` / `exists` / `count` / `sum`.
- **Full CTL** (`EX EF EG E[U]` and `AX AF AG A[U]`) **under fairness**: weak fairness on groups of rules ("if it stays enabled it eventually happens") and justice ("infinitely often p"). This is decided with an Emerson–Lei nested fixpoint, generalised here to fairness defined on *transitions*.
- **Counterexamples and witnesses**: the shortest path for `AG`/`EF`-shaped properties, and fair lassos for `AF`/`EG`-shaped ones.

### How it was checked

- **Independent oracle.** An explicit-state checker enumerates states one by one with a concrete evaluator and decides fair `EG` with Tarjan's SCC algorithm rather than fixpoints. On **50,000 random models** (87,000 checker runs, 37,000 of them with fairness) it agrees on **every one of the 962,000 random CTL formulas**. The comparison covers the full set of states satisfying each formula, not just a yes/no answer.
- **Trace replay.** **390,000 counterexamples and witnesses**, 162,000 of them lassos, were replayed through the concrete semantics. Every one is a legal execution, every loop closes and is fair, and every path-shaped trace has exactly the shortest length the oracle computes.
- **BDD algebra.** 400,000 checks of the BDD operations against brute-force truth tables, including canonicity: two functions are equal **iff** their BDDs are the same node.
- **Mutation testing.** The fuzzer caught all 8 bugs planted on purpose in the checker (table below).
- **Scale.** 10^47 reachable states (80 dining philosophers) in under 10 seconds, and Towers of Hanoi solved by model checking: the witness it finds is the optimal 1,023-move solution.

## Why this is interesting

Testing runs *some* executions. Model checking covers *all* of them, and concurrency bugs live in the interleavings nobody thought to test.
The trouble is that the number of states grows exponentially: 80 philosophers have 1.35 × 10^47 reachable states.

**Binary decision diagrams** get around this by never listing the states. A set of states is a Boolean function over the state bits, and a BDD stores that function as a shared, canonical DAG.
Exponentially large sets often have tiny BDDs: those 10^47 states fit in **791 nodes**. Operations work on the DAG directly:

- *union* is `or`,
- *all successors of a set* is one relational product,
- *every state from which `p` is reachable* is a fixpoint of predecessor steps.

CTL then reduces to fixpoints over such sets. For example, `EG p` (a path where `p` holds forever exists) is the largest set `Z` with `Z = p ∧ EX Z`.

**Fairness** is what makes liveness answers mean anything.
Without it, "the scheduler never runs process 0 again" counts as a legal execution, and every liveness property fails for that uninteresting reason.
warden's fairness is on rules, which is how people actually state it: "if `enter(0)` stays enabled, it eventually fires".
That condition is about *transitions*, not states, so the textbook Emerson–Lei fixpoint does not apply directly. The generalisation is described under "How it works".

Some of the results the example models turn up:

- **Peterson's algorithm** is mutually exclusive, and it is starvation-free *only* under fairness. Turn fairness off and warden shows the lasso in which process 1 idles forever while process 0 waits.
- **A check-then-set lock** lets both processes into the critical section, and warden finds that in 4 steps.
- **Naive dining philosophers** deadlock, and the counterexample is the shortest possible: everybody picks up the left fork.
- **The textbook fix** (the last philosopher reaches right first) removes the deadlock but **still allows starvation under weak fairness**. The lasso shows philosopher 1 grabbing the shared fork every time it comes free, so philosopher 0's step is never *continuously* enabled. Ruling this out needs strong fairness.
- **Towers of Hanoi**: `EF solved` holds, and because witnesses come from breadth-first layers the trace is the optimal 2^10 − 1 = 1,023 moves.

## Build and run

```sh
./build.sh                          # ghc -O2; builds ./warden and ./fuzz
./warden models/peterson.wd         # check every spec in the model
./warden --no-fair models/peterson.wd
./warden --set N=40 models/philosophers_fixed.wd   # override a constant
./warden --verify models/*.wd       # also run the explicit-state oracle and replay traces
./test.sh                           # all models through the oracle, then 3,000 fuzz models
./fuzz 50000 2026 20000             # models, seed, BDD rounds
```

Other options: `--full` prints whole traces instead of eliding the middle of long ones; `--reach` only computes reachable states; `--decl-order` turns off the variable-ordering heuristic.

Needs only GHC (tested with 9.4.7; the libraries used are `base`, `array`, `containers` and `parsec`, which ship with GHC).
On Debian/Ubuntu: `apt install ghc`.

## The language

```
-- Peterson's mutual exclusion algorithm for two processes.
var flag[0..1] : bool = false
var turn       : 0..1
var pc[0..1]   : {idle, setturn, wait, crit} = idle

rule think(i : 0..1)   when pc[i] = idle    do skip       -- stay outside as long as you like
rule work(i : 0..1)    when pc[i] = crit    do skip       -- critical sections take time
rule request(i : 0..1) when pc[i] = idle    do flag[i] := true, pc[i] := setturn
rule yield(i : 0..1)   when pc[i] = setturn do turn := 1 - i,   pc[i] := wait
rule enter(i : 0..1)   when pc[i] = wait & (!flag[1 - i] | turn = i) do pc[i] := crit
rule leave(i : 0..1)   when pc[i] = crit    do flag[i] := false, pc[i] := idle

fair yield, enter, leave       -- weak fairness, one constraint per rule instance

spec mutex : AG !(pc[0] = crit & pc[1] = crit)
spec live0 : AG (pc[0] = wait -> AF pc[0] = crit)
```

- **Execution model.** At each step, one enabled rule instance fires, and its assignments happen simultaneously.
  A rule is disabled if its guard is false or if it would assign a value outside a variable's domain.
  A state where no rule is enabled is a *deadlock*: it stutters forever, and the atom `deadlock` holds there.
- **Fairness.** `fair r` adds one weak-fairness constraint per instance of `r`. `fair {a(0), b(0)}` makes the group a single constraint. `justice p` means `p` holds infinitely often.
  With fairness declared, path quantifiers range over fair paths only.
- **Operators.** Expressions use `+ - * / %`, comparisons, `! & | -> <->`, `if c then a else b`, and `forall` / `exists` / `count` / `sum i : lo..hi . e`.
  Temporal operators take a comparison as their operand, so `AF x = 3 & y` reads as `(AF (x = 3)) & y`.
- **Verdict.** A spec holds when every initial state satisfies it.

## Sample output

```
$ ./warden --verify models/peterson.wd
models/peterson.wd
  5 variables, 7 state bits, 12 rule instances, 6 fairness constraints
  reachable: 20 states (fixpoint after 3 sweeps), 0 deadlocked  (21 BDD nodes, 0.02 s)
  fair states: 20
  explicit oracle: 20 reachable states (agrees)
  [PASS] mutex        AG !(pc[0] = crit & pc[1] = crit)   (0.000 s)
  [PASS] no_deadlock  AG !deadlock   (0.000 s)
  [PASS] live0        AG (pc[0] = wait -> AF pc[0] = crit)   (0.003 s)
  [PASS] live1        AG (pc[1] = setturn -> AF pc[1] = crit)   (0.002 s)
  [PASS] can_enter    EF (pc[0] = crit & EX pc[1] = setturn)   (0.001 s)
         witness: 4 steps
         0  (initial)          flag=[F,F] turn=0 pc=[idle,idle]
         1  request(0)         flag[0]=T pc[0]=setturn
         2  yield(0)           turn=1 pc[0]=wait
         3  enter(0)           pc[0]=crit
         4  request(1)         flag[1]=T pc[1]=setturn
  [PASS] reversible   AG EF (pc[0] = idle & pc[1] = idle)   (0.000 s)
  6/6 specs hold; 1,854 BDD nodes allocated; 0.03 s total

$ ./warden --no-fair models/peterson.wd        # (excerpt)
  [FAIL] live0        AG (pc[0] = wait -> AF pc[0] = crit)   (0.001 s)
         counterexample: lasso, 3 steps, loop back to state 2
         0  (initial)          flag=[F,F] turn=0 pc=[idle,idle]
         1  request(0)         flag[0]=T pc[0]=setturn
         2  yield(0)           turn=1 pc[0]=wait <- loop start
         3  think(1)           (no change)
            (state 3 = state 2: the loop repeats forever)

$ ./warden models/naive_lock.wd                # (excerpt)
  [FAIL] mutex        AG !(pc[0] = crit & pc[1] = crit)   (0.000 s)
         counterexample: 4 steps
         0  (initial)          locked=F pc=[idle,idle]
         1  look(1)            pc[1]=check
         2  look(0)            pc[0]=check
         3  grab(1)            locked=T pc[1]=crit
         4  grab(0)            pc[0]=crit

$ ./warden models/philosophers.wd              # (excerpt)
  reachable: 573 states (fixpoint after 2 sweeps), 1 deadlocked  (41 BDD nodes, 0.02 s)
  [FAIL] no_deadlock  AG !deadlock   (0.003 s)
         counterexample: 10 steps
         0  (initial)          fork=[F,F,F,F,F] ph=[thinking,thinking,thinking,thinking,thinking]
         1  hungry(4)          ph[4]=hungry
         2  left(4)            fork[4]=T ph[4]=one
         ...
         9  hungry(0)          ph[0]=hungry
        10  left(0)            fork[0]=T ph[0]=one

$ ./warden models/hanoi.wd                     # (excerpt)
  10 variables, 20 state bits, 30 rule instances, 0 fairness constraints
  reachable: 59,049 states (fixpoint after 513 sweeps), 0 deadlocked  (20 BDD nodes, 0.16 s)
  [PASS] solvable     EF solved   (0.489 s)
         witness: 1023 steps
         0  (initial)          peg=[0,0,0,0,0,0,0,0,0,0]
         1  move(0,1)          peg[0]=1
         2  move(1,2)          peg[1]=2
         3  move(0,2)          peg[0]=2
       ...  (994 steps elided, use --full)
      1023  move(0,2)          peg[0]=2

$ ./warden models/river.wd                     # (excerpt)
  [PASS] crossing     E[safe U done]   (0.000 s)
         witness: 7 steps
         0  (initial)          farmer=west wolf=west goat=west cabbage=west
         1  take_goat          farmer=east goat=east
         2  cross_alone        farmer=west
         3  take_cabbage       farmer=east cabbage=east
         4  take_goat          farmer=west goat=west
         5  take_wolf          farmer=east wolf=east
         6  cross_alone        farmer=west
         7  take_goat          farmer=east goat=east
```

The differential fuzzer (`./fuzz 50000 2026 20000`, about 2 minutes):

```
warden differential fuzzer: 50000 models, 20000 BDD rounds, seed 2026
  BDD algebra vs truth tables: 400000 checks, 0 mismatches
  models checked: 87434 (37434 of them with fairness), 2980223 reachable states in total
  reachable sets equal: 87434/87434
  CTL satisfying sets equal: 961774/961774 formulas
  traces replayed: 390102 (162379 lassos), 0 invalid; 70408 shortest-length checks, 0 too long
  parser round trips: 50000/50000
  ALL CHECKS PASSED
```

### Scaling

These are reachable-state computations for dining philosophers (`./warden --reach --set N=… models/philosophers.wd`) on a 2-core cloud VM:

| N | reachable states | BDD nodes | time |
|--:|--:|--:|--:|
| 5 | 573 | 41 | 0.03 s |
| 10 | 328,393 | 91 | 0.03 s |
| 20 | 1.08 × 10^11 | 191 | 0.17 s |
| 40 | 1.16 × 10^22 | 391 | 1.6 s |
| 80 | 1.35 × 10^47 | 791 | 9.7 s |
| 160 | 1.83 × 10^96 | 1,591 | 162 s |

The BDD for the reachable set grows linearly in N while the state count grows exponentially.
Time grows faster than the BDD because the intermediate results during the fixpoint are bigger than the final one, and the package has no garbage collector or dynamic reordering.

Two changes made the biggest difference:

- **Variable order.** Array elements with the same index sit next to each other, so `fork[i]` is beside `ph[i]`. With plain declaration order (`--decl-order`), N=10 takes 1.73 s and a 4,859-node BDD instead of 0.03 s and 91 nodes, and N=15 doesn't finish within a minute.
- **Chaining.** Each rule's image is added to the set as soon as it is computed, rather than taking strict BFS layers. That took N=40 of `philosophers_fixed.wd` from 38 s to 1.1 s.

Liveness under fairness is the expensive part. On `philosophers_fixed.wd`, `fed0` (3N fairness constraints plus extracting the counterexample lasso) takes 1.0 s at N=20 and 16 s at N=40.

### Mutation testing

Each bug below was planted in a copy of the checker, and `./fuzz 2000 5 300` was run against it:

| planted bug | caught by |
|---|---|
| deadlocked states get no stutter self-loop | 4,538 satisfying sets differ, 80 invalid traces |
| weak fairness ignores the "rule was taken" edges | 4,259 satisfying sets differ, 30 invalid traces |
| Emerson–Lei fixpoint without the `EX` progress step | lasso extraction fails (crash) |
| `A[p U q]` drops its `EG ¬q` branch | 2,060 satisfying sets differ, 91 invalid traces |
| `∃` quantification drops the high cofactor | 198 BDD-vs-truth-table mismatches, then a crash |
| lasso extraction skips the justice segments | 19 unfair lassos |
| `E[p U q]` witness ignores fairness | 1 trace with the wrong length/endpoint |
| pre-image renames unchanged variables too | fuzzer hangs: the fixpoint never converges (caught by timeout, not by an assertion) |

## How it works

**BDD package (`src/BDD.hs`).**

- Nodes are `(var, lo, hi)` triples in growable unboxed arrays; node 0 is FALSE and node 1 is TRUE.
- `mk` is the only constructor. It skips redundant tests (`lo == hi`) and looks nodes up in an open-addressing unique table, which makes the representation canonical.
- Every operation (`and`, `or`, `xor`, `not`, `ite`, `exists`, the relational product `andExists`, `rename`) is a recursion on the top variable, memoised in a direct-mapped computed table keyed by (operation, arguments).
- Each `rename` call gets a fresh operation id, so cached results for different substitutions never collide.
- `satCount` counts with `Integer`s (that is how 10^96 gets printed) and `pickPath` extracts one satisfying assignment.

**Encoding (`src/Symbolic.hs`).**

- Each finite-domain variable is binary-encoded. Every state bit has a current copy (even BDD index) and a next copy (odd index) sitting beside it, so current↔next renaming preserves the variable order.
- Expressions are evaluated to *value maps*: `[(value, BDD of states where the expression has that value)]`. This handles arithmetic, comparisons and `if` without building adders.
- Each rule instance becomes its own relation `guard ∧ ⋀ next(x) = e`, covering **only the variables it assigns**. The transition relation is the disjunction of these, never built as one BDD.
- Pre-image under rule r is `∃x'_mod. R_r ∧ S[x_mod := x'_mod]`, where only the assigned variables get renamed. Unassigned variables pass through untouched, with no frame conditions. Post-image is symmetric.

**CTL with fairness.**

- `fair` is the set of states with a fair infinite path. Then `E_f X p = EX(p ∧ fair)`, `E_f[p U q] = E[p U (q ∧ fair)]`, and the A-operators follow by duality, for example `A_f[p U q] = ¬(E_f[¬q U ¬p∧¬q] ∨ E_f G ¬q)`.
- Fair `EG g` is computed as `νZ. g ∧ ⋀_k EX E[g U target_k(Z)]`, where
  - justice gives `target_k(Z) = Z ∧ J_k`;
  - weak fairness on rule group k gives `target_k(Z) = (Z ∧ ¬enabled_k) ∨ (g ∧ EX_{rules k} Z)`.
- In words: from every state of `Z` you can stay inside `g` until you either reach a `Z`-state where the group is disabled, or take one of the group's own transitions back into `Z`. Doing that for each constraint in turn and returning gives a fair cycle.
- Least fixpoints (reachability, `EU`) use chaining, which is valid because any order of applying a monotone operator converges to the same least fixpoint.

**Traces.**

- A failing property is negated and pushed to existential form (`¬AG p = EF ¬p`, `¬AF p = EG ¬p`, …) and explained recursively.
- `EF`/`EU` paths come from BFS layers that stay inside the allowed set, so they are shortest.
- Fair `EG` produces a lasso. From the current state, the checker visits each fairness target in turn, then tries to close the loop back to where the cycle started. If that is impossible, the cycle start moves forward and it tries again. This terminates because the set of states reachable inside `Z` strictly shrinks with each failed attempt.

**The oracle (`src/Explicit.hs`).**

- It shares only the core model with the symbolic checker. It fires rules with a concrete evaluator, stores states in a `Map`, computes `AX`/`AF`/`AG`/`AU` directly when there is no fairness, and decides fair `EG` by finding SCCs (Tarjan) of the `g`-subgraph that are non-trivial and meet every constraint inside the SCC. Then it does backward reachability to those SCCs.
- The fuzzer (`test/Fuzz.hs`, own splitmix RNG) generates models with Booleans, signed ranges and enums. It also generates guards and updates that use division, modulo, `if` and out-of-domain assignments, plus random fairness and specs nested three operators deep. It prints every model, parses it back and requires the result to be structurally identical.

## Files

```
src/BDD.hs        ROBDD package
src/Model.hs      core model, concrete semantics, printer
src/Parse.hs      Parsec parser + elaborator (arrays, params, quantifiers, defines)
src/Symbolic.hs   encoding, images, fair CTL, counterexamples/witnesses
src/Explicit.hs   explicit-state oracle (Tarjan SCC for fair EG), trace validator
app/Main.hs       command-line tool
test/Fuzz.hs      differential fuzzer
models/           peterson, naive_lock, philosophers, philosophers_fixed, hanoi, river
```
