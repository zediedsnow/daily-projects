#!/usr/bin/env python3
"""Differential fuzzing: tide vs wasmtime on random wasm-smith modules.

  exec mode     : valid 2.0 modules (NaNs canonicalised, loops fuel-limited);
                  every export is called and results, traps, globals, memory
                  and tables are compared.
  validate mode : modules with deliberately invalid function bodies; tide's
                  accept/reject verdict is compared with wasmtime's validator.
  mutate mode   : valid modules with 1-4 random bytes overwritten; same
                  accept/reject comparison (exercises the binary decoder).

usage: fuzz.py exec|validate|mutate COUNT [SEED]
needs: wasm-tools (cargo install wasm-tools), pip install wasmtime
"""
import os
import random
import struct
import subprocess
import sys
import tempfile

import wasmtime

HERE = os.path.dirname(os.path.abspath(__file__))
TIDE = os.environ.get("TIDE", os.path.join(HERE, "..", "zig-out", "bin", "tide"))

FEATURES = [
    "--simd-enabled", "false", "--relaxed-simd-enabled", "false", "--threads-enabled", "false",
    "--exceptions-enabled", "false", "--gc-enabled", "false", "--tail-call-enabled", "false",
    "--memory64-enabled", "false", "--custom-page-sizes-enabled", "false",
    "--wide-arithmetic-enabled", "false", "--extended-const-enabled", "false",
    "--shared-everything-threads-enabled", "false", "--custom-descriptors-enabled", "false",
    "--max-memories", "1", "--max-imports", "0", "--export-everything", "true",
    "--bulk-memory-enabled", "true", "--reference-types-enabled", "true",
    "--multi-value-enabled", "true", "--saturating-float-to-int-enabled", "true",
    "--sign-extension-ops-enabled", "true", "--max-memory32-bytes", "1048576",
    "--max-table-elements", "1000", "--memory-max-size-required", "true",
    "--table-max-size-required", "true",
]

TRAPS = {
    "MEMORY_OUT_OF_BOUNDS": "out of bounds memory access",
    "HEAP_MISALIGNED": "misaligned",
    "TABLE_OUT_OF_BOUNDS": "out of bounds table access",
    "INDIRECT_CALL_TO_NULL": "uninitialized element",
    "BAD_SIGNATURE": "indirect call type mismatch",
    "INTEGER_OVERFLOW": "integer overflow",
    "INTEGER_DIVISION_BY_ZERO": "integer divide by zero",
    "BAD_CONVERSION_TO_INTEGER": "invalid conversion to integer",
    "UNREACHABLE": "unreachable",
    "STACK_OVERFLOW": "exhausted",
}


def engine():
    cfg = wasmtime.Config()
    for attr in ("wasm_simd", "wasm_relaxed_simd", "wasm_threads", "wasm_multi_memory",
                 "wasm_memory64", "wasm_tail_call", "wasm_gc", "wasm_function_references",
                 "wasm_exceptions", "wasm_wide_arithmetic", "wasm_custom_page_sizes"):
        try:
            setattr(cfg, attr, False)
        except Exception:
            pass
    return wasmtime.Engine(cfg)


ENGINE = engine()


def arg_for(t, j):
    k = j + 1
    if t == "i32":
        v = (k * 0x9E3779B1) & 0xFFFFFFFF
        return v - (1 << 32) if v >= 1 << 31 else v
    if t == "i64":
        v = (k * 0x9E3779B97F4A7C15) & 0xFFFFFFFFFFFFFFFF
        return v - (1 << 64) if v >= 1 << 63 else v
    if t == "f32":
        return k * 1.5
    if t == "f64":
        return k * -2.25
    return None


def fmt(t, v):
    if t == "i32":
        return f"i32:{v & 0xFFFFFFFF}"
    if t == "i64":
        return f"i64:{v & 0xFFFFFFFFFFFFFFFF}"
    if t in ("f32", "f64"):
        if v != v:
            return f"{t}:nan"
        if t == "f32":
            return f"f32:{struct.unpack('<I', struct.pack('<f', v))[0]}"
        return f"f64:{struct.unpack('<Q', struct.pack('<d', v))[0]}"
    return "ref:null" if is_null(v) else "ref:nonnull"


def is_null(v):
    if v is None:
        return True
    if isinstance(v, wasmtime.Val):
        return v.value is None
    return False


def trap_text(e):
    code = getattr(e, "trap_code", None)
    name = getattr(code, "name", None) if code is not None else None
    if name in TRAPS:
        return TRAPS[name]
    msg = str(e)
    for k, v in (("out of bounds memory", "out of bounds memory access"),
                 ("out of bounds table", "out of bounds table access"), ("stack overflow", "exhausted"),
                 ("call stack exhausted", "exhausted")):
        if k in msg:
            return v
    return "other: " + msg.splitlines()[0][:80]


