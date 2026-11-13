##############################################################################
# 04_cts.tcl  --  clock tree synthesis + post-CTS optimisation (incl. hold)
##############################################################################
source ../common/setup.tcl
open_block croc_lib:$DESIGN

# Only these cells may be used to build the clock tree
set_lib_cell_purpose -exclude cts [get_lib_cells */*]
set_lib_cell_purpose -include cts [get_lib_cells {*/NBUFFX*_RVT */INVX*_RVT}]

# Clocks are now real (propagated), not ideal
clock_opt

report_clock_qor             > reports/04_clock_qor.rpt
report_qor                   > reports/04_qor.rpt
report_timing -max_paths 10  > reports/04_timing_setup.rpt
report_timing -delay_type min -max_paths 10 > reports/04_timing_hold.rpt
save_block -as ${DESIGN}_04_cts
save_block
puts "==== 04_cts done ===="
