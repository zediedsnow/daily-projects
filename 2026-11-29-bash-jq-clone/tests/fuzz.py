#!/usr/bin/env python3
"""Generate random jq programs + inputs for differential testing against jq.

usage: tests/fuzz.py SEED COUNT > cases.txt      then: tests/compat.sh cases.txt
Programs are drawn from a grammar covering paths, generators, reductions,
assignment, destructuring, string interpolation, formats, try/catch,
label/break, user-defined functions and ~70 builtins.
"""
import json, random, sys

seed, count = int(sys.argv[1]), int(sys.argv[2])
rnd = random.Random(seed)
FLOATS = '--floats' in sys.argv
KEYS = ["a", "b", "c", "k", "é", "a b"]
STRS = ["", "a", "abc", "a,b", "x y", "Hé", "😀!", "1", "-2", "ab ab", "a\"q", "t\tn\n"]

def jval(d=0):
    r = rnd.random()
    if d > 2 or r < 0.35:
        c = rnd.randrange(7)
        if c == 0: return None
        if c == 1: return rnd.choice([True, False])
        if c in (2, 3):
            if FLOATS and rnd.random() < 0.3:
                return rnd.choice([0.5, 1.5, -2.25, 0.1, 3.0, 1e-7, 2.5e10, 0.3])
            return rnd.randint(-12, 12)
        return rnd.choice(STRS)
    if r < 0.7:
        return [jval(d + 1) for _ in range(rnd.randrange(5))]
    return {rnd.choice(KEYS): jval(d + 1) for _ in range(rnd.randrange(4))}

def lit():
    v = jval(2)
    return json.dumps(v, ensure_ascii=False)

def key():
    k = rnd.choice(KEYS)
    return "." + k if k.isalpha() and k.isascii() else "." + json.dumps(k, ensure_ascii=False)

ZERO = ["length", "keys", "type", "tostring", "tojson", "sort", "unique", "add", "reverse",
        "min", "max", "to_entries", "flatten", "any", "all", "not", "ascii_downcase", "explode",
        "@base64", "@text", "@json", "@html", "@uri", "@sh", "@csv", "@tsv", "tostream", "paths",
        "[paths]", "keys_unsorted", "utf8bytelength", "abs", "floor", "values", "scalars",
        "iterables", "arrays", "objects", "strings", "numbers", "booleans", "nulls",
        "transpose", "first", "last", "isempty(.[]?)", "[..]", "[leaf]" ]

