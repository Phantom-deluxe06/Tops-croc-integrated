"""Generate DSP corner-case frames + golden expectations (uses the bit-exact model).
Outputs (data/corner/): dsp_smp.mem (16-bit hex, N*256 lines), dsp_bands.mem (7-bit hex, N*32),
dsp_shift.mem (N), dsp_peak.mem (N). Run:  python3 model/gen_dsp_corner.py"""
import sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(__file__))
import tops_dsp_model as m

rng = np.random.default_rng(12345)
n = np.arange(256)
F = []; names = []
def add(name, x):
    x = np.clip(np.round(x), -8192, 8191).astype(np.int64)
    F.append(x); names.append(name)

add("zeros", np.zeros(256))
add("dc_pos_max", np.full(256, 8191))
add("dc_neg_max", np.full(256, -8192))
add("nyquist_full", np.where(n % 2 == 0, 8191, -8192))
imp = np.zeros(256); imp[0] = 8191; add("impulse_at_0", imp)
imp = np.zeros(256); imp[255] = -8192; add("impulse_at_255_neg", imp)
add("rand_pm1", rng.integers(-1, 2, 256))
add("dc_one", np.full(256, 1))
add("sine_bin10_amp4096", 4096*np.sin(2*np.pi*10*n/256) + rng.normal(0, 3, 256))
add("sine_bin50_amp100", 100*np.sin(2*np.pi*50*n/256))
add("uniform_fullscale", rng.integers(-8192, 8192, 256))
add("gauss_sigma2000", rng.normal(0, 2000, 256))
add("ramp", np.linspace(-8192, 8191, 256))
add("sine_bin127_amp8000", 8000*np.sin(2*np.pi*127*n/256 + 0.3))
add("sine_bin1_amp8191", 8191*np.sin(2*np.pi*1*n/256))
add("two_tones", 3000*np.sin(2*np.pi*20*n/256) + 3000*np.sin(2*np.pi*90*n/256))
add("chirp", 6000*np.sin(2*np.pi*(2*n + (60/256)*n*n/2)/256))
for k in range(14):                      # AGC shift sweep: single impulse of peak 2^k
    imp = np.zeros(256); imp[128] = -8192 if k == 13 else (1 << k); add(f"impulse_peak_2^{k}", imp)
for k in range(1, 14):                   # peak exactly 2^k - 1 (msb edge), random content
    a = (1 << k) - 1
    x = rng.integers(-a, a + 1, 256); x[rng.integers(0, 256)] = a if rng.random() < .5 else -a
    add(f"random_peak_2^{k}-1", x)

X = np.array(F)                           # (N,256)
bands, sh = m.dsp_bands(X)
peak = np.abs(X).max(axis=1)
os.makedirs("data/corner", exist_ok=True)
with open("data/corner/dsp_smp.mem", "w") as f:
    for v in X.flatten(): f.write(f"{int(v) & 0xFFFF:04x}\n")
with open("data/corner/dsp_bands.mem", "w") as f:
    for v in bands.flatten(): f.write(f"{int(v):02x}\n")
with open("data/corner/dsp_shift.mem", "w") as f:
    for v in sh: f.write(f"{int(v):x}\n")
with open("data/corner/dsp_peak.mem", "w") as f:
    for v in peak: f.write(f"{int(v):04x}\n")
with open("data/corner/dsp_names.txt", "w") as f:
    for i, s in enumerate(names): f.write(f"{i} {s}\n")
print(len(F), "frames; AGC shifts covered:", sorted(set(int(s) for s in sh)))
