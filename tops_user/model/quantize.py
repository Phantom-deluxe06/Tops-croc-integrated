"""
quantize.py - Phase 3: float network -> INT8 network (shift-only requant)
=========================================================================

THE IDEA
--------
Hardware has no floating point. So every number is stored as an integer and
we remember, separately, a fixed SCALE for it:   real_value = int * 2^-f
(f = number of "fraction bits"). Because all scales are powers of two,
changing scale is just a SHIFT - no multipliers, no dividers.

    input  x_int  : 0..127,           real = x_int * 2^-7     (f_x = 7)
    weight w_int  : -127..127 (INT8), real = w_int * 2^-fw     (per layer)
    product sum   : acc = sum(x_int * w_int) has scale 2^-(f_x + fw)
    bias   b_int  : INT32, stored directly at the accumulator scale
    next layer    : y_int = clamp( (acc + round) >> SHIFT , 0, 127 )
                    SHIFT = f_x + fw - f_y   -> y has scale 2^-f_y
                    clamp at 0 IS the ReLU, clamp at 127 = INT8 saturation
    last layer    : no shift, no ReLU - the INT32 'acc' values are the scores

HOW THE SCALES ARE CHOSEN
-------------------------
* fw: biggest f such that the largest |weight| * 2^f still fits in 127
* f_y: run the training data through the network and pick the biggest f
  such that (almost) all activations * 2^f fit in 127 ("calibration").
  A rare larger value just saturates at 127 - harmless.

STEP 2 - QUANTIZATION-AWARE TRAINING (QAT)
-------------------------------------------
Plain rounding ("post-training quantization") lost ~0.6% accuracy. QAT fixes
most of that: we keep training the float weights for a few epochs, but the
FORWARD pass uses the rounded INT8 weights and rounded/clamped activations,
exactly as the chip will. The backward pass pretends rounding wasn't there
("straight-through estimator"). The weights learn to sit where rounding hurts
least. The scales (FW, FY, SHIFT) found in step 1 are kept fixed.

Run:  python3 quantize.py           -> tops_mlp_int8.npz + accuracy report
"""
import numpy as np

CLASS_SHORT = ["RADAR", "FSK", "PSK", "JAMMER", "NOISE"]
F_X = 7                       # input fraction bits (u8 0..127 means 0..0.99)


# -----------------------------------------------------------------------------
# Integer inference = THE GOLDEN REFERENCE. The RTL must match this exactly.
# -----------------------------------------------------------------------------
def rshift_round(acc, sh):
    """Arithmetic right shift with round-half-up: (acc + 2^(sh-1)) >>> sh."""
    return (acc + (1 << (sh - 1))) >> sh


def int_forward(q, x_u8, return_all=False):
    """x_u8: (N,60) ints 0..127. Returns INT32 logits (N,5)."""
    a = np.asarray(x_u8, dtype=np.int64)
    acts = [a]
    for i in range(3):
        acc = a @ q[f"W{i}"].T + q[f"B{i}"]            # MAC loop + bias
        if i < 2:
            a = np.clip(rshift_round(acc, int(q[f"SH{i}"])), 0, 127)   # requant+ReLU
        else:
            a = acc                                     # logits stay INT32
        acts.append(a)
    return (a, acts) if return_all else a


def decide(score_sum, thr_int):
    """argmax (lowest index wins a tie) + UNKNOWN (5) if margin < threshold."""
    s = np.sort(score_sum, axis=1)
    margin = s[:, -1] - s[:, -2]
    cls = np.argmax(score_sum, axis=1)
    return np.where(margin < thr_int, 5, cls), margin


# -----------------------------------------------------------------------------
def quantize(p, calib_x, pct):
    q = {}
    f_in = F_X
    a = calib_x.astype(np.int64)
    for i in range(3):
        W, b = p[f"W{i}"], p[f"b{i}"]
        fw = int(np.floor(np.log2(127 / np.abs(W).max())))
        q[f"W{i}"] = np.clip(np.round(W * 2 ** fw), -127, 127).astype(np.int64)
        q[f"B{i}"] = np.round(b * 2 ** (f_in + fw)).astype(np.int64)
        q[f"FW{i}"] = fw
        acc = a @ q[f"W{i}"].T + q[f"B{i}"]
        if i < 2:
            real = acc * 2.0 ** -(f_in + fw)
            top = np.percentile(real[real > 0], pct) if np.any(real > 0) else 1.0
            f_out = int(np.floor(np.log2(127 / top)))
            sh = f_in + fw - f_out
            assert sh >= 1, "shift must be >= 1"
            q[f"SH{i}"] = sh
            q[f"FY{i}"] = f_out
            a = np.clip(rshift_round(acc, sh), 0, 127)
            f_in = f_out
        else:
            q["F_LOGIT"] = f_in + fw          # logits real = int * 2^-F_LOGIT
    return q


