##############################################################################
# 02_power.tcl  --  power plan: core ring (M8/M9) + mesh (M8/M9) + M1 rails
##############################################################################
source ../common/setup.tcl
open_block croc_lib:$DESIGN

# Ring around the core
create_pg_ring_pattern ring_pat \
    -horizontal_layer M9 -horizontal_width 2.0 -horizontal_spacing 1.0 \
    -vertical_layer   M8 -vertical_width   2.0 -vertical_spacing   1.0
set_pg_strategy ring_s -core \
    -pattern {{name: ring_pat} {nets: {VDD VSS}} {offset: {2 2}}}

# Mesh over the core
create_pg_mesh_pattern mesh_pat -layers { \
    {{vertical_layer: M8}   {width: 1.0} {spacing: interleaving} {pitch: 20} {offset: 5}} \
    {{horizontal_layer: M9} {width: 1.0} {spacing: interleaving} {pitch: 20} {offset: 5}} }
set_pg_strategy mesh_s -core \
    -pattern {{name: mesh_pat} {nets: {VDD VSS}}} \
    -extension {{stop: outermost_ring}}

# Standard-cell rails on M1 (follow the cell rows)
create_pg_std_cell_conn_pattern rail_pat -layers {M1}
set_pg_strategy rail_s -core -pattern {{name: rail_pat} {nets: {VDD VSS}}}

compile_pg -strategies {ring_s mesh_s rail_s}
# rails (M1) and mesh (M8) are different strategies -> no vias between them yet.
# Drop stacked vias M1..M8 wherever a rail crosses a strap of the same net.
create_pg_vias -nets {VDD VSS} -from_layers M1 -to_layers M8 -drc no_check

check_pg_connectivity > reports/02_pg_connectivity.rpt
check_pg_drc          > reports/02_pg_drc.rpt
save_block -as ${DESIGN}_02_power
save_block
puts "==== 02_power done: check reports/02_pg_*.rpt ===="
