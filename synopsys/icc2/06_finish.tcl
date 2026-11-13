##############################################################################
# 06_finish.tcl  --  fillers, final checks, write GDS / netlist / SPEF / SDF
##############################################################################
source ../common/setup.tcl
open_block croc_lib:$DESIGN

# Fill empty row space so N-well / implant / power rails are continuous
create_stdcell_fillers -lib_cells [get_lib_cells */SHFILL*_RVT]
connect_pg_net -net VDD [get_pins -hierarchical */VDD]
connect_pg_net -net VSS [get_pins -hierarchical */VSS]
remove_stdcell_fillers_with_violation

# Final checks
check_routes          > reports/06_check_routes.rpt
check_lvs             > reports/06_check_lvs.rpt
check_pg_connectivity > reports/06_pg_connectivity.rpt
report_qor            > reports/06_qor.rpt
report_timing -max_paths 10 > reports/06_timing_setup.rpt
report_timing -delay_type min -max_paths 10 > reports/06_timing_hold.rpt
report_power          > reports/06_power.rpt
report_area           > reports/06_area.rpt

# Outputs
write_verilog -exclude {physical_only_cells pg_objects} out/${DESIGN}_pnr.v    ;# for GLS
write_verilog -exclude {physical_only_cells}            out/${DESIGN}_pnr_pg.v ;# for LVS
write_parasitics -output out/${DESIGN}
write_sdf  out/${DESIGN}_pnr.sdf
write_sdc  -output out/${DESIGN}_pnr.sdc
write_gds  -design $DESIGN -layer_map $GDS_MAP -merge_files $STD_GDS \
           -long_names out/${DESIGN}.gds

save_block -as ${DESIGN}_06_final
save_block
puts "==== 06_finish done: out/${DESIGN}.gds ===="
