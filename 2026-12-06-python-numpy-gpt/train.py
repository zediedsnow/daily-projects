"""Train quill on the Python standard library's own source code.

    python3 train.py                      # default: ~2.5M params, 20 minutes
    python3 train.py --minutes 2          # quick run
    python3 train.py --corpus DIR         # any folder of .py files

Writes out/tokenizer.json, out/model.npz and out/log.csv.
"""
import argparse
import glob
import math
import os
import sysconfig
import time

import numpy as np

from quill import model as M
from quill.bpe import Tokenizer


def load_corpus(root):
    files = sorted(glob.glob(os.path.join(root, "*.py")))
    texts = []
    for f in files:
        with open(f, encoding="utf-8", errors="replace") as fh:
            texts.append(fh.read())
    # hold out every 10th file (whole files, so validation code is unseen)
    train = [t for i, t in enumerate(texts) if i % 10 != 7]
    val = [t for i, t in enumerate(texts) if i % 10 == 7]
    return train, val


def batches(data, B, T, rng):
    ix = rng.integers(0, len(data) - T - 1, B)
    x = np.stack([data[i:i + T] for i in ix])
    y = np.stack([data[i + 1:i + T + 1] for i in ix])
    return x, y


def evaluate(p, cfg, data, B, T, n=40, seed=123):
    rng = np.random.default_rng(seed)
    return float(np.mean([M.forward(p, cfg, *batches(data, B, T, rng))[1] for _ in range(n)]))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--corpus", default=sysconfig.get_paths()["stdlib"])
    ap.add_argument("--out", default="out")
    ap.add_argument("--vocab", type=int, default=2048)
    ap.add_argument("--ctx", type=int, default=128)
    ap.add_argument("--d", type=int, default=192)
    ap.add_argument("--layers", type=int, default=4)
    ap.add_argument("--heads", type=int, default=6)
    ap.add_argument("--batch", type=int, default=16)
    ap.add_argument("--lr", type=float, default=2e-3)
    ap.add_argument("--minutes", type=float, default=20.0)
    ap.add_argument("--seed", type=int, default=0)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)

    train_txt, val_txt = load_corpus(a.corpus)
    print(f"corpus: {len(train_txt)} train files, {len(val_txt)} held-out files, "
          f"{sum(map(len, train_txt)) / 1e6:.2f}M chars")
    t0 = time.time()
    tok_path = os.path.join(a.out, "tokenizer.json")
    if os.path.exists(tok_path):
        tok = Tokenizer.load(tok_path)
    else:
        tok = Tokenizer.train(train_txt, a.vocab)
        tok.save(tok_path)
    train = np.array(tok.encode_docs(train_txt), dtype=np.int32)
    val = np.array(tok.encode_docs(val_txt), dtype=np.int32)
    print(f"tokenizer: vocab {tok.vocab_size}, {len(train):,} train / {len(val):,} val tokens "
          f"({sum(map(len, train_txt)) / len(train):.2f} chars/token) in {time.time() - t0:.1f}s")

    cfg = M.Config(vocab_size=tok.vocab_size, ctx=a.ctx, d_model=a.d,
                   n_head=a.heads, n_layer=a.layers)
    p = M.init_params(cfg, seed=a.seed)
    print(f"model: {M.num_params(p):,} parameters, {cfg}")
    opt = M.AdamW(p, lr=a.lr, weight_decay=0.1)
    rng = np.random.default_rng(a.seed)

    budget = a.minutes * 60
    warmup = 100
    log = open(os.path.join(a.out, "log.csv"), "w")
    log.write("step,seconds,tokens,train_loss,val_loss,lr\n")
    start = time.time()
    step, tokens, ema = 0, 0, None
    best_val = float("inf")
    while True:
        elapsed = time.time() - start
        frac = min(elapsed / budget, 1.0)
        # linear warmup, then cosine decay driven by *wall-clock* progress
        lr = a.lr * min(1.0, (step + 1) / warmup) * (0.1 + 0.9 * 0.5 * (1 + math.cos(math.pi * frac)))
        x, y = batches(train, a.batch, a.ctx, rng)
        _, loss, cache = M.forward(p, cfg, x, y)
        grads = M.backward(p, cfg, cache)
        gnorm = M.clip_grads(grads, 1.0)
        opt.step(p, grads, lr=lr)
        step += 1
        tokens += x.size
        ema = loss if ema is None else 0.98 * ema + 0.02 * loss
        done = elapsed >= budget
        if step % 100 == 0 or done:
            vl = evaluate(p, cfg, val, a.batch, a.ctx, n=10 if not done else 60)
            log.write(f"{step},{elapsed:.1f},{tokens},{ema:.4f},{vl:.4f},{lr:.6f}\n")
            log.flush()
            print(f"step {step:5d} | {elapsed / 60:5.1f} min | {tokens / elapsed:6.0f} tok/s | "
                  f"train {ema:.3f} | val {vl:.3f} | lr {lr:.2e} | |g| {gnorm:.2f}")
            if vl < best_val:
                best_val = vl
                M.save(os.path.join(a.out, "model.npz"), p, cfg)
        if done:
            break
    print(f"done: {step} steps, {tokens / 1e6:.1f}M tokens, best val loss {best_val:.3f} "
          f"(= {best_val / math.log(2) * len(val) / sum(map(len, val_txt)):.3f} bits/char)")


if __name__ == "__main__":
    main()
