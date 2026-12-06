"""Plot out/log.csv to loss.png (needs matplotlib; only used for the README)."""
import csv
import math

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

rows = [r for r in csv.DictReader(open("out/log.csv")) if int(r["step"]) % 100 == 0]
tok = [int(r["tokens"]) / 1e6 for r in rows]
tr = [float(r["train_loss"]) for r in rows]
va = [float(r["val_loss"]) for r in rows]

fig, ax = plt.subplots(figsize=(8, 4.5), dpi=150)
ax.plot(tok, tr, color="#3b6fb6", lw=2, label="train (EMA)")
ax.plot(tok, va, color="#d9822b", lw=2, label="held-out stdlib files")
ax.axhline(math.log(2048), color="#999", ls=":", lw=1)
ax.text(tok[-1], math.log(2048) - 0.12, "uniform guess  ln 2048 = 7.62", ha="right",
        va="top", color="#777", fontsize=9)
ax.set_xlabel("training tokens (millions)")
ax.set_ylabel("cross-entropy (nats / token)")
ax.set_title("quill: 2.2M-parameter GPT trained in NumPy on CPU", fontsize=12)
ax.set_ylim(min(va + tr) - 0.3, 8)
ax.grid(alpha=0.25)
ax.legend(frameon=False)
for s in ("top", "right"):
    ax.spines[s].set_visible(False)
fig.tight_layout()
fig.savefig("loss.png")
print("wrote loss.png")
