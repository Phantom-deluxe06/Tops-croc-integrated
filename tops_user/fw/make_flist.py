"""Build the VCS file list for the Croc SoC + TOPS firmware test from YOUR Croc fork's bender-generated
vsim/compile_rtl.tcl (so any change you made to Croc - SRAM size, technology files - is picked up).
Paths are written relative to the Croc root; run VCS from the Croc root.
  python3 tops_user/fw/make_flist.py            (run from the Croc root, writes tops_user/sim/fw/croc_tops_vcs.f)"""
import re, os, sys
croc = "."
tcl = os.path.join(croc, "vsim", "compile_rtl.tcl")
out = os.path.join("tops_user", "sim", "fw", "croc_tops_vcs.f")
if not os.path.exists(tcl): sys.exit(f"cannot find {tcl} (run this from the Croc root)")
t = open(tcl).read()
files, inc = [], []
for m in re.finditer(r'"([^"]+)"', t):
    x = m.group(1).replace("$ROOT/", "").replace("$ROOT", ".")
    if x.startswith("+incdir+"):
        if x not in inc: inc.append(x)
    elif x.endswith((".sv", ".v")) and x not in files:
        files.append(x)
tops = [f"tops_user/rtl/{n}.sv" for n in ["dsp_rom_pkg", "tops_obi_if", "adc_adapter", "dsp_v2", "feat_extract",
        "ai_sram_1rw", "ai_wbank", "ai_acc", "tops_top"]] + ["tops_user/tb/sram_model.sv"]
res, seen_ud, seen_tb = [], False, False
for f in files:
    if f.endswith("rtl/user_domain.sv"): res += tops; seen_ud = True
    if f.endswith("riscv-dbg/dmi_test.sv") and not any(r.endswith("dmi_intf.sv") for r in res):
        res.append(f.replace("dmi_test.sv", "dmi_intf.sv"))
    if f.endswith("tb_croc_soc.sv"): f = "tops_user/fw/tb_croc_tops.sv"; seen_tb = True
    res.append(f)
if not seen_ud: sys.exit("rtl/user_domain.sv not found in compile_rtl.tcl")
if not seen_tb: res.append("tops_user/fw/tb_croc_tops.sv")
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w") as fo:
    fo.write("\n".join(inc + ["+define+TARGET_RTL", "+define+TARGET_SIMULATION", "+define+SIMULATION"] + res) + "\n")
print(f"{out}: {len(inc)} include dirs, {len(res)} files")
