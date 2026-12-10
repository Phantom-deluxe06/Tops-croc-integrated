# TOPS verification plan (9 Dec 2026)

## Level 0 - DONE: golden-vector bit-exact (VCS)
adc_adapter (14 directed), dsp_v2 (800 frames), feat_extract (800), ai_acc (800 + 200 decisions), tops_top and user_domain full chain.
Limit: one data set, back-to-back timing, no error injection. Shows correctness, not robustness.

## Level 1 - Directed corner tests (self-checking, per block) - DONE 9 Dec 2026
Results (VCS + Verilator): dsp_corner 4,737 checks, fe_corner 11,584, ai_corner 3,893, adc_corner 1,170 - all 0 failures
(counts after CR-1 / CR-2: dsp P8, fe R9, adc R10 added; tops_top has an end-to-end CR-1 check over OBI).
Test quality: planted-bug (mutation) runs - DSP 3/3, extractor 4/4, AI 7/7, ADC 7/7 caught (the 8th ADC mutant is
functionally equivalent). One-command rerun: `bash scripts/regress.sh [full]`.
| Block | Corners |
|---|---|
| adc_adapter | all SPI modes x widths 8..24, MISO glitches, strobe too fast, EN toggled mid-frame, IQ select flips |
| dsp_v2 | full-scale +/-8191, all-zero input, DC, single impulse, AGC shift 0..max, sample gaps (PERIOD 100..400), frame start mid-burst, CLEAR mid-frame, OVERRUN forced (PERIOD too small), EN off/on |
| feat_extract | all-zero and constant (div/phase edge cases), max amplitude, sample arrives while busy (overrun path), first/last flags missing or doubled |
| ai_acc / wbank | weights loaded after enable, W_LOADED=0 blocks start, band+feature arrive in either order, second pair before first done (overrun), margin == THR boundary, THR 0 and max, tie in argmax, CLEAR mid-decision |
| tops_obi_if / top | back-to-back reads/writes, read during compute, write to read-only, unmapped quadrant, response delay, reset mid-transaction |

## Level 2 - Constrained-random full chain + functional coverage - DONE 9 Dec 2026
tb/tb_l2_random.sv on tops_top; stimulus from model/gen_l2_random.py (fresh signals from the training generators,
~20 % stress: tiny, clipped, DC offset, silence, class change mid-signal; random UNKNOWN threshold per signal).
4 ADC modes (parallel 14 b / 16 b offset falling-edge with random sample period 40..250 clocks and random gaps;
SPI 14 b mode 0 at 1 MSPS; SPI 16 b mode 3 at 0.5 MSPS). Background OBI traffic in back-to-back bursts.
Every ADC sample, band vector, AGC shift, feature vector and decision (class, margin, 5 scores) is checked.
Result (Verilator, 4 runs x 60 signals): all pass, functional coverage 98-100 % (hole: margin within +/-64 of THR
in 2 runs, by chance of the drawn signals). Coverage bins: 6 classes, 5 threshold ranges, known/unknown, AGC shift
0..8, sample-period ranges, signal gaps, back-to-back OBI, every register read while busy, every FSM state,
sample during DSP compute, CPU-vs-engine weight-bank conflict.
Code coverage: `COV=1 bash scripts/regress.sh full` (VCS -cm + urg) - to be run on the server.

## Level 3 - Assertions (SVA, bound with 'bind', RTL unchanged) - DONE 9 Dec 2026
sva/dsp_v2_sva.sv (12), feat_extract_sva.sv (6), ai_acc_sva.sv (11 + 4 weight bank), adc_adapter_sva.sv (8),
tops_obi_if_sva.sv (5: one outstanding, rvalid only for an accepted request, rid = aid, no grant while open,
register request held until granted). Bound in every regression test; any "SVA FAIL" fails the test.
Proof the assertions bite (planted bugs, caught by SVA alone): frame_done stretched, OVERRUN cleared, features
driven before done, irq ignores IRQ_EN, start without W_LOADED, CPU granted during engine read, OBI grant while a
request is held, MISSED cleared - 8/8. (A 9th mutant, granting in the response cycle, is legal OBI here.)
Testbench timing rule: testbenches act 1 ns after the DUT clock edge (clk_tb). This removes a same-edge race that
Verilator 5.020 resolves differently from VCS; with it both simulators show identical cycle behaviour.

