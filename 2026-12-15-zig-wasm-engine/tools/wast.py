#!/usr/bin/env python3
"""Lower WebAssembly spec-test scripts (.wast) into .wasm files + JSON lines
that `tide spec` executes.

Only the *text format* is delegated to an existing tool (wasmtime's wat2wasm,
`pip install wasmtime`); everything about the binary format, validation and
execution is tide's job. `assert_malformed` cases written in the text format
(`module quote`) test a text parser, not an engine, and are recorded as skips.

usage: wast.py OUT_DIR file.wast...
"""
import json
import os
import re
import sys

import wasmtime


WABT_JS = os.environ.get("WABT_JS")  # optional: node script wrapping wabt.js


def wat2wasm(text):
    """Text -> binary. wasmtime's parser refuses some legal-but-confusing
    Unicode (bidi controls in names.wast); fall back to wabt.js for those."""
    try:
        return bytes(wasmtime.wat2wasm(text.encode("utf-8")))
    except Exception:
        if not WABT_JS:
            raise
        import subprocess
        r = subprocess.run(["node", WABT_JS], input=text.encode("utf-8"), capture_output=True)
        if r.returncode != 0 or not r.stdout:
            raise RuntimeError(r.stderr.decode()[:300])
        return r.stdout


# ---------------------------------------------------------------- s-expressions

class Atom:
    __slots__ = ("text", "is_str", "start", "end")

    def __init__(self, text, is_str, start, end):
        self.text, self.is_str, self.start, self.end = text, is_str, start, end

    def __repr__(self):
        return f"Atom({self.text!r})"


class List(list):
    start = 0
    end = 0


def parse_string(src, i):
    """Parse a string literal at src[i] == '"'; return (bytes, end index)."""
    out = bytearray()
    i += 1
    while True:
        c = src[i]
        if c == '"':
            return bytes(out), i + 1
        if c == "\\":
            n = src[i + 1]
            simple = {"n": 10, "t": 9, "r": 13, '"': 34, "'": 39, "\\": 92}
            if n in simple:
                out.append(simple[n])
                i += 2
            elif n == "u":
                j = src.index("}", i)
                out += chr(int(src[i + 3 : j].replace("_", ""), 16)).encode("utf-8")
                i = j + 1
            else:
                out.append(int(src[i + 1 : i + 3], 16))
                i += 3
        else:
            out += c.encode("utf-8")
            i += 1


def parse_sexprs(src):
    stack = [List()]
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if c in " \t\r\n":
            i += 1
        elif src.startswith(";;", i):
            j = src.find("\n", i)
            i = n if j < 0 else j + 1
        elif src.startswith("(;", i):
            depth, i = 1, i + 2
            while depth:
                if src.startswith("(;", i):
                    depth, i = depth + 1, i + 2
                elif src.startswith(";)", i):
                    depth, i = depth - 1, i + 2
                else:
                    i += 1
        elif c == "(":
            lst = List()
            lst.start = i
            stack.append(lst)
            i += 1
        elif c == ")":
            lst = stack.pop()
            lst.end = i + 1
            stack[-1].append(lst)
            i += 1
        elif c == '"':
            b, j = parse_string(src, i)
            stack[-1].append(Atom(b, True, i, j))
            i = j
        else:
            j = i
            while j < n and src[j] not in ' \t\r\n()";':
                j += 1
            stack[-1].append(Atom(src[i:j], False, i, j))
            i = j
    assert len(stack) == 1
    return stack[0]


# ---------------------------------------------------------------- values

def parse_int(text, bits):
    t = text.replace("_", "")
    neg = t.startswith("-")
    if t[0] in "+-":
        t = t[1:]
    v = int(t, 16) if t.startswith("0x") else int(t)
    if neg:
        v = -v
    return v % (1 << bits)


class FloatEval:
    """Evaluates float literals exactly by asking a real Wasm text parser."""

    def __init__(self):
        self.pending = {}

    def key(self, ty, lit):
        k = (ty, lit)
        if k not in self.pending:
            self.pending[k] = None
        return k

    def resolve(self):
        keys = [k for k, v in self.pending.items() if v is None]
        if not keys:
            return
        funcs = []
        for i, (ty, lit) in enumerate(keys):
            it = "i32" if ty == "f32" else "i64"
            funcs.append(f'(func (export "c{i}") (result {it}) ({it}.reinterpret_{ty} ({ty}.const {lit})))')
        store = wasmtime.Store()
        module = wasmtime.Module(store.engine, "(module " + "\n".join(funcs) + ")")
        inst = wasmtime.Instance(store, module, [])
        ex = inst.exports(store)
        for i, k in enumerate(keys):
            v = ex[f"c{i}"](store)
            self.pending[k] = v % (1 << (32 if k[0] == "f32" else 64))


def value(node, floats, expected):
    """Encode a (t.const x) / (ref.* x) node. Returns a string or a FloatEval key."""
    head = node[0].text
    if head in ("i32.const", "i64.const"):
        bits = 32 if head.startswith("i32") else 64
        return f"{head[:3]}:{parse_int(node[1].text, bits)}"
    if head in ("f32.const", "f64.const"):
        ty = head[:3]
        lit = node[1].text
        if lit in ("nan:canonical", "nan:arithmetic"):
            return f"{ty}:{lit}"
        return floats.key(ty, lit)
    if head == "ref.null":
        return ("funcref" if node[1].text == "func" else "externref") + ":null"
    if head == "ref.extern":
        return f"externref:{int(node[1].text)}"
    if head == "ref.func":
        return "funcref:nonnull"
    raise ValueError(f"unsupported value {head}")


