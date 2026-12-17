# argand: exact polynomial algebra in Kotlin

`argand` is a small computer-algebra core written from scratch in Kotlin, using only the
standard library and `java.math.BigInteger`. It does three things exactly, with no floating point
anywhere:

* **Factorization over ℚ / ℤ[x].** Yun square-free decomposition, then Cantor–Zassenhaus over
  𝔽ₚ, quadratic Hensel lifting to pᵏ and Zassenhaus recombination. Degree sets from several primes
  are intersected to prove irreducibility early, and x^n ± 1 is split straight into cyclotomic
  polynomials.
* **Certified real-root isolation.** Descartes' rule of signs with Collins–Akritas bisection
  isolates every real root in a dyadic interval (or finds it exactly), then exact sign bisection
  refines it to any number of digits. Multiplicities come from the square-free decomposition.
* **Reduced Gröbner bases over ℚ.** Buchberger's algorithm with the Gebauer–Möller criteria,
  the normal selection strategy, fraction-free (primitive integer) reduction and final
  interreduction, under `lex`, `grlex` or `grevlex`. `eliminate` combines all three: it builds the
  lex basis, factors the eliminant and lists its real roots.

## Why it's interesting

All three parts have unique answers that can be checked. The irreducible factorization, the set of
real roots with multiplicities, and the *reduced* Gröbner basis are each unique for a given input,
so the output can be compared exactly with an independent system. `test/differential.py`
generates thousands of random problems and requires argand and SymPy to agree on every one:

```
factor:   4000/4000 identical factorizations (11638 irreducible factors) in 69s
roots:    3000/3000 polynomials with identical real roots (13120 distinct roots, 30 digits) in 368s
groebner: 3000/3000 identical reduced bases (6147 basis polynomials; lex/grlex/grevlex) in 14s
ALL OK
```

The generators target the hard cases on purpose:

* **Factorization:** random products with repeated factors, dense polynomials up to degree 40,
  products of two factors with 8-digit coefficients (large Hensel lifts), binomials, polynomials
  with many small factors (recombination), and compositions f(g(x)). Compositions have many
  modular factors but few true ones.
* **Roots:** repeated rational roots, shifted Wilkinson polynomials, and Mignotte polynomials
  with two roots almost touching.
* **Gröbner bases:** random sparse systems in 2–4 variables under all three orders, including
  inconsistent systems whose basis is `[1]`.

### Hard instances

`test/bench.py` times argand (warm JVM, batch mode) against SymPy 1.14 and cross-checks each answer.
All runs were on the same 2-core machine:

| problem                                        | argand | SymPy 1.14 | agree | result |
|------------------------------------------------|-------:|-----------:|:-----:|--------|
| Swinnerton-Dyer S4 (deg 16, irreducible)       |      8 ms |        8 ms | yes | 1 factor(s) |
| Swinnerton-Dyer S5 (deg 32, irreducible)       |    169 ms |      108 ms | yes | 1 factor(s) |
| x^180 - 1 (18 cyclotomic factors)              |      3 ms |       24 ms | yes | 18 factor(s) |
| two deg-40 factors, 20-digit coefficients      |    143 ms |      264 ms | yes | 2 factor(s) |
| product of x^4+kx+k^2+1, k=1..6          |     10 ms |       18 ms | yes | 6 factor(s) |
| Chebyshev T_60 - 1 (squares + repeated)        |     25 ms |       36 ms | yes | 12 factor(s) |
| Wilkinson W20 = (x-1)(x-2)...(x-20)            |     17 ms |       21 ms | yes | 20 real roots |
| Mignotte x^20 - 2(50x-1)^2 (root gap 2.9e-19)  |     19 ms |      > 60 s | n/a | 4 real roots |
| Chebyshev T_50 (50 real roots in [-1,1])       |    155 ms |       93 ms | yes | 50 real roots |
| random degree-60 polynomial                    |     37 ms |       69 ms | yes | 4 real roots |
| cyclic-4 (grevlex)                             |      8 ms |       11 ms | yes | 7 polys |
| cyclic-5 (grevlex)                             |     26 ms |      296 ms | yes | 20 polys |
| katsura-4 (grevlex)                            |      4 ms |       17 ms | yes | 7 polys |
| katsura-4 (lex)                                |     14 ms |       21 ms | yes | 4 polys |
| katsura-5 (grevlex)                            |      7 ms |       92 ms | yes | 13 polys |

