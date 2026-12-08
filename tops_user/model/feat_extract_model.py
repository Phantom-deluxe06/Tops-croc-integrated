"""
feat_extract_model.py - Bit-exact model of the NEW feature-extractor block
=========================================================================

Sits next to the DSP and reads the SAME 256 ADC samples (aligned by the DSP's
'collecting' signal). Produces 28 values, each 0..127, for the AI-Acc:

  A) 10 time features      - bursts, envelope changes, zero-crossing changes
  B) 17 inst.-freq. bins   - histogram of how much the signal's phase turns
                             per sample (16 bins over 0..180 deg + 1 bin for
                             negative turns) - separates FSK from PSK
  C)  1 phase-jump count   - how often the turn-per-sample changes abruptly

Everything is integer: adders, counters, comparators, one shared multiplier.

HOW (B) WORKS
-------------
1. Hilbert FIR (31 taps, Q15 coefficients) turns the real samples x[n] into
   Q[n]. With I[n] = x[n-15] (delay to line up with the filter) we get a
   complex sample z[n] = I + jQ  -> an arrow rotating at the signal frequency.
2. Phase step: p = z[n] * conj(z[n-1])
        Re = I1*I0 + Q1*Q0,   Im = Q1*I0 - I1*Q0
   The ANGLE of p = how far the arrow turned in one sample = inst. frequency.
3. Angle -> one of 16 sectors of 11.25 deg over 0..180 deg (+ bin 16 for
   negative angles) using only sign checks and 7 comparisons against
   tan(11.25*k) scaled by 128.
4. 17 counters build the histogram.
   FSK  -> a few tall bars (one per tone)
   PSK  -> one tall bar (the carrier) + scattered counts at symbol flips
   Noise-> flat histogram
"""
import numpy as np
from tops_dsp_model import lg4

FRAME = 256

# -----------------------------------------------------------------------------
# A) time features (unchanged from v1, see gen_dataset.py history)
# -----------------------------------------------------------------------------
def time_features(frame):
    x = np.asarray(frame, dtype=np.int64)
    N = x.shape[0]
    neg = (x < 0).astype(np.int64)                  # sign bit
    flip = np.zeros_like(neg)
    flip[:, 1:] = neg[:, 1:] != neg[:, :-1]         # sign change vs previous sample
    be = (x * x).reshape(N, 16, 16).sum(2)           # block energy, 16 blocks
    am = np.abs(x).reshape(N, 16, 16).max(2)         # block peak |x|
    zc16 = flip.reshape(N, 16, 16).sum(2)            # zero crossings, 16 blocks
    zc8 = flip.reshape(N, 32, 8).sum(2)              # zero crossings, 32 blocks
    t = np.stack([
        np.clip(lg4(be.max(1)) - lg4(be.min(1)), 0, 127),   # energy burstiness (radar)
        lg4(be.max(1)),                                      # peak block energy
        zc16.max(1) - zc16.min(1),                           # frequency spread over time
        zc16.sum(1) >> 1,                                    # average frequency
        np.abs(np.diff(zc16, axis=1)).sum(1) >> 1,           # frequency jumps
        lg4(be.sum(1)),                                      # total energy
        np.clip(lg4(am.max(1)) - lg4(am.min(1)), 0, 127),   # envelope variation
        lg4(np.abs(np.diff(am, axis=1)).sum(1)),             # envelope jumps
        zc8.max(1) - zc8.min(1),
        np.abs(np.diff(zc8, axis=1)).sum(1) >> 1,
    ], axis=1)
    return np.clip(t, 0, 127)

# -----------------------------------------------------------------------------
# B) Hilbert FIR coefficients (Q15). Odd taps only (even taps are 0) and
#    antisymmetric -> only 8 distinct magnitudes need storing.
# -----------------------------------------------------------------------------
HILB_TAPS = 31
HILB_DELAY = 15
_n = np.arange(HILB_TAPS) - HILB_DELAY
_h = np.zeros(HILB_TAPS)
_odd = (_n % 2) != 0
_h[_odd] = 2.0 / (np.pi * _n[_odd])
_h *= np.hamming(HILB_TAPS)
HILB_COEF = np.round(_h * 32768).astype(np.int64)   # Q15 signed

