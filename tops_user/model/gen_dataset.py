"""
gen_dataset.py - Synthetic RF dataset for the TOPS AI accelerator
=================================================================

WHAT IT DOES
------------
1. Generates many randomized examples of each of the 5 classes as real IF
   samples at the ADC (fs = 1 MHz, 14-bit, so +/-8191 counts).
2. Cuts each signal into 5 consecutive 256-sample frames.
3. For every frame computes the 60 features the chip will produce, with the
   exact integer math of the hardware:
     32 log band energies     <- DSP v2           (tops_dsp_model.py)
     28 time + inst.-freq.    <- feature extractor (feat_extract_model.py)
4. Saves everything to tops_dataset_v2.npz

WHY RANDOMIZE SO MUCH
---------------------
Before, the accelerator was tuned on ONE example per class, so it learned
"FSK is at bin ~20". A real FSK signal can sit at any carrier frequency. By
randomizing carrier, symbol rate, pulse width, SNR, amplitude, phase,
etc., the network is forced to learn the SHAPE of each class's
spectrum, not one lucky number.

Class IDs (same as the existing RTL):
    0 = RADAR_PULSE   1 = COMM_FSK   2 = COMM_PSK   3 = JAMMER   4 = NOISE

Run:  python3 gen_dataset.py            (default 5000 signals per class)
      python3 gen_dataset.py --per-class 8000 --seed 7
"""
import argparse
import numpy as np
from tops_dsp_model import dsp_bands, FRAME_LEN
from feat_extract_model import extract

CLASS_NAMES = ["RADAR_PULSE", "COMM_FSK", "COMM_PSK", "JAMMER", "NOISE"]
ADC_MAX = 8191                     # 14-bit signed ADC


# -----------------------------------------------------------------------------
# Small helpers
# -----------------------------------------------------------------------------
def log_uniform(rng, lo, hi):
    return float(np.exp(rng.uniform(np.log(lo), np.log(hi))))


def add_noise(rng, sig, snr_db):
    """Add white Gaussian noise for a given SNR (relative to signal power)."""
    p = np.mean(sig ** 2) + 1e-12
    sigma = np.sqrt(p / (10 ** (snr_db / 10)))
    return sig + rng.normal(0, sigma, sig.shape)


def to_adc(x):
    """Round and clip like a real 14-bit ADC (clipping = saturation)."""
    return np.clip(np.round(x), -ADC_MAX - 1, ADC_MAX).astype(np.int64)


# -----------------------------------------------------------------------------
# Signal generators. Frequencies are normalized: f/fs, valid range 0..0.5.
# One FFT bin = 1/256 = 0.0039 (about 3.9 kHz at fs = 1 MHz).
# Each returns (samples_float, subtype_string, snr_db)
# -----------------------------------------------------------------------------
def gen_radar(rng, n):
    A = log_uniform(rng, 200, 7000)
    fc = rng.uniform(0.03, 0.47)
    pw = int(rng.integers(2, 31))                    # pulse width, samples (us)
    pri = int(rng.integers(max(3 * pw, 20), 121))    # pulse repetition interval
    t0 = int(rng.integers(0, pri))
    t = np.arange(n)
    in_pulse = ((t + t0) % pri) < pw
    tp = (t + t0) % pri                              # time inside the pulse
    if rng.random() < 0.5:
        sub = "pulsed_CW"
        phase = 2 * np.pi * fc * t
    else:
        sub = "pulsed_LFM"
        bw = rng.uniform(0.01, 0.12)
        k = bw / max(pw, 1)                          # chirp slope
        f0 = np.clip(fc - bw / 2, 0.01, 0.49)
        phase = 2 * np.pi * (f0 * tp + 0.5 * k * tp ** 2)
    sig = A * in_pulse * np.cos(phase + rng.uniform(0, 2 * np.pi))
    snr = rng.uniform(0, 30)
    # SNR defined on the pulse (on-time) power
    p_on = (A ** 2) / 2
    sigma = np.sqrt(p_on / 10 ** (snr / 10))
    return sig + rng.normal(0, sigma, n), sub, snr


