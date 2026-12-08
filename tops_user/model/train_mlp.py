"""
train_mlp.py - Train the TOPS AI-Acc network (pure numpy, no PyTorch needed)
============================================================================

Network (v2):

    60 inputs per frame (32 DSP bands + 28 extractor features), u8 0..127, /128
      -> FC 60x32 + ReLU
      -> FC 32x16 + ReLU
      -> FC 16x5   (5 scores, "logits")

Decision logic (what the chip will do after the network):
    * MULTI-FRAME: add the 5 scores of K consecutive frames (K = 1..5)
    * argmax of the summed scores            = class ID 0..4
    * margin = best score - second-best score
      if margin < THRESHOLD -> class ID 5 = UNKNOWN

HOW TRAINING WORKS (short version)
----------------------------------
* Forward pass: compute the 5 scores for a batch of examples.
* Softmax + cross-entropy loss: a number that is small when the score of the
  correct class is much larger than the others.
* Backward pass: compute how each weight should move to reduce the loss
  (back-propagation = chain rule applied layer by layer).
* Adam optimizer: moves the weights a small step in that direction.
* Repeat over the dataset for many "epochs".

The hardware never trains. It only runs the forward pass with the final,
frozen weights. That is why the RTL needs no back-prop logic at all.

Output: tops_mlp_float.npz (float weights, used by Phase 3 quantization)
Run:    python3 train_mlp.py
"""
import argparse
import numpy as np

LAYERS = [60, 32, 16, 5]


def init(rng):
    p = {}
    for i in range(3):
        fan_in = LAYERS[i]
        p[f"W{i}"] = rng.normal(0, np.sqrt(2 / fan_in), (LAYERS[i + 1], fan_in))  # He init
        p[f"b{i}"] = np.zeros(LAYERS[i + 1])
    return p


def forward(p, x):
    cache = {"a0": x}
    a = x
    for i in range(3):
        z = a @ p[f"W{i}"].T + p[f"b{i}"]
        cache[f"z{i}"] = z
        a = np.maximum(z, 0) if i < 2 else z         # ReLU on hidden layers only
        cache[f"a{i + 1}"] = a
    return a, cache


def loss_and_grads(p, x, y, l2):
    logits, c = forward(p, x)
    logits = logits - logits.max(axis=1, keepdims=True)
    prob = np.exp(logits)
    prob /= prob.sum(axis=1, keepdims=True)
    n = x.shape[0]
    loss = -np.log(prob[np.arange(n), y] + 1e-12).mean()
    g = {}
    d = prob
    d[np.arange(n), y] -= 1
    d /= n                                            # dLoss/dlogits
    for i in (2, 1, 0):
        g[f"W{i}"] = d.T @ c[f"a{i}"] + l2 * p[f"W{i}"]
        g[f"b{i}"] = d.sum(axis=0)
        if i > 0:
            d = (d @ p[f"W{i}"]) * (c[f"z{i - 1}"] > 0)   # back through ReLU
    return loss, g


def logits(p, x):
    return forward(p, x)[0]


def predict(p, x):
    return forward(p, x)[0].argmax(axis=1)


def confusion(y, yp, k=5):
    m = np.zeros((k, k), dtype=int)
    np.add.at(m, (y, yp), 1)
    return m


def train(x, y, epochs, lr, batch, l2, seed):
    rng = np.random.default_rng(seed)
    p = init(rng)
    m = {k: np.zeros_like(v) for k, v in p.items()}
    v = {k: np.zeros_like(v) for k, v in p.items()}
    b1, b2, t = 0.9, 0.999, 0
    for ep in range(epochs):
        perm = rng.permutation(len(x))
        lr_ep = lr * 0.5 * (1 + np.cos(np.pi * ep / epochs))   # cosine decay
        for s in range(0, len(x), batch):
            idx = perm[s:s + batch]
            _, g = loss_and_grads(p, x[idx], y[idx], l2)
            t += 1
            for k in p:                                          # Adam update
                m[k] = b1 * m[k] + (1 - b1) * g[k]
                v[k] = b2 * v[k] + (1 - b2) * g[k] ** 2
                mh = m[k] / (1 - b1 ** t)
                vh = v[k] / (1 - b2 ** t)
                p[k] -= lr_ep * mh / (np.sqrt(vh) + 1e-8)
        if ep % 20 == 0 or ep == epochs - 1:
            loss, _ = loss_and_grads(p, x, y, 0)
            print(f"  epoch {ep:3d}  loss {loss:.4f}  train acc {(predict(p, x) == y).mean():.4f}")
    return p


