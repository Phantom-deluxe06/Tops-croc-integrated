# Croc on Synopsys + SAED32: VCS → Verdi → DC → ICC2

Croc ships with only an open-source flow (Verilator/Questa → Yosys → OpenROAD → KLayout, IHP 130 nm).
This folder adds a Synopsys flow on SAED32 RVT. Copy it into your fork as `croc/synopsys/`.

```
croc/
├── rtl/  sw/  Bender.yml ...          (upstream Croc, untouched)
└── synopsys/
    ├── common/setup.tcl               ← ALL paths live here (edit this first)
    ├── vcs/run_vcs.sh                 ← RTL sim (+ FSDB for Verdi)
    ├── vcs/run_gls.sh                 ← gate-level sim of DC / ICC2 netlist
    ├── dc/run_dc.sh  dc_syn.tcl  croc.sdc
    └── icc2/run_icc2.sh  00_build_ndm.tcl  01_init … 06_finish.tcl
```

## The overall flow

```
 sw/helloworld.hex ─┐
 RTL (Bender) ──────┼─► VCS RTL sim ──► Verdi waves         "does the logic work?"
                    │
                    └─► DC  ──► croc_soc.v (gates) + .sdc    "turn RTL into SAED cells"
                              │
                              ├─► VCS GLS (zero delay)       "did synthesis keep behaviour?"
                              │
                              └─► ICC2: NDM → init/floorplan → power → place → CTS → route → finish
                                                                       └─► GDS, netlist, SPEF, SDF
```

**What we harden: `croc_soc`, not `croc_chip`.** `croc_chip` only wraps `croc_soc` in IHP pad
cells, and SAED32 has none of those. We harden `croc_soc` as a block with pins on its edge.

**SRAM:** Croc has 2 banks × 512 words × 32 bit (4 KB). Without the `ihp13` target, Bender uses
the generic `tc_sram`, which is behavioural, so **DC builds the memory out of flip-flops**
(~32 Kbit of flops). That's large, but it's the only way to get a complete RTL→GDS run with no
SRAM macro to integrate. The upgrade path is at the end of this README.

---

## Step 0: One-time setup

### 0.1 Fork and clone
1. Open https://github.com/pulp-platform/croc and click **Fork** (it goes to your account `Phantom-deluxe06`).
2. On the lab server:
```bash
cd ~/Documents
git clone https://github.com/Phantom-deluxe06/croc.git
cd croc
```
*Why:* your fork is where you commit the `synopsys/` folder. Upstream stays untouched.
Skip `git submodule update --init --recursive`: those submodules are the IHP PDK and KLayout
files, and you won't use them. If the server has no GitHub access, clone on your laptop and copy
the folder over with `scp -r`.

### 0.2 Install Bender
```bash
mkdir -p ~/bin && cd ~/bin
curl --proto '=https' --tlsv1.2 https://pulp-platform.github.io/bender/init -sSf | sh
echo 'export PATH=$HOME/bin:$PATH' >> ~/.bashrc && source ~/.bashrc
bender --version
cd ~/Documents/croc && bender checkout
```
*Why:* Croc never hard-codes file lists. `Bender.yml` lists the files, their **order** (packages
first), include dirs, and defines, all selected by *targets*. Every script here asks Bender for the
list (`flist-plus` for VCS, `synopsys` for DC), so you never maintain one by hand.

### 0.3 Edit `synopsys/common/setup.tcl`
- Replace `LINK_DB` with your **9 .db files**.
- Keep `TARGET_DB` **RVT tt only**. ICC2 needs a physical view of every cell DC is allowed to
  use, and we only build the RVT NDM. If DC maps an HVT cell, ICC2 can't place it.
- Check the tech file paths:
```bash
cd ~/Documents/croc/synopsys/dc
dc_shell -x "source ../common/setup.tcl; check_paths; exit"
```
Fix every line that prints `MISSING` (use `ls $SAED/tech/*` and `ls $SAED/lib/stdcell_rvt/*`).
SAED32 EDK versions differ slightly in folder names.

### 0.4 Build the program the CPU will run
```bash
cd ~/Documents/croc/sw
which riscv64-unknown-elf-gcc     # does the server have the RISC-V GCC?
make all                          # -> sw/bin/helloworld.hex
```
*Why:* the testbench loads this hex into SRAM **over JTAG** (`+binary=` plusarg), then the
CVE2 core runs it and prints through the UART. If the server has no RISC-V toolchain, build the hex
on your laptop (WSL with the toolchain, or the IIC-OSIC-Tools Docker image) and copy `sw/bin/` over.

