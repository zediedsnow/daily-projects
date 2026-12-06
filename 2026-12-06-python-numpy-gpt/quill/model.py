"""A GPT-2 style decoder-only transformer in pure NumPy with a hand-written
backward pass.

Every operation (embedding, LayerNorm, fused QKV projection, causal multi-head
attention, tanh-GELU MLP, tied output head, cross-entropy) has an explicit
forward that stores what it needs and an explicit backward that turns the
upstream gradient into parameter gradients.  There is no autograd: the test
suite checks every gradient against PyTorch's autograd in float64 and against
central finite differences.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, asdict

import numpy as np

GELU_C = math.sqrt(2.0 / math.pi)


@dataclass
class Config:
    vocab_size: int = 2048
    ctx: int = 128
    d_model: int = 192
    n_head: int = 6
    n_layer: int = 4
    ln_eps: float = 1e-5


# ---------------------------------------------------------------------------
# parameters
# ---------------------------------------------------------------------------
def init_params(cfg: Config, seed: int = 0, dtype=np.float32) -> dict[str, np.ndarray]:
    rng = np.random.default_rng(seed)
    C, L = cfg.d_model, cfg.n_layer
    std, proj_std = 0.02, 0.02 / math.sqrt(2 * L)
    n = lambda *s, sd=std: (rng.standard_normal(s) * sd).astype(dtype)
    p = {"wte": n(cfg.vocab_size, C), "wpe": n(cfg.ctx, C)}
    for l in range(L):
        p.update({
            f"h{l}.ln1.g": np.ones(C, dtype), f"h{l}.ln1.b": np.zeros(C, dtype),
            f"h{l}.attn.w": n(C, 3 * C), f"h{l}.attn.b": np.zeros(3 * C, dtype),
            f"h{l}.proj.w": n(C, C, sd=proj_std), f"h{l}.proj.b": np.zeros(C, dtype),
            f"h{l}.ln2.g": np.ones(C, dtype), f"h{l}.ln2.b": np.zeros(C, dtype),
            f"h{l}.fc.w": n(C, 4 * C), f"h{l}.fc.b": np.zeros(4 * C, dtype),
            f"h{l}.out.w": n(4 * C, C, sd=proj_std), f"h{l}.out.b": np.zeros(C, dtype),
        })
    p["lnf.g"] = np.ones(C, dtype)
    p["lnf.b"] = np.zeros(C, dtype)
    return p


def num_params(p) -> int:
    return sum(v.size for v in p.values())


# ---------------------------------------------------------------------------
# primitive ops: forward returns (out, cache); backward returns grads
# ---------------------------------------------------------------------------
def ln_fwd(x, g, b, eps):
    mu = x.mean(-1, keepdims=True)
    xc = x - mu
    rstd = 1.0 / np.sqrt((xc * xc).mean(-1, keepdims=True) + eps)
    xhat = xc * rstd
    return xhat * g + b, (xhat, rstd, g)


def ln_bwd(dy, cache):
    xhat, rstd, g = cache
    dg = (dy * xhat).reshape(-1, xhat.shape[-1]).sum(0)
    db = dy.reshape(-1, dy.shape[-1]).sum(0)
    dxhat = dy * g
    dx = rstd * (dxhat - dxhat.mean(-1, keepdims=True)
                 - xhat * (dxhat * xhat).mean(-1, keepdims=True))
    return dx, dg, db


def lin_fwd(x, w, b):
    return x @ w + b, x


def lin_bwd(dy, x, w):
    C_in = x.shape[-1]
    x2 = x.reshape(-1, C_in)
    dy2 = dy.reshape(-1, dy.shape[-1])
    return dy @ w.T, x2.T @ dy2, dy2.sum(0)


def gelu_fwd(x):
    u = GELU_C * (x + 0.044715 * (x * x * x))
    t = np.tanh(u)
    return 0.5 * x * (1.0 + t), (x, t)


def gelu_bwd(dy, cache):
    x, t = cache
    du = GELU_C * (1.0 + 3 * 0.044715 * x * x)
    return dy * (0.5 * (1.0 + t) + 0.5 * x * (1.0 - t * t) * du)


def attn_fwd(qkv, n_head):
    """Causal multi-head self-attention on a fused (B, T, 3C) qkv tensor."""
    B, T, C3 = qkv.shape
    C = C3 // 3
    D = C // n_head
    q, k, v = np.split(qkv, 3, axis=-1)
    heads = lambda z: z.reshape(B, T, n_head, D).transpose(0, 2, 1, 3)
    q, k, v = heads(q), heads(k), heads(v)
    scale = 1.0 / math.sqrt(D)
    s = (q @ k.transpose(0, 1, 3, 2)) * scale
    mask = np.triu(np.ones((T, T), dtype=bool), 1)
    s = np.where(mask, -np.inf, s)
    s = s - s.max(-1, keepdims=True)
    P = np.exp(s)
    P /= P.sum(-1, keepdims=True)
    y = (P @ v).transpose(0, 2, 1, 3).reshape(B, T, C)
    return y, (q, k, v, P, scale)


def attn_bwd(dy, cache):
    q, k, v, P, scale = cache
    B, H, T, D = q.shape
    dy = dy.reshape(B, T, H, D).transpose(0, 2, 1, 3)
    dP = dy @ v.transpose(0, 1, 3, 2)
    dv = P.transpose(0, 1, 3, 2) @ dy
    dS = P * (dP - (dP * P).sum(-1, keepdims=True))  # softmax jacobian
    dS *= scale
    dq = dS @ k
    dk = dS.transpose(0, 1, 3, 2) @ q
    merge = lambda z: z.transpose(0, 2, 1, 3).reshape(B, T, H * D)
    return np.concatenate([merge(dq), merge(dk), merge(dv)], axis=-1)


# ---------------------------------------------------------------------------
# full model
# ---------------------------------------------------------------------------
def forward(p, cfg: Config, idx, targets=None):
    """idx: (B, T) int array.  Returns (logits, loss, cache)."""
    B, T = idx.shape
    assert T <= cfg.ctx, "sequence longer than context"
    x = p["wte"][idx] + p["wpe"][:T]
    caches = []
    for l in range(cfg.n_layer):
        pre = f"h{l}."
        h, c_ln1 = ln_fwd(x, p[pre + "ln1.g"], p[pre + "ln1.b"], cfg.ln_eps)
        qkv, c_qkv = lin_fwd(h, p[pre + "attn.w"], p[pre + "attn.b"])
        y, c_att = attn_fwd(qkv, cfg.n_head)
        a, c_proj = lin_fwd(y, p[pre + "proj.w"], p[pre + "proj.b"])
        x = x + a
        h2, c_ln2 = ln_fwd(x, p[pre + "ln2.g"], p[pre + "ln2.b"], cfg.ln_eps)
        f, c_fc = lin_fwd(h2, p[pre + "fc.w"], p[pre + "fc.b"])
        g, c_gelu = gelu_fwd(f)
        m, c_out = lin_fwd(g, p[pre + "out.w"], p[pre + "out.b"])
        x = x + m
        caches.append((c_ln1, c_qkv, c_att, c_proj, c_ln2, c_fc, c_gelu, c_out))
    hf, c_lnf = ln_fwd(x, p["lnf.g"], p["lnf.b"], cfg.ln_eps)
    logits = hf @ p["wte"].T
    loss, probs = None, None
    if targets is not None:
        z = logits - logits.max(-1, keepdims=True)
        lse = np.log(np.exp(z).sum(-1, keepdims=True))
        logp = z - lse
        loss = -np.take_along_axis(logp, targets[..., None], -1).mean()
        probs = np.exp(logp)
    cache = (idx, targets, caches, hf, c_lnf, probs)
    return logits, loss, cache


def backward(p, cfg: Config, cache):
    idx, targets, caches, hf, c_lnf, probs = cache
    B, T = idx.shape
    N = B * T
    grads = {k: np.zeros_like(v) for k, v in p.items()}

    dlogits = probs.copy()
    np.put_along_axis(dlogits, targets[..., None],
                      np.take_along_axis(dlogits, targets[..., None], -1) - 1.0, -1)
    dlogits /= N
    dl2 = dlogits.reshape(N, -1)
    grads["wte"] += dl2.T @ hf.reshape(N, -1)
    dhf = dlogits @ p["wte"]
    dx, grads["lnf.g"], grads["lnf.b"] = ln_bwd(dhf, c_lnf)

    for l in reversed(range(cfg.n_layer)):
        pre = f"h{l}."
        c_ln1, c_qkv, c_att, c_proj, c_ln2, c_fc, c_gelu, c_out = caches[l]
        # MLP branch
        dg, grads[pre + "out.w"], grads[pre + "out.b"] = lin_bwd(dx, c_out, p[pre + "out.w"])
        df = gelu_bwd(dg, c_gelu)
        dh2, grads[pre + "fc.w"], grads[pre + "fc.b"] = lin_bwd(df, c_fc, p[pre + "fc.w"])
        dxl, grads[pre + "ln2.g"], grads[pre + "ln2.b"] = ln_bwd(dh2, c_ln2)
        dx = dx + dxl
        # attention branch
        dy, grads[pre + "proj.w"], grads[pre + "proj.b"] = lin_bwd(dx, c_proj, p[pre + "proj.w"])
        dqkv = attn_bwd(dy, c_att)
        dh, grads[pre + "attn.w"], grads[pre + "attn.b"] = lin_bwd(dqkv, c_qkv, p[pre + "attn.w"])
        dxl, grads[pre + "ln1.g"], grads[pre + "ln1.b"] = ln_bwd(dh, c_ln1)
        dx = dx + dxl

    np.add.at(grads["wte"], idx.reshape(-1), dx.reshape(N, -1))
    grads["wpe"][:T] += dx.sum(0)
    return grads


# ---------------------------------------------------------------------------
# incremental decoding with a KV cache
# ---------------------------------------------------------------------------
class KVCache:
    """Runs the model one token at a time, reusing past keys/values.

    Produces the same logits as `forward` on the full prefix (checked in the
    tests) but costs O(T) per token instead of O(T^2).
    """

    def __init__(self, p, cfg: Config):
        self.p, self.cfg = p, cfg
        D = cfg.d_model // cfg.n_head
        dt = p["wte"].dtype
        self.K = [np.zeros((cfg.n_head, cfg.ctx, D), dt) for _ in range(cfg.n_layer)]
        self.V = [np.zeros((cfg.n_head, cfg.ctx, D), dt) for _ in range(cfg.n_layer)]
        self.t = 0

    def step(self, token: int) -> np.ndarray:
        p, cfg, t = self.p, self.cfg, self.t
        assert t < cfg.ctx, "KV cache full"
        H, C = cfg.n_head, cfg.d_model
        D = C // H
        x = p["wte"][token] + p["wpe"][t]
        for l in range(cfg.n_layer):
            pre = f"h{l}."
            h, _ = ln_fwd(x, p[pre + "ln1.g"], p[pre + "ln1.b"], cfg.ln_eps)
            qkv = h @ p[pre + "attn.w"] + p[pre + "attn.b"]
            q, k, v = (z.reshape(H, D) for z in np.split(qkv, 3))
            self.K[l][:, t] = k
            self.V[l][:, t] = v
            Ks, Vs = self.K[l][:, : t + 1], self.V[l][:, : t + 1]
            s = np.einsum("hd,htd->ht", q, Ks) / math.sqrt(D)
            s = np.exp(s - s.max(-1, keepdims=True))
            s /= s.sum(-1, keepdims=True)
            y = np.einsum("ht,htd->hd", s, Vs).reshape(C)
            x = x + y @ p[pre + "proj.w"] + p[pre + "proj.b"]
            h2, _ = ln_fwd(x, p[pre + "ln2.g"], p[pre + "ln2.b"], cfg.ln_eps)
            g, _ = gelu_fwd(h2 @ p[pre + "fc.w"] + p[pre + "fc.b"])
            x = x + g @ p[pre + "out.w"] + p[pre + "out.b"]
        hf, _ = ln_fwd(x, p["lnf.g"], p["lnf.b"], cfg.ln_eps)
        self.t += 1
        return hf @ p["wte"].T


def sample(p, cfg: Config, prompt: list[int], n: int, temperature=0.8, top_k=40,
           rng=None, stop=None):
    rng = rng or np.random.default_rng()
    out = list(prompt)[-cfg.ctx:]
    kv = KVCache(p, cfg)
    for tok in out[:-1]:
        kv.step(tok)
    logits = kv.step(out[-1])
    for _ in range(n):
        if kv.t >= cfg.ctx:  # slide the window: rebuild cache on the last half
            keep = out[-cfg.ctx // 2:]
            kv = KVCache(p, cfg)
            for tok in keep[:-1]:
                kv.step(tok)
            logits = kv.step(keep[-1])
        z = logits.astype(np.float64) / max(temperature, 1e-6)
        if top_k:
            kth = np.partition(z, -top_k)[-top_k]
            z = np.where(z < kth, -np.inf, z)
        z = np.exp(z - z.max())
        nxt = int(rng.choice(len(z), p=z / z.sum()))
        out.append(nxt)
        if stop is not None and nxt == stop:
            break
        logits = kv.step(nxt)
    return out


# ---------------------------------------------------------------------------
# optimiser
# ---------------------------------------------------------------------------
class AdamW:
    def __init__(self, p, lr=3e-4, betas=(0.9, 0.95), eps=1e-8, weight_decay=0.1):
        self.lr, self.b1, self.b2, self.eps, self.wd = lr, *betas, eps, weight_decay
        self.m = {k: np.zeros_like(v) for k, v in p.items()}
        self.v = {k: np.zeros_like(v) for k, v in p.items()}
        self.t = 0

    def step(self, p, grads, lr=None):
        lr = self.lr if lr is None else lr
        self.t += 1
        c1 = 1 - self.b1 ** self.t
        c2 = 1 - self.b2 ** self.t
        for k, g in grads.items():
            m, v = self.m[k], self.v[k]
            m *= self.b1
            m += (1 - self.b1) * g
            v *= self.b2
            v += (1 - self.b2) * g * g
            if p[k].ndim >= 2:  # decay matrices only, not gains/biases
                p[k] *= 1 - lr * self.wd
            p[k] -= lr * (m / c1) / (np.sqrt(v / c2) + self.eps)


def clip_grads(grads, max_norm):
    norm = math.sqrt(sum(float((g.astype(np.float64) ** 2).sum()) for g in grads.values()))
    if norm > max_norm:
        s = max_norm / (norm + 1e-6)
        for g in grads.values():
            g *= s
    return norm


def save(path, p, cfg: Config):
    np.savez(path, __cfg__=np.array(str(asdict(cfg))), **p)


def load(path):
    import ast
    z = np.load(path)
    cfg = Config(**ast.literal_eval(str(z["__cfg__"])))
    return {k: z[k] for k in z.files if k != "__cfg__"}, cfg
