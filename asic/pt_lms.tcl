# =============================================================================
# pt_lms.tcl - PrimeTime timing + power of ONE synthesized LMS variant
#
# Do not run directly - use ./run_pt.sh:
#     VARIANT=rp_se pt_shell -f pt_lms.tcl
# Needs output/lms_<v>.v and const/lms_<v>.sdc from run_dc.sh.
# Power uses the gate-level SAIF from "./run_vcs.sh gate" if it exists
# (best), else the RTL SAIF, else a default 10 % toggle rate (least accurate).
# =============================================================================
if {[info exists env(VARIANT)]} { set v $env(VARIANT) } else { set v rp_se }
puts "### PrimeTime: variant $v"
file mkdir reports logs

set target_library "/opt/pdks/SAED32nm/SAED32_EDK/lib/stdcell_rvt/db_nldm/saed32rvt_ss0p95v125c.db"
set_app_var search_path [list .]
set_app_var link_path   [list * $target_library]

read_verilog output/lms_${v}.v
current_design lms_parallel
link_design
read_sdc const/lms_${v}.sdc

# ---------------- timing ----------------
update_timing
report_global_timing                              > reports/${v}_pt_global_timing.rpt
report_timing -delay_type max -max_paths 10       > reports/${v}_pt_setup.rpt
report_timing -delay_type min -max_paths 10       > reports/${v}_pt_hold.rpt
report_constraint -all_violators                  > reports/${v}_pt_violators.rpt

# ---------------- power (PrimeTime PX) ----------------
set_app_var power_enable_analysis true
set_app_var power_analysis_mode   averaged
if {[file exists saif/${v}_gate.saif]} {
    read_saif saif/${v}_gate.saif -strip_path tb_lms/dut
    set src "gate-level SAIF"
} elseif {[file exists saif/${v}_rtl.saif]} {
    read_saif saif/${v}_rtl.saif -strip_path tb_lms/dut
    set src "RTL SAIF"
} else {
    set_switching_activity -static_probability 0.5 -toggle_rate 0.1 \
        -base_clock sys_clk [remove_from_collection [all_inputs] [get_ports clk]]
    set src "default activity (10% toggle)"
}
puts "### power activity source: $src"
update_power
report_switching_activity -list_not_annotated     > reports/${v}_pt_activity.rpt
report_power                                      > reports/${v}_pt_power.rpt
report_power -hierarchy                           > reports/${v}_pt_power_hier.rpt
echo "activity source: $src"                      >> reports/${v}_pt_power.rpt

exit
