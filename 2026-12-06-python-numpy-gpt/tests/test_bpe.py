"""Tokenizer checks.

1. The fast incremental trainer must produce exactly the same merge list as
   a deliberately naive trainer that recounts every pair from scratch after
   each merge (same tie-breaking rule), on many random and real corpora.
2. The rank-greedy encoder must reproduce the segmentation the trainer
   arrived at for every training word.
3. decode(encode(text)) must be lossless on every stdlib file and on random
   Unicode, including invalid surrogate-free edge cases.

Run:  python3 -m tests.test_bpe
"""
import glob
import os
import random
import sys
import sysconfig
import time
from collections import Counter

from quill.bpe import Tokenizer, merge_word, pretokenize, train_bpe


def naive_train(word_counts, num_merges):
    words = {tuple(w.encode()): c for w, c in word_counts.items()}
    merges = []
    for _ in range(num_merges):
        counts = Counter()
        for w, c in words.items():
            for p in zip(w, w[1:]):
                counts[p] += c
        if not counts:
            break
        best = min(counts, key=lambda p: (-counts[p], p))
        new_id = 256 + len(merges)
        merges.append(best)
        nw = {}
        for w, c in words.items():
            m = merge_word(w, best, new_id)
            nw[m] = nw.get(m, 0) + c
        words = nw
    return merges


def stdlib_texts(limit=None):
    files = sorted(glob.glob(os.path.join(sysconfig.get_paths()["stdlib"], "*.py")))
    out = []
    for f in files[:limit]:
        with open(f, encoding="utf-8", errors="replace") as fh:
            out.append(fh.read())
    return out


def random_text(rng, n):
    alphabet = "aab  ccd_\n\t(){}:=+-*/'\"#0123456789éßλ漢字🙂"
    return "".join(rng.choice(alphabet) for _ in range(n))


def check_trainer_equivalence():
    rng = random.Random(0)
    cases = 0
    for trial in range(60):
        text = random_text(rng, rng.randint(50, 1500))
        wc = Counter(pretokenize(text))
        k = rng.randint(1, 120)
        if train_bpe(wc, k) != naive_train(wc, k):
            print(f"[FAIL] trainer mismatch on random corpus #{trial}")
            return False
        cases += 1
    texts = stdlib_texts()
    for t in texts[:8]:
        wc = Counter(pretokenize(t))
        if train_bpe(wc, 300) != naive_train(wc, 300):
            print("[FAIL] trainer mismatch on a stdlib file")
            return False
        cases += 1
    print(f"[ok] incremental BPE trainer == naive recount trainer on {cases} corpora "
          f"(identical merge lists, up to 300 merges)")
    return True


def check_encoder_matches_training():
    texts = stdlib_texts(40)
    wc = Counter()
    for t in texts:
        wc.update(pretokenize(t))
    merges = train_bpe(wc, 1500)
    tok = Tokenizer(merges)
    # replay the merges on every word, in training order
    seg = {w: tuple(w.encode()) for w in wc}
    for i, m in enumerate(merges):
        for w in seg:
            seg[w] = merge_word(seg[w], m, 256 + i)
    bad = sum(1 for w in wc if tuple(tok._encode_chunk(w)) != seg[w])
    ok = bad == 0
    print(f"[{'ok' if ok else 'FAIL'}] rank-greedy encoder reproduces training "
          f"segmentation for {len(wc):,} distinct pre-tokens ({bad} mismatches)")
    return ok


def check_roundtrip():
    texts = stdlib_texts()
    tok = Tokenizer.train(texts[:30], 1024)
    rng = random.Random(1)
    n_bytes = n_tok = 0
    for t in texts + [random_text(rng, 4000) for _ in range(50)]:
        ids = tok.encode(t)
        if tok.decode(ids) != t:
            print("[FAIL] roundtrip")
            return False
        n_bytes += len(t.encode())
        n_tok += len(ids)
    print(f"[ok] lossless round-trip on {len(texts) + 50} texts "
          f"({n_bytes / 1e6:.1f} MB, {n_bytes / n_tok:.2f} bytes/token at vocab 1024)")
    return True


if __name__ == "__main__":
    t0 = time.time()
    r = [check_trainer_equivalence(), check_encoder_matches_training(), check_roundtrip()]
    print(f"{sum(r)}/{len(r)} tokenizer checks passed in {time.time() - t0:.1f}s")
    sys.exit(0 if all(r) else 1)
