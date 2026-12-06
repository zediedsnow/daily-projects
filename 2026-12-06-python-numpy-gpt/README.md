# quill: a GPT written from scratch in NumPy

A complete GPT-2 style language model in about 500 lines of Python and NumPy:
its own byte-level BPE tokenizer, a decoder-only transformer whose **backward
pass is written by hand** (there is no autograd), AdamW, KV-cached sampling,
and an arithmetic coder that turns the trained model into a **lossless
compressor**.

Trained for 25 minutes on a 2-core CPU on the Python standard library's own
source code, the 2.2M-parameter model compresses **Python files it has never
seen 13% smaller than `xz -9e`**, and every compressed file decompresses back
to the exact original bytes.

![training curve](loss.png)

## Why it's interesting

- **Backprop by hand, checked by PyTorch.** Every layer (embedding,
  LayerNorm, fused QKV projection, causal multi-head attention with softmax,
  tanh-GELU MLP, weight-tied output head, cross-entropy) has an explicit
  backward function. The test suite builds a *separate* GPT out of
  `torch.nn.functional` ops, loads the same weights and checks the loss, the
  logits and all 40 gradient tensors in float64. They agree to **1.4e-15**,
  which is round-off level. Central finite differences confirm it a second,
  independent way.
- **The tests catch real mistakes.** Changing the GELU derivative constant
  from `0.044715` to `0.0447` makes both checks fail (gradient error jumps
  from 1e-15 to 2e-5).
- **The tokenizer trainer is fast and proven equal to a slow one.** Pair
  counts are updated only for the words a merge touches, using an inverted
  index and a lazy heap, so 1,791 merges over 4.2 MB train in under 3 s.
  The tests check it against a naive trainer that recounts everything after
  each merge: the merge lists are identical on 68 corpora.
- **The model is also a compressor.** Better predictions mean fewer bits.
  `compress.py` feeds the model's next-token probabilities into a 32-bit
  arithmetic coder. The decoder runs the same model to rebuild the same
  probability tables, so the round trip is exact.

## Results

**Gradient and component checks** (`python3 -m tests.test_model`):

```
[ok] vs PyTorch autograd (float64): |dloss|=1.8e-15, logits rel err=6.0e-16, 40 grad tensors (90,720 values), worst rel err=1.4e-15 (h1.ln1.g)
[ok] central finite differences: 120 entries across 40 tensors, worst rel err=2.5e-06
[ok] KV-cache incremental decode == full forward over 20 positions (rel err=9.5e-16)
[ok] AdamW == torch.optim.AdamW after 10 steps (decoupled decay on matrices only), max rel err=1.6e-16
[ok] float32 overfit test: loss 4.198 -> 0.0016 in 150 AdamW steps (ln 64 = 4.159)
5/5 model checks passed in 3.6s
```

**Tokenizer checks** (`python3 -m tests.test_bpe`):

```
[ok] incremental BPE trainer == naive recount trainer on 68 corpora (identical merge lists, up to 300 merges)
[ok] rank-greedy encoder reproduces training segmentation for 14,171 distinct pre-tokens (0 mismatches)
[ok] lossless round-trip on 204 texts (4.8 MB, 2.38 bytes/token at vocab 1024)
3/3 tokenizer checks passed in 16.6s
```

**Training** (`python3 train.py`): the training set is 139 stdlib files
(1.32M tokens at 3.17 characters per token). 15 whole files are held out.
Training ran for 2,902 steps (5.9M tokens) at about 3,960 tokens/s, all in
NumPy on 2 CPU cores. The best held-out loss was 3.515 nats/token, or
1.82 bits per character.

**Compression of the 15 held-out files** (`python3 compress.py bench ...`).
Sizes are in bytes. Every quill file was decompressed and compared with the
original.

| file | original | gzip -9 | bzip2 -9 | xz -9e | **quill** |
|---|---:|---:|---:|---:|---:|
| _compat_pickle.py | 8,735 | 2,446 | 2,553 | 2,460 | **2,385** |
| _pylong.py | 11,830 | 4,459 | 4,407 | 4,412 | **3,031** |
| base64.py | 22,317 | 6,660 | 6,573 | 6,396 | **5,649** |
| colorsys.py | 4,062 | 1,533 | 1,629 | 1,532 | **1,335** |
| decimal.py | 2,798 | 1,039 | 1,138 | 1,116 | **697** |
| functools.py | 39,065 | 10,332 | 9,544 | 9,792 | **6,678** |
| hmac.py | 7,759 | 2,255 | 2,272 | 2,284 | **1,585** |
| mimetypes.py | 24,204 | 5,906 | 5,918 | **5,644** | 6,057 |
| pdb.py | 92,518 | 24,750 | 21,175 | 22,616 | **15,907** |
| pstats.py | 29,296 | 7,596 | 7,013 | 7,276 | **5,247** |
| runpy.py | 13,276 | 4,099 | 3,863 | 4,056 | **2,294** |
| smtplib.py | 43,918 | 12,334 | 11,319 | 11,620 | **9,581** |
| stringprep.py | 25,834 | 7,239 | 6,259 | **3,996** | 13,265 |
| timeit.py | 13,463 | 4,651 | 4,467 | 4,576 | **2,861** |
| uuid.py | 29,487 | 8,972 | 8,722 | 8,532 | **7,360** |
| **total** | 368,562 | 104,271 (2.26 bpc) | 96,852 (2.10 bpc) | 96,308 (2.09 bpc) | **83,932 (1.82 bpc)** |

