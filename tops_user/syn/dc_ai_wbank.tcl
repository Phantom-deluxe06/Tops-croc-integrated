# ============================================================================
# dc_ai_wbank.tcl - Phase 4.1 synthesis check of the weight bank
# ----------------------------------------------------------------------------
# Purpose: prove EARLY that Design Compiler understands the SAED32 SRAM macro,
# before the whole chip depends on it. Run from the ai_acc/ folder:
#     dc_shell -f syn/dc_ai_wbank.tcl | tee syn/dc_ai_wbank.log
# Pass condition: report_reference lists 2 x SRAM1RW512x32 (USE_MACRO=1),
#                 and check_design reports no unresolved references.
# ============================================================================

set PDK  /home/c2slab/PDK_Vault/SAED32_EDK/SAED32_EDK/lib
set USE_MACRO 1                     ;# set to 0 to see the flip-flop version

# --- 1. Libraries -----------------------------------------------------------
# target_library = cells DC may USE to build logic (standard cells, 1.05 V).
# link_library   = everything DC may FIND when linking: '*' (designs in
#                  memory) + standard cells + the SRAM macro library.
#                  The SRAM is only in link_library: DC must not invent SRAMs,
#                  it just has to recognise the ones we instantiate.
set std_db  $PDK/stdcell_rvt/db_nldm/saed32rvt_tt1p05v25c.db
set sram_db $PDK/sram/db_nldm/saed32sram_tt1p05v25c.db
set_app_var target_library [list $std_db]
set_app_var link_library   [list * $std_db $sram_db]

# --- 2. Read the RTL ----------------------------------------------------------
# analyze = parse + syntax check, elaborate = build the design with parameters
define_design_lib WORK -path ./syn/work
analyze -format sverilog {rtl/ai_sram_1rw.sv rtl/ai_wbank.sv}
elaborate ai_wbank -parameters "USE_MACRO=$USE_MACRO"
current_design ai_wbank
link

# --- 3. Constraints: 100 MHz, simple I/O budgets -------------------------------
create_clock -name clk -period 10.0 [get_ports clk_i]
set_input_delay  2.0 -clock clk [remove_from_collection [all_inputs] [get_ports clk_i]]
set_output_delay 2.0 -clock clk [all_outputs]

# --- 4. Compile and report -------------------------------------------------------
check_design > syn/ai_wbank_check_design.rpt
compile_ultra
report_reference -hierarchy > syn/ai_wbank_reference.rpt
report_area      -hierarchy > syn/ai_wbank_area.rpt
report_timing -max_paths 5  > syn/ai_wbank_timing.rpt
write -format verilog -hierarchy -output syn/ai_wbank_netlist.v

puts "==== SRAM macros found in the netlist: ===="
puts [get_cells -hierarchical -filter "ref_name =~ SRAM1RW*"]
exit
