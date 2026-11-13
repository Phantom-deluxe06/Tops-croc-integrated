#!/bin/bash
##############################################################################
# run_vcs.sh  --  RTL simulation of Croc with Synopsys VCS
#
# usage:  ./run_vcs.sh                         # compile + run helloworld
#         ./run_vcs.sh ../../sw/bin/foo.hex    # run another program
#         ./run_vcs.sh <hex> waves             # also dump croc.fsdb for Verdi
##############################################################################
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
CROC_ROOT=$(cd "$HERE/../.." && pwd)
cd "$HERE"
mkdir -p reports

HEX=$(readlink -f "${1:-$CROC_ROOT/sw/bin/helloworld.hex}")
WAVES=${2:-}

# 1) File list from Bender (same targets Croc's own Questa script uses,
#    'vsim' swapped for 'vcs'). flist-plus = +incdir+ / +define+ / files.
bender -d "$CROC_ROOT" script flist-plus \
    -t rtl -t simulation -t vcs -t verilator \
    -D SYNTHESIS -D SIMULATION > croc_rtl.f
echo "[run_vcs] file list: $(grep -c '\.sv' croc_rtl.f) SV files"

# 2) Compile + elaborate
vcs -full64 -sverilog -timescale=1ns/1ps \
    -kdb -debug_access+all -lca \
    +lint=TFIPC-L -assert svaext \
    -f croc_rtl.f -top tb_croc_soc \
    -o simv -l reports/compile_rtl.log

# 3) Run
if [ "$WAVES" = "waves" ]; then
  cat > dump.ucli <<EOF
fsdbDumpfile croc.fsdb
fsdbDumpvars 0 tb_croc_soc +all
run
quit
EOF
  ./simv +binary="$HEX" -ucli -i dump.ucli -l reports/sim_rtl.log
else
  ./simv +binary="$HEX" -l reports/sim_rtl.log
fi
echo "[run_vcs] done -> reports/sim_rtl.log"