The Mignotte polynomial x²⁰ − 2(50x − 1)² has two real roots 2.9 × 10⁻¹⁹ apart. argand separates
them in milliseconds, while SymPy's `real_roots` did not finish within the 60-second limit.

## Build and run

You need a JDK (17+) and `kotlinc` 2.x. The JetBrains release zip on GitHub is enough.

```bash
./build.sh                       # -> argand.jar + ./argand launcher
./argand factor "x^180 - 1"
./argand roots "x^20 - 2*(50*x-1)^2" 40
./argand groebner --order lex "x^2+y^2+z^2-4" "x*y*z-1" "x+y-z"
./argand eliminate "x^2+y^2-5" "x*y-2" "x+y+z"

pip install sympy
python3 test/differential.py     # default 1200 / 600 / 600 cases; pass --factor N etc. for more
python3 test/bench.py
```

The input syntax is `+ - * / ^` (or `**`), parentheses, integers and implicit multiplication
(`3x^2`, `(x+1)(x-1)`). Division is allowed only by constants, so rational coefficients work.

## Sample output

```
$ argand factor "(x^4 - 10*x^2 + 1)*(3*x^3 - 5*x + 7)^2 * 4/9"
(4/9) * (3*x^3 - 5*x + 7)^2 * (x^4 - 10*x^2 + 1)
  2 irreducible factor(s) in 54.1 ms; Zassenhaus mod p=5: 2 modular factors, 4 Hensel steps, 2 subsets tried; 13 primes screened

$ argand factor "x^16 - 136*x^14 + 6476*x^12 - 141912*x^10 + 1513334*x^8 - 7453176*x^6 + 13950764*x^4 - 5596840*x^2 + 46225"
(x^16 - 136*x^14 + 6476*x^12 - 141912*x^10 + 1513334*x^8 - 7453176*x^6 + 13950764*x^4 - 5596840*x^2 + 46225)
  1 irreducible factor(s) in 130.4 ms; Zassenhaus mod p=11: 8 modular factors, 32 Hensel steps, 162 subsets tried; 7 primes screened

$ argand roots "x^20 - 2*(50*x-1)^2" 40
      -1.607293092603968778020048539252052891475   mult 1   isolated in (-16384, 0)
     0.01999999999999999985518453121299507748847   mult 1   isolated in (23058430092136939/1152921504606846976, 46116860184273879/2305843009213693952)
     0.02000000000000000014481546878700494348305   mult 1   isolated in (46116860184273879/2305843009213693952, 5764607523034235/288230376151711744)
       1.602848335742766009024075171432970550153   mult 1   isolated in (1, 2)
  4 distinct real root(s) of a degree-20 polynomial

$ argand roots "(x^3-2)^2*(x^2-x-1)*(3*x+1)"
     -0.618033988749894848204586834366   mult 1   isolated in (-1, -1/2)
     -0.333333333333333333333333333333   mult 1   isolated in (-1/2, 0)
       1.25992104989487316476721060728   mult 2   isolated in (5/4, 11/8)
       1.61803398874989484820458683437   mult 1   isolated in (3/2, 13/8)
  4 distinct real root(s) of a degree-9 polynomial

$ argand groebner --order lex "x^2+y^2+z^2-4" "x*y*z-1" "x+y-z"
x + y - z
y^2 - y*z + z^2 - 2
z^3 - 2*z - 1
  3 polynomials (LEX, vars x,y,z); 3 S-pairs reduced, 0 to zero, 5 pruned by Gebauer-Moeller, 15.7 ms

$ argand eliminate "x^2+y^2-5" "x*y-2" "x+y+z"
lex Groebner basis (x > y > z):
  x + y + z
  y^2 + y*z + 2
  z^2 - 9
eliminant in z factors as:
  (z - 3)
  (z + 3)
real values of z:
  -3
  3
```

The degree-16 polynomial is the Swinnerton-Dyer polynomial S₄, the minimal polynomial of
√2 + √3 + √5 + √7. Modulo every prime it splits into factors of degree at most 2, which makes it the classic
worst case for Zassenhaus. argand tries all 162 subsets of up to 4 of the 8 modular factors
mod 11, and none of them divides, so S₄ is irreducible.

