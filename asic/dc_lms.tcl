# =============================================================================
# dc_lms.tcl - Design Compiler synthesis of ONE LMS variant (SAED32nm)
#
# Do not run directly - use ./run_dc.sh, which runs this for all 4 variants:
#     VARIANT=rp_se dc_shell -f dc_lms.tcl
# Same structure as the lab's full_adder script.
# =============================================================================

# 0. Which variant?   name -> {W WW FW MU_SH SIGN_ERROR}   (= python/config.py)
array set VARS {
    conv  {16 24 22 6 0}
    rp    {10 18 16 6 0}
    se    {16 24 22 9 1}
    rp_se {10 18 16 9 1}
}
if {[info exists env(VARIANT)]} { set v $env(VARIANT) } else { set v rp_se }
lassign $VARS($v) W WW FW MU SE
puts "### Synthesizing variant $v : W=$W WW=$WW FW=$FW MU_SH=$MU SIGN_ERROR=$SE"

# 1. Directories
file mkdir logs reports const output work
set sh_output_log_file "logs/dc_${v}.log"

# 2. Libraries (from the lab script - change here if your lab path differs)
set_app_var search_path       [list . ../rtl]
set_app_var target_library    "/opt/pdks/SAED32nm/SAED32_EDK/lib/stdcell_rvt/db_nldm/saed32rvt_ss0p95v125c.db"
set_app_var synthetic_library "dw_foundation.sldb"
set_app_var link_library      [list * $target_library $synthetic_library]

# 3. Read and elaborate with this variant's parameters
define_design_lib WORK -path "work"
analyze -library WORK -format verilog ../rtl/lms_parallel.v
elaborate lms_parallel -architecture verilog -library WORK \
    -parameters "N=16,W=$W,WW=$WW,FW=$FW,MU_SH=$MU,SIGN_ERROR=$SE"
# elaborate names the design e.g. lms_parallel_N16_W10_...; rename it back so
# the netlist module is always called lms_parallel (the testbench expects it)
rename_design [get_object_name [current_design]] lms_parallel
current_design lms_parallel
link
check_design > reports/${v}_check_design.rpt

# 4. Constraints: 100 MHz, same as the FPGA flow
create_clock -name sys_clk -period 10.0 [get_ports clk]
set_clock_uncertainty 0.2 [get_clocks sys_clk]
set_input_delay  2.0 -clock sys_clk [remove_from_collection [all_inputs] [get_ports clk]]
set_output_delay 2.0 -clock sys_clk [all_outputs]
group_path -name REGOUT -to   [all_outputs]
group_path -name REGIN  -from [remove_from_collection [all_inputs] [get_ports clk]]
set_max_area 0
set_fix_multiple_port_nets -all -buffer_constants

# 5. Compile, then flatten (one flat netlist: simpler gate-level sim + SAIF)
compile -area_effort medium -map_effort high -power_effort high
ungroup -all -flatten

# 6. Reports
report_area -hierarchy           > reports/${v}_area.rpt
report_qor                       > reports/${v}_qor.rpt
report_cell                      > reports/${v}_cells.rpt
report_reference                 > reports/${v}_reference.rpt
report_resources                 > reports/${v}_resources.rpt
report_power -analysis_effort medium > reports/${v}_dc_power.rpt
report_timing -delay max -path full -max_paths 20 > reports/${v}_dc_setup.rpt
report_timing -delay min -path full -max_paths 20 > reports/${v}_dc_hold.rpt
report_constraint -all_violators > reports/${v}_violators.rpt

# 7. Outputs for VCS (gate-level sim) and PrimeTime
change_names -rules verilog -hierarchy
write_sdc const/lms_${v}.sdc
write -f ddc -hierarchy -output output/lms_${v}.ddc
write -hierarchy -format verilog -output output/lms_${v}.v

exit
