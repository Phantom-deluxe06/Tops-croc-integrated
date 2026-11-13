#!/bin/bash
# usage:  ./run_icc2.sh ndm        # one-time library build
#         ./run_icc2.sh 01_init    # then 02_power 03_place 04_cts 05_route 06_finish
#         ./run_icc2.sh all        # 01..06 in a row
#         ./run_icc2.sh gui        # open the current block in the GUI
set -e
cd "$(dirname "$0")"
mkdir -p logs reports out

run() { icc2_shell -f "$1.tcl" -output_log_file "logs/$1.log" <<< "exit"; }

case "$1" in
  ndm) icc2_lm_shell -f 00_build_ndm.tcl -output_log_file logs/00_ndm.log ;;
  all) for s in 01_init 02_power 03_place 04_cts 05_route 06_finish; do run $s; done ;;
  gui) icc2_shell -gui -x "open_block croc_lib:croc_soc" ;;
  *)   run "$1" ;;
esac
