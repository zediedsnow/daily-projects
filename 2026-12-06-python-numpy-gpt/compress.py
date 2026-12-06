"""Lossless compression with the trained transformer + an arithmetic coder.

The model predicts a probability for every possible next token; an
arithmetic coder spends about -log2(p) bits on the token that actually
occurs.  The decoder runs the very same model, so it can rebuild the same
probability tables and invert the coding.  The better the model predicts
Python, the smaller the file.

    python3 compress.py c  in.py  out.qz
    python3 compress.py d  out.qz back.py
    python3 compress.py bench FILE...      # vs gzip / bzip2 / xz, with round-trip check
"""
import bz2
import gzip
import lzma
import os
import struct
import sys
import time

import numpy as np

from quill import model as M
from quill.bpe import Tokenizer

BITS = 32
FULL = (1 << BITS) - 1
HALF = 1 << (BITS - 1)
QUARTER = 1 << (BITS - 2)
FREQ_TOTAL = 1 << 16
MAGIC = b"QZ1"


class Predictor:
    """Deterministic next-token frequency tables from the model (KV cached,
    with the same sliding-window rebuild on both encoder and decoder)."""

    def __init__(self, p, cfg):
        self.p, self.cfg = p, cfg
        self.hist: list[int] = []
        self.kv = M.KVCache(p, cfg)
        self.logits = self.kv.step(cfg.vocab_size - 1)  # start from <|endoftext|>

    def table(self):
        z = self.logits.astype(np.float64)
        z = np.exp(z - z.max())
        z /= z.sum()
        V = len(z)
        f = np.floor(z * (FREQ_TOTAL - V)).astype(np.int64) + 1  # every token gets >= 1
        cum = np.zeros(V + 1, np.int64)
        np.cumsum(f, out=cum[1:])
        return cum

    def push(self, tok):
        self.hist.append(tok)
        if self.kv.t >= self.cfg.ctx:
            keep = self.hist[-(self.cfg.ctx // 2):]
            self.kv = M.KVCache(self.p, self.cfg)
            for t in keep[:-1]:
                self.kv.step(t)
            self.logits = self.kv.step(keep[-1])
        else:
            self.logits = self.kv.step(tok)


class Encoder:
    def __init__(self):
        self.low, self.high, self.pending = 0, FULL, 0
        self.bits: list[int] = []

    def _emit(self, b):
        self.bits.append(b)
        self.bits.extend([1 - b] * self.pending)
        self.pending = 0

    def encode(self, lo, hi, total):
        r = self.high - self.low + 1
        self.high = self.low + r * hi // total - 1
        self.low = self.low + r * lo // total
        while True:
            if self.high < HALF:
                self._emit(0)
            elif self.low >= HALF:
                self._emit(1)
                self.low -= HALF
                self.high -= HALF
            elif self.low >= QUARTER and self.high < 3 * QUARTER:
                self.pending += 1
                self.low -= QUARTER
                self.high -= QUARTER
            else:
                break
            self.low = 2 * self.low
            self.high = 2 * self.high + 1

    def finish(self) -> bytes:
        self.pending += 1
        self._emit(0 if self.low < QUARTER else 1)
        bits = self.bits + [0] * (-len(self.bits) % 8)
        return np.packbits(np.array(bits, np.uint8)).tobytes()


class Decoder:
    def __init__(self, data: bytes):
        self.bits = np.unpackbits(np.frombuffer(data, np.uint8)).tolist()
        self.pos = 0
        self.low, self.high, self.value = 0, FULL, 0
        for _ in range(BITS):
            self.value = (self.value << 1) | self._bit()

    def _bit(self):
        b = self.bits[self.pos] if self.pos < len(self.bits) else 0
        self.pos += 1
        return b

    def decode(self, cum):
        total = int(cum[-1])
        r = self.high - self.low + 1
        scaled = ((self.value - self.low + 1) * total - 1) // r
        s = int(np.searchsorted(cum, scaled, side="right")) - 1
        lo, hi = int(cum[s]), int(cum[s + 1])
        self.high = self.low + r * hi // total - 1
        self.low = self.low + r * lo // total
        while True:
            if self.high < HALF:
                pass
            elif self.low >= HALF:
                self.low -= HALF
                self.high -= HALF
                self.value -= HALF
            elif self.low >= QUARTER and self.high < 3 * QUARTER:
                self.low -= QUARTER
                self.high -= QUARTER
                self.value -= QUARTER
            else:
                break
            self.low = 2 * self.low
            self.high = 2 * self.high + 1
            self.value = (self.value << 1) | self._bit()
        return s


def load(out="out"):
    p, cfg = M.load(os.path.join(out, "model.npz"))
    return Tokenizer.load(os.path.join(out, "tokenizer.json")), p, cfg


def compress(data: bytes, tok, p, cfg) -> bytes:
    text = data.decode("utf-8")  # input must be UTF-8 text
    ids = tok.encode(text)
    assert tok.decode_bytes(ids) == data
    pred, enc = Predictor(p, cfg), Encoder()
    for t in ids:
        cum = pred.table()
        enc.encode(int(cum[t]), int(cum[t + 1]), int(cum[-1]))
        pred.push(t)
    return MAGIC + struct.pack("<I", len(ids)) + enc.finish()


def decompress(blob: bytes, tok, p, cfg) -> bytes:
    assert blob[:3] == MAGIC, "not a quill-compressed file"
    (n,) = struct.unpack("<I", blob[3:7])
    pred, dec = Predictor(p, cfg), Decoder(blob[7:])
    ids = []
    for _ in range(n):
        t = dec.decode(pred.table())
        ids.append(t)
        pred.push(t)
    return tok.decode_bytes(ids)


def bench(files):
    tok, p, cfg = load()
    rows, tot = [], np.zeros(5)
    for f in files:
        data = open(f, "rb").read()
        t0 = time.time()
        qz = compress(data, tok, p, cfg)
        t1 = time.time()
        back = decompress(qz, tok, p, cfg)
        t2 = time.time()
        ok = back == data
        sizes = [len(data), len(gzip.compress(data, 9)), len(bz2.compress(data, 9)),
                 len(lzma.compress(data, preset=9 | lzma.PRESET_EXTREME)), len(qz)]
        tot += sizes
        rows.append((os.path.basename(f), *sizes, ok, t1 - t0, t2 - t1))
        print(f"{os.path.basename(f):24s} {sizes[0]:8d}  gzip {sizes[1]:7d}  bzip2 {sizes[2]:7d}  "
              f"xz {sizes[3]:7d}  quill {sizes[4]:7d}  round-trip {'OK' if ok else 'FAIL'}  "
              f"({t1 - t0:.1f}s / {t2 - t1:.1f}s)", flush=True)
    print(f"{'TOTAL':24s} {int(tot[0]):8d}  " + "  ".join(
        f"{n} {int(s):7d} ({8 * s / tot[0]:.2f} bpc)"
        for n, s in zip(["gzip", "bzip2", "xz", "quill"], tot[1:])))
    return all(r[6] for r in rows)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd in ("c", "d"):
        tok, p, cfg = load()
        src = open(sys.argv[2], "rb").read()
        out = compress(src, tok, p, cfg) if cmd == "c" else decompress(src, tok, p, cfg)
        open(sys.argv[3], "wb").write(out)
        print(f"{len(src)} -> {len(out)} bytes")
    elif cmd == "bench":
        sys.exit(0 if bench(sys.argv[2:]) else 1)
    else:
        print(__doc__)
