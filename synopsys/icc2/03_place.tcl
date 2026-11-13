##############################################################################
# 03_place.tcl  --  placement + pre-CTS optimisation
##############################################################################
source ../common/setup.tcl
open_block croc_lib:$DESIGN

# Croc has no scan chains; tell the placer not to wait for a SCANDEF
set_app_options -name place.coarse.continue_on_missing_scandef -value true

place_opt

check_legality        > reports/03_legality.rpt
report_qor            > reports/03_qor.rpt
report_timing -max_paths 10 > reports/03_timing.rpt
report_utilization    > reports/03_util.rpt
report_congestion     > reports/03_congestion.rpt
save_block -as ${DESIGN}_03_place
save_block
puts "==== 03_place done ===="