VALID_START = HILB_TAPS - 1      # first n where the delay line is full (30)

def hilbert_iq(frame):
    """Returns I, Q (N,256) integer. Delay line is cleared at frame start;
    only n >= VALID_START is used later."""
    x = np.asarray(frame, dtype=np.int64)
    N = x.shape[0]
    xp = np.concatenate([np.zeros((N, HILB_TAPS - 1), dtype=np.int64), x], axis=1)
    Q = np.zeros_like(x)
    for k in range(HILB_TAPS):                       # Q[n] = sum c[k] * x[n-k]
        if HILB_COEF[k] != 0:
            Q += HILB_COEF[k] * xp[:, HILB_TAPS - 1 - k: HILB_TAPS - 1 - k + FRAME]
    Q = Q >> 15                                      # Q15 -> integer (arith. shift)
    I = xp[:, HILB_TAPS - 1 - HILB_DELAY: HILB_TAPS - 1 - HILB_DELAY + FRAME]  # x[n-15]
    return I, Q

# Sector thresholds: tan(11.25*k deg) * 128, k=1..7 (shift-add constants in HW)
#   tan 11.25=0.199  22.5=0.414  33.75=0.668  45=1  56.25=1.497  67.5=2.414  78.75=5.027
TAN_T = np.array([25, 53, 86, 128, 192, 309, 643], dtype=np.int64)

def angle_bin(re, im):
    """Turn-per-sample angle -> bin.
    A real IF signal (fs = 1 MHz) only has frequencies 0..0.5*fs, i.e. angles
    0..180 deg, so the 16 bins cover ONLY that half: 11.25 deg (~31 kHz) each.
    Bin 16 = 'negative angle' (im < 0): caused by noise and phase flips.
    Uses only signs and 7 comparisons, no atan/CORDIC."""
    ar, ai = np.abs(re), np.abs(im)
    s = np.zeros(re.shape, dtype=np.int64)
    for t in TAN_T:                                    # sector inside 0..90 deg
        s += (128 * ai >= t * ar)
    b = np.where(re >= 0, s, 15 - s)                   # 0..90 -> 0..7, 90..180 -> 8..15
    return np.where(im < 0, 16, b)


def if_features(frame):
    I, Q = hilbert_iq(frame)
    I0, Q0 = I[:, VALID_START:-1], Q[:, VALID_START:-1]      # z[n-1]
    I1, Q1 = I[:, VALID_START + 1:], Q[:, VALID_START + 1:]  # z[n]
    re = I1 * I0 + Q1 * Q0
    im = Q1 * I0 - I1 * Q0
    b = angle_bin(re, im)                                     # (N, 225), 0..16
    hist = np.stack([(b == k).sum(1) for k in range(17)], axis=1) >> 1   # 0..112
    neg_prev, neg_cur = b[:, :-1] == 16, b[:, 1:] == 16
    jump = (neg_prev != neg_cur) | ((~neg_prev) & (~neg_cur) & (np.abs(np.diff(b, axis=1)) >= 2))
    jumps = jump.sum(1) >> 1                                  # 0..112
    return np.concatenate([hist, jumps[:, None]], axis=1)    # 18 values


def extract(frame):
    """All 28 extractor outputs, 0..127."""
    return np.concatenate([time_features(frame), if_features(frame)], axis=1)


if __name__ == "__main__":
    print("Hilbert Q15 coefficients:", list(HILB_COEF))
    t = np.arange(256)
    tests = {
        "tone f=0.10":  np.round(3000 * np.cos(2 * np.pi * 0.10 * t)),
        "2FSK .08/.16": np.round(3000 * np.cos(2 * np.pi * np.cumsum(np.where((t // 32) % 2, .16, .08)))),
        "BPSK f=0.10":  np.round(3000 * np.cos(2 * np.pi * 0.10 * t + np.pi * ((t // 16) % 2))),
    }
    for k, v in tests.items():
        h = if_features(v[None].astype(np.int64))[0]
        print(f"{k:14s} hist={list(h[:17])} jumps={h[17]}")
