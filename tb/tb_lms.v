// =============================================================================
// tb_lms.v  -  self-checking testbench for lms_parallel
// -----------------------------------------------------------------------------
// Reads  VEC/u.hex, VEC/d.hex           (inputs, from python/run_experiments.py)
//        VEC/y_exp.hex, VEC/e_exp.hex   (golden outputs, bit-accurate model)
// Writes VEC/y_rtl.hex, VEC/e_rtl.hex
// Prints PASS/FAIL, number of mismatches and clock cycles per sample.
//
// Icarus:   see sim/run_sim.sh
// Vivado:   add rtl/lms_parallel.v + this file as sources, set generics/parameters in
//           Simulation Settings, e.g.  W=10 WW=18 FW=16 MU_SH=9 SIGN_ERROR=1
//           VEC="<abs path>/vectors/rp_se/"
// Synopsys: see asic/run_vcs.sh. Optional macros:
//   +define+GATE       simulate the DC gate-level netlist (no parameter list)
//   +define+DUMP_FSDB  write waves for Verdi  (lms.fsdb)
//   +define+DUMP_SAIF  write switching activity for PrimeTime power (SAIF_FILE)
// =============================================================================
`timescale 1ns/1ps
module tb_lms;
    parameter N          = 16;
    parameter W          = 16;
    parameter WW         = 24;
    parameter FW         = 22;
    parameter MU_SH      = 6;
    parameter SIGN_ERROR = 0;
    parameter NS         = 32768;
    parameter VEC        = "../vectors/conv/";
    parameter SAIF_FILE  = "lms.saif";

    reg clk = 0;
    always #5 clk = ~clk;                       // 100 MHz

    reg                 rst = 1;
    reg                 in_valid = 0;
    reg  signed [W-1:0] x_in = 0, d_in = 0;
    wire                in_ready, out_valid;
    wire signed [W-1:0] y_out, e_out;

`ifdef GATE
    lms_parallel dut (                          // synthesized netlist
`else
    lms_parallel #(.N(N), .W(W), .WW(WW), .FW(FW), .MU_SH(MU_SH),
                   .SIGN_ERROR(SIGN_ERROR)) dut (
`endif
        .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready),
        .x_in(x_in), .d_in(d_in), .out_valid(out_valid),
        .y_out(y_out), .e_out(e_out));

`ifdef DUMP_FSDB
    initial begin
        $fsdbDumpfile("lms.fsdb");
        $fsdbDumpvars(0, tb_lms);
    end
`endif

    reg [W-1:0] u_mem [0:NS-1];
    reg [W-1:0] d_mem [0:NS-1];
    reg [W-1:0] y_exp [0:NS-1];
    reg [W-1:0] e_exp [0:NS-1];

    integer n, errs, fy, fe, t_start, t_end;

    initial begin
        $readmemh({VEC, "u.hex"},     u_mem);
        $readmemh({VEC, "d.hex"},     d_mem);
        $readmemh({VEC, "y_exp.hex"}, y_exp);
        $readmemh({VEC, "e_exp.hex"}, e_exp);
        fy = $fopen({VEC, "y_rtl.hex"}, "w");
        fe = $fopen({VEC, "e_rtl.hex"}, "w");
        errs = 0;

        repeat (5) @(posedge clk);
        rst <= 0;
`ifdef DUMP_SAIF
  `ifdef GATE
        $set_gate_level_monitoring("on");
  `else
        $set_gate_level_monitoring("rtl_on");
  `endif
        $set_toggle_region(tb_lms.dut);
        $toggle_start;
`endif

        for (n = 0; n < NS; n = n + 1) begin
            @(posedge clk);
            while (!in_ready) @(posedge clk);
            if (n == 1) t_start = $time;
            x_in     <= u_mem[n];
            d_in     <= d_mem[n];
            in_valid <= 1'b1;
            @(posedge clk);
            in_valid <= 1'b0;
            while (!out_valid) @(posedge clk);
            if (n == 1) t_end = $time;
            $fwrite(fy, "%h\n", y_out);
            $fwrite(fe, "%h\n", e_out);
            if (y_out !== y_exp[n] || e_out !== e_exp[n]) begin
                if (errs < 10)
                    $display("MISMATCH n=%0d  y=%h (exp %h)  e=%h (exp %h)",
                             n, y_out, y_exp[n], e_out, e_exp[n]);
                errs = errs + 1;
            end
        end
`ifdef DUMP_SAIF
        $toggle_stop;
        $toggle_report(SAIF_FILE, 1.0e-9, "tb_lms.dut");
`endif
        $fclose(fy);
        $fclose(fe);
        $display("--------------------------------------------------------");
        $display("N=%0d W=%0d WW=%0d FW=%0d MU_SH=%0d SIGN_ERROR=%0d",
                 N, W, WW, FW, MU_SH, SIGN_ERROR);
        $display("latency (in_valid -> out_valid): %0d clock cycles",
                 (t_end - t_start) / 10 - 1);
        if (errs == 0) $display("RESULT: PASS  (%0d samples bit-exact)", NS);
        else           $display("RESULT: FAIL  (%0d mismatches)", errs);
        $display("--------------------------------------------------------");
        $finish;
    end
endmodule
