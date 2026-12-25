# =============================================================================
# build_all.tcl - synthesize + implement every LMS variant, with and without
# DSP48 blocks, and collect utilization / timing / power in one CSV.
#
# Run (Vivado Tcl shell or terminal), from the vivado/ folder:
#     vivado -mode batch -source build_all.tcl
# Optional: pick your board's part
#     vivado -mode batch -source build_all.tcl -tclargs xc7a35tcpg236-1
#
# Output: ../results/vivado_results.csv   (+ full reports in ./reports/)
#
# Notes
#  * Out-of-context (OOC) build of the core only -> no pin constraints needed.
#  * "nodsp" runs use -max_dsp 0 so the multipliers are built from LUTs. This is
#    the fair way to compare architectures: DSP48 slices otherwise hide the
#    cost of a multiplier.
#  * Clock constraint 100 MHz. A negative WNS just means the design cannot run
#    at 100 MHz; Fmax is computed from WNS.
#  * Power here is Vivado's vectorless estimate (default toggle rates). For the
#    report, also do the SAIF-based estimate described in README.md, step 7.
# =============================================================================
set part xc7a100tcsg324-1          ;# Nexys A7-100T. Basys3: xc7a35tcpg236-1
if {$argc > 0} { set part [lindex $argv 0] }

set here [file dirname [file normalize [info script]]]
set rtl  [file normalize $here/../rtl]
set out  [file normalize $here/../results]
file mkdir $out
file mkdir $here/reports

# name   W  WW FW MU_SH SIGN_ERROR   (must match python/config.py)
set variants {
    {conv   16 24 22 6 0}
    {rp     10 18 16 6 0}
    {se     16 24 22 9 1}
    {rp_se  10 18 16 9 1}
}

proc grab {txt pattern} {
    if {[regexp -line $pattern $txt -> v]} { return $v }
    return "NA"
}

set csv [open $out/vivado_results.csv w]
puts $csv "variant,dsp_mode,LUT,LUTRAM,FF,DSP,BRAM,WNS_ns,Fmax_MHz,P_total_W,P_dynamic_W,P_static_W"

foreach v $variants {
    lassign $v name W WW FW MU SE
    foreach dsp {dsp nodsp} {
        set tag ${name}_${dsp}
        puts "================= $tag ================="
        close_project -quiet
        create_project -in_memory -part $part
        read_verilog $rtl/lms_parallel.v

        set gen [list -generic N=16 -generic W=$W -generic WW=$WW -generic FW=$FW \
                      -generic MU_SH=$MU -generic SIGN_ERROR=$SE]
        set extra [list]
        if {$dsp eq "nodsp"} { set extra [list -max_dsp 0] }
        synth_design -top lms_parallel -part $part -mode out_of_context {*}$gen {*}$extra

        create_clock -name clk -period 10.000 [get_ports clk]
        opt_design
        place_design
        route_design

        set ut [report_utilization -return_string]
        report_utilization        -file $here/reports/${tag}_util.rpt
        report_timing_summary     -file $here/reports/${tag}_timing.rpt
        set pw [report_power -return_string]
        report_power              -file $here/reports/${tag}_power.rpt

        set lut    [grab $ut {^\|\s*Slice LUTs\*?\s*\|\s*(\d+)}]
        set lutram [grab $ut {^\|\s*LUT as Memory\s*\|\s*(\d+)}]
        set ff     [grab $ut {^\|\s*Slice Registers\s*\|\s*(\d+)}]
        set dspn   [grab $ut {^\|\s*DSPs\s*\|\s*(\d+)}]
        set bram   [grab $ut {^\|\s*Block RAM Tile\s*\|\s*([\d.]+)}]
        set wns    [get_property SLACK [get_timing_paths -delay_type max]]
        set fmax   [format %.1f [expr {1000.0 / (10.0 - $wns)}]]
        set ptot   [grab $pw {^\|\s*Total On-Chip Power \(W\)\s*\|\s*([\d.]+)}]
        set pdyn   [grab $pw {^\|\s*Dynamic \(W\)\s*\|\s*([\d.]+)}]
        set psta   [grab $pw {^\|\s*Device Static \(W\)\s*\|\s*([\d.]+)}]

        puts $csv "$name,$dsp,$lut,$lutram,$ff,$dspn,$bram,$wns,$fmax,$ptot,$pdyn,$psta"
        flush $csv
        write_checkpoint -force $here/reports/${tag}_routed.dcp
    }
}
close $csv
puts "Results written to $out/vivado_results.csv"
