#!/usr/bin/env python3
"""Differential tester: argand vs SymPy on random factorization, real-root and Groebner problems.

usage: python3 test/differential.py [--factor N] [--roots N] [--groebner N] [--seed S]
"""
import argparse, os, random, subprocess, sys, time
from fractions import Fraction
import sympy as sp

HERE = os.path.dirname(os.path.abspath(__file__))
JAR = os.path.join(HERE, "..", "argand.jar")
x, y, z, w = sp.symbols("x y z w")


class Argand:
    def __init__(self):
        self.p = subprocess.Popen(["java", "-Xss64m", "-jar", JAR, "batch"], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, text=True, bufsize=1)

    def ask(self, line):
        self.p.stdin.write(line + "\n"); self.p.stdin.flush()
        return self.p.stdout.readline().rstrip("\n")


def s(expr):  # sympy expression -> argand syntax
    return str(expr).replace("**", "^")


# ---------------------------------------------------------------- factorization
def rand_poly(rng, deg, cmax):
    while True:
        cs = [rng.randint(-cmax, cmax) for _ in range(deg + 1)]
        if cs[-1] != 0:
            return sum(c * x**i for i, c in enumerate(cs))


def factor_case(rng, i):
    kind = i % 6
    if kind == 0:   # product of small random factors with multiplicities
        e = rng.randint(-30, 30) or 1
        for _ in range(rng.randint(1, 5)):
            e *= rand_poly(rng, rng.randint(1, 6), 9) ** rng.choice([1, 1, 1, 2, 3])
        return e
    if kind == 1:   # dense random polynomial, usually irreducible
        return rand_poly(rng, rng.randint(2, 40), rng.choice([3, 100, 10**6]))
    if kind == 2:   # product of two large-coefficient factors (forces big Hensel lifts)
        return rand_poly(rng, rng.randint(3, 12), 10**8) * rand_poly(rng, rng.randint(3, 12), 10**8)
    if kind == 3:   # cyclotomic-rich
        n = rng.randint(2, 90)
        return x**n - 1 if rng.random() < 0.5 else x**n + rng.choice([1, -1]) * rng.randint(1, 3) ** rng.randint(0, 3)
    if kind == 4:   # many factors (stress recombination): products of quadratics/cubics
        e = 1
        for _ in range(rng.randint(3, 8)):
            e *= rand_poly(rng, rng.randint(1, 3), 5)
        return e
    # composed polynomials f(g(x)): lots of modular factors, few true ones
    return sp.expand(rand_poly(rng, rng.randint(2, 4), 4).subs(x, rand_poly(rng, rng.randint(2, 4), 4)))


def canon_sympy_factor(e):
    c, fl = sp.factor_list(sp.expand(e), x)
    c = Fraction(int(sp.numer(c)), int(sp.denom(c)))
    out = []
    for f, m in fl:
        cs = [int(v) for v in sp.Poly(f, x).all_coeffs()[::-1]]
        if cs[-1] < 0:
            cs = [-v for v in cs]
            if m % 2: c = -c
        out.append((tuple(cs), m))
    return c, sorted(out)


def canon_argand_factor(resp):
    parts = resp.split("|")
    c = Fraction(parts[0])
    out = []
    for p in parts[1:]:
        cs, m = p.split("^")
        out.append((tuple(int(v) for v in cs.split(",")), int(m)))
    return c, sorted(out)


# ---------------------------------------------------------------- real roots
def roots_case(rng, i):
    kind = i % 5
    if kind == 0:
        return rand_poly(rng, rng.randint(1, 25), rng.choice([5, 1000]))
    if kind == 1:   # rational and repeated roots
        e = rng.randint(1, 5)
        for _ in range(rng.randint(1, 6)):
            e *= (rng.randint(1, 9) * x - rng.randint(-20, 20)) ** rng.choice([1, 1, 2, 3])
        return e * rand_poly(rng, rng.randint(0, 4), 5)
    if kind == 2:   # Mignotte-like: two roots extremely close together
        n = rng.randint(3, 14); a = rng.randint(2, 30)
        return x**n - 2 * (a * x - 1) ** 2
    if kind == 3:   # Wilkinson-like with shifts
        k = rng.randint(3, 14)
        return sp.prod([x - j - sp.Rational(rng.randint(0, 3), 4) for j in range(k)])
    return rand_poly(rng, rng.randint(2, 8), 9) * rand_poly(rng, rng.randint(2, 8), 9)


def sympy_roots(e, digits):
    rs = sp.real_roots(sp.Poly(sp.expand(e), x))
    out = []
    for r in rs:
        v = sp.N(r, digits + 15)
        if out and out[-1][0] == r:
            out[-1][2] += 1
        else:
            out.append([r, v, 1])
    return [(v, m) for _, v, m in out]


