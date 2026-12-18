# pivot: an LP / MILP solver whose answers come with exact proofs

`pivot` is a linear and mixed-integer programming solver written from scratch in C# with no
dependencies beyond the .NET base library. It reads MPS and CPLEX-LP files and solves them with
a bounded-variable revised simplex (primal and dual) and LP-based branch and cut. Every LP answer
is then **re-proved in exact rational arithmetic**: the final floating-point basis is turned into a
certificate, and each check in that certificate uses `BigInteger` fractions only.

```
$ pivot examples/exact.lp --solution
status        optimal
objective     61.96969696969697
simplex iters 2
certificate   VERIFIED (optimal): basis is primal and dual feasible in exact arithmetic
exact value   2045/33
solution (nonzeros):
  x1               157/33
  x2               86/33
```

## Why it's interesting

Floating-point simplex codes report "optimal" when the residuals fall below a tolerance like
1e-9, so on a degenerate or badly scaled model the reported basis may be slightly infeasible or
slightly suboptimal. pivot uses a fast floating-point method to *find* an answer, then uses exact
arithmetic to *check* it:

| outcome | certificate checked exactly |
|---|---|
| optimal LP | the basis' primal point satisfies every bound and row, and every reduced cost has the right sign. Together these are a complete optimality proof, and they give the optimum as a fraction |
| infeasible LP | a **Farkas** vector *y*: every point satisfies yᵀ(Ax − r) = 0, but over the bound box that expression can never reach 0 |
| unbounded LP | an exact feasible point plus a ray *d* with [A −I]d = 0 that respects every finite bound and has cᵀd < 0 |
| MIP incumbent | the integers are fixed at the incumbent's values, and the continuous LP that remains is certified optimal (or, for a pure integer model, every row is checked exactly) |
| unbounded MIP | an exact integer point plus an exact rational recession ray of the relaxation. Scaled to an integer step, the ray gives integer points of unbounded objective (Meyer's theorem) |

If a check fails, pivot tightens its tolerances, re-solves from the same basis and checks again.
Before decimal input was converted to correctly rounded doubles, `etamacro` needed one such
pass; now no Netlib model does. On the **49 Netlib LPs and 34 MIPLIB 3 models** used here,
every certificate that was attempted passed.

## Results

All comparisons are against [HiGHS](https://highs.dev) 1.16.1 through `highspy`, run on the
same files. Both solvers ran on a 2-core cloud VM.

**Netlib LP test set: 49/49 optimal values agree with HiGHS, and 49/49 are certified exactly**
(full table in [`results/netlib.txt`](results/netlib.txt)):

```
model        status            pivot objective        HiGHS objective  rel.diff  cert  pivot s  HiGHS s
afiro        optimal            -464.753142857         -464.753142857   0.0e+00   yes    0.000    0.000
czprob       optimal             2185196.69886          2185196.69886   0.0e+00   yes   15.729    0.019
degen2       optimal                 -1435.178              -1435.178   1.6e-16   yes    0.525    0.010
etamacro     optimal            -755.715233375         -755.715233301   9.8e-11   yes    0.064    0.007
pilot4       optimal            -2581.13925888         -2581.13925888   1.8e-15   yes    0.686    0.021
tuff         optimal            0.292147765094         0.292147765094   1.1e-16   yes    0.046    0.004
...
49/49 agree with HiGHS, 49/49 exact certificates verified, total time pivot 20.1s, HiGHS 0.2s
```

On `etamacro` the two answers differ by 1e-10 relative. pivot's value is the exact optimum of the
model as written (a 179-digit fraction), while HiGHS's is off within its own tolerance. `tuff`'s
exact optimum is 181588825251434901570467080567/621564998771250000000000000000.

The same 49 models, written out by pivot's LP-format writer and read back by both solvers, agree
again: 49/49, all certified (`results/netlib_lp_roundtrip.txt`). That cross-checks the LP reader
and writer against HiGHS's. The round trip caught two writer bugs: Netlib names such as `4CORNS`
are not legal LP-format identifiers, and ranged rows written as `lo <= expr <= hi`, which
HiGHS's LP reader does not accept.

**MIPLIB 3 (60 s per model): pivot solves 24 of the 34 models to proven optimality.** On 23 of
these, HiGHS proves the same optimum; on pk1, HiGHS finds the same value but cannot prove it in
time. On the other 10, pivot reaches the time limit without ever reporting a wrong optimum: 8 have
an incumbent no better than the true optimum, and 2 have no incumbent (`results/miplib.txt`; the
script's "23/34 agree" counts pk1 as a mismatch).
Highlights:

| model | pivot | HiGHS (60 s) | note |
|---|---|---|---|
| pk1 | **11, proven optimal, 55 s** | 11 found, optimality not proven (time limit) | |
| air03 | 340160 in 0.8 s | 340160 in 2.2 s | 10,757 binaries |
| khb05250 | 106940226 in 0.2 s, 28 nodes | 106940226 in 0.2 s | big-M fixed-charge network |
| qnet1 | 16029.692681 in 31.6 s | 16029.692681 in 0.6 s | |
| misc07 | 2810 in 46.7 s | 2810 in 18.4 s | |
| p0201, p0282, p0548, lseu, mod008, gt2, stein27, vpm1, ... | optimal | optimal | |

HiGHS is much faster on large models, which is expected: it has presolve, sparse LU
factorizations, dual steepest-edge pricing and decades of tuning. pivot keeps an explicit dense
basis inverse and does no presolve.

**Random differential fuzzing** (`tests/fuzz.py`): LPs and MIPs with every row type (≤, ≥, =,
ranged), every bound type (free, fixed, one-sided, negative, fractional bounds on integer
variables), including infeasible and unbounded models. On each one, pivot must match HiGHS's
status and objective, and its returned point is re-checked independently for bounds, rows,
integrality and objective value:

```
1988/1989 agree with HiGHS (1003 LPs, 986 MIPs; 899 optimal, 447 infeasible, 642 unbounded)
(3 instances skipped: HiGHS hit its 30 s limit)
exact certificates: 1882/1884 verified   time: pivot 361.6s, HiGHS 171.4s
  MISMATCH f00669 status pivot=time_limit highs=inf_or_unb
```

The one mismatch is a pivot time limit, not a disagreement. The 2 "unverified" certificates are
MIPs proven infeasible by exhausting the search tree, which leaves no compact certificate; no
certificate that was checked failed. An earlier 400-instance run (seed 2) agreed 400/400 with
381/381 certificates verified.

The fuzzer found real bugs, now fixed:

- **A Harris ratio-test bug.** Pass 2 accepted a row whose step limit was infinite because
  `∞ ≤ ∞`, which produced NaNs on unbounded directions.
- **A wrong MIP optimum on khb05250** (108101423 instead of 106940226). A node LP was integral
  only to within 1e-6, and rounding it broke a big-M row, so the node was silently discarded.
  pivot now fixes the integers and re-solves the continuous part, and branches if that fails.
  I found this with a debugging mode (`PIVOT_CHECK_SOL`) that tracks which node contains a
  reference optimum, and it confirmed that none of the Gomory cuts was at fault.
- **Integer columns with fractional fixed values** (e.g. an integer variable fixed at −0.7). The
  rounded bounds cross, and the old code branched on such a model forever.
- **MIPs with an unbounded LP relaxation.** These are unbounded only if an integer point exists,
  so pivot now searches for one with the objective switched off.
- The exact certifier also caught a bug in the fuzzer itself. It wrote 3.3 as
  `3.2999999999999998`, and the certifier correctly reported the "optimal" integer point as
  infeasible by 2e-16.

## Building and running

Requires the .NET 8 SDK (`apt install dotnet-sdk-8.0`). It needs no NuGet packages: the bundled
`nuget.config` clears all package sources, so the build works offline.

```
cd src && dotnet build -c Release -o ../bin
../bin/pivot ../examples/factory.lp
```

```
pivot <model.lp|model.mps> [options]      solve and print a report
pivot batch <files or dirs...> [options]  one JSON line per model (for differential testing)
pivot sudoku <81 digits, 0 or . = blank>  solve a sudoku as a 729-binary MIP
pivot convert <model.mps> <out.lp>        write a model in LP format

  --no-cuts --no-heuristics --no-strong --no-cert   disable a component
  --time <seconds>   --nodes <n>   --quiet   --solution   --json
```

Tests (need `pip install highspy`):

```
python3 tests/fuzz.py --count 1000 --seed 1          # random differential fuzzing
python3 tests/compare_highs.py path/to/netlib/       # any directory of .mps / .lp files
```

The Netlib and MIPLIB 3 files come from the COIN-OR `Data-Netlib`, `Data-miplib3` and
`Data-Sample` repositories on GitHub.

### Sample: branch and cut on a production-planning MIP

```
$ pivot examples/factory.lp
factory: 8 rows, 9 columns (8 integer), 28 nonzeros
root LP 6055.55555556  (11 iterations, 0.03s)
  cut round 1: +3 cuts, bound 4247.40000409
  cut round 2: +4 cuts, bound 4062.01094219
  incumbent 3520 from rounding (node 0, 0.07s)
  cut round 3: +8 cuts, bound 3840.95778191
  incumbent 3730 from rounding (node 0, 0.07s)
  cut round 4: +6 cuts, bound 3730.00001004
  dropped 18 non-binding cuts, 3 remain
status        optimal
objective     3730
best bound    3730
root bound    6055.55555556 -> 3730.00001004 after 21 Gomory cuts in 4 rounds
nodes         1
incumbent by  rounding
certificate   VERIFIED (feasible): integers fixed at the incumbent; the continuous LP that remains is certified optimal in exact arithmetic
exact value   3730
```

On this model, the Gomory cuts close the whole root gap, 6055.6 → 3730, so no branching is needed.

### Sample: sudoku as integer programming

```
$ pivot sudoku 800000000003600000070090200050007000000045700000100030001000068008500010090000400
status optimal, 48 nodes, 6382 simplex iterations, 1.29 s
+-------+-------+-------+
| 8 1 2 | 7 5 3 | 6 4 9 |
| 9 4 3 | 6 8 2 | 1 7 5 |
| 6 7 5 | 4 9 1 | 2 8 3 |
+-------+-------+-------+
| 1 5 4 | 2 3 7 | 8 9 6 |
| 3 6 9 | 8 4 5 | 7 2 1 |
| 2 8 7 | 1 6 9 | 5 3 4 |
+-------+-------+-------+
| 5 2 1 | 9 7 4 | 3 6 8 |
| 4 3 8 | 5 2 6 | 9 1 7 |
| 7 9 6 | 3 1 8 | 4 5 2 |
+-------+-------+-------+
certificate VERIFIED: incumbent satisfies every row and bound exactly
```

## How it works

**Model** (`Model.cs`). Coefficients are parsed directly from the decimal text into exact
rationals (`Rational.cs`, built on `BigInteger`), with double copies for the simplex. The MPS
reader handles free and fixed-column formats (Netlib's `forplan` has spaces inside names),
RANGES, OBJSENSE, the objective constant, integer MARKER blocks and all bound types (UP with a
negative value, MI, PL, BV, LI, UI, FR, FX). The LP-format reader supports ranged constraints,
`free`, `±inf`, and the General and Binary sections.

**LP form** (`Simplex.cs`). Each constraint gets a *row variable*: `A x − r = 0` with bounds on both
x and r. There is no right-hand side at all. ≤, ≥, = and ranged rows, as well as free rows, are all
just bounds on r, and the initial basis is all row variables.

- **Basis inverse:** kept explicitly as a dense matrix and updated with product-form pivots.
  It is re-inverted every 80 pivots by sparsity-aware Gauss–Jordan: unit columns go first,
  pivots use threshold partial pivoting that prefers sparse rows, and each elimination touches
  only the pivot row's nonzeros. If a basis is singular, the solver repairs it automatically by
  swapping in row variables.
- **Primal simplex:** phase 1 minimises the *sum of infeasibilities* starting from any basis.
  Infeasible basic variables block the step only when they become feasible. Because of this,
  phase 1 can warm-start after any bound change. Pricing is Dantzig's rule. The ratio test is
  Harris's two-pass test with bound flipping. After 60 non-improving pivots the solver falls
  back to Bland's rule.
- **Dual simplex:** the leaving row is the one with the largest infeasibility, and the dual
  ratio test is Harris's. On dual stalling (Netlib `tuff` sits at its optimum for thousands of
  degenerate pivots), costs are perturbed in the dual-feasible direction. The perturbation is
  removed at the end and a primal clean-up pass follows. While perturbed, the dual never prunes
  by cutoff or reports a bound, because neither is provably valid then. Pure feasibility models
  (zero objective, e.g. sudoku) skip the dual, which has no progress measure there, and use
  primal phase 1. That change took sudoku from 299 s to 1.3 s.

**Certificates** (`Certify.cs`). The certifier takes the final basis (the list of basic variables
and nonbasic bound statuses, without the floating-point numbers) and recomputes in ℚ:
`B x_B = −N x_N` and `Bᵀy = c_B`. It solves these with sparse rational Gaussian elimination using a
Markowitz-style pivot order, then checks bounds and reduced-cost signs. The Farkas vector for
infeasibility comes from the phase-1 duals, or from the dual simplex's infeasible row. The box
argument is the only thing that needs checking: `min/max over l ≤ z ≤ u of (yᵀ[A −I]) z` must
exclude 0.

**Branch and cut** (`Mip.cs`):

- **Gomory mixed-integer cuts** at the root, for up to 20 rounds. Each cut comes from a tableau
  row of a fractional basic integer variable. The row is rewritten in terms of distances to the
  nonbasic bounds, and integer row variables (all-integer rows) count as integers. Cuts are
  rejected if their coefficient dynamism is too large, and a parallelism filter removes
  near-duplicates. Cuts that are non-binding at the end of the root are dropped, which keeps the
  basis at its original size.
- **Search:** best-bound search with plunging. Each child is warm-started by dual simplex from
  its parent's basis, and when the next node shares the current basis, the factorization is
  reused.
- **Branching:** reliability branching. Pseudocosts are initialised by strong branching (40-pivot
  dual probes on up to 8 candidates); a probe that proves one side infeasible gives an infinite
  score. Children are scored with the product rule.
- **Heuristics:** simple rounding at every node, and fractional diving at the root and every
  200 nodes.
- **Pruning:** when the objective is integral, bounds are rounded up before pruning.
- **Near-integral LP points:** if an LP solution is integral only within tolerance and rounding
  it breaks a row, pivot fixes the integers and re-solves the continuous part. If that fails,
  it branches around the nearest integer.

## Limitations

- **No presolve, and a dense basis inverse.** Memory is O(m²), and models with more than a few
  thousand rows are slow (`czprob`, with 929 rows, takes 12 s). A sparse LU factorization with
  Forrest–Tomlin updates would be the next step.
- **MIP optimality is not certified exactly.** Certifying it would need an exact branch-and-bound
  tree proof (as in VIPR). Only incumbents and LP answers are certified.
- **No cut families beyond Gomory MIR**, and no conflict analysis or symmetry handling. Models
  like `10teams` and `fixnet6` need these: pivot finds no incumbent on them within 60 s, and on
  `bell5`, `fiber` and `rout` its search closes the gap far more slowly than HiGHS does.
