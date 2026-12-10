# TOPS UVM environment (Level 4)

Files: `uvm/tops_ifs.sv` (interfaces), `uvm/tops_uvm_pkg.sv` (everything else), `uvm/tb_uvm_top.sv` (top module).
The DUT is `tops_top` (all five RTL blocks behind one OBI port); the SVA checkers in `sva/` are bound in.

## Structure
```
tb_uvm_top
 ├─ obi_if ── tops_top (DUT) ── adc_if (ADC pins + irq)
 └─ uvm_test_top (tops_*_test)
     └─ tops_env
         ├─ obi agent : obi_driver ─ obi_sequencer, obi_monitor ──┬─► uvm_reg_predictor ─► register model mirror
         │                                                       └─► tops_scoreboard (decisions vs golden, bus coverage)
         ├─ adc agent : adc_driver ─ adc_sequencer  (adc_stream_seq plays the golden samples)
         └─ tops_reg_model (RAL): adc / dsp / ai register blocks + wbank (uvm_mem, 1024 x 32)
```
* **Driver timing**: drives 1 ns after the rising edge; **monitor** samples on the falling edge. No same-edge races.
* **Register model**: built from `docs/regmap.md`. Self-clearing bits (CLEAR, FLUSH) are `WO`; status, counters and
  results are `RO` volatile (never compared against the mirror); configuration registers are `RW` with their reset values.
* **Predictor** is explicit: the mirror follows the transactions the monitor really saw on the bus.
* **Scoreboard**: every read of AI RESULT / MARGIN / SCORE0..4 is compared with the golden model (`data/l2/s<SEED>/dec.mem`).

## Tests (`+UVM_TESTNAME=...`)
| Test | What it does |
|---|---|
| tops_reg_reset_test | `uvm_reg_hw_reset_seq`: every non-volatile register reads its reset value (incl. K_FRAMES = 4, THRESHOLD = 256, WIDTH = 14, RATE_DIV = 99, SPI_CFG, CONVST_W = 4) |
| tops_reg_bitbash_test | `uvm_reg_single_bit_bash_seq` on THRESHOLD, RATE_DIV, BAND_SEL (registers with side effects or clamping are excluded on purpose; the L1 corner tests cover them) |
| tops_mem_walk_test | `uvm_mem_single_walk_seq` over all 1024 weight-bank words, then a unique value written to every word and all read back (the walk sequence alone does not catch address aliasing) |
| tops_classify_test | firmware flow through RAL: weight image, THRESHOLD, AI/DSP/ADC enable, stream `+NSIG` signals, on every interrupt read STATUS, RESULT, MARGIN, SCORE0..4, write next THRESHOLD, CLEAR; final counters and overrun flags |
| tops_all_test | all four in one run |

Plusargs: `+SEED=<1..3>` (data set), `+NSIG=<n>` (signals, default 20).

## Run (VCS)
```
bash scripts/regress.sh uvm
```
or by hand:
```
vcs -sverilog -full64 -ntb_opts uvm-1.2 -timescale=1ns/1ps -o sim/uvm/simv tb/stub_croc_pkg.sv <rtl> sva/*.sv uvm/tops_ifs.sv uvm/tops_uvm_pkg.sv uvm/tb_uvm_top.sv -top tb_uvm_top
sim/uvm/simv +UVM_TESTNAME=tops_all_test +SEED=1 +NSIG=20
```