(bpc means bits per character.) quill wins on 13 of 15 files. It loses on
the two files that are mostly data tables, `stringprep.py` and
`mimetypes.py`. These are long runs of hex numbers and file extensions, and
they repeat over distances far longer than the model's 128-token context.
That kind of long-range repetition is what LZ77 is built for. Over all 15
files the compressor reaches 1.82 bpc, the same figure the held-out training
loss predicts, which shows the arithmetic coder adds almost no overhead.

**Samples** (`python3 sample.py`, temperature 0.7, about 800 tokens/s with the
KV cache). A 2M-parameter model learns the *shape* of Python, including
indentation, docstrings, `self.` attributes and `raise TypeError(...)`. It
does not learn the meaning:

```python
class Stack:
    """A simple LIFO stack."""

    def __init__(self):
        self.append(self.name, self.name)
        self.name = dict(self.name, self.name)
        self.name = self.name

    def _isassequeue(self):
        return self

    def __repr__(self):
        if self.name is not None:
            raise TypeError("name must be a file")
```

## How to run

You need Python 3.10+ and NumPy. PyTorch is optional and only used as the
reference in the tests. matplotlib is used only by `plot.py`.

```bash
python3 -m tests.test_model            # gradient checks (~4 s)
python3 -m tests.test_bpe              # tokenizer checks (~17 s)
python3 train.py                       # 25 min on 2 cores -> out/
python3 train.py --minutes 2           # quick run
python3 sample.py --prompt "def fib(n):\n"
python3 compress.py c some_file.py some_file.qz
python3 compress.py d some_file.qz restored.py
python3 compress.py bench /usr/lib/python3*/json/*.py
python3 plot.py                        # out/log.csv -> loss.png
```

By default, `train.py` trains on the standard library of whichever Python
runs it. Use `--corpus DIR` to train on any folder of `.py` files.

## How it works

**Tokenizer (`quill/bpe.py`).** A regex first splits the text into chunks
tuned for code: whole identifiers, runs of up to 3 digits, runs of
punctuation that may swallow the newline after them, and indentation. BPE
then works on the UTF-8 bytes of each chunk. Training keeps the global pair
counts together with a `pair -> words` index. A merge rewrites only the words
that contain the pair and pushes the changed counts onto a heap. Stale heap
entries are skipped when they are popped. If two pairs have the same count,
the smallest pair wins, so training is deterministic and can be compared
exactly with the naive version. To encode, the encoder repeatedly merges the
lowest-ranked pair present in a chunk. This is equivalent to replaying the
merges in training order, and a test checks it on every training word.

**Model (`quill/model.py`).** This is GPT-2 with pre-LayerNorm: token and
position embeddings, then 4 blocks of `x += Attn(LN(x))` and
`x += MLP(LN(x))`, then a final LayerNorm and an output head that reuses the
token-embedding matrix. Each forward op returns its output plus a small
cache, and its backward op consumes that cache. Some backward steps that
are easy to get wrong:

- *LayerNorm:* `dx = rstd * (dxhat - mean(dxhat) - xhat * mean(dxhat * xhat))`.
- *Softmax in attention:* `dS = P * (dP - sum(dP * P))`, followed by the
  1/√d scale. Masked positions have `P = 0`, so they need no special case.
- *GELU (tanh form):* the derivative is
  `0.5(1+t) + 0.5x(1-t²)·√(2/π)(1+3·0.044715x²)`.
- *Tied embeddings:* the embedding matrix gets gradient from two places, the
  output head (`dlogitsᵀ·h`) and the token lookup (`np.add.at` scatter).
- *Cross-entropy:* the gradient is `softmax - onehot`, divided by the number
  of tokens.

Training uses AdamW with decoupled weight decay on matrices only, gradient
clipping at 1.0, linear warmup, and cosine decay driven by wall-clock time.
That way `--minutes` always finishes the schedule.

**KV cache.** For generation, each layer stores the past keys and values, so
each new token costs O(T) instead of re-running the whole O(T²) prefix. A
test checks that the incremental logits equal a full forward pass.

**Compressor (`compress.py`).** It starts from an end-of-text token. For each
position it turns the model's softmax into integer frequencies that sum to
2¹⁶, giving every token at least 1 so any file stays encodable. The coder is
a Witten–Neal–Cleary style 32-bit arithmetic coder with pending-bit (E3)
handling. Encoder and decoder share one `Predictor` class, which also handles
the context limit: when the 128-token window fills, it rebuilds the cache
from the last 64 tokens. Both sides do exactly the same float operations, so
they get bit-identical probability tables, and decoding inverts encoding
exactly.

## Files

```
quill/bpe.py        tokenizer: trainer, encoder, decoder
quill/model.py      transformer forward/backward, KV cache, sampling, AdamW
train.py            trains on a folder of .py files
sample.py           text generation
compress.py         arithmetic-coding compressor + benchmark vs gzip/bzip2/xz
plot.py             loss curve
tests/test_model.py gradient checks vs PyTorch + finite differences, KV cache, AdamW
tests/test_bpe.py   trainer vs naive trainer, encoder consistency, round-trips
```
