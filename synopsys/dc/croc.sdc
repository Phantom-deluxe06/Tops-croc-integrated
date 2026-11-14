##############################################################################
# croc.sdc  --  timing constraints for croc_soc (SAED32, starting point)
##############################################################################
set CLK_PERIOD  10.0     ;# clk_i      : 100 MHz  (tighten once it closes)
set JTAG_PERIOD 100.0    ;# jtag_tck_i : 10 MHz
set RTC_PERIOD  30517.0  ;# ref_clk_i  : 32.768 kHz real-time clock

# --- Clocks ----------------------------------------------------------------
create_clock -name clk_sys -period $CLK_PERIOD  [get_ports clk_i]
create_clock -name clk_jtg -period $JTAG_PERIOD [get_ports jtag_tck_i]
create_clock -name clk_rtc -period $RTC_PERIOD  [get_ports ref_clk_i]

# The three clocks are unrelated; the RTL already has CDC synchronisers.
set_clock_groups -asynchronous -group clk_sys -group clk_jtg -group clk_rtc

set_clock_uncertainty -setup 0.20 [all_clocks]
set_clock_uncertainty -hold  0.05 [all_clocks]
set_clock_transition  0.10 [all_clocks]

# --- Test mode tied off (functional mode only) -----------------------------
set_case_analysis 0 [get_ports testmode_i]

# --- Resets are asynchronous, synchronised inside (rstgen) ----------------
set_false_path -from [get_ports {rst_ni jtag_trst_ni}]

# --- I/O delays --------------------------------------------------------------
set clk_ports  [get_ports {clk_i jtag_tck_i ref_clk_i}]
set jtag_in    [get_ports {jtag_tdi_i jtag_tms_i}]
set misc_in    [remove_from_collection [all_inputs] \
                 [add_to_collection $clk_ports \
                   [get_ports {jtag_tdi_i jtag_tms_i rst_ni jtag_trst_ni testmode_i}]]]

set_input_delay  [expr 0.3*$JTAG_PERIOD] -clock clk_jtg $jtag_in
set_output_delay [expr 0.3*$JTAG_PERIOD] -clock clk_jtg [get_ports jtag_tdo_o]

set_input_delay  [expr 0.3*$CLK_PERIOD]  -clock clk_sys $misc_in
set_output_delay [expr 0.3*$CLK_PERIOD]  -clock clk_sys \
                 [remove_from_collection [all_outputs] [get_ports jtag_tdo_o]]

# --- Environment -------------------------------------------------------------
set_driving_cell -lib_cell NBUFFX2_RVT [remove_from_collection [all_inputs] $clk_ports]
set_load 0.01 [all_outputs]
set_max_transition 0.5 [current_design]
set_max_fanout 32 [current_design]
