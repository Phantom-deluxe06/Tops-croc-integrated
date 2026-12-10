"""Corner frames + golden features for feat_extract (bit-exact model feat_extract_model.extract).
Writes data/corner/fe_smp.mem, fe_exp.mem (28 x 7-bit per frame), fe_names.txt.  Run: python3 model/gen_fe_corner.py"""
import sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(__file__))
import feat_extract_model as fm

rng = np.random.default_rng(777)
n = np.arange(256)
F = []; names = []
def add(name, x):
    F.append(np.clip(np.round(x), -8192, 8191).astype(np.int64)); names.append(name)

# the 44 DSP corner frames (same data, features this time)
raw = [int(l, 16) for l in open("data/corner/dsp_smp.mem")]
raw = np.array([v - 65536 if v >= 32768 else v for v in raw]).reshape(-1, 256)
dn = [l.split(" ", 1)[1].strip() for l in open("data/corner/dsp_names.txt")]
for i in range(raw.shape[0]): add("dsp_" + dn[i], raw[i])

# extractor-specific frames
for c in (-8192, -100, -1, 0, 1, 100, 8191): add(f"const_{c}", np.full(256, c))
add("alt_pm1", np.where(n % 2, 1, -1))
add("alt_pm8191", np.where(n % 2, 8191, -8192))
for p in (2, 4, 8, 16, 32, 64): add(f"square_period{p}", np.where((n // (p // 2)) % 2, 5000, -5000))
for f in (0.005, 0.02, 0.05, 0.10, 0.17, 0.25, 0.33, 0.40, 0.45, 0.49):   # tones across the angle bins
    add(f"tone_f{f}", 5000*np.cos(2*np.pi*f*n + 0.7))
add("chirp_up", 5000*np.cos(2*np.pi*(0.01*n + 0.2*n*n/512)))
add("chirp_down", 5000*np.cos(2*np.pi*(0.45*n - 0.2*n*n/512)))
add("fsk_08_16", 3000*np.cos(2*np.pi*np.cumsum(np.where((n//32) % 2, .16, .08))))
add("bpsk_f10", 3000*np.cos(2*np.pi*0.10*n + np.pi*((n//16) % 2)))
add("burst_in_zeros", np.where((n > 100) & (n < 140), 6000*np.cos(2*np.pi*0.12*n), 0))
add("two_bursts", np.where(((n > 20) & (n < 50)) | ((n > 180) & (n < 230)), 4000*np.cos(2*np.pi*0.2*n), 0))
add("gauss_small", rng.normal(0, 3, 256)); add("gauss_mid", rng.normal(0, 800, 256)); add("gauss_big", rng.normal(0, 4000, 256))
add("uniform_full", rng.integers(-8192, 8192, 256))
add("tone_plus_noise", 2000*np.cos(2*np.pi*0.15*n) + rng.normal(0, 300, 256))
add("am_tone", (3000 + 2500*np.cos(2*np.pi*0.02*n)) * np.cos(2*np.pi*0.2*n))
add("step_up_down", np.where((n // 64) % 2, 7000, -7000))

X = np.array(F)
E = fm.extract(X)
assert E.shape == (len(F), 28) and E.min() >= 0 and E.max() <= 127
with open("data/corner/fe_smp.mem", "w") as f:
    for v in X.flatten(): f.write(f"{int(v) & 0xFFFF:04x}\n")
with open("data/corner/fe_exp.mem", "w") as f:
    for v in E.flatten(): f.write(f"{int(v):02x}\n")
with open("data/corner/fe_names.txt", "w") as f:
    for i, s in enumerate(names): f.write(f"{i} {s}\n")
print(len(F), "frames")