CLASS_SHORT = ["RADAR", "FSK", "PSK", "JAMMER", "NOISE"]


def decide(score_sum, threshold):
    """argmax + UNKNOWN (5) when best - second best < threshold."""
    srt = np.sort(score_sum, axis=1)
    margin = srt[:, -1] - srt[:, -2]
    cls = score_sum.argmax(axis=1)
    return np.where(margin < threshold, 5, cls), margin


def print_cm(y, yp, k_pred=5):
    cm = np.zeros((5, k_pred), dtype=int)
    np.add.at(cm, (y, yp), 1)
    cols = CLASS_SHORT[:k_pred] + (["UNKNOWN"] if k_pred == 6 else [])
    print("              " + " ".join(f"{c:>8s}" for c in cols))
    for i in range(5):
        print(f"  {CLASS_SHORT[i]:10s}" + " ".join(f"{v:8d}" for v in cm[i]))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default="tops_dataset_v2.npz")
    ap.add_argument("--epochs", type=int, default=150)
    ap.add_argument("--lr", type=float, default=2e-3)
    ap.add_argument("--batch", type=int, default=256)
    ap.add_argument("--l2", type=float, default=1e-4)
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--k", type=int, default=4, help="frames combined per decision")
    a = ap.parse_args()

    d = np.load(a.data)
    F = d["features"].astype(np.float64) / 128.0          # (N, frames, 60)
    Y = d["labels"]
    snr = d["snr_db"]
    N, K, D = F.shape
    LAYERS[0] = D

    # Split by SIGNAL (not by frame), so no test signal is ever seen in training
    n_tr = int(0.8 * N)
    Xtr = F[:n_tr].reshape(-1, D)
    Ytr = np.repeat(Y[:n_tr], K)
    Fte, Yte, snr_te = F[n_tr:], Y[n_tr:], snr[n_tr:]
    hi = np.isnan(snr_te) | (snr_te >= 10)                # noise class has no SNR

    print(f"Training {'-'.join(map(str, LAYERS))} MLP on {len(Xtr)} frames ...")
    p = train(Xtr, Ytr, a.epochs, a.lr, a.batch, a.l2, a.seed)

    S = np.stack([logits(p, Fte[:, k]) for k in range(K)], axis=1)   # (Nte, K, 5)

    print("\n=== Accuracy vs number of frames combined (no UNKNOWN) ===")
    print("  K   all SNR   SNR>=10dB")
    for k in range(1, K + 1):
        yp = S[:, :k].sum(1).argmax(1)
        print(f"  {k}   {(yp == Yte).mean():.4f}    {(yp[hi] == Yte[hi]).mean():.4f}")

    Ssum = S[:, :a.k].sum(1)
    yp = Ssum.argmax(1)
    print(f"\n=== K={a.k}: accuracy vs SNR ===")
    for lo, hh in [(0, 5), (5, 10), (10, 20), (20, 41)]:
        sel = (snr_te >= lo) & (snr_te < hh)
        print(f"  SNR {lo:2d}-{hh:2d} dB : {(yp[sel] == Yte[sel]).mean():.4f}  (n={sel.sum()})")
    sel = np.isnan(snr_te)
    print(f"  NOISE class   : {(yp[sel] == Yte[sel]).mean():.4f}  (n={sel.sum()})")

    print(f"\n=== K={a.k}, SNR>=10dB: confusion matrix (no UNKNOWN) ===")
    print_cm(Yte[hi], yp[hi])

    print(f"\n=== K={a.k}, SNR>=10dB: UNKNOWN threshold trade-off ===")
    print("  threshold  answered  accuracy-on-answered  wrong-answers")
    for th in [0, 0.5, 1, 2, 3, 4, 6]:
        c, _ = decide(Ssum[hi], th)
        ans = c != 5
        wrong = ((c != Yte[hi]) & ans).mean()
        print(f"  {th:9.1f}  {ans.mean():8.2%}  {(c[ans] == Yte[hi][ans]).mean():20.4f}  {wrong:12.2%}")

    th_show = 2
    c, _ = decide(Ssum[hi], th_show)
    print(f"\n=== K={a.k}, SNR>=10dB, threshold {th_show}: confusion matrix with UNKNOWN ===")
    print_cm(Yte[hi], c, k_pred=6)

    np.savez("tops_mlp_float_v2.npz", **p, layers=np.array(LAYERS), input_scale=1 / 128.0,
             k_frames=a.k)
    print("\nSaved float weights to tops_mlp_float_v2.npz")