def fq(v, f, lo, hi):
    """Fake-quantize: round-half-up to the grid 2^-f, clamp to [lo, hi] ints."""
    return np.clip(np.floor(v * 2.0 ** f + 0.5), lo, hi) * 2.0 ** -f


def qat(p, q, X, Y, epochs, lr, batch=256, seed=1):
    """Fine-tune float weights with INT8 rounding in the forward pass."""
    rng = np.random.default_rng(seed)
    p = {k: v.copy() for k, v in p.items() if k[0] in "Wb"}
    m = {k: np.zeros_like(v) for k, v in p.items()}
    v2 = {k: np.zeros_like(v) for k, v in p.items()}
    t = 0
    for ep in range(epochs):
        perm = rng.permutation(len(X))
        lr_ep = lr * 0.5 * (1 + np.cos(np.pi * ep / epochs))
        for s0 in range(0, len(X), batch):
            idx = perm[s0:s0 + batch]
            a = X[idx] / 128.0
            cache, f_in = [a], F_X
            for i in range(3):
                fw = q[f"FW{i}"]
                Wq = fq(p[f"W{i}"], fw, -127, 127)
                bq = np.floor(p[f"b{i}"] * 2.0 ** (f_in + fw) + 0.5) * 2.0 ** -(f_in + fw)
                z = a @ Wq.T + bq
                if i < 2:
                    fy = q[f"FY{i}"]
                    a = fq(z, fy, 0, 127)
                    cache.append((z, fy))
                    cache.append(a)
                    f_in = fy
                else:
                    out = z
            # softmax cross-entropy
            o = out - out.max(1, keepdims=True)
            pr = np.exp(o); pr /= pr.sum(1, keepdims=True)
            g = pr; g[np.arange(len(idx)), Y[idx]] -= 1; g /= len(idx)
            grads = {}
            acts = [cache[0], cache[2], cache[4]]
            for i in (2, 1, 0):
                grads[f"W{i}"] = g.T @ acts[i]
                grads[f"b{i}"] = g.sum(0)
                if i > 0:
                    z, fy = cache[2 * i - 1]
                    Wq = fq(p[f"W{i}"], q[f"FW{i}"], -127, 127)
                    pass_mask = (z > 0) & (z < 127 * 2.0 ** -fy)     # STE through clamp
                    g = (g @ Wq) * pass_mask
            t += 1
            for k in p:
                m[k] = 0.9 * m[k] + 0.1 * grads[k]
                v2[k] = 0.999 * v2[k] + 0.001 * grads[k] ** 2
                p[k] -= lr_ep * (m[k] / (1 - 0.9 ** t)) / (np.sqrt(v2[k] / (1 - 0.999 ** t)) + 1e-8)
    return p


def requantize_fixed(p, q):
    """Round the QAT-trained float weights with the SAME fixed scales."""
    q2 = dict(q)
    f_in = F_X
    for i in range(3):
        fw = q[f"FW{i}"]
        q2[f"W{i}"] = np.clip(np.floor(p[f"W{i}"] * 2.0 ** fw + 0.5), -127, 127).astype(np.int64)
        q2[f"B{i}"] = np.floor(p[f"b{i}"] * 2.0 ** (f_in + fw) + 0.5).astype(np.int64)
        if i < 2:
            f_in = q[f"FY{i}"]
    return q2


def acc_bound_bits(q):
    """Worst-case accumulator size for ANY input 0..127 (not just our data)."""
    bits = []
    for i in range(3):
        worst = 127 * np.abs(q[f"W{i}"]).sum(1) + np.abs(q[f"B{i}"])
        bits.append(int(np.ceil(np.log2(worst.max() + 1))) + 1)   # +1 sign
    return bits


