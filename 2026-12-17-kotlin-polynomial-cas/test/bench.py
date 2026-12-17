#!/usr/bin/env python3
"""Classic hard instances, timed in argand (warm JVM, batch mode) and SymPy, results cross-checked."""
import os, sys, time
import sympy as sp
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from differential import Argand, s, canon_sympy_factor, canon_argand_factor, canon_set, x, y, z, w

A = Argand()
for _ in range(30):  # JIT warm-up
    A.ask("F\t" + s(sp.expand((x**7 - 3*x + 1) * (x**5 + 2) * (x**3 - x - 1))))
    A.ask("G\tgrevlex\tx,y,z\tx^2+y*z-1;y^2-x*z+2;z^2+x*y-3")


import multiprocessing as mp
LIMIT = 60

def timed(f):
    t = time.perf_counter(); r = f(); return r, time.perf_counter() - t

def _run(q, f):
    t = time.perf_counter(); r = f(); q.put((r, time.perf_counter() - t))

def timed_limit(f):
    """Run f in a forked process; (None, None) if it exceeds LIMIT seconds."""
    q = mp.Queue(); pr = mp.Process(target=_run, args=(q, f)); pr.start()
    try:
        return q.get(timeout=LIMIT)
    except Exception:
        pr.kill(); return None, None
    finally:
        pr.join()


rows = []
mp.set_start_method("fork")
def factor_bench(name, e):
    e = sp.expand(e)
    got, ta = timed(lambda: A.ask("F\t" + s(e)))
    want, ts = timed_limit(lambda: canon_sympy_factor(e))
    have = canon_argand_factor(got)
    ok = (have == want) if want is not None else None
    rows.append((name, ta, ts, ok, f"{len(have[1])} factor(s)"))

def roots_bench(name, e):
    e = sp.expand(e)
    got, ta = timed(lambda: A.ask("R\t30\t" + s(e)))
    want, ts = timed_limit(lambda: len(set(sp.real_roots(sp.Poly(e, x)))))
    ok = (got.split("|")[0] == str(want)) if want is not None else None
    rows.append((name, ta, ts, ok, f"{got.split('|')[0]} real roots"))

def gb_bench(name, polys, gens, order="grevlex"):
    got, ta = timed(lambda: A.ask(f"G\t{order}\t{','.join(map(str, gens))}\t" + ";".join(s(p) for p in polys)))
    want, ts = timed_limit(lambda: canon_set(list(sp.groebner(polys, *gens, order=order).exprs), gens))
    have = canon_set([sp.sympify(q.replace("^", "**")) for q in got.split(";")], gens)
    ok = (have == want) if want is not None else None
    rows.append((name, ta, ts, ok, f"{len(have)} polys"))


rng = __import__("random").Random(7)
def rp(d, c): return sum(rng.randint(-c, c) * x**i for i in range(d)) + x**d

factor_bench("Swinnerton-Dyer S4 (deg 16, irreducible)", sp.swinnerton_dyer_poly(4, x))
factor_bench("Swinnerton-Dyer S5 (deg 32, irreducible)", sp.swinnerton_dyer_poly(5, x))
factor_bench("x^180 - 1 (18 cyclotomic factors)", x**180 - 1)
factor_bench("two deg-40 factors, 20-digit coefficients", rp(40, 10**20) * rp(40, 10**20))
factor_bench("product of x^4+kx+k^2+1, k=1..6", sp.prod([x**4 + k*x + (k*k + 1) for k in range(1, 7)]))
factor_bench("Chebyshev T_60 - 1 (squares + repeated)", sp.chebyshevt(60, x) - 1)
roots_bench("Wilkinson W20 = (x-1)(x-2)...(x-20)", sp.prod([x - k for k in range(1, 21)]))
roots_bench("Mignotte x^20 - 2(50x-1)^2 (root gap 2.9e-19)", x**20 - 2 * (50*x - 1)**2)
roots_bench("Chebyshev T_50 (50 real roots in [-1,1])", sp.chebyshevt(50, x))
roots_bench("random degree-60 polynomial", rp(60, 1000))

def cyclic(n, g):
    eqs = []
    for k in range(1, n):
        eqs.append(sum(sp.prod([g[(i + j) % n] for j in range(k)]) for i in range(n)))
    eqs.append(sp.prod(g) - 1)
    return eqs
def katsura(n, g):
    u = lambda i: g[abs(i)] if abs(i) < len(g) else 0
    eqs = [sum(u(i) for i in range(-n + 1, n)) - 1]
    for m in range(n - 1):
        eqs.append(sum(u(i) * u(m - i) for i in range(-n + 1, n)) - u(m))
    return [sp.expand(e) for e in eqs]

a, b, c, d, e = sp.symbols("a b c d e")
gb_bench("cyclic-4 (grevlex)", cyclic(4, [a, b, c, d]), [a, b, c, d])
gb_bench("cyclic-5 (grevlex)", cyclic(5, [a, b, c, d, e]), [a, b, c, d, e])
gb_bench("katsura-4 (grevlex)", katsura(4, [a, b, c, d]), [a, b, c, d])
gb_bench("katsura-4 (lex)", katsura(4, [a, b, c, d]), [a, b, c, d], "lex")
gb_bench("katsura-5 (grevlex)", katsura(5, [a, b, c, d, e]), [a, b, c, d, e])

print(f"| {'problem':46} | argand | SymPy 1.14 | agree | result |")
print(f"|{'-'*48}|-------:|-----------:|:-----:|--------|")
for name, ta, ts, ok, info in rows:
    st = f"{ts*1000:8.0f} ms" if ts is not None else f"> {LIMIT} s"
    ag = {True: "yes", False: "NO", None: "n/a"}[ok]
    print(f"| {name:46} | {ta*1000:6.0f} ms | {st:>11} | {ag} | {info} |", flush=True)
