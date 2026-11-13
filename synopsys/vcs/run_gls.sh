#!/bin/bash
##############################################################################
# run_gls.sh  --  Gate-level simulation (zero-delay) of a Croc netlist
#
# usage:  ./run_gls.sh dc   [hex]   # DC netlist   (../dc/out/croc_soc.v)
#         ./run_gls.sh pnr  [hex]   # ICC2 netlist (../icc2/out/croc_soc_pnr.v)
#
# Idea: testbench + packages come from the RTL file list, the DUT comes from
# the netlist. We drop every RTL file that DC synthesised (otherwise the same
# module would be defined twice) but keep *_pkg files, because the testbench
# still imports them and packages contain no modules.
##############################################################################
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
CROC_ROOT=$(cd "$HERE/../.." && pwd)
cd "$HERE"
mkdir -p reports

case "${1:-dc}" in
  dc)  NETLIST=$CROC_ROOT/synopsys/dc/out/croc_soc.v ;;
  pnr) NETLIST=$CROC_ROOT/synopsys/icc2/out/croc_soc_pnr.v ;;
  *)   echo "usage: $0 dc|pnr [hex]"; exit 1 ;;
esac
HEX=$(readlink -f "${2:-$CROC_ROOT/sw/bin/helloworld.hex}")
SAED_VLOG=/home/c2slab/PDK_Vault/SAED32_EDK/SAED32_EDK/lib/stdcell_rvt/verilog/saed32nm.v

# sim list (tb + design) and synth list (design only)
bender -d "$CROC_ROOT" script flist-plus -t rtl -t simulation -t vcs -t verilator \
    -D SYNTHESIS -D SIMULATION > croc_rtl.f
bender -d "$CROC_ROOT" script flist -t rtl -t synthesis -t synopsys > syn_files.txt

# files to drop = synthesised files that are NOT packages
grep -v -E 'pkg\.sv$' syn_files.txt > drop.txt
grep -vxF -f drop.txt croc_rtl.f > croc_gls.f
echo "[run_gls] kept $(grep -c '\.sv' croc_gls.f) tb/pkg files, netlist = $NETLIST"

vcs -full64 -sverilog -timescale=1ns/1ps \
    +delay_mode_zero +notimingcheck +nospecify \
    -kdb -debug_access+all -lca \
    -f croc_gls.f "$NETLIST" -v "$SAED_VLOG" \
    -top tb_croc_soc -o simv_gls -l reports/compile_gls_$1.log

./simv_gls +binary="$HEX" -l reports/sim_gls_$1.log
echo "[run_gls] done -> reports/sim_gls_$1.log"
