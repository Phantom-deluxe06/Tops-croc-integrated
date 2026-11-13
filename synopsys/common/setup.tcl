##############################################################################
# setup.tcl  --  ONE place for every path. Sourced by DC, ICC2-LM and ICC2.
# Edit this file only; the stage scripts never hard-code a path.
##############################################################################

# ---- Design ---------------------------------------------------------------
set DESIGN     croc_soc
# repo root = two levels above this file (croc/synopsys/common -> croc)
set CROC_ROOT  [file normalize [file join [file dirname [info script]] .. ..]]
set SYN_ROOT   [file join $CROC_ROOT synopsys]

# ---- SAED32 EDK root (your lab server path) -------------------------------
set SAED   /home/c2slab/PDK_Vault/SAED32_EDK/SAED32_EDK

# ---- Liberty timing libraries (.db) ---------------------------------------
set DB_DIR $SAED/lib/stdcell_rvt/db_ccs

# TARGET = the cells DC is ALLOWED to map into.
# Keep this RVT-only, because ICC2 needs a physical (NDM) view of every cell
# DC uses, and we only build the RVT NDM.
set TARGET_DB [list \
    $DB_DIR/saed32rvt_tt0p78v25c.db \
]

# LINK = everything DC may READ (your 9 .db files go here).
# >>> Replace this list with the 9 paths already in your dc_shell setup <<<
set LINK_DB [list \
    $DB_DIR/saed32rvt_tt0p78v25c.db \
]

# ---- Technology / physical files (verify with check_paths below) ----------
set TECH_TF   $SAED/tech/milkyway/saed32nm_1p9m_mw.tf
set TLUP_MAX  $SAED/tech/star_rcxt/saed32nm_1p9m_Cmax.tluplus
set TLUP_MIN  $SAED/tech/star_rcxt/saed32nm_1p9m_Cmin.tluplus
set TLUP_MAP  $SAED/tech/star_rcxt/saed32nm_tf_itf_tluplus.map
set STD_LEF   $SAED/lib/stdcell_rvt/lef/saed32nm_rvt_1p9m.lef
set STD_GDS   $SAED/lib/stdcell_rvt/gds/saed32nm_rvt.gds
set GDS_MAP   $SAED/tech/milkyway/saed32nm_1p9m_gdsout_mw.map
set STD_VLOG  $SAED/lib/stdcell_rvt/verilog/saed32nm.v

# Output NDM reference library built by icc2/00_build_ndm.tcl
set STD_NDM   [file join $SYN_ROOT icc2 ndm saed32rvt.ndm]

# ---- Sanity check: print any file that does not exist ---------------------
proc check_paths {} {
    foreach v {TECH_TF TLUP_MAX TLUP_MIN TLUP_MAP STD_LEF STD_GDS GDS_MAP STD_VLOG} {
        upvar #0 $v p
        if {![file exists $p]} { puts "MISSING  $v = $p" } else { puts "ok       $v" }
    }
    foreach f [concat $::TARGET_DB $::LINK_DB] {
        if {![file exists $f]} { puts "MISSING  db  = $f" }
    }
}
