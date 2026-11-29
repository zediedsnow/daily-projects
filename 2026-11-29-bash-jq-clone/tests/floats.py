#!/usr/bin/env python3
"""Random IEEE-754 cases: literals spanning subnormal..huge, mixed with + - * / sqrt.
usage: tests/floats.py SEED COUNT > cases.txt ; tests/compat.sh cases.txt"""
import random, struct, sys
rnd = random.Random(int(sys.argv[1]))
def num():
    c = rnd.randrange(6)
    if c == 0: return repr(rnd.randint(-10**6, 10**6))
    if c == 1: return repr(round(rnd.uniform(-1000, 1000), rnd.randrange(1, 8)))
    if c == 2:   # any finite double, from random bits
        while True:
            x = struct.unpack('<d', struct.pack('<Q', rnd.getrandbits(64)))[0]
            if x == x and abs(x) != float('inf'): return repr(x)
    if c == 3: return f"{rnd.randint(1, 99999)}e{rnd.randint(-330, 310)}"
    if c == 4: return rnd.choice(["0.1", "0.2", "0.3", "1e-7", "3.14159", "2.5", "1e15", "9007199254740993", "5e-324"])
    return f"{rnd.randint(1,999)}.{rnd.randint(0,999):03d}e{rnd.randint(-20,20)}"
for _ in range(int(sys.argv[2])):
    a, b = num(), num()
    op = rnd.choice(["+", "-", "*", "/", "/", "*"])
    e = f"({a}) {op} ({b})"
    if rnd.random() < 0.15: e = f"({a}) | fabs | sqrt"
    if rnd.random() < 0.1: e = f"[({a}) {op} ({b}), ({b}) {op} ({a})] | sort | tojson"
    print(f"try ({e}) catch \"err\"")
