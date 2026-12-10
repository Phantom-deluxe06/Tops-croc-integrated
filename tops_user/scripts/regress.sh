#!/bin/bash
# =============================================================================
# scripts/regress.sh - TOPS RTL regression (VCS). Run from tops_user/:
#     bash scripts/regress.sh            quick: golden tests on 10 signals, L2 random 1 run x 20 signals
#     bash scripts/regress.sh full       full : golden tests on 200 signals, L2 random 4 ADC modes x 60 signals
#     bash scripts/regress.sh uvm        UVM only: reset, bit-bash, memory walk, classify (seeds 1..3), all-in-one
#     bash scripts/regress.sh fw         Level 5a only: C firmware on Croc's RISC-V core (whole SoC, JTAG load, interrupts)
#     (full also runs the UVM tests and, when the patched Croc files are installed, the firmware test)
#     COV=1 bash scripts/regress.sh ...  also collect VCS code coverage (line/cond/FSM/branch/toggle) -> sim/urg_report
# Every test is compiled with the SVA checkers in sva/ bound in. A test passes only if its log has
# "TEST PASSED" and no "SVA FAIL". Logs: sim/<test>/run_<test>.log (L2 runs: sim/l2_random/run_<run>.log)
# The Croc user_domain test runs only when the patched Croc user_domain.sv is installed in $CROC_RTL (default ../rtl).
# =============================================================================
cd "$(dirname "$0")/.." || exit 1
MODE=${1:-quick}
if [ "$MODE" = "full" ]; then N=200; L2N=60; else N=10; L2N=20; fi
CROC=${CROC_RTL:-../rtl}
CM=""; [ "${COV:-0}" = "1" ] && CM="-cm line+cond+fsm+branch+tgl"
VCS="vcs -sverilog -full64 -timescale=1ns/1ps -q"
S_OBI=sva/tops_obi_if_sva.sv; S_ADC=sva/adc_adapter_sva.sv; S_DSP=sva/dsp_v2_sva.sv
S_FE=sva/feat_extract_sva.sv;  S_AI=sva/ai_acc_sva.sv
S_ALL="$S_OBI $S_ADC $S_DSP $S_FE $S_AI"
TOP_RTL="rtl/dsp_rom_pkg.sv rtl/tops_obi_if.sv rtl/adc_adapter.sv rtl/dsp_v2.sv rtl/feat_extract.sv rtl/ai_sram_1rw.sv rtl/ai_wbank.sv rtl/ai_acc.sv rtl/tops_top.sv"
mkdir -p sim
PASS=0; FAIL=0; SKIP=0; RESULTS=(); VDBS=()

build() {   # build <name> <top> <sources...>
  local name=$1 top=$2; shift 2
  local d=sim/$name; rm -rf "$d"; mkdir -p "$d"
  [ -n "$CM" ] && CMD="$CM -cm_dir $d/cov.vdb" || CMD=""
  $VCS $CMD -Mdir="$d/csrc" -o "$d/simv" -top "$top" "$@" -l "$d/comp.log" > /dev/null 2>&1
}
runsim() {  # runsim <name> <build-name> <plusargs>
  local name=$1 b=$2 args=$3; local d=sim/$b
  [ -n "$CM" ] && CMR="$CM -cm_dir $d/cov.vdb -cm_name $name" || CMR=""
  "$d/simv" -no_save $CMR $args > "sim/$b/run_$name.log" 2>&1
  local log=sim/$b/run_$name.log
  local line; line=$(grep -m1 -E "TEST (PASSED|FAILED)" "$log")
  local nsva; nsva=$(grep -c "SVA FAIL" "$log")
  local cov; cov=$(grep -m1 -oE "COVERAGE [0-9]+ / [0-9]+ bins = [0-9]+%" "$log")
  if echo "$line" | grep -q "TEST PASSED" && [ "$nsva" -eq 0 ]; then
    echo "PASS"; PASS=$((PASS+1)); RESULTS+=("PASS  $name  ${line#*TEST PASSED} ${cov:+ [$cov]}")
  else
    echo "FAIL (see $log)"; FAIL=$((FAIL+1)); RESULTS+=("FAIL  $name  ${line:-no TEST line} (SVA fails: $nsva)")
  fi
}
run() {     # run <name> <top> <plusargs> <sources...>
  local name=$1 top=$2 args=$3; shift 3
  printf "%-18s compile ... " "$name"
  if ! build "$name" "$top" "$@"; then
    echo "COMPILE ERROR (see sim/$name/comp.log)"; FAIL=$((FAIL+1)); RESULTS+=("FAIL  $name  (compile)"); return
  fi
  printf "run ... "; runsim "$name" "$name" "$args"
  VDBS+=("sim/$name/cov.vdb")
}