# ---------------------------------------------------------------- Groebner
def rand_mpoly(rng, gens, maxdeg, nterms, cmax):
    e = 0
    for _ in range(nterms):
        mono = 1
        d = rng.randint(0, maxdeg)
        for _ in range(d):
            mono *= rng.choice(gens)
        e += rng.randint(-cmax, cmax) * mono
    return sp.expand(e)


def canon_set(polys, gens):
    out = set()
    for p in polys:
        P = sp.Poly(p, *gens, domain="QQ")
        d = P.as_dict()
        if not d:
            continue
        den = 1
        for v in d.values():
            den = sp.ilcm(den, sp.Rational(v).q)
        ints = {k: int(sp.Rational(v) * den) for k, v in d.items()}
        g = 0
        for v in ints.values():
            g = sp.igcd(g, v)
        top = max(ints)  # lex-max monomial fixes the sign
        sgn = 1 if ints[top] > 0 else -1
        out.add(tuple(sorted((k, sgn * v // g) for k, v in ints.items())))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--factor", type=int, default=1200)
    ap.add_argument("--roots", type=int, default=600)
    ap.add_argument("--groebner", type=int, default=600)
    ap.add_argument("--seed", type=int, default=2026_12_17)
    a = ap.parse_args()
    rng = random.Random(a.seed)
    A = Argand()
    fails = 0

    t0 = time.time(); ok = 0; nfac = 0
    for i in range(a.factor):
        e = factor_case(rng, i)
        want = canon_sympy_factor(e)
        got = A.ask("F\t" + s(sp.expand(e)))
        try:
            have = canon_argand_factor(got)
        except Exception:
            have = got
        if have == want:
            ok += 1; nfac += len(want[1])
        else:
            fails += 1
            print("FACTOR MISMATCH", s(sp.expand(e)), "\n  sympy ", want, "\n  argand", got)
    print(f"factor:   {ok}/{a.factor} identical factorizations ({nfac} irreducible factors) in {time.time()-t0:.0f}s")

    t0 = time.time(); ok = 0; nroots = 0; digits = 30
    for i in range(a.roots):
        e = roots_case(rng, i)
        if sp.Poly(sp.expand(e), x).degree() < 1:
            continue
        num, den = sp.fraction(sp.together(sp.expand(e)))
        want = sympy_roots(num, digits)
        got = A.ask(f"R\t{digits}\t" + s(sp.expand(num)))
        parts = got.split("|")
        good = parts[0] == str(len(want))
        if good:
            for (v, m), g in zip(want, parts[1:]):
                gv, gm = g.split(":")
                if int(gm) != m or abs(sp.Float(gv, digits + 5) - v) > 10 ** -(digits - 3) * max(1, abs(v)):
                    good = False
        if good:
            ok += 1; nroots += len(want)
        else:
            fails += 1
            print("ROOTS MISMATCH", s(sp.expand(num)), "\n  sympy ", [(sp.N(v, 20), m) for v, m in want], "\n  argand", got)
    print(f"roots:    {ok}/{a.roots} polynomials with identical real roots ({nroots} distinct roots, {digits} digits) in {time.time()-t0:.0f}s")

    t0 = time.time(); ok = 0; ntotal = 0
    for i in range(a.groebner):
        nv = rng.choice([2, 2, 3, 3, 4])
        gens = [x, y, z, w][:nv]
        order = ["lex", "grlex", "grevlex"][i % 3]
        npol = rng.randint(2, nv + 1)
        md = 3 if nv <= 3 else 2
        polys = [rand_mpoly(rng, gens, md, rng.randint(2, 4), 9) for _ in range(npol)]
        polys = [p for p in polys if p != 0] or [x]
        want = canon_set(list(sp.groebner(polys, *gens, order=order).exprs), gens)
        got = A.ask(f"G\t{order}\t{','.join(map(str, gens))}\t" + ";".join(s(p) for p in polys))
        have = canon_set([sp.sympify(q.replace("^", "**")) for q in got.split(";")], gens) if not got.startswith("ERR") else got
        if have == want:
            ok += 1; ntotal += len(want)
        else:
            fails += 1
            print("GROEBNER MISMATCH", order, polys, "\n  sympy ", want, "\n  argand", got)
    print(f"groebner: {ok}/{a.groebner} identical reduced bases ({ntotal} basis polynomials; lex/grlex/grevlex) in {time.time()-t0:.0f}s")
    print("ALL OK" if fails == 0 else f"{fails} FAILURES")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
