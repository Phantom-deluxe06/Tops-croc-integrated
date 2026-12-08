Test vectors: 200 held-out test signals x 4 frames x 256 samples
(the testbench must skip the '//' header line of each .mem, or use $readmemh, which ignores comments)
tv_adc.mem       204800 lines  index = (s*4 + k)*256 + n
tv_bands.mem     25600 lines  index = (s*4 + k)*32 + b
tv_extract.mem   22400 lines  index = (s*4 + k)*28 + j
tv_features.mem  48000 lines  index = (s*4 + k)*60 + i   (= bands ++ extract)
tv_h1.mem        25600 lines  index = (s*4 + k)*32 + n
tv_h2.mem        12800 lines  index = (s*4 + k)*16 + n
tv_logits.mem    4000 lines   index = (s*4 + k)*5 + c    (INT32)
tv_decision.mem  400 lines     index = s*2 + 0 -> class, s*2 + 1 -> margin
UNKNOWN threshold used: 256
Golden accuracy on these signals: 0.9300, answered 0.9400