---

## Step 1: RTL simulation (VCS)

```bash
cd ~/Documents/croc/synopsys/vcs
chmod +x *.sh
./run_vcs.sh                                     # compile + run helloworld
grep -i -E "hello|error|fatal|exit" reports/sim_rtl.log
```
What the script does, and why:
| Step | Command | Why |
|---|---|---|
| File list | `bender script flist-plus -t rtl -t simulation -t vcs -t verilator -D SYNTHESIS -D SIMULATION` | These are the targets Croc's own Questa script uses, with `vsim` swapped for `vcs`. `simulation` adds `tb_croc_pkg`, `croc_vip`, `tb_croc_soc`. |
| Compile | `vcs -full64 -sverilog -timescale=1ns/1ps -kdb -debug_access+all …` | `-kdb` writes the database Verdi reads. `-debug_access+all` allows FSDB dumping. |
| Run | `./simv +binary=<hex>` | The testbench reads `+binary` and loads the program through JTAG. |

**Pass criteria:** the UART output in the log shows the helloworld text, with no `$fatal` or
errors. This is your "golden" behaviour that every later netlist has to reproduce.

If compile fails with Questa-only syntax, remove `-t verilator` or `-t vcs` from the bender line,
one at a time. Those targets only switch small simulator-specific `ifdef`s.

## Step 2: Waveforms (Verdi)

```bash
./run_vcs.sh ../../sw/bin/helloworld.hex waves     # dumps croc.fsdb via UCLI
verdi -ssf croc.fsdb -dbdir simv.daidir &
```
*Why `-dbdir simv.daidir`:* Verdi reads the compiled design from the `-kdb` database, so you get
the source code, hierarchy, and drivers/loads, not just bare waves.
Good signals to add: `clk_i`, `rst_ni`, the `jtag_*` pins (program loading), the core's
instruction-fetch OBI request/address (PC should start walking from `0x1000_0000` = SRAM bank 0),
and `uart_tx_o`.

## Step 3: Synthesis (Design Compiler)

