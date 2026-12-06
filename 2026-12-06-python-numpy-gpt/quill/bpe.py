"""Byte-level BPE tokenizer: trainer + encoder + decoder.

Training is incremental: pair counts are kept in a dict together with an
index from each pair to the words that contain it, and the best pair is
found with a lazy max-heap.  Each merge only touches the words that
actually contain the merged pair, so training costs roughly
O(total merges x affected words) instead of re-scanning the corpus.

Tie-breaking is fully deterministic: highest count wins, and among equal
counts the lexicographically smallest (left_id, right_id) pair wins.  The
same rule is used by the slow reference trainer in tests/, which lets the
test-suite check that both produce *identical* merge lists.
"""
from __future__ import annotations

import heapq
import json
import re
from collections import Counter, defaultdict

# Pre-tokenisation tuned for source code: identifiers stay whole (with an
# optional leading space), numbers are split into <=3 digit runs, punctuation
# runs may swallow trailing newlines, and indentation is kept as its own chunk.
PRETOKEN = re.compile(
    r""" ?[^\W\d]\w*| ?\d{1,3}| ?[^\s\w]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"""
)

EOT = "<|endoftext|>"


def pretokenize(text: str) -> list[str]:
    return PRETOKEN.findall(text)


def merge_word(word: tuple, pair: tuple, new_id: int) -> tuple:
    """Replace every non-overlapping occurrence of pair, scanning left to right."""
    a, b = pair
    out = []
    i, n = 0, len(word)
    while i < n:
        if i + 1 < n and word[i] == a and word[i + 1] == b:
            out.append(new_id)
            i += 2
        else:
            out.append(word[i])
            i += 1
    return tuple(out)


def train_bpe(word_counts: dict[str, int] | Counter, num_merges: int,
              verbose: bool = False) -> list[tuple[int, int]]:
    """Learn `num_merges` merges from a {pretoken: frequency} table."""
    words = [tuple(w.encode("utf-8")) for w in word_counts]
    freqs = [int(c) for c in word_counts.values()]

    pair_count: dict[tuple, int] = defaultdict(int)
    where: dict[tuple, set] = defaultdict(set)
    for wi, (w, f) in enumerate(zip(words, freqs)):
        for p in zip(w, w[1:]):
            pair_count[p] += f
            where[p].add(wi)

    heap = [(-c, p) for p, c in pair_count.items()]
    heapq.heapify(heap)

    merges: list[tuple[int, int]] = []
    next_id = 256
    while len(merges) < num_merges and heap:
        negc, pair = heapq.heappop(heap)
        c = pair_count.get(pair, 0)
        if c <= 0 or -negc != c:
            continue  # stale heap entry
        merges.append(pair)
        new_id = next_id
        next_id += 1

        touched: dict[tuple, int] = {}
        for wi in list(where[pair]):
            w, f = words[wi], freqs[wi]
            if pair not in zip(w, w[1:]):
                continue
            for p in zip(w, w[1:]):
                pair_count[p] -= f
                touched[p] = pair_count[p]
            nw = merge_word(w, pair, new_id)
            words[wi] = nw
            for p in zip(nw, nw[1:]):
                pair_count[p] += f
                where[p].add(wi)
                touched[p] = pair_count[p]
        del where[pair]
        pair_count.pop(pair, None)
        touched.pop(pair, None)
        for p, cnt in touched.items():
            if cnt > 0:
                heapq.heappush(heap, (-cnt, p))
            else:
                pair_count.pop(p, None)
        if verbose and len(merges) % 250 == 0:
            print(f"  merge {len(merges):5d}: count={c}")
    return merges


class Tokenizer:
    def __init__(self, merges: list[tuple[int, int]]):
        self.merges = [tuple(m) for m in merges]
        self.ranks = {m: i for i, m in enumerate(self.merges)}
        self.vocab: list[bytes] = [bytes([i]) for i in range(256)]
        for a, b in self.merges:
            self.vocab.append(self.vocab[a] + self.vocab[b])
        self.eot = len(self.vocab)  # special token id
        self.vocab_size = len(self.vocab) + 1
        self._cache: dict[str, list[int]] = {}

    # -- encoding -----------------------------------------------------------
    def _encode_chunk(self, chunk: str) -> list[int]:
        hit = self._cache.get(chunk)
        if hit is not None:
            return hit
        word = tuple(chunk.encode("utf-8"))
        ranks = self.ranks
        while len(word) > 1:
            best, best_rank = None, None
            for p in zip(word, word[1:]):
                r = ranks.get(p)
                if r is not None and (best_rank is None or r < best_rank):
                    best, best_rank = p, r
            if best is None:
                break
            word = merge_word(word, best, 256 + best_rank)
        out = list(word)
        if len(self._cache) < 500_000:
            self._cache[chunk] = out
        return out

    def encode(self, text: str) -> list[int]:
        ids: list[int] = []
        for chunk in pretokenize(text):
            ids.extend(self._encode_chunk(chunk))
        return ids

    def encode_docs(self, docs: list[str]) -> list[int]:
        ids: list[int] = []
        for d in docs:
            ids.extend(self.encode(d))
            ids.append(self.eot)
        return ids

    # -- decoding -----------------------------------------------------------
    def decode_bytes(self, ids) -> bytes:
        return b"".join(self.vocab[i] if i != self.eot else EOT.encode()
                        for i in ids)

    def decode(self, ids) -> str:
        return self.decode_bytes(ids).decode("utf-8", errors="replace")

    # -- persistence --------------------------------------------------------
    def save(self, path: str) -> None:
        with open(path, "w") as f:
            json.dump({"merges": self.merges}, f)

    @classmethod
    def load(cls, path: str) -> "Tokenizer":
        with open(path) as f:
            return cls([tuple(m) for m in json.load(f)["merges"]])

    @classmethod
    def train(cls, texts: list[str], vocab_size: int, verbose=False) -> "Tokenizer":
        counts: Counter = Counter()
        for t in texts:
            counts.update(pretokenize(t))
        merges = train_bpe(counts, vocab_size - 256 - 1, verbose=verbose)
        return cls(merges)
