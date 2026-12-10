#!/bin/bash
# G0 check for 1-TOPS signoff checklist - run on the lab server
# Usage:  bash g0_check.sh ~/Documents/INFINITY_CROC
# Output: g0_check.log in the current folder (this log is the G0 evidence)

PROJ=${1:-~/Documents/INFINITY_CROC}
LOG=g0_check_$(date +%Y%m%d).log
exec > >(tee "$LOG") 2>&1

echo "==== G0 check  $(date)  host=$(hostname)  user=$(whoami)"

tool () {   # $1 = binary name, $2 = version flag
  if command -v "$1" >/dev/null 2>&1; then
    echo "[FOUND]   $1 -> $(command -v $1)"
    timeout 60 "$1" $2 2>&1 | grep -m2 -iE "version|release|[A-Z]-20[0-9]{2}" | sed 's/^/          /'
  else
    echo "[MISSING] $1"
  fi
}

echo; echo "---- 0.1 Front-end tools (approved: VCS, Verdi, SpyGlass, DC/FC, Tessent)"
tool vcs      -ID
tool verdi    -version
tool spyglass -version
tool dc_shell -version
tool fc_shell -version
tool tessent  -version
echo "  (substitute check) TestMAX:"; tool tmax -version

echo; echo "---- 0.1 VCS hello-world"
mkdir -p /tmp/g0_hello && cd /tmp/g0_hello
cat > hello.sv <<'EOF'
module hello; initial begin $display("HELLO_VCS_OK"); $finish; end endmodule
EOF
vcs -sverilog -full64 hello.sv -o simv_hello -l comp.log >/dev/null 2>&1 && ./simv_hello | grep HELLO_VCS_OK || echo "VCS hello-world FAILED (see /tmp/g0_hello/comp.log)"
cd - >/dev/null

echo; echo "---- 0.2 Back-end tools (approved: Innovus, PrimeTime, Conformal LEC, Calibre, Voltus)"
tool innovus  -version
tool pt_shell -version
tool lec      -version
tool calibre  -version
tool voltus   -version
echo "  (substitutes on server)"
tool icc2_shell -version
tool icv        -version
tool fm_shell   -version
tool starxtract -version

echo; echo "---- 0.3 RISC-V GNU toolchain"
GCC=$(command -v riscv32-unknown-elf-gcc || command -v riscv64-unknown-elf-gcc)
if [ -n "$GCC" ]; then
  echo "[FOUND]   $GCC"; $GCC --version | head -1
  echo 'int main(){return 0;}' > /tmp/g0_hello/h.c
  $GCC -march=rv32imc -mabi=ilp32 -nostartfiles -Wl,-e,main /tmp/g0_hello/h.c -o /tmp/g0_hello/h.elf \
    && echo "  bare-metal compile+link OK" || echo "  compile FAILED"
else echo "[MISSING] riscv32/64-unknown-elf-gcc"; fi

echo; echo "---- 0.4 Spike ISS"
tool spike --help

echo; echo "---- 0.5 PDK / libraries"
echo "  dirs under ~/PDK_Vault:"; ls ~/PDK_Vault 2>/dev/null | sed 's/^/          /'
DB=/home/c2slab/PDK_Vault/SAED32_EDK/SAED32_EDK/lib/stdcell_rvt/db_ccs/saed32rvt_tt0p78v25c.db
echo "  SAED32 RVT db: $([ -f $DB ] && echo present || echo NOT FOUND)"
echo "  SAED32 SRAM / IO libs:"; ls -d ~/PDK_Vault/SAED32_EDK/SAED32_EDK/lib/*/ 2>/dev/null | sed 's/^/          /'
command -v dc_shell >/dev/null && dc_shell -x "read_db $DB; list_libs; exit" 2>&1 | grep -iE "saed|error" | head -5

echo; echo "---- 0.6 Version control  ($PROJ)"
if cd "$PROJ" 2>/dev/null; then
  git rev-parse --is-inside-work-tree 2>/dev/null && {
    echo "  remote:"; git remote -v | head -2
    echo "  last commit: $(git log -1 --format='%h %ad %s' --date=short)"
    echo "  tags: $(git tag | tr '\n' ' ')"
    echo "  uncommitted files: $(git status --porcelain | wc -l)"
  } || echo "  NOT a git repo"
  echo; echo "---- 0.7 One-command regression"
  ls Makefile makefile */Makefile 2>/dev/null
  grep -nE "^[a-z_-]*regress[a-z_]*:" Makefile */Makefile 2>/dev/null || echo "  no 'regress' target found"
  cd - >/dev/null
else echo "  project folder $PROJ not found"; fi

echo; echo "==== done. Log saved as $LOG"