## How it works

| file | what's inside |
|------|---------------|
| `src/ZPoly.kt` | dense ℤ[x]: Karatsuba multiplication above 48 terms, exact and pseudo-division, Taylor shift, primitive PRS gcd with a one-prime coprimality shortcut |
| `src/Fp.kt` | 𝔽ₚ[x] for p < 2³¹: division, extended Euclid, modular powering, distinct-degree factorization, Cantor–Zassenhaus equal-degree splitting |
| `src/Factor.kt` | Yun, prime selection, multifactor Hensel lifting, Zassenhaus recombination, cyclotomic split |
| `src/Roots.kt` | dyadic rationals, Descartes/Collins–Akritas isolation, exact sign evaluation, refinement |
| `src/MPoly.kt` | ℚ, monomials, lex/grlex/grevlex, sparse polynomials over ℚ, the expression parser |
| `src/Groebner.kt` | fraction-free reduction, S-polynomials, Buchberger with Gebauer–Möller, interreduction |
| `src/Main.kt` | CLI and the line-based batch protocol used by the tests |

**Factorization.**
1. Remove the content and make the polynomial square-free with Yun's algorithm. Every gcd there
   is first tried modulo a 31-bit prime: a constant gcd mod p proves the gcd over ℤ is 1, which is
   the usual case.
2. For each square-free part, screen up to 7 primes that keep it square-free mod p. Distinct-degree
   factorization gives the degrees of the modular factors without splitting them, from which the
   set of achievable factor degrees follows (a bitset subset-sum).
3. Intersect those sets across primes. If only {0, n} survives, the polynomial is irreducible and
   no lifting is needed. Otherwise, pick the prime with the fewest modular factors and split them
   with Cantor–Zassenhaus.
4. Lift each monic modular factor uᵢ against lc(f)·∏ⱼ≠ᵢ uⱼ with von zur Gathen & Gerhard's quadratic
   Hensel step (Alg. 15.10). Lifting stops once p^(2^k) exceeds twice the bound lc(f)·2ⁿ·‖f‖₂, which
   covers the coefficients of lc(f)·g/lc(g) for any true factor g.
5. Recombine subsets of the lifted factors in increasing size. Each subset is filtered by the
   degree set and then by a constant-term divisibility test, and survivors are confirmed by exact
   trial division. Because the factorization mod p is unique, a subset that divides is a true
   factor, and a true factor always shows up as a subset.

**Real roots.**
1. Choose K with 2^K above the Cauchy bound, and map the positive roots into (0, 1) with
   g(x) = f(2^K x).
2. For each interval, count the sign variations of (x+1)ⁿ q(1/(x+1)). Zero variations means the
   interval has no root, and one means exactly one root. More than one means bisect, using the
   transforms 2ⁿ q(x/2) and its Taylor shift. A midpoint where q vanishes is recorded as an exact
   root, and Descartes skips the zero coefficient it leaves on the next interval's boundary.
3. Handle negative roots the same way through f(−x).
4. Refine by bisection with signs evaluated exactly at dyadic points. If an endpoint is itself a
   root, the sign of f′ there stands in for the sign of f.
5. Roots from different square-free factors can have overlapping intervals. They are refined until
   all intervals are pairwise disjoint, so the sorted order is certified too.

**Gröbner bases.**
* Polynomials are kept as primitive integer polynomials sorted by the term order. A reduction
  step cancels the term `a·m` with `l·lt(g)` by scaling the work polynomial by l/gcd(a, l). The
  content is stripped every few steps, so coefficients stay small without rational arithmetic.
* Pairs are managed with Becker–Weispfenning's UPDATE, which applies the Gebauer–Möller criteria
  (chain criterion plus coprime leading terms). On cyclic-5 it prunes 553 of 656 candidate pairs.
* Pairs are processed with the smallest lcm first.
* The final basis is minimized, then each element is tail-reduced by the others and made monic
  over ℚ.

## Limits

* Factorization is univariate.
* Recombination is the classic exponential Zassenhaus search, not van Hoeij's lattice method,
  so Swinnerton-Dyer polynomials beyond S₅ get slow.
* The Gröbner engine is Buchberger, not F4/F5. It handles the standard small benchmarks quickly,
  but large systems will hit coefficient growth.