```bash
cd ~/Documents/croc/synopsys/dc
chmod +x run_dc.sh
./run_dc.sh
```
| Stage | Why |
|---|---|
| `bender script synopsys -t rtl > croc_analyze.tcl` | Bender writes ready-made `analyze -format sv -define … [list files]` commands. The testbench is excluded because `simulation` isn't passed (same as your `string match tb_*` filter). |
| `target_library` / `link_library` | Target = cells DC may **use** (RVT). Link = libs DC may **read** (your 9 + `*` for the design itself). |
| `elaborate croc_soc` → `link` → `check_design` | Builds the generic netlist and resolves every reference. Read `01_check_design.rpt` for unresolved references and multiply-driven nets. |
| `croc.sdc` | 3 asynchronous clocks: `clk_i` 100 MHz, JTAG 10 MHz, RTC 32 kHz. `testmode_i` is tied to 0, resets are false-pathed (they're synchronised inside by `rstgen`), and I/O delays are set to 30 % of the period. |
| `compile_ultra -no_autoungroup` | Timing-driven mapping to SAED cells. Keeping the hierarchy makes reports and debug readable. |
| `change_names -rules verilog` + `write` | Cleans up names so VCS and ICC2 can read the netlist, then writes `out/croc_soc.v/.ddc/.sdc/.sdf`. |

**Check:** `reports/10_qor.rpt` (WNS/TNS ≥ 0), `13_violators.rpt` (empty), `14_area.rpt`
(expect the SRAM banks to dominate). If `croc_pkg.sv` or another package is missing from
`croc_analyze.tcl` (`grep pkg croc_analyze.tcl`), add an `analyze -format sv <file>` line for it at
the top. If DC runs out of RAM because of the flop SRAM, lower `SramBankNumWords` in
`rtl/croc_pkg.sv` (e.g. 256) and check that helloworld still fits.

## Step 4: Gate-level simulation of the DC netlist

```bash
cd ~/Documents/croc/synopsys/vcs
./run_gls.sh dc
```
*Why:* synthesis can change behaviour (latches, `X` from uninitialised logic, simulation/synthesis
mismatches). The same helloworld has to print the same UART output.
*How it works:* the testbench and packages come from the RTL list, the DUT from the netlist, and
the cells from SAED's `saed32nm.v`. Every RTL file DC synthesised is removed, except packages
(the testbench still imports them, and packages define no modules, so nothing is declared twice).
Zero-delay (`+delay_mode_zero +notimingcheck`) checks function only. Timing is checked by STA in
DC and ICC2.

## Step 5: Physical design (ICC2)

```bash
cd ~/Documents/croc/synopsys/icc2
chmod +x run_icc2.sh
./run_icc2.sh ndm         # once
./run_icc2.sh 01_init     # then check reports/ after EVERY stage
./run_icc2.sh 02_power
./run_icc2.sh 03_place
./run_icc2.sh 04_cts
./run_icc2.sh 05_route
./run_icc2.sh 06_finish
./run_icc2.sh gui         # look at the layout at any point
```
Every stage saves a snapshot (`croc_soc_03_place`, …). If a stage goes wrong, open the snapshot in
the GUI and compare with the previous one.

| Script | What happens | Why / what to check |
|---|---|---|
| `00_build_ndm` (icc2_lm_shell) | `.tf` + `.db` + `.lef` → `saed32rvt.ndm` | ICC2 only reads NDM reference libraries. If your EDK already has an `ndm/` folder, skip this. |
| `01_init` | `create_lib`, `read_verilog`, `link_block`, PG nets, TLU+ Cmax/Cmin, one scenario `func@tt`, `read_sdc`, layer directions, `initialize_floorplan` (55 % util, square), `place_pins` | This sets *where* and *under what conditions* the block is built. TLU+ gives the wire RC; the scenario links SDC + corner + parasitics. M8/M9 are reserved for power. |
| `02_power` | Ring + mesh on M8/M9, M1 rails, `compile_pg` | Every cell has to reach VDD/VSS with low IR drop. `02_pg_connectivity.rpt` must show **no floating** cells or wires. |
| `03_place` | `place_opt` | Places cells, then fixes timing and congestion with buffering and sizing. Check `03_qor`, `03_congestion` and `check_legality`. |
| `04_cts` | `clock_opt` with only NBUFF/INV allowed on clocks | Builds a balanced clock tree (low skew), switches to *propagated* clocks, and fixes **hold**. Check `04_clock_qor` (skew/latency) and hold WNS. |
| `05_route` | `route_auto` + `route_opt` | Real wires, then optimisation with real RC. `05_check_routes` must show **0 DRCs / 0 opens**. |
| `06_finish` | `SHFILL*` fillers, `check_lvs`, writes `.gds`, netlist, SPEF, SDF | Fillers keep wells and rails continuous. `check_lvs` must be clean (no shorts/opens). The GDS includes the standard-cell GDS through `-merge_files`. |

**Final GLS on the routed netlist:** `cd ../vcs && ./run_gls.sh pnr`.
For a timing-annotated run, add `-sdf max:tb_croc_soc.<dut_inst>:../icc2/out/croc_soc_pnr.sdf`
to the `vcs` line and drop `+delay_mode_zero +notimingcheck +nospecify`. Get `<dut_inst>` with
`grep croc_soc ../../rtl/test/tb_croc_soc.sv`.

---

## What "done" means for this run
- RTL sim and both GLS runs print the same UART output
- DC and post-route ICC2: setup WNS ≥ 0 and hold WNS ≥ 0 at 100 MHz
- `check_routes`: 0 violations. `check_lvs`: clean. PG connectivity: no floating objects
- `out/croc_soc.gds` opens in the ICC2 GUI (or Calibre/ICV if available)

This is an implementation flow, not signoff: there's no StarRC/PrimeTime/ICV signoff here.

## Upgrades after the first clean run
1. **Real SRAM macros:** `ls $SAED/lib/sram*/`. If there's a 512×32 (or 256×32) single-port
   macro, write a `tc_sram_impl` wrapper like `ihp13/tc_sram_impl.sv` that instantiates it, add the
   macro `.db` to DC, build its NDM from its LEF in step 0, then place it in `01_init`
   (`create_placement -floorplan`, plus keepouts). Area and DC runtime drop a lot.
2. **Proper clock gating:** map `tc_clk_gating` onto SAED's integrated clock-gating cell
   instead of the behavioural latch+AND.
3. **Multi-corner:** add ss/ff scenarios in ICC2 using the other .db files you have.
4. **Tighter clock:** once 100 MHz closes, try `CLK_PERIOD 6.0` in `croc.sdc`.