def f(d=0):
    if d > 3:
        return rnd.choice([".", key(), ".[0]", ".[]?", lit(), "$x", "length", "type"])
    c = rnd.randrange(46)
    s = lambda: f(d + 1)
    if c == 0: return "."
    if c == 1: return key()
    if c == 2: return f"{s()}{key()}"
    if c == 3: return f"{s()}[{rnd.randint(-3, 3)}]"
    if c == 4: return f"{s()}[]?"
    if c == 5: return lit()
    if c == 6: return f"({s()} | {s()})"
    if c == 7: return f"({s()}, {s()})"
    if c == 8: return f"({s()} {rnd.choice(['+', '-', '*', '%'])} {s()})"
    if c == 9: return f"({s()} {rnd.choice(['==', '!=', '<', '<=', '>', '>='])} {s()})"
    if c == 10: return f"({s()} {rnd.choice(['and', 'or'])} {s()})"
    if c == 11: return f"[{s()}]"
    if c == 12: return "{" + ", ".join(rnd.choice([f"a: {s()}", f"({s()}|tostring): {s()}", "b", '"x y": 1', f'"k\\({s()})": 2']) for _ in range(rnd.randrange(1, 3))) + "}"
    if c == 13: return f"if {s()} then {s()} else {s()} end"
    if c == 14: return f"try {s()} catch ."
    if c == 15: return f"({s()} // {s()})"
    if c == 16: return f"reduce (.[]?, {s()}) as $x (0; . + ($x|length))"
    if c == 17: return f"[foreach (.[]?) as $x (first({s()}); [$x, .]; length)]"
    if c == 18: return f"select({s()})"
    if c == 19: return f"map({s()})" if rnd.random() < 0.5 else f"[.[]? | {s()}]"
    if c == 20: return rnd.choice(ZERO).replace("[leaf]", "[paths(scalars)]")
    if c == 21: return f"({s()} as $x | {s()})"
    if c == 22: return f'"<\\({s()})>"'
    if c == 23: return f"[limit({rnd.randint(-1, 3)}; {s()})]"
    if c == 24: return f"first({s()})"
    if c == 25: return f"[range({rnd.randint(-2, 5)})]" if rnd.random() < .5 else f"[range({rnd.randint(-3,3)}; {rnd.randint(-3,6)}; {rnd.choice([1,2,-1,3])})]"
    if c == 26: return f"({key()} |= {s()})"
    if c == 27: return f"({key()} = {s()})"
    if c == 28: return f"(.[]? {rnd.choice(['+=', '-=', '*=', '//='])} {s()})"
    if c == 29: return f"del({rnd.choice([key(), '.[0]', '.[]?', '.[1:]', '..|select(type==\"number\")'])})"
    if c == 30: return f"(to_entries? | map({s()}))"
    if c == 31: return f"with_entries(.value |= {s()})"
    if c == 32: return f"{rnd.choice(['sort_by', 'group_by', 'unique_by', 'min_by', 'max_by'])}({s()})"
    if c == 33: return f"{rnd.choice(['has', 'contains', 'inside', 'indices', 'index', 'rindex', 'startswith', 'endswith', 'ltrimstr', 'rtrimstr', 'split', 'join', 'test', 'in', 'getpath', 'flatten', 'IN'])}({s()})"
    if c == 34: return f"setpath([{lit()}]; {s()})" if rnd.random() < .3 else f'setpath(["a", {rnd.randint(-1,2)}]; {s()})'
    if c == 35: return f"[path({rnd.choice(['..', '.[]?', key(), '.[0]', 'first(.[]?)', 'select(.)', '.[1:]', 'getpath([\"a\",\"b\"])'])})]"
    if c == 36: return f"(label $out | {s()} | ., break $out)"
    if c == 37: return f"(def g(h): h | {s()}; g({s()}))" if rnd.random() < .5 else f"(def g($v): $v + {s()}; g({s()}))"
    if c == 38: return f"(. as [$a, $b] | [$b, $a])" if rnd.random() < .5 else f"(. as {{a: $a, $b}} | [$a, $b, {s()}])"
    if c == 39: return f"(try error({s()}) catch .)"
    if c == 40: return f".[{rnd.choice(['1:', ':2', '-2:', '1:3', ':-1'])}]"
    if c == 41: return f"([{s()}] | {rnd.choice(['sort', 'unique', 'length', 'add', 'min', 'max', 'reverse', 'tojson', 'combinations? | first', 'group_by(type)'])})"
    if c == 42: return f"(tojson | fromjson)"
    if c == 43: return f"walk(if type == \"number\" then . + 1 else . end)"
    if c == 44: return f"({s()} | {rnd.choice(['implode?', 'ascii_upcase?', '@base64d?', 'tonumber?', 'splits(\"a\")?', 'getpath([\"a\"])?', 'to_entries?', 'from_entries?', 'pick(.a)?', 'any(. == 1)', 'all(type == \"number\")?', 'INDEX(.a)?', 'isempty(empty)', 'limit(1; .[]?)', 'until(. > 5; . + 3)?', '[while(length > 0; .[1:])]?'])})"
    return f"[.[]?] | {rnd.choice(['length', 'add', 'sort', 'map(type)', 'tostream', 'del(.[0])', 'to_entries', '.[2:]', 'transpose?', 'flatten(1)'])}"

for _ in range(count):
    prog = f()
    if rnd.random() < 0.3:
        prog = "1 as $x | " + prog
    else:
        prog = '"x" as $x | ' + prog
    print(json.dumps(jval(), ensure_ascii=False) + "\t" + prog)
