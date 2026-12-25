# =============================================================================
# build_demo.tcl - build the board demo bitstream
#
#   cd fpga_demo
#   vivado -mode batch -source build_demo.tcl                        (Nexys 4 DDR - lab board, default)
#   vivado -mode batch -source build_demo.tcl -tclargs arty_a7_100t   (Arty + Pmod DA2 on JA)
#   vivado -mode batch -source build_demo.tcl -tclargs nexys_a7_100t
#   vivado -mode batch -source build_demo.tcl -tclargs nexys_a7_50t
#   vivado -mode batch -source build_demo.tcl -tclargs basys3
#
# Optional 2nd argument = core variant: conv | rp | se | rp_se (default)
# Program the board: Vivado Hardware Manager -> Open target -> Program device
#   with ./top_demo.bit (Nexys 4 DDR / Nexys A7 / Basys 3) or ./top_arty.bit (Arty)
# =============================================================================
set board   [expr {$argc > 0 ? [lindex $argv 0] : "nexys4ddr"}]
set variant [expr {$argc > 1 ? [lindex $argv 1] : "rp_se"}]

set here [file dirname [file normalize [info script]]]
cd $here

set top top_demo
set srcs [list top_demo.v capture_uart.v ../rtl/lms_parallel.v]
switch $board {
    arty_a7_100t  { set part xc7a100tcsg324-1;   set xdc arty_a7.xdc;  set top top_arty
                    set srcs [list top_arty.v pmod_da2.v capture_uart.v ../rtl/lms_parallel.v] }
    nexys4ddr     -
    nexys_a7_100t { set part xc7a100tcsg324-1;   set xdc nexys_a7.xdc; set rl 1; set od 1 }
    nexys_a7_50t  { set part xc7a50ticsg324-1L;  set xdc nexys_a7.xdc; set rl 1; set od 1 }
    basys3        { set part xc7a35tcpg236-1;    set xdc basys3.xdc;   set rl 0; set od 0 }
    default       { error "unknown board $board" }
}

#        W  WW FW MU SE
array set V {
    conv  {16 24 22 6 0}
    rp    {10 18 16 6 0}
    se    {16 24 22 9 1}
    rp_se {10 18 16 9 1}
}
lassign $V($variant) W WW FW MU SE

create_project -in_memory -part $part
read_verilog $srcs
read_xdc $xdc
add_files [list demo_u.hex demo_d.hex]     ;# ROM init files for $readmemh

set gen [list -generic W=$W -generic WW=$WW -generic FW=$FW \
              -generic MU_SH=$MU -generic SIGN_ERROR=$SE]
if {$top eq "top_demo"} { lappend gen -generic RST_LOW=$rl -generic OPEN_DRAIN=$od }
synth_design -top $top -part $part {*}$gen

opt_design
place_design
route_design
report_utilization    -file demo_util.rpt
report_timing_summary -file demo_timing.rpt
report_power          -file demo_power.rpt
write_bitstream -force ${top}.bit
puts "Bitstream: $here/${top}.bit  (board $board, core $variant)"