echo "=== TOPS regression ($MODE) $(date) ==="
if [ "$MODE" = "quick" ] || [ "$MODE" = "full" ]; then
# ---- Level 0: golden-vector bit-exact ----
run obi_if       tb_if           ""         tb/stub_croc_pkg.sv rtl/tops_obi_if.sv $S_OBI tb/tb_tops_obi_if.sv
run adc_adapter  tb_adc_adapter  ""         rtl/adc_adapter.sv $S_ADC tb/tb_adc_adapter.sv
run dsp_v2       tb_dsp_v2       "+NSIG=$N" rtl/dsp_rom_pkg.sv rtl/dsp_v2.sv $S_DSP tb/tb_dsp_v2.sv
run feat_extract tb_feat_extract "+NSIG=$N" rtl/feat_extract.sv $S_FE tb/tb_feat_extract.sv
run ai_acc       tb_ai_acc       "+NSIG=$N" rtl/ai_sram_1rw.sv rtl/ai_wbank.sv rtl/ai_acc.sv $S_AI tb/tb_ai_acc.sv
run tops_top     tb_tops_top     "+NSIG=$N" tb/stub_croc_pkg.sv $TOP_RTL $S_ALL tb/tb_tops_top.sv
# ---- Level 1: directed corner tests ----
run adc_corner   tb_adc_corner   ""         rtl/adc_adapter.sv $S_ADC tb/tb_adc_corner.sv
run dsp_corner   tb_dsp_corner   ""         rtl/dsp_rom_pkg.sv rtl/dsp_v2.sv $S_DSP tb/tb_dsp_corner.sv
run fe_corner    tb_fe_corner    ""         rtl/feat_extract.sv $S_FE tb/tb_fe_corner.sv
run ai_corner    tb_ai_corner    ""         rtl/ai_sram_1rw.sv rtl/ai_wbank.sv rtl/ai_acc.sv $S_AI tb/tb_ai_corner.sv
# ---- Level 2: constrained-random full chain (one build, several seeds / ADC modes) ----
printf "%-18s compile ... " "l2_random"
if build l2_random tb_l2_random tb/stub_croc_pkg.sv $TOP_RTL $S_ALL tb/tb_l2_random.sv; then
  echo "ok"; VDBS+=("sim/l2_random/cov.vdb")
  if [ "$MODE" = "full" ]; then L2RUNS="1:0 2:1 3:2 1:3"; else L2RUNS="1:0"; fi
  for r in $L2RUNS; do
    s=${r%:*}; m=${r#*:}
    printf "%-18s run ... " "  l2_s${s}_mode${m}"; runsim "l2_s${s}_mode${m}" l2_random "+SEED=$s +ADCMODE=$m +NSIG=$L2N"
  done
else echo "COMPILE ERROR (see sim/l2_random/comp.log)"; FAIL=$((FAIL+1)); RESULTS+=("FAIL  l2_random  (compile)"); fi
# ---- Croc integration (real addr_decode + obi_demux) ----
if grep -q "i_tops" "$CROC/user_domain.sv" 2>/dev/null; then
  run user_domain tb_user_domain "+NSIG=3" +incdir+$CROC/obi/include +incdir+$CROC/common_cells/include \
      -y $CROC/common_cells -y $CROC/obi +libext+.sv $CROC/common_cells/cf_math_pkg.sv $CROC/obi/obi_pkg.sv \
      $CROC/croc_pkg.sv $CROC/user_pkg.sv tb/sram_model.sv $TOP_RTL $CROC/user_domain.sv $S_ALL tb/tb_user_domain.sv
else
  echo "user_domain        SKIP (patched Croc user_domain.sv not found in $CROC)"; SKIP=$((SKIP+1)); RESULTS+=("SKIP  user_domain")
fi
fi   # not uvm-only
# ---- Level 4: UVM (tops_top, RAL, scoreboard) ----
if [ "$MODE" = "uvm" ] || [ "$MODE" = "full" ]; then
  [ "$MODE" = "full" ] && UN=20 || UN=10
  printf "%-18s compile ... " "uvm"
  if build uvm tb_uvm_top -ntb_opts uvm-1.2 tb/stub_croc_pkg.sv $TOP_RTL $S_ALL uvm/tops_ifs.sv uvm/tops_uvm_pkg.sv uvm/tb_uvm_top.sv; then
    echo "ok"; VDBS+=("sim/uvm/cov.vdb")
    for t in tops_reg_reset_test tops_reg_bitbash_test tops_mem_walk_test; do
      printf "%-18s run ... " "  ${t#tops_}"; runsim "${t#tops_}" uvm "+UVM_TESTNAME=$t +UVM_NO_RELNOTES"
    done
    for s in 1 2 3; do
      printf "%-18s run ... " "  classify_s$s"; runsim "classify_s$s" uvm "+UVM_TESTNAME=tops_classify_test +UVM_NO_RELNOTES +SEED=$s +NSIG=$UN"
    done
    printf "%-18s run ... " "  all_test"; runsim "all_test" uvm "+UVM_TESTNAME=tops_all_test +UVM_NO_RELNOTES +SEED=1 +NSIG=5"
  else echo "COMPILE ERROR (see sim/uvm/comp.log)"; FAIL=$((FAIL+1)); RESULTS+=("FAIL  uvm  (compile)"); fi
fi

# ---- Level 5a: firmware test on Croc's RISC-V core (whole SoC) ----
if [ "$MODE" = "fw" ] || { [ "$MODE" = "full" ] && grep -q "i_tops" "$CROC/user_domain.sv" 2>/dev/null; }; then
  FWD=sim/fw; mkdir -p $FWD
  printf "%-18s compile ... " "fw_croc_soc"
  ( cd .. && python3 tops_user/fw/make_flist.py > /dev/null 2>&1 ) || cp fw/croc_tops_vcs_upstream.f $FWD/croc_tops_vcs.f
  HEX=tops_user/fw/test_tops.hex                                   # prebuilt (Croc SRAM 4 KiB at 0x1000_0000)
  if command -v riscv64-unknown-elf-gcc > /dev/null 2>&1; then     # rebuild from source when a RISC-V GCC exists
    cp fw/test_tops.c fw/tops_fw_data.h ../sw/test/
    if make -C ../sw bin/test/test_tops.hex > $FWD/sw_build.log 2>&1; then HEX=sw/bin/test/test_tops.hex; fi
  fi
  if ( cd .. && $VCS $CM -Mdir=tops_user/$FWD/csrc -o tops_user/$FWD/simv -top tb_croc_tops \
         -f tops_user/$FWD/croc_tops_vcs.f -l tops_user/$FWD/comp.log > /dev/null 2>&1 ); then
    printf "run ($HEX) ... "
    ( cd .. && tops_user/$FWD/simv -no_save +binary=$HEX +tops_weights=tops_user/fw/tops_weights.hex \
        +tops_adc=tops_user/data/tv/tv_adc.mem +tops_nsig=4 ) > $FWD/run.log 2>&1
    if grep -q "Simulation finished: SUCCESS" $FWD/run.log; then
      echo "PASS"; PASS=$((PASS+1)); RESULTS+=("PASS  fw_croc_soc  ($(grep -m1 -oE 'TOPS firmware test PASSED.*' $FWD/run.log))")
    else
      echo "FAIL (see $FWD/run.log)"; FAIL=$((FAIL+1)); RESULTS+=("FAIL  fw_croc_soc  $(grep -m1 -oE 'Simulation finished.*' $FWD/run.log)")
    fi
  else echo "COMPILE ERROR (see $FWD/comp.log)"; FAIL=$((FAIL+1)); RESULTS+=("FAIL  fw_croc_soc  (compile)"); fi
fi

echo; echo "=== summary ==="
for r in "${RESULTS[@]}"; do echo "  $r"; done
echo "  passed $PASS, failed $FAIL, skipped $SKIP"
if [ -n "$CM" ]; then
  echo; echo "=== code coverage (urg) ==="
  urg -full64 -dir ${VDBS[@]} -report sim/urg_report > sim/urg.log 2>&1 && sed -n 1,40p sim/urg_report/dashboard.txt || echo "urg failed, see sim/urg.log"
fi
[ $FAIL -eq 0 ] && echo "REGRESSION PASSED" || echo "REGRESSION FAILED"
[ $FAIL -eq 0 ]