def gen_fsk(rng, n):
    A = log_uniform(rng, 200, 7000)
    M = int(rng.choice([2, 4]))
    sps = int(rng.integers(8, 65))                   # samples per symbol
    df = rng.uniform(0.01, 0.08)                     # tone spacing
    span = df * (M - 1)
    fc = rng.uniform(0.02 + span / 2, 0.48 - span / 2)
    nsym = n // sps + 2
    syms = rng.integers(0, M, nsym)
    freqs = fc + (syms - (M - 1) / 2) * df
    f_inst = np.repeat(freqs, sps)[:n]
    phase = 2 * np.pi * np.cumsum(f_inst)            # continuous-phase FSK
    sig = A * np.cos(phase + rng.uniform(0, 2 * np.pi))
    snr = rng.uniform(3, 30)
    return add_noise(rng, sig, snr), f"{M}FSK", snr


def gen_psk(rng, n):
    A = log_uniform(rng, 200, 7000)
    M = int(rng.choice([2, 4, 8]))
    sps = int(rng.integers(2, 33))
    fc = rng.uniform(0.05, 0.45)
    nsym = n // sps + 2
    sym_phase = 2 * np.pi * rng.integers(0, M, nsym) / M
    ph = np.repeat(sym_phase, sps)[:n]
    if rng.random() < 0.5:                           # optional pulse smoothing
        k = max(sps // 2, 1)
        iq = np.exp(1j * ph)
        iq = np.convolve(iq, np.ones(k) / k, mode="same")
        mod = np.abs(iq) * np.cos(2 * np.pi * fc * np.arange(n) + np.angle(iq))
        sub = f"{M}PSK_shaped"
    else:
        mod = np.cos(2 * np.pi * fc * np.arange(n) + ph)
        sub = f"{M}PSK_rect"
    sig = A * mod
    snr = rng.uniform(3, 30)
    return add_noise(rng, sig, snr), sub, snr


def gen_jammer(rng, n):
    A = log_uniform(rng, 1000, 8000)                 # jammers are strong
    t = np.arange(n)
    kind = rng.choice(["barrage", "swept", "multitone", "spot_noise"])
    if kind == "barrage":                            # wideband noise jammer
        bw = rng.uniform(0.15, 0.45)
        fc = rng.uniform(0.02 + bw / 2, 0.48 - bw / 2) if bw < 0.44 else 0.25
        spec = np.fft.rfft(rng.normal(0, 1, n))
        f = np.fft.rfftfreq(n)
        spec[(f < fc - bw / 2) | (f > fc + bw / 2)] = 0
        sig = np.fft.irfft(spec, n)
    elif kind == "spot_noise":                       # narrower noise jammer
        bw = rng.uniform(0.04, 0.15)
        fc = rng.uniform(0.02 + bw / 2, 0.48 - bw / 2)
        spec = np.fft.rfft(rng.normal(0, 1, n))
        f = np.fft.rfftfreq(n)
        spec[(f < fc - bw / 2) | (f > fc + bw / 2)] = 0
        sig = np.fft.irfft(spec, n)
    elif kind == "swept":                            # fast sawtooth chirp
        bw = rng.uniform(0.1, 0.45)
        f0 = rng.uniform(0.02, 0.48 - bw)
        period = int(rng.integers(32, 257))
        tt = (t + rng.integers(0, period)) % period
        f_inst = f0 + bw * tt / period
        sig = np.cos(2 * np.pi * np.cumsum(f_inst))
    else:                                            # comb of many tones
        nt = int(rng.integers(6, 17))
        f0 = rng.uniform(0.02, 0.2)
        sp = rng.uniform(0.01, (0.47 - f0) / nt)
        sig = sum(np.cos(2 * np.pi * (f0 + i * sp) * t + rng.uniform(0, 2 * np.pi))
                  for i in range(nt))
    sig = A * sig / (np.max(np.abs(sig)) + 1e-12)
    snr = rng.uniform(10, 40)
    return add_noise(rng, sig, snr), kind, snr


def gen_noise(rng, n):
    sigma = log_uniform(rng, 10, 2500)
    x = rng.normal(0, sigma, n)
    if rng.random() < 0.3:                           # some colored noise
        k = int(rng.integers(2, 6))
        x = np.convolve(x, np.ones(k) / np.sqrt(k), mode="same")
        return x, "colored", float("nan")
    return x, "white", float("nan")


GENERATORS = [gen_radar, gen_fsk, gen_psk, gen_jammer, gen_noise]


# -----------------------------------------------------------------------------
# v2 feature vector, per 256-sample frame (60 values, each 0..127):
#   [0:32]   DSP v2: 32 log band energies          (tops_dsp_model.dsp_bands)
#   [32:42]  extractor: 10 time features           (feat_extract_model)
#   [42:59]  extractor: 17-bin inst.-freq. histogram
#   [59]     extractor: phase-jump count
# -----------------------------------------------------------------------------
NUM_FEATS = 60
FEATURE_NAMES = ([f"band{i}" for i in range(32)] +
                 ["t_burst", "t_peakE", "t_zcspread", "t_zcsum", "t_zcjump", "t_totE",
                  "t_envvar", "t_envjump", "t_zc8spread", "t_zc8jump"] +
                 [f"if{i}" for i in range(16)] + ["if_neg", "if_jumps"])


def build(per_class, seed, frames, keep_adc):
    rng = np.random.default_rng(seed)
    total = FRAME_LEN * frames
    N = per_class * len(GENERATORS)
    sig = np.zeros((N, total), dtype=np.int64)
    labels = np.zeros(N, dtype=np.int64)
    subtypes, snrs = [], []
    i = 0
    for c, gen in enumerate(GENERATORS):
        for _ in range(per_class):
            x, sub, snr = gen(rng, total)
            sig[i] = to_adc(x)
            labels[i] = c
            subtypes.append(f"{CLASS_NAMES[c]}/{sub}")
            snrs.append(snr)
            i += 1
    perm = rng.permutation(N)                       # shuffle signals (not frames)
    sig, labels = sig[perm], labels[perm]
    subtypes, snrs = np.array(subtypes)[perm], np.array(snrs)[perm]

    # The v2 AGC (shift normalization) has no memory between frames, so no
    # warm-up frames are needed: every frame is processed on its own.
    feats = np.zeros((N, frames, NUM_FEATS), dtype=np.uint8)
    for k in range(frames):
        fr = sig[:, k * FRAME_LEN:(k + 1) * FRAME_LEN]
        b, _ = dsp_bands(fr)
        feats[:, k, :32] = b
        feats[:, k, 32:] = extract(fr)
    out = dict(features=feats, labels=labels, subtypes=subtypes, snr_db=snrs,
               class_names=np.array(CLASS_NAMES), feature_names=np.array(FEATURE_NAMES))
    # Raw ADC samples of the LAST keep_adc signals (they are in the test
    # split) -> end-to-end RTL test vectors (ADC -> class) in Phase 5.
    s0 = N - keep_adc
    out["adc_signal_index"] = np.arange(s0, N)
    out["adc_frames"] = sig[s0:].reshape(keep_adc, frames, FRAME_LEN).astype(np.int16)
    return out


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--per-class", type=int, default=5000)
    ap.add_argument("--frames", type=int, default=5, help="consecutive frames kept per signal")
    ap.add_argument("--keep-adc", type=int, default=1000)
    ap.add_argument("--seed", type=int, default=2026)
    ap.add_argument("--out", default="tops_dataset_v2.npz")
    a = ap.parse_args()
    d = build(a.per_class, a.seed, a.frames, a.keep_adc)
    np.savez_compressed(a.out, **d)
    print(f"Saved {len(d['labels'])} signals x {a.frames} frames x {NUM_FEATS} features to {a.out}")
    for c, nme in enumerate(CLASS_NAMES):
        print(f"  {c} {nme:12s} n={(d['labels'] == c).sum()}")
