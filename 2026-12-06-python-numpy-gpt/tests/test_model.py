"""Checks the hand-written backward pass three independent ways.

1. PyTorch: an independent GPT written with torch.nn.functional ops is
   loaded with the same weights; loss, logits and *every* parameter gradient
   must agree in float64.
2. Finite differences: central differences on randomly chosen entries of
   every parameter tensor.
3. KV cache: incremental decoding must reproduce full-sequence logits.

Run:  python3 -m tests.test_model      (from the project folder)
"""
import math
import sys
import time

import numpy as np

from quill import model as M

try:
    import torch
    import torch.nn.functional as F
except ImportError:  # the finite-difference and KV-cache checks still run
    torch = None


def torch_reference(p, cfg, idx, tgt):
    T = idx.shape[1]
    tp = {k: torch.tensor(v, dtype=torch.float64, requires_grad=True) for k, v in p.items()}
    ix = torch.tensor(idx)
    x = tp["wte"][ix] + tp["wpe"][:T]
    C, H = cfg.d_model, cfg.n_head
    for l in range(cfg.n_layer):
        P = lambda n: tp[f"h{l}.{n}"]
        h = F.layer_norm(x, (C,), P("ln1.g"), P("ln1.b"), cfg.ln_eps)
        q, k, v = (h @ P("attn.w") + P("attn.b")).split(C, dim=-1)
        sh = lambda z: z.view(z.shape[0], T, H, C // H).transpose(1, 2)
        y = F.scaled_dot_product_attention(sh(q), sh(k), sh(v), is_causal=True)
        y = y.transpose(1, 2).reshape(x.shape)
        x = x + y @ P("proj.w") + P("proj.b")
        h = F.layer_norm(x, (C,), P("ln2.g"), P("ln2.b"), cfg.ln_eps)
        x = x + F.gelu(h @ P("fc.w") + P("fc.b"), approximate="tanh") @ P("out.w") + P("out.b")
    x = F.layer_norm(x, (C,), tp["lnf.g"], tp["lnf.b"], cfg.ln_eps)
    logits = x @ tp["wte"].T
    loss = F.cross_entropy(logits.view(-1, logits.shape[-1]), torch.tensor(tgt).view(-1))
    loss.backward()
    return logits.detach().numpy(), loss.item(), {k: t.grad.numpy() for k, t in tp.items()}


def setup(seed=1):
    cfg = M.Config(vocab_size=97, ctx=24, d_model=48, n_head=4, n_layer=3)
    p = M.init_params(cfg, seed=seed, dtype=np.float64)
    rng = np.random.default_rng(seed)
    # perturb gains/biases so they are not trivially 1/0
    for k in p:
        if p[k].ndim == 1:
            p[k] = p[k] + rng.standard_normal(p[k].shape) * 0.1
        else:
            p[k] = p[k] * 5  # larger weights -> sharper attention, harder test
    idx = rng.integers(0, cfg.vocab_size, (3, 20))
    tgt = rng.integers(0, cfg.vocab_size, (3, 20))
    return cfg, p, idx, tgt


def rel(a, b):
    return float(np.abs(a - b).max() / (np.abs(b).max() + 1e-30))


def check_torch():
    if torch is None:
        print("[skip] torch not installed")
        return True
    cfg, p, idx, tgt = setup()
    logits, loss, cache = M.forward(p, cfg, idx, tgt)
    grads = M.backward(p, cfg, cache)
    tl, tloss, tg = torch_reference(p, cfg, idx, tgt)
    worst = max(rel(grads[k], tg[k]) for k in p)
    worst_name = max(p, key=lambda k: rel(grads[k], tg[k]))
    ok = abs(loss - tloss) < 1e-12 and rel(logits, tl) < 1e-12 and worst < 1e-10
    print(f"[{'ok' if ok else 'FAIL'}] vs PyTorch autograd (float64): "
          f"|dloss|={abs(loss - tloss):.1e}, logits rel err={rel(logits, tl):.1e}, "
          f"{len(p)} grad tensors ({M.num_params(p):,} values), worst rel err="
          f"{worst:.1e} ({worst_name})")
    return ok


def check_finite_diff(n_per_tensor=3, h=1e-5):
    cfg, p, idx, tgt = setup(seed=2)
    _, _, cache = M.forward(p, cfg, idx, tgt)
    grads = M.backward(p, cfg, cache)
    rng = np.random.default_rng(3)
    worst, count = 0.0, 0
    for k, v in p.items():
        for _ in range(n_per_tensor):
            i = tuple(rng.integers(0, s) for s in v.shape)
            if k == "wpe":
                i = (rng.integers(0, idx.shape[1]),) + i[1:]
            old = v[i]
            v[i] = old + h
            lp = M.forward(p, cfg, idx, tgt)[1]
            v[i] = old - h
            lm = M.forward(p, cfg, idx, tgt)[1]
            v[i] = old
            num = (lp - lm) / (2 * h)
            err = abs(num - grads[k][i]) / max(abs(num), abs(grads[k][i]), 1e-6)
            worst = max(worst, err)
            count += 1
    ok = worst < 1e-5
    print(f"[{'ok' if ok else 'FAIL'}] central finite differences: {count} entries "
          f"across {len(p)} tensors, worst rel err={worst:.1e}")
    return ok


def check_kv_cache():
    cfg, p, idx, _ = setup(seed=4)
    seq = idx[0]
    full, _, _ = M.forward(p, cfg, seq[None], None)
    kv = M.KVCache(p, cfg)
    inc = np.stack([kv.step(int(t)) for t in seq])
    err = rel(inc, full[0])
    ok = err < 1e-12
    print(f"[{'ok' if ok else 'FAIL'}] KV-cache incremental decode == full forward "
          f"over {len(seq)} positions (rel err={err:.1e})")
    return ok


def check_float32_training_step():
    """A float32 model must be able to drive the loss on a fixed batch near 0."""
    cfg = M.Config(vocab_size=64, ctx=32, d_model=64, n_head=4, n_layer=2)
    p = M.init_params(cfg, seed=0)
    rng = np.random.default_rng(0)
    idx = rng.integers(0, 64, (4, 32))
    tgt = np.roll(idx, -1, axis=1)
    opt = M.AdamW(p, lr=3e-3, weight_decay=0.0)
    first = None
    for step in range(150):
        _, loss, cache = M.forward(p, cfg, idx, tgt)
        first = first or loss
        opt.step(p, M.backward(p, cfg, cache))
    ok = loss < 0.05 and np.isfinite(loss)
    print(f"[{'ok' if ok else 'FAIL'}] float32 overfit test: loss {first:.3f} -> "
          f"{loss:.4f} in 150 AdamW steps (ln 64 = {math.log(64):.3f})")
    return ok


def check_adamw():
    if torch is None:
        print("[skip] torch not installed")
        return True
    cfg, p, idx, tgt = setup(seed=5)
    tp = {k: torch.tensor(v, requires_grad=True) for k, v in p.items()}
    topt = torch.optim.AdamW(
        [{"params": [t for k, t in tp.items() if t.ndim >= 2], "weight_decay": 0.1},
         {"params": [t for k, t in tp.items() if t.ndim < 2], "weight_decay": 0.0}],
        lr=1e-3, betas=(0.9, 0.95), eps=1e-8)
    opt = M.AdamW(p, lr=1e-3, betas=(0.9, 0.95), eps=1e-8, weight_decay=0.1)
    rng = np.random.default_rng(6)
    for _ in range(10):
        g = {k: rng.standard_normal(v.shape) for k, v in p.items()}
        opt.step(p, g)
        for k, t in tp.items():
            t.grad = torch.tensor(g[k])
        topt.step()
    err = max(rel(p[k], tp[k].detach().numpy()) for k in p)
    ok = err < 1e-13
    print(f"[{'ok' if ok else 'FAIL'}] AdamW == torch.optim.AdamW after 10 steps "
          f"(decoupled decay on matrices only), max rel err={err:.1e}")
    return ok


if __name__ == "__main__":
    t0 = time.time()
    results = [check_torch(), check_finite_diff(), check_kv_cache(), check_adamw(),
               check_float32_training_step()]
    print(f"{sum(results)}/{len(results)} model checks passed in {time.time() - t0:.1f}s")
    sys.exit(0 if all(results) else 1)
