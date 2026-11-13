##############################################################################
# 00_build_ndm.tcl  --  ONE-TIME: build the ICC2 reference library (NDM)
# run:  icc2_lm_shell -f 00_build_ndm.tcl
#
# ICC2 cannot read .db/.lef directly as reference libs; it needs NDM.
# NDM = timing (.db) + physical abstract (LEF: pin shapes, size, blockages)
#       + technology (.tf: layers, design rules) in one database.
# If your EDK already has  $SAED/lib/stdcell_rvt/ndm/*.ndm  skip this and point
# STD_NDM in setup.tcl to it.
##############################################################################
source ../common/setup.tcl
file mkdir ndm

create_workspace -flow normal -technology $TECH_TF saed32rvt
read_db  $TARGET_DB
read_lef $STD_LEF
check_workspace
commit_workspace -force -output $STD_NDM
puts "==== NDM written: $STD_NDM ===="
exit
