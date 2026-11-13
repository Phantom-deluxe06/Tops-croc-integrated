#!/bin/bash
# Generate the analyze script with Bender, then run DC in batch mode.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
CROC_ROOT=$(cd "$HERE/../.." && pwd)
cd "$HERE"
mkdir -p reports

# 'synopsys' format = ready-made dc_shell 'analyze' commands.
# Bender adds the 'synthesis' and 'synopsys' targets by itself.
bender -d "$CROC_ROOT" script synopsys -t rtl > croc_analyze.tcl

dc_shell -f dc_syn.tcl | tee reports/dc.log
