##############################################################################
# 01_init.tcl  --  design library, netlist import, parasitics, scenario,
#                  floorplan, pins
##############################################################################
source ../common/setup.tcl
file mkdir reports out

# ---- Library + netlist ------------------------------------------------------
if {[file exists croc_lib]} { file delete -force croc_lib }
create_lib croc_lib -technology $TECH_TF -ref_libs $STD_NDM
read_verilog -top $DESIGN ../dc/out/${DESIGN}.v
link_block

# ---- Power nets (no UPF: create them by hand and hook every cell) ----------
create_net -power  VDD
create_net -ground VSS
connect_pg_net -net VDD [get_pins -hierarchical */VDD]
connect_pg_net -net VSS [get_pins -hierarchical */VSS]

# ---- RC extraction models + one functional scenario ------------------------
read_parasitic_tech -tlup $TLUP_MAX -layermap $TLUP_MAP -name Cmax
read_parasitic_tech -tlup $TLUP_MIN -layermap $TLUP_MAP -name Cmin

create_mode   func
create_corner tt
create_scenario -name func@tt -mode func -corner tt
current_scenario func@tt
read_sdc ../dc/out/${DESIGN}.sdc
set_parasitic_parameters -corners tt -late_spec Cmax -early_spec Cmin
set_temperature 25 -corners tt
# (no UPF) voltage comes from the tt0p78v25c library: 0.78 V
# (no UPF) voltage comes from the tt0p78v25c library: 0.78 V
set_scenario_status func@tt -active true -setup true -hold true \
    -leakage_power true -dynamic_power true -max_transition true -max_capacitance true

# ---- Routing layers: SAED32 has M1..M9 ------------------------------------
set_attribute [get_layers {M1 M3 M5 M7 M9}] routing_direction horizontal
set_attribute [get_layers {M2 M4 M6 M8}]    routing_direction vertical
set_ignored_layers -min_routing_layer M1 -max_routing_layer M7   ;# M8/M9 = power

# ---- Floorplan --------------------------------------------------------------
initialize_floorplan -core_utilization 0.55 -shape R -side_ratio {1 1} -core_offset {12}

# ---- Pins on the block edge (no pad ring: croc_soc is a hard block) -------
set_block_pin_constraints -self -allowed_layers {M3 M4 M5 M6}
place_pins -self

report_utilization > reports/01_util.rpt
save_block -as ${DESIGN}_01_init
save_block
puts "==== 01_init done ===="
