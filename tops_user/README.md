# tops_user - TOPS blocks for the Croc user domain

Put this folder inside the Croc fork (`~/Documents/INFINITY_CROC/tops_user`).

## Decisions taken
- Bus: Croc OBI. The old AXI-Lite wrappers are not used.
- Clock: one clock, 100 MHz, for Croc and all TOPS blocks.
- Library: SAED32 RVT, TT 1.05 V 25 C for the whole chip (see the check below).
- ADC: SPI or parallel CMOS only, 1 MSPS, real samples.

## Check the library choice (on the lab server)
    ls /home/c2slab/PDK_Vault/SAED32_EDK/SAED32_EDK/lib/sram/db_nldm/ | grep tt
    ls /home/c2slab/PDK_Vault/SAED32_EDK/SAED32_EDK/lib/stdcell_rvt/db_nldm/ | grep tt
If an SRAM db for a different voltage is listed, tell me before synthesis.

## Folders
    rtl/   design files (one file per module)
    tb/    one testbench per block
    syn/   DC scripts
    sw/    firmware and tops_regs.h
    data/  weights, test vectors from the AI chat (rtl_data/, tv/)
    docs/  regmap.md

## Files, in the order we create them
| # | File | State |
|---|---|---|
| 0 | rtl/tops_pkg.sv, rtl/tops_obi_if.sv, docs/regmap.md, sw/tops_regs.h | done (this zip) |
| 1 | rtl/ai_sram_1rw.sv, rtl/ai_wbank.sv, tb/tb_ai_wbank.sv | from Phase 4.1, VCS run pending |
| 2 | rtl/dsp_v2.sv + tb/tb_dsp_v2.sv | next |
| 3 | rtl/feat_extract.sv + tb | |
| 4 | rtl/mlp_engine.sv + tb | |
| 5 | rtl/decision_unit.sv + tb | |
| 6 | rtl/adc_adapter.sv + tb | |
| 7 | rtl/tops_top.sv (decode to the 4 blocks, uses TopsAddrMap) + tb | |
| 8 | replace `i_your_design_goes_here` in user_domain.sv with tops_top | |

## Rule for every block's register port
Each block with registers has these ports, and tops_obi_if connects them to OBI:
    reg_req_i, reg_we_i, reg_addr_i, reg_wdata_i, reg_be_i  (from tops_obi_if)
    reg_gnt_o   : = reg_req_i (accept at once)
    reg_rvalid_o: registered, one cycle after the grant
    reg_rdata_o : valid with reg_rvalid_o

## Test the interface file (VCS on the lab server, run from tops_user/)
    vcs -full64 -sverilog -timescale=1ns/1ps -debug_access+all tb/stub_croc_pkg.sv rtl/tops_pkg.sv rtl/tops_obi_if.sv tb/tb_tops_obi_if.sv -o simv_obi -l comp_obi.log && ./simv_obi
Expected last line: `DONE reads=16 errors=0`
(tb/stub_croc_pkg.sv only stands in for Croc's package in this unit test.)