def evaluate(q, F, Y, snr, K, thr_float_list):
    N = len(Y)
    L = np.stack([int_forward(q, F[:, k]) for k in range(F.shape[1])], 1)
    hi = np.isnan(snr) | (snr >= 10)
    S = L[:, :K].sum(1)
    res = {"k1_hi": (L[:, 0].argmax(1)[hi] == Y[hi]).mean(),
           "kK_all": (S.argmax(1) == Y).mean(),
           "kK_hi": (S.argmax(1)[hi] == Y[hi]).mean(), "thr": []}
    for t in thr_float_list:
        ti = int(round(t * 2 ** q["F_LOGIT"]))
        c, _ = decide(S[hi], ti)
        ans = c != 5
        res["thr"].append((t, ti, ans.mean(), (c[ans] == Y[hi][ans]).mean(), ((c != Y[hi]) & ans).mean()))
    return res, L


if __name__ == "__main__":
    import train_mlp as T
    d = np.load("tops_dataset_v2.npz")
    F, Y, snr = d["features"].astype(np.int64), d["labels"], d["snr_db"]
    N = len(Y)
    n_tr = int(0.8 * N)
    p = dict(np.load("tops_mlp_float_v2.npz"))
    K = int(p["k_frames"])

    # float reference on the same test set
    Fte, Yte, snr_te = F[n_tr:], Y[n_tr:], snr[n_tr:]
    hi = np.isnan(snr_te) | (snr_te >= 10)
    Sf = sum(T.logits(p, Fte[:, k] / 128.0) for k in range(K))
    print(f"FLOAT model : K={K}, SNR>=10dB accuracy = {(Sf.argmax(1)[hi] == Yte[hi]).mean():.4f}")

    # calibration uses TRAINING data only
    calib = F[:n_tr].reshape(-1, F.shape[2])[::7]
    best = None
    for pct in (99.0, 99.9, 99.99, 100.0):
        q = quantize(p, calib, pct)
        # choose the calibration setting on a slice of TRAINING data (never test)
        r, _ = evaluate(q, F[:4000], Y[:4000], snr[:4000], K, [])
        print(f"  calibration percentile {pct:6.2f}: SH={q['SH0']},{q['SH1']}  train-slice acc {r['kK_hi']:.4f}")
        if best is None or r["kK_hi"] > best[0]:
            best = (r["kK_hi"], pct, q)
    _, pct, q = best
    print(f"chosen percentile: {pct}")

    r0, _ = evaluate(q, Fte, Yte, snr_te, K, [])
    print(f"INT8 before QAT: K={K} SNR>=10dB {r0['kK_hi']:.4f}")

    print("Running quantization-aware training ...")
    Xtr = F[:n_tr].reshape(-1, F.shape[2]).astype(np.float64)
    Ytr = np.repeat(Y[:n_tr], F.shape[1])
    pq = qat(p, q, Xtr, Ytr, epochs=20, lr=5e-4)
    q = requantize_fixed(pq, q)

    r, _ = evaluate(q, Fte, Yte, snr_te, K, [0, 1, 2, 3, 4, 6])
    print(f"\nINT8 after QAT: 1 frame SNR>=10dB {r['k1_hi']:.4f} | K={K} all SNR {r['kK_all']:.4f} | K={K} SNR>=10dB {r['kK_hi']:.4f}")
    print("\nUNKNOWN threshold (INT8, K=4, SNR>=10dB)")
    print("  thr(float) thr(int)  answered  acc-on-answered  wrong")
    for t, ti, ans, acc, wrong in r["thr"]:
        print(f"  {t:9.1f} {ti:8d}  {ans:8.2%}  {acc:15.4f}  {wrong:6.2%}")

    bits = acc_bound_bits(q)
    print("\nScales:  FW =", [q[f'FW{i}'] for i in range(3)], " FY =", [q['FY0'], q['FY1']],
          " SHIFT =", [q['SH0'], q['SH1']], " F_LOGIT =", q["F_LOGIT"])
    print("Worst-case accumulator bits per layer (any input):", bits,
          f"; {K}-frame score sum needs {bits[2] + int(np.ceil(np.log2(K)))} bits")

    np.savez("tops_mlp_int8.npz", **q, K=K, F_X=F_X, layers=p["layers"])
    print("Saved tops_mlp_int8.npz")
