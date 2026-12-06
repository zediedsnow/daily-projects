"""Generate Python code from the trained model.

    python3 sample.py                                  # a few built-in prompts
    python3 sample.py --prompt "def merge_sort(xs):\n" --tokens 200
"""
import argparse
import os
import time

import numpy as np

from quill import model as M
from quill.bpe import Tokenizer

PROMPTS = [
    "def is_palindrome(s):\n",
    "class Stack:\n    \"\"\"A simple LIFO stack.\"\"\"\n\n    def __init__(self):\n",
    "import os\n\ndef read_config(path):\n",
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="out")
    ap.add_argument("--prompt")
    ap.add_argument("--tokens", type=int, default=120)
    ap.add_argument("--temperature", type=float, default=0.7)
    ap.add_argument("--top-k", type=int, default=40)
    ap.add_argument("--seed", type=int, default=0)
    a = ap.parse_args()
    tok = Tokenizer.load(os.path.join(a.out, "tokenizer.json"))
    p, cfg = M.load(os.path.join(a.out, "model.npz"))
    rng = np.random.default_rng(a.seed)
    prompts = [a.prompt.encode().decode("unicode_escape")] if a.prompt else PROMPTS
    for pr in prompts:
        ids = [tok.eot] + tok.encode(pr)
        t0 = time.time()
        out = M.sample(p, cfg, ids, a.tokens, a.temperature, a.top_k, rng, stop=tok.eot)
        dt = time.time() - t0
        print("=" * 72)
        print(tok.decode(out[1:]).replace("<|endoftext|>", ""))
        print(f"--- {len(out) - len(ids)} tokens in {dt:.2f}s "
              f"({(len(out) - len(ids)) / dt:.0f} tok/s with KV cache)")


if __name__ == "__main__":
    main()