def finish(v, floats):
    if isinstance(v, tuple):
        return f"{v[0]}:{floats.pending[v]}"
    return v


# ---------------------------------------------------------------- lowering

class Lowerer:
    def __init__(self, src, out_dir, base):
        self.src, self.out_dir, self.base = src, out_dir, base
        self.count = 0
        self.floats = FloatEval()
        self.cmds = []
        self.notes = {"text_malformed": 0, "wat_failed": 0}

    def line(self, node):
        return self.src.count("\n", 0, node.start) + 1

    def module_bytes(self, node):
        """Return (name, bytes|None, kind) for a (module ...) form."""
        items = list(node[1:])
        name = None
        if items and isinstance(items[0], Atom) and not items[0].is_str and items[0].text.startswith("$"):
            name = items[0].text
            items = items[1:]
        if items and isinstance(items[0], Atom) and not items[0].is_str and items[0].text == "binary":
            return name, b"".join(a.text for a in items[1:]), "binary"
        if items and isinstance(items[0], Atom) and not items[0].is_str and items[0].text == "quote":
            text = b" ".join(a.text for a in items[1:]).decode("utf-8", "replace")
            try:
                return name, wat2wasm("(module " + text + ")"), "quote"
            except Exception:
                return name, None, "quote"
        try:
            return name, wat2wasm(self.src[node.start : node.end]), "text"
        except Exception:
            return name, None, "text"

    def write(self, data):
        fn = f"{self.base}.{self.count}.wasm"
        self.count += 1
        with open(os.path.join(self.out_dir, fn), "wb") as f:
            f.write(data)
        return fn

    def action(self, node):
        kind = node[0].text
        items = list(node[1:])
        mod = None
        if isinstance(items[0], Atom) and not items[0].is_str:
            mod = items[0].text
            items = items[1:]
        field = items[0].text.decode("utf-8")
        args = [value(a, self.floats, False) for a in items[1:]]
        return {"kind": kind, "module": mod, "field": field, "args": args}

    def emit(self, d):
        self.cmds.append(d)

    def lower(self):
        for form in parse_sexprs(self.src):
            head = form[0].text
            ln = self.line(form)
            if head == "module":
                name, data, kind = self.module_bytes(form)
                if data is None:
                    raise RuntimeError(f"{self.base}:{ln}: wat2wasm failed on a valid module")
                self.emit({"line": ln, "cmd": "module", "name": name, "file": self.write(data)})
            elif head == "register":
                as_ = form[1].text.decode("utf-8")
                name = form[2].text if len(form) > 2 else None
                self.emit({"line": ln, "cmd": "register", "as": as_, "name": name})
            elif head in ("invoke", "get"):
                self.emit({"line": ln, "cmd": "action", "action": self.action(form)})
            elif head == "assert_return":
                act = self.action(form[1])
                exp = [value(v, self.floats, True) for v in form[2:]]
                self.emit({"line": ln, "cmd": "assert_return", "action": act, "expected": exp})
            elif head in ("assert_trap", "assert_exhaustion"):
                text = form[2].text.decode("utf-8")
                if form[1][0].text == "module":
                    _, data, _ = self.module_bytes(form[1])
                    self.emit({"line": ln, "cmd": head, "file": self.write(data), "text": text})
                else:
                    self.emit({"line": ln, "cmd": head, "action": self.action(form[1]), "text": text})
            elif head in ("assert_malformed", "assert_invalid", "assert_unlinkable", "assert_uninstantiable"):
                text = form[2].text.decode("utf-8")
                _, data, kind = self.module_bytes(form[1])
                if head == "assert_malformed" and kind != "binary":
                    # text-format syntax errors: not an engine concern
                    self.notes["text_malformed"] += 1
                    self.emit({"line": ln, "cmd": "skip", "text": "text-format malformed"})
                    continue
                if data is None:
                    self.notes["wat_failed"] += 1
                    self.emit({"line": ln, "cmd": "skip", "text": "wat2wasm rejected"})
                    continue
                self.emit({"line": ln, "cmd": head, "file": self.write(data), "text": text})
            elif head in ("func", "memory", "table", "global", "type", "import", "export", "start", "elem", "data"):
                # a script that is just module fields: the whole file is one module
                self.emit({"line": ln, "cmd": "module", "name": None, "file": self.write(wat2wasm(self.src))})
                break
            else:
                raise RuntimeError(f"{self.base}:{ln}: unknown command {head}")

        self.floats.resolve()
        for c in self.cmds:
            if "action" in c:
                c["action"]["args"] = [finish(a, self.floats) for a in c["action"]["args"]]
            if "expected" in c:
                c["expected"] = [finish(a, self.floats) for a in c["expected"]]
        return self.cmds


def main():
    out_root = sys.argv[1]
    for path in sys.argv[2:]:
        base = os.path.splitext(os.path.basename(path))[0]
        out_dir = os.path.join(out_root, base)
        os.makedirs(out_dir, exist_ok=True)
        with open(path, encoding="utf-8") as f:
            src = f.read()
        low = Lowerer(src, out_dir, base)
        cmds = low.lower()
        with open(os.path.join(out_dir, base + ".jsonl"), "w", encoding="utf-8") as f:
            for c in cmds:
                f.write(json.dumps(c, ensure_ascii=False) + "\n")
        print(f"{base}: {len(cmds)} commands, {low.count} modules, notes {low.notes}")


if __name__ == "__main__":
    main()