## Level 4 - UVM - DONE 9 Dec 2026 (see docs/UVM.md)
uvm/ : OBI agent (driver, monitor, sequencer, reg adapter), ADC agent, RAL model of ADC/DSP/AI registers + weight bank
(uvm_mem), explicit predictor, scoreboard (every RESULT/MARGIN/SCORE read vs golden), SVA bound.
Tests: tops_reg_reset_test (uvm_reg_hw_reset_seq), tops_reg_bitbash_test (THRESHOLD, RATE_DIV, BAND_SEL),
tops_mem_walk_test (uvm_mem_single_walk_seq + unique-value pass), tops_classify_test (interrupt-driven firmware flow
through RAL), tops_all_test. Verified in Verilator 5.048 + UVM 2020.3.1 (all pass); each test caught its planted bug
(THRESHOLD reset 255, BAND_SEL bit 4 stuck, weight-bank address bit 9 stuck, corrupted decisions). Finding: the
standard walk sequence alone misses address aliasing - the unique-value pass was added for that.
Run: `bash scripts/regress.sh uvm` (VCS, -ntb_opts uvm-1.2).

## Level 5 - SoC and implementation
### 5a. Firmware on Croc's RISC-V core - DONE 10 Dec 2026
fw/test_tops.c runs on the real CPU in the whole Croc SoC (Croc's own tb_croc_soc flow: JTAG load, bootrom,
EOC return code). The host loads the program AND the weight image (fw/tops_weights.hex, straight into the TOPS
weight bank at 0x2000_3000) over JTAG - the 4 KiB Croc SRAM cannot hold program + weights. The firmware (3.4 KB)
checks the weight image (checksum over all 681 words) and K_FRAMES, sets THRESHOLD, enables
AI (EN | W_LOADED | IRQ_EN), DSP and ADC, enables fast IRQ 20 (= user-domain interrupt 0) and takes one
interrupt per decision: the handler reads STATUS / RESULT / MARGIN and writes CLEAR. Afterwards it checks
every decision against the golden model and FRAME_COUNT, DECISION_CNT, DSP OVERRUN / FE_OVERRUN, AI OVERRUN.
fw/tb_croc_tops.sv = tb_croc_soc + an ADC model that streams tv_adc.mem once firmware sets ADC.CTRL.EN.
Result (Verilator 5.048, Croc + TOPS): 4/4 decisions exact, 4 interrupts, SUCCESS. Planted bugs: interrupt on
the wrong line -> FAIL code 3; second margin off by one -> FAIL code 4 (MISMATCH printed).
Fits the 4 KiB Croc SRAM. Missing weight image -> FAIL code 1. Run: `bash scripts/regress.sh fw`.
### 5b. Still to do
code coverage (COV=1); DC synthesis of the TOPS blocks; gate-level simulation with SDF; formal equivalence
RTL vs netlist; later CDC/lint (single clock; only async reset and ADC pins cross in).

## Exit criteria for tape-out RTL
all L1 tests pass, coverage targets met, no open assertion failure, 0 X-propagation, gate-level run matches golden for >= 200 signals.

## Change requests CR-1 / CR-2 (10 Dec 2026)
Approved and implemented. New tests: dsp_corner P8 (STATUS bit 4 follows the extractor flag, CLEAR gives one clear
pulse), fe_corner R9 (clear clears; a drop in the same cycle as clear wins; exact frame afterwards), adc_corner R10
(FRAME_LEN < WIDTH in 4 SPI modes, samples exact, readback unchanged), tops_top (real overrun at 30-clock samples
seen in DSP STATUS over OBI, cleared by DSP CLEAR), L2 and UVM check FE_OVERRUN = 0 at the end. New SVA:
feat_extract a_overrun_cleared. Proof the tests bite: fe_corner fails with the clear ignored (3 errors), adc_corner
fails on the pre-CR-2 adapter (52 errors). Verilator: Levels 0-4 all pass after the change.
