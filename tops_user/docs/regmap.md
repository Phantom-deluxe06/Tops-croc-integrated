# TOPS register map and address map

All registers are 32 bits, word aligned, **word accesses only** (`sw` / `lw`).
Reading an undefined offset returns 0. Writing a read-only or undefined offset does nothing.
Reset value is 0 unless stated. The matching files are `rtl/tops_pkg.sv` (RTL) and `sw/tops_regs.h` (firmware).

## Address map (inside Croc's user domain, base 0x2000_0000)

| Block | Base | Size | Notes |
|---|---|---|---|
| ADC adapter | 0x2000_0000 | 4 KB | config + status of the ADC interface |
| DSP | 0x2000_1000 | 4 KB | framing, AGC, band readback |
| AI accelerator | 0x2000_2000 | 4 KB | control, result, scores |
| AI weight bank | 0x2000_3000 | 4 KB | 1024 words, CPU writes the weight image here |
| (anything else up to 0x8000_0000) | | | OBI error response |

Interrupt: AI `IRQ` (STATUS bit 2 and CTRL.IRQ_EN) drives `interrupts_o[0]` of Croc's user domain.

## ADC adapter (base 0x2000_0000)

| Offset | Name | Access | Reset | Bits |
|---|---|---|---|---|
| 0x00 | CTRL | RW | 0 | [0] EN, [1] MODE (0 parallel, 1 SPI), [2] FMT (0 two's complement, 1 offset binary), [3] IQ_SEL (0 I, 1 Q), [4] FLUSH (write 1, self-clears: zeroes SAMPLE_CNT), [5] CONVST_EN (drive conversion-start pin), [6] STROBE_FALL (parallel: 1 = capture on falling strobe edge) |
| 0x04 | WIDTH | RW | 14 | [4:0] sample bits, 8 to 16 |
| 0x08 | RATE_DIV | RW | 99 | [15:0] system clocks per sample minus 1. 99 gives 1 MSPS at 100 MHz |
| 0x0C | SPI_CFG | RW | see bits | [0] CPOL, [1] CPHA, [6:2] FRAME_LEN (8 to 24, reset 16), [15:8] SCLK_DIV (SCLK period = 2 x SCLK_DIV clocks, minimum 2, reset 2 = 25 MHz) |
| 0x10 | STATUS | RO | 0 | [0] ACTIVE, [1] SPI_BUSY |
| 0x14 | SAMPLE_CNT | RO | 0 | samples delivered to the DSP since FLUSH |
| 0x18 | LAST_SAMPLE | RO | 0 | [15:0] last sample, sign-extended 16-bit (debug) |
| 0x1C | CONVST_W | RW | 4 | [7:0] conversion-start pulse width in clocks |

SPI frames are read MSB first; the adapter keeps the first WIDTH bits (left aligned).
SCLK_DIV reset is 2 because a 16-bit frame at SCLK_DIV 4 (12.5 MHz) takes 1.28 us, which is longer than one sample period at 1 MSPS.

## DSP (base 0x2000_1000)

| Offset | Name | Access | Bits |
|---|---|---|---|
| 0x00 | CTRL | RW | [0] EN, [1] CLEAR (write 1, self-clears: zeroes FRAME_COUNT and the sticky flags) |
| 0x04 | STATUS | RO | [0] BUSY, [1] COLLECTING, [2] FRAME_DONE (sticky, cleared by CLEAR) |
| 0x08 | FRAME_COUNT | RO | frames finished since CLEAR |
| 0x0C | AGC_SHIFT | RO | [3:0] shift used on the last frame (0 to 13) |
| 0x10 | PEAK | RO | [15:0] peak |x| of the last frame |
| 0x14 | FRAME_CYC | RO | clock cycles the last frame took, first collected sample to last band byte (the real cycle count) |
| 0x18 | BAND_SEL | RW | [4:0] which of the 32 bands to read back |
| 0x1C | BAND_DATA | RO | [6:0] band value (0..127) of the last frame |

The DSP ignores incoming samples while it is processing (no buffer, so there is a short dead time after each frame).

## AI accelerator (base 0x2000_2000)

| Offset | Name | Access | Reset | Bits |
|---|---|---|---|---|
| 0x00 | CTRL | RW | 0 | [0] EN, [1] CLEAR (self-clears: drops RESULT_VALID, IRQ and the K-frame sum), [2] W_LOADED, [3] IRQ_EN |
| 0x04 | STATUS | RO | 0 | [0] BUSY, [1] RESULT_VALID (sticky, cleared by CLEAR), [2] IRQ (sticky, cleared by CLEAR), [3] W_LOADED |
| 0x08 | THRESHOLD | RW | 256 | UNKNOWN threshold on the margin |
| 0x0C | K_FRAMES | RO | 4 | frames combined per decision |
| 0x10 | RESULT | RO | | [2:0] class: 0 RADAR, 1 FSK, 2 PSK, 3 JAMMER, 4 NOISE, 5 UNKNOWN |
| 0x14 | MARGIN | RO | | best score minus second best (INT32) |
| 0x18 | SCORE0 | RO | | summed score of class 0 (INT32) |
| 0x1C | SCORE1 | RO | | class 1 |
| 0x20 | SCORE2 | RO | | class 2 |
| 0x24 | SCORE3 | RO | | class 3 |
| 0x28 | SCORE4 | RO | | class 4 |
| 0x2C | DECISION_CNT | RO | 0 | decisions made since reset |

The engine does not start until W_LOADED is 1.

## Weight bank (base 0x2000_3000, words 0..1023)

The CPU writes the 681-word image (`rtl_data/weights_packed.mem`, `ai_weights.h`) to words 0..680:

| Words | Content |
|---|---|
| 0..479 | layer 0 weights (60 x 32, INT8, 4 per word) |
| 480..607 | layer 1 weights (32 x 16) |
| 608..627 | layer 2 weights (16 x 5) |
| 628..680 | 53 biases, INT32, one per word |
| 681..1023 | spare |

If the engine is reading, a CPU access just waits (bus stall); the data is never lost.

## Start-up order (firmware)

1. Write the weight image to the weight bank, then set AI.CTRL.W_LOADED.
2. Configure the ADC adapter (MODE, WIDTH, FMT, RATE_DIV, SPI_CFG).
3. Set AI.CTRL = EN | IRQ_EN | W_LOADED, then DSP.CTRL.EN, then ADC.CTRL.EN (downstream blocks first, so no sample is lost).
4. Wait for the interrupt (or poll AI.STATUS.RESULT_VALID), read RESULT, then write AI.CTRL.CLEAR.
