##############################################################################
# 05_route.tcl  --  global/track/detail routing + post-route optimisation
##############################################################################
source ../common/setup.tcl
open_block croc_lib:$DESIGN

route_auto
route_opt

check_routes                 > reports/05_check_routes.rpt
report_qor                   > reports/05_qor.rpt
report_timing -max_paths 10  > reports/05_timing_setup.rpt
report_timing -delay_type min -max_paths 10 > reports/05_timing_hold.rpt
save_block -as ${DESIGN}_05_route
save_block
puts "==== 05_route done ===="
