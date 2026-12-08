"""
golden_model.py - THE bit-exact reference for the whole TOPS AI path
====================================================================

    256 ADC samples
      -> DSP v2          : shift-AGC, Hanning, FFT, 32 log bands   (32 bytes)
      -> Feature extract.: 10 time + 17 inst.-freq. + 1 jump        (28 bytes)
      -> MLP 60-32-16-5  : INT8 weights, INT32 accumulators, shift requant
      -> sum scores over K=4 frames, argmax, margin < THR -> UNKNOWN (5)

Integer operations only. Every RTL block in Phase 4 must reproduce these
numbers exactly, and the Phase 5 testbench compares against them.

Reads the quantized network from rtl_data/*.mem (the same files the RTL and
firmware use), so the golden model and the chip can never use different weights.
"""
import os
import numpy as np
from tops_dsp_model import dsp_bands
from feat_extract_model import extract

HERE = os.path.dirname(os.path.abspath(__file__))
MEM_DIR = os.path.join(HERE, "rtl_data")
DIMS = [60, 32, 16, 5]


def _read_mem(path, bits):
    vals = []
    with open(path) as fh:
        for line in fh:
            line = line.split("//")[0].strip()
            if line:
                v = int(line, 16)
                if v >= 1 << (bits - 1):
                    v -= 1 << bits               # two's complement -> signed
                vals.append(v)
    return np.array(vals, dtype=np.int64)


def load_network(mem_dir=MEM_DIR):
    import json
    with open(os.path.join(mem_dir, "quant_params.json")) as fh:
        prm = json.load(fh)
    net = {"SH": prm["SHIFT"], "K": prm["K_FRAMES"], "THR": prm["UNKNOWN_THR_DEFAULT"]}
    for i in range(3):
        net[f"W{i}"] = _read_mem(os.path.join(mem_dir, f"w{i}.mem"), 8).reshape(DIMS[i + 1], DIMS[i])
        net[f"B{i}"] = _read_mem(os.path.join(mem_dir, f"b{i}.mem"), 32)
    return net


def frame_features(adc_frame):
    """256 ADC samples (int, -8192..8191) -> 60 feature bytes."""
    x = np.atleast_2d(np.asarray(adc_frame, dtype=np.int64))
    b, _ = dsp_bands(x)
    return np.concatenate([b, extract(x)], axis=1)


def mlp(net, feat):
    """feat (N,60) 0..127 -> (h1, h2, logits). Exactly the RTL datapath:
       acc = B + sum(x*W)          (signed, 32-bit accumulator)
       h   = clamp((acc + 2^(SH-1)) >>> SH, 0, 127)   (hidden layers)
       logits = acc                (output layer)"""
    a = np.asarray(feat, dtype=np.int64)
    outs = []
    for i in range(3):
        acc = a @ net[f"W{i}"].T + net[f"B{i}"]
        assert np.all(np.abs(acc) < 2 ** 31), "accumulator overflow"
        if i < 2:
            sh = net["SH"][i]
            a = np.clip((acc + (1 << (sh - 1))) >> sh, 0, 127)
        else:
            a = acc
        outs.append(a)
    return outs


def decide(score_sum, thr):
    """argmax scanning class 0..4 with strict '>' (lowest index wins ties);
    margin = best - second best; margin < thr -> class 5 (UNKNOWN)."""
    s = np.sort(score_sum, axis=1)
    margin = s[:, -1] - s[:, -2]
    cls = np.argmax(score_sum, axis=1)
    return np.where(margin < thr, 5, cls), margin


def classify_signal(net, adc_frames, thr=None):
    """adc_frames: (K,256). Returns dict with every intermediate value."""
    thr = net["THR"] if thr is None else thr
    feats = frame_features(adc_frames)
    h1, h2, lg = mlp(net, feats)
    ssum = lg.sum(axis=0, keepdims=True)
    cls, margin = decide(ssum, thr)
    return dict(features=feats, h1=h1, h2=h2, logits=lg, score_sum=ssum[0],
                cls=int(cls[0]), margin=int(margin[0]))


if __name__ == "__main__":
    net = load_network()
    d = np.load(os.path.join(HERE, "tops_dataset_v2.npz"))
    names = ["RADAR", "FSK", "PSK", "JAMMER", "NOISE", "UNKNOWN"]
    adc = d["adc_frames"]
    lab = d["labels"][d["adc_signal_index"]]
    ok = 0
    for i in range(10):
        r = classify_signal(net, adc[i, :net["K"]])
        ok += r["cls"] == lab[i]
        print(f"signal {i}: true={names[lab[i]]:7s} chip={names[r['cls']]:7s} "
              f"scores={list(r['score_sum'])} margin={r['margin']}")
    print(f"{ok}/10 correct")
