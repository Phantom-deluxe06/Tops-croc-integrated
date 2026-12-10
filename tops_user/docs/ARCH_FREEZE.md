# TOPS architecture freeze (v1.0, 9 Dec 2026)

Frozen = no functional change without a written change request. Bug fixes only.

## 1. System parameters
| Item | Value |
|---|---|
| Clock | single 100 MHz (10 ns), synchronous, async-assert / sync-release reset from Croc |
| Sample rate | 1 MSPS (100 clocks per sample), real 14-bit samples (fixed by training data) |
| Frame | 256 samples = 256 us |
| Decision | 4 frames summed (1.024 ms), class 5 = UNKNOWN when margin < THR (reset 256) |
| Library | SAED32 RVT, TT 1.05 V 25 C; signoff setup ss0p95v125c, hold ff1p16vn40c |

## 2. Blocks and measured cycle budgets (per 25,600 clocks available per frame)
| Block | Module | Measured | Margin |
|---|---|---|---|
| ADC adapter | adc_adapter | 1 sample / 100 clk | - |
| DSP (ping-pong, AGC, Hanning, 256-pt FFT, 32 log bands) | dsp_v2 | 2,689 clk/frame | 9.5x |
| Feature extractor (10 time + 17-bin inst-freq hist + jump count) | feat_extract | 35 clk/sample (binding) | 2.9x at 100 MHz |
| MLP 60-32-16-5 INT8 + 4-frame decision | ai_acc + ai_wbank | 691 clk/frame | 37x |
Minimum clock for 1 MSPS: ~35 MHz (extractor). 100 MHz chosen; slack is for timing closure.

## 3. Address map (Croc user window 0x2000_0000 - 0x2000_3FFF; above -> Croc error subordinate)
| Base | Block |
|---|---|
| 0x2000_0000 | ADC adapter |
| 0x2000_1000 | DSP |
| 0x2000_2000 | AI accelerator |
| 0x2000_3000 | weight bank (681 words, 2 x SRAM1RW512x32) |
Register-level maps: docs/regmap.md (single source of truth). Interrupt: AI decision -> Croc external IRQ 0.

## 4. Boot order (firmware)
1. write weight image to 0x2000_3000..  2. AI CTRL = EN|W_LOADED|IRQ_EN  3. DSP CTRL = EN  4. ADC configure, then ADC EN last.

## 5. Interfaces
- Croc OBI subordinate, one transaction at a time (tops_obi_if), word access.
- ADC pins: 16 parallel data, strobe, IQ select in; MISO in; CONVST, SCLK, CS_N out (pad budget open).
- Internal: sample stream (smp/valid/first/last), bands[224], features[196], weight engine port.

## 6. Open items that can still change the freeze (need coach / PD input)
1. Pulse widths of target radars (< a few samples are unresolved at 1 MSPS).
2. ADRV9002 1 MSPS profile / actual ADC part. 3. 28 nm vs SAED32. 4. Pad limit and whether par_iq_i stays.
5. Ping-pong banks: flops vs SRAM macros (decide after DC area/timing).

## 7. Change requests raised after the freeze (need approval before RTL is touched)
| ID | Block | Change | Why | Status |
|---|---|---|---|---|
| CR-1 | tops_top / dsp_v2 / feat_extract | feature-extractor overrun flag shown as DSP STATUS bit 4; DSP CTRL.CLEAR clears it (new feat_extract clear_i, dsp_v2 fe_overrun_i / fe_clear_o); no new flip-flops | a sample-timing problem in the extractor was silent | approved 10 Dec 2026, implemented and verified |
| CR-2 | adc_adapter | SPI uses an effective frame length max(FRAME_LEN, WIDTH); SPI_CFG reads back the written value | a wrong SPI_CFG silently gave garbage samples | approved 10 Dec 2026, implemented and verified |
