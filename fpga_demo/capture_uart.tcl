# =============================================================================
# capture_uart.tcl - receive the board's recorded samples over USB-UART and save
#                    them as hw_capture.csv (for matlab/hw_analyze.m)
#
# Run in the Vivado Tcl Console (no license, no extra software needed):
#     cd C:/path/to/lms-fpga-audio-denoising/fpga_demo
#     set COM COM5            ;# your board's port - see Device Manager
#     source capture_uart.tcl
# Then on the board: flip SW1 up -> down (or press BTNC).
# The console looks frozen for ~15 s while it receives - that is normal.
#
# Find the COM port: Windows Device Manager -> Ports (COM & LPT) ->
#   "USB Serial Port (COMx)" (appears when the board is plugged in).
# =============================================================================
if {![info exists COM]} { error "First type:  set COM COM5   (your board's COM port)" }
if {![info exists N]}   { set N 32768 }
set want [expr {4 + 4 * $N}]
set out  [file normalize hw_capture.csv]

if {[info exists TESTFILE]} {                       ;# for testing without a board
    set f [open $TESTFILE r]
    fconfigure $f -translation binary -encoding binary
} else {
    set f [open "\\\\.\\$COM" r+]
    fconfigure $f -mode 115200,n,8,1 -translation binary -encoding binary \
                  -blocking 0 -buffering none
    read $f                                         ;# drop old bytes
}
puts "Listening on $COM. Now flip SW1 up -> down on the board (or press BTNC)."
puts "Waiting up to 2 minutes..."
update

set buf ""
set started 0
set t0 [clock seconds]
while {1} {
    append buf [read $f]
    if {!$started} {
        set i [string first "LMS1" $buf]
        if {$i >= 0} {
            set buf [string range $buf $i end]
            set started 1
            set t0 [clock seconds]
        } elseif {[string length $buf] > 8} {
            set buf [string range $buf end-3 end]
        }
    }
    if {$started && [string length $buf] >= $want} { break }
    if {[clock seconds] - $t0 > 120} {
        close $f
        if {$started} {
            error "Only [string length $buf] of $want bytes arrived. Press BTNC and run again."
        } else {
            error "No data. Check the COM port, then flip SW1 up->down after starting this script."
        }
    }
    if {[info exists TESTFILE] && [eof $f]} { break }
    after 20
}
close $f

binary scan [string range $buf 4 [expr {$want - 1}]] S* vals
set fo [open $out w]
puts $fo "dbg_d,dbg_e"
puts $fo "Radix - SIGNED,SIGNED"
foreach {d e} $vals { puts $fo "$d,$e" }
close $fo
puts "Received [expr {[llength $vals] / 2}] samples -> $out"
puts "Next: copy hw_capture.csv to lms_fpga/matlab and run  hw_analyze('hw_capture.csv')"
