"""Corner data for ai_acc / ai_wbank (golden = model/golden_model.py).
Writes data/corner/: ai_feat.mem (N x 60 x 7b), ai_h1.mem, ai_h2.mem, ai_lg.mem (INT32 hex), ai_grp.mem (class, margin per 4-frame
group, THR=256), ai_dec.mem (decision-logic cases for a zero-weight layer 2, 13 words each).
Run: python3 model/gen_ai_corner.py"""
import sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(__file__))
import golden_model as gm

net = gm.load_network("data/rtl_data")
rng = np.random.default_rng(2024)
F = []
F.append(np.zeros(60)); F.append(np.full(60, 127)); F.append(np.where(np.arange(60) % 2, 127, 0)); F.append(np.where(np.arange(60) % 2, 0, 127))
for i in (0, 31, 32, 59):                       # single non-zero input
    v = np.zeros(60); v[i] = 127; F.append(v)
F.append(np.full(60, 1)); F.append(np.full(60, 64))
for _ in range(12): F.append(rng.integers(0, 128, 60))                 # uniform random
for _ in range(8):  F.append(rng.integers(0, 12, 60))                  # small values
for _ in range(4):  F.append(np.where(rng.random(60) < .15, 127, 0))   # sparse high
# real golden-test feature vectors
tv = [int(l, 16) for l in open("data/tv/tv_features.mem") if l.strip() and not l.startswith("//")]
tv = np.array(tv).reshape(-1, 60)
for i in range(4, 4 + 8): F.append(tv[i])
while len(F) % 4: F.append(tv[len(F)])
X = np.array(F, dtype=np.int64)
assert X.shape[1] == 60 and X.min() >= 0 and X.max() <= 127
h1, h2, lg = gm.mlp(net, X)
N = len(X)
print("vectors:", N, " hidden clamp-high h1:", int((h1 == 127).sum()), " clamp-low h1:", int((h1 == 0).sum()),
      " h2 high/low:", int((h2 == 127).sum()), int((h2 == 0).sum()))
w = lambda name, arr, fmt: open(f"data/corner/{name}", "w").write("".join(fmt(int(v)) + "\n" for v in arr.flatten()))
w("ai_feat.mem", X, lambda v: f"{v:02x}")
w("ai_h1.mem", h1, lambda v: f"{v:02x}")
w("ai_h2.mem", h2, lambda v: f"{v:02x}")
w("ai_lg.mem", lg, lambda v: f"{v & 0xFFFFFFFF:08x}")
G = []
for g in range(N // 4):
    ssum = lg[g*4:g*4+4].sum(axis=0, keepdims=True)
    c, m = gm.decide(ssum, 256); G += [int(c[0]), int(m[0]) & 0xFFFFFFFF]
w("ai_grp.mem", np.array(G), lambda v: f"{v:08x}")

# decision-logic cases (layer-2 weights zero, logit = bias, 4 identical frames -> score = 4*bias)
cases = [([0,0,0,0,0],256), ([0,0,0,0,0],0), ([100,0,0,0,0],256), ([64,0,0,0,0],256), ([64,0,0,0,0],257), ([63,0,0,0,0],256),
         ([50,50,10,0,0],0), ([50,50,10,0,0],1), ([0,0,0,50,50],0), ([-10,-20,-30,-40,-50],256), ([-10,-20,-30,-40,-50],40),
         ([0,0,300,0,0],256), ([0,0,0,0,1000],256), ([500_000_000,-500_000_000,0,0,0],256), ([0,0,300,0,0],0xFFFFFFFF),
         ([500_000_000,-500_000_000,0,0,0],0xFFFFFFFF), ([-1,-1,7,7,3],0), ([1,-500_000_000,-500_000_000,-500_000_000,-500_000_000],256),
         ([5,4,3,2,1],4), ([5,4,3,2,1],5), ([-5,-4,-3,-2,-1],4), ([-5,-4,-3,-2,-1],5)]
for _ in range(10): cases.append((list(rng.integers(-100000, 100000, 5)), int(rng.choice([0, 1, 256, 1000, 100000]))))
with open("data/corner/ai_dec.mem", "w") as f:
    for b2, thr in cases:
        s = np.array(b2, dtype=np.int64) * 4
        assert np.all(np.abs(s) < 2**31)
        c, m = gm.decide(s[None, :], np.int64(thr))
        words = [b & 0xFFFFFFFF for b in b2] + [thr & 0xFFFFFFFF, int(c[0]), int(m[0]) & 0xFFFFFFFF] + [int(v) & 0xFFFFFFFF for v in s]
        f.write("\n".join(f"{v:08x}" for v in words) + "\n")
print("decision cases:", len(cases))
open("data/corner/ai_meta.txt", "w").write(f"{N} {len(cases)}\n")