def fnv(data):
    h = 0xCBF29CE484222325
    for b in data:
        h ^= b
        h = (h * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return h


def reference(path, name, validate_only=False):
    out = [f"== {name}"]
    data = open(path, "rb").read()
    try:
        wasmtime.Module.validate(ENGINE, data)
    except Exception:
        out.append("validate: invalid")
        return out
    out.append("validate: ok")
    if validate_only:
        return out
    store = wasmtime.Store(ENGINE)
    module = wasmtime.Module(ENGINE, data)
    if module.imports:
        out.append("inst: has-imports")
        return out
    try:
        inst = wasmtime.Instance(store, module, [])
    except wasmtime.Trap as e:
        t = trap_text(e)
        out.append("exhausted" if t == "exhausted" else f"inst: trap {t}")
        return out
    out.append("inst: ok")
    ex = inst.exports(store)
    for et in module.exports:
        hx = et.name.encode("utf-8").hex()
        if not isinstance(et.type, wasmtime.FuncType):
            continue
        f = ex[et.name]
        ft = f.type(store)
        params = [str(p) for p in ft.params]
        results = [str(r) for r in ft.results]
        args = [arg_for(t, j) for j, t in enumerate(params)]
        try:
            r = f(store, *args)
        except wasmtime.Trap as e:
            t = trap_text(e)
            if t == "exhausted":
                out.append(f"call {hx}:")
                out.append("exhausted")
                return out
            out.append(f"call {hx}: trap {t}")
            continue
        vals = [] if not results else ([r] if len(results) == 1 else list(r))
        out.append(f"call {hx}:" + "".join(" " + fmt(t, v) for t, v in zip(results, vals)))
    for et in module.exports:
        x = ex[et.name]
        hx = et.name.encode("utf-8").hex()
        if isinstance(et.type, wasmtime.GlobalType):
            out.append(f"global {hx}: " + fmt(str(et.type.content), x.value(store)))
        elif isinstance(et.type, wasmtime.MemoryType):
            n = x.data_len(store)
            buf = bytes(x.read(store, 0, n)) if n else b""
            out.append(f"memory {hx}: pages={x.size(store)} fnv={fnv(buf):x}")
        elif isinstance(et.type, wasmtime.TableType):
            size = x.size(store)
            nonnull = sum(1 for i in range(size) if not is_null(x.get(store, i)))
            out.append(f"table {hx}: size={size} nonnull={nonnull}")
    return out


def tide_reports(paths, validate_only=False):
    r = subprocess.run([TIDE, "fuzz", *(["--validate-only"] if validate_only else []), *paths], capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(f"tide crashed: {r.stderr[-2000:]}")
    reports, cur = {}, None
    for line in r.stdout.splitlines():
        if line.startswith("== "):
            cur = line[3:]
            reports[cur] = [line]
        else:
            reports[cur].append(line)
    return reports


def cut_at_exhaustion(lines):
    # stack depth limits differ between engines, so stop comparing there
    if "exhausted" in lines:
        return lines[: lines.index("exhausted") - 1], True
    return lines, False


def main():
    mode, count = sys.argv[1], int(sys.argv[2])
    seed = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    rng = random.Random(seed)
    extra = [] if mode == "mutate" else ["--allow-invalid-funcs", "true"] if mode == "validate" else [
        "--ensure-termination", "--canonicalize-nans", "true"]
    stats = {"modules": 0, "calls": 0, "traps": 0, "invalid": 0, "exhausted": 0, "inst_trap": 0, "mismatch": 0}
    tmp = tempfile.mkdtemp(prefix="tidefuzz")
    batch = 200
    for start in range(0, count, batch):
        paths, names = [], []
        for i in range(start, min(count, start + batch)):
            raw = bytes(rng.getrandbits(8) for _ in range(rng.choice([256, 1024, 4096, 16384])))
            opts = FEATURES + extra + ["--min-uleb-size", str(rng.choice([0, 0, 0, 2, 5]))]
            if mode == "exec" and rng.random() < 0.5:
                opts += ["--disallow-traps", "true"]  # guards around every trapping op
                opts += ["--min-funcs", "4"]
            r = subprocess.run(["wasm-tools", "smith", *opts], input=raw, capture_output=True)
            if r.returncode != 0:
                continue
            data = r.stdout
            if mode == "mutate" and len(data) > 9:
                data = bytearray(data)
                for _ in range(rng.randint(1, 4)):
                    data[rng.randrange(8, len(data))] = rng.getrandbits(8) if rng.random() < 0.7 else rng.choice([0, 0x80, 0xff, 0x7f, 0x0b, 0x40])
                data = bytes(data)
            name = f"m{i}.wasm"
            p = os.path.join(tmp, name)
            open(p, "wb").write(data)
            paths.append(p)
            names.append(name)
        ours = tide_reports(paths, mode in ("validate", "mutate"))
        for p, name in zip(paths, names):
            theirs = reference(p, name, mode in ("validate", "mutate"))
            a, ea = cut_at_exhaustion(ours[name])
            b, eb = cut_at_exhaustion(theirs)
            stats["modules"] += 1
            if ea or eb:
                stats["exhausted"] += 1
                n = min(len(a), len(b))
                a, b = a[:n], b[:n]
            if mode in ("validate", "mutate"):
                a, b = a[:2], b[:2]
            if a != b:
                stats["mismatch"] += 1
                keep = os.path.join(HERE, "..", "fuzz-failures")
                os.makedirs(keep, exist_ok=True)
                open(os.path.join(keep, name), "wb").write(open(p, "rb").read())
                print(f"MISMATCH {name} (seed {seed})")
                for x, y in zip(a + [""] * len(b), b + [""] * len(a)):
                    if x != y:
                        print(f"  tide:     {x}\n  wasmtime: {y}")
                        break
            stats["invalid"] += "validate: invalid" in theirs
            stats["inst_trap"] += any(l.startswith("inst: trap") for l in theirs)
            stats["calls"] += sum(1 for l in a if l.startswith("call "))
            stats["traps"] += sum(1 for l in a if l.startswith("call ") and " trap " in l)
        for p in paths:
            os.remove(p)
        print(f"[{min(count, start + batch)}/{count}] {stats}", flush=True)
    print("FINAL", stats)
    sys.exit(1 if stats["mismatch"] else 0)


if __name__ == "__main__":
    main()
