"""Level-2 constrained-random stimulus + golden results for the full TOPS chain.
Fresh signals from the training generators (new seed = signals the network never saw) plus ~20 % stress
signals (tiny, clipped, DC offset, silence, class change mid-signal). Each signal = 4 frames = 1024 samples
and gets its own random UNKNOWN threshold.
Writes data/l2/s<seed>/: adc.mem (1024 x 16b per signal), bands.mem (4x32 x 7b), extract.mem (4x28 x 7b),
shift.mem (4 per signal), dec.mem (per signal: thr, class, margin, score0..4 as 32-bit hex), meta.txt
Run:  python3 model/gen_l2_random.py --seed 1 --n 100"""
import argparse, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_dataset as gd
import golden_model as gm
from tops_dsp_model import dsp_bands
from feat_extract_model import extract

ap = argparse.ArgumentParser()
ap.add_argument("--seed", type=int, default=1)
ap.add_argument("--n", type=int, default=100)
ap.add_argument("--out", default=None)
a = ap.parse_args()
rng = np.random.default_rng(1000 + a.seed)
net = gm.load_network(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data", "rtl_data"))
T = 4 * 256
sigs, kinds = [], []
for s in range(a.n):
    c = int(rng.integers(0, 5))
    x, sub, _ = gd.GENERATORS[c](rng, T)
    kind = f"{gd.CLASS_NAMES[c]}/{sub}"
    r = rng.random()
    if r < 0.04:   x = x * 10 ** rng.uniform(-4, -2); kind += "+tiny"
    elif r < 0.08: x = x * rng.uniform(5, 50);         kind += "+clipped"
    elif r < 0.12: x = x + rng.uniform(-4000, 4000);   kind += "+dc"
    elif r < 0.14: x = np.zeros(T);                    kind = "silence"
    elif r < 0.20:
        c2 = int(rng.integers(0, 5)); y, sub2, _ = gd.GENERATORS[c2](rng, T)
        x = np.concatenate([x[:512], y[512:]]);        kind += f"->{gd.CLASS_NAMES[c2]}"
    sigs.append(gd.to_adc(x)); kinds.append(kind)
X = np.array(sigs)                                       # (n, 1024)
F = X.reshape(-1, 256)                                   # (4n, 256)
bands, shift = dsp_bands(F)
ext = extract(F)
feats = np.concatenate([bands, ext], axis=1)
_, _, lg = gm.mlp(net, feats)
thr_choices = [0, 1, 64, 256, 256, 256, 512, 2000]
out = a.out or os.path.join("data", "l2", f"s{a.seed}")
os.makedirs(out, exist_ok=True)
dec = []
for s in range(a.n):
    thr = int(rng.choice(thr_choices)) if rng.random() < 0.85 else int(rng.integers(0, 6000))
    ssum = lg[4*s:4*s+4].sum(axis=0)
    cls, m = gm.decide(ssum[None, :], thr)
    dec += [thr, int(cls[0]), int(m[0])] + [int(v) for v in ssum]
w = lambda name, arr, fmt: open(os.path.join(out, name), "w").write("".join(fmt(int(v)) + "\n" for v in np.ravel(arr)))
w("adc.mem", X, lambda v: f"{v & 0xFFFF:04x}")
w("bands.mem", bands, lambda v: f"{v:02x}")
w("extract.mem", ext, lambda v: f"{v:02x}")
w("shift.mem", shift, lambda v: f"{v:x}")
w("dec.mem", np.array(dec), lambda v: f"{v & 0xFFFFFFFF:08x}")
with open(os.path.join(out, "meta.txt"), "w") as f:
    f.write(f"{a.n}\n")
    for s, k in enumerate(kinds): f.write(f"{s} {k}\n")
d = np.array(dec).reshape(a.n, 8)
print(f"seed {a.seed}: {a.n} signals -> {out}; decided classes {np.bincount(d[:,1], minlength=6).tolist()}, "
      f"AGC shifts seen {sorted(set(int(v) for v in shift))}")
