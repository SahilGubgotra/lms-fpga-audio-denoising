// =============================================================================
// top_arty.v  -  Arty A7-100T + Pmod DA2 demo of the LMS audio denoiser
// -----------------------------------------------------------------------------
// The noisy speech d(n) and reference noise u(n) are stored in block-RAM ROMs
// (demo_d.hex / demo_u.hex), played at 8 kHz in a loop through the LMS core.
//
// Pmod DA2 on connector JA (top row, pins 1-6):
//   DAC A (VOUTA) : noisy input  d(n)
//   DAC B (VOUTB) : LMS output   e(n)  = denoised speech
//   -> connect both to an oscilloscope to see noise vs. clean side by side,
//      or connect one to an amplified speaker (via a 1-10 uF capacitor).
//
//   Capture to PC (no oscilloscope / no ILA license needed):
//     after every filter reset (power-up, RESET button, SW1 up->down) the board
//     records 32768 samples (4.1 s) of d(n) and e(n) in block RAM, then sends
//     them over the USB-UART (same micro-USB cable) at 115200 baud (~11 s).
//     BTN0 sends the stored record again. Use capture_uart.tcl on the PC.
//   LD7 (led[3]) on = recording / sending
//
//   SW0 = 1 : swap  (DAC B plays the noisy input) - for A/B listening on one jack
//   SW1 = 1 : hold the LMS core in reset (weights = 0). Switch back to 0 and
//             the noise fades out in ~0.5 s as the filter converges.
//   LD4-LD6 (led[2:0]): level meter of DAC B
//   RESET button (red, ck_rst): reset everything
// =============================================================================
module top_arty #(
    parameter W          = 10,       // core variant (defaults = rp_se)
    parameter WW         = 18,
    parameter FW         = 16,
    parameter MU_SH      = 9,
    parameter SIGN_ERROR = 1,
    parameter NS         = 32768,
    parameter CLK_HZ     = 100_000_000,
    parameter FS         = 8000,
    parameter CAP_N      = 32768     // samples recorded for the PC (4.1 s)
)(
    input  wire       clk,
    input  wire       ck_rst,        // active low
    input  wire [1:0] sw,
    input  wire       btn0,          // resend capture
    output reg  [3:0] led,
    output wire       uart_tx,       // to PC (USB-UART)
    output wire       da2_sync_n,
    output wire       da2_dina,
    output wire       da2_dinb,
    output wire       da2_sclk
);
    // ---------------- reset / switch synchronizers ----------------
    reg [2:0] rst_sync = 3'b111;
    always @(posedge clk) rst_sync <= {rst_sync[1:0], ~ck_rst};
    wire rst = rst_sync[2];

    reg [1:0] sw_s0 = 0, sw_s1 = 0;
    always @(posedge clk) begin sw_s0 <= sw; sw_s1 <= sw_s0; end
    wire core_rst = rst | sw_s1[1];

    // ---------------- 8 kHz sample tick ----------------
    localparam DIV = CLK_HZ / FS;
    reg [$clog2(DIV)-1:0] div_cnt = 0;
    reg tick = 1'b0;
    always @(posedge clk) begin
        tick <= 1'b0;
        if (div_cnt == DIV-1) begin div_cnt <= 0; tick <= 1'b1; end
        else div_cnt <= div_cnt + 1'b1;
    end

    // ---------------- sample ROMs (block RAM) ----------------
    (* rom_style = "block" *) reg [15:0] rom_u [0:NS-1];
    (* rom_style = "block" *) reg [15:0] rom_d [0:NS-1];
    initial begin
        $readmemh("demo_u.hex", rom_u);
        $readmemh("demo_d.hex", rom_d);
    end

    reg [$clog2(NS)-1:0] addr = 0;
    reg [15:0] u_q, d_q;
    reg tick_d1 = 1'b0, tick_d2 = 1'b0;
    always @(posedge clk) begin
        u_q <= rom_u[addr];
        d_q <= rom_d[addr];
        tick_d1 <= tick;
        tick_d2 <= tick_d1;
        if (tick_d1) addr <= addr + 1'b1;
    end

    // ---------------- LMS core ----------------
    wire signed [W-1:0] x_in = u_q[15 -: W];
    wire signed [W-1:0] d_in = d_q[15 -: W];
    wire in_ready, out_valid;
    wire signed [W-1:0] y_out, e_out;

    lms_parallel #(.N(16), .W(W), .WW(WW), .FW(FW), .MU_SH(MU_SH),
                   .SIGN_ERROR(SIGN_ERROR)) core (
        .clk(clk), .rst(core_rst), .in_valid(tick_d2 & in_ready),
        .in_ready(in_ready), .x_in(x_in), .d_in(d_in),
        .out_valid(out_valid), .y_out(y_out), .e_out(e_out));

    // ---------------- to the DAC ----------------
    // signed W-bit -> 16-bit -> unsigned 12-bit (mid-scale = 1.65 V)
    function [11:0] to_dac(input signed [W-1:0] s);
        reg [15:0] s16;
        begin
            s16    = {s, {(16-W){1'b0}}};
            to_dac = s16[15:4] ^ 12'h800;
        end
    endfunction

    // keep the input sample that belongs to this output (ROM has moved on)
    reg signed [W-1:0] d_cur = 0;
    always @(posedge clk) if (tick_d2 & in_ready) d_cur <= d_in;

    reg  [11:0] dac_a = 12'h800, dac_b = 12'h800;
    reg         dac_go = 1'b0;
    wire        dac_busy;
    always @(posedge clk) begin
        dac_go <= 1'b0;
        if (out_valid) begin
            dac_a  <= sw_s1[0] ? to_dac(e_out) : to_dac(d_cur);
            dac_b  <= sw_s1[0] ? to_dac(d_cur) : to_dac(e_out);
            dac_go <= 1'b1;
        end
    end

    pmod_da2 #(.HALF(4)) dac (
        .clk(clk), .rst(rst), .start(dac_go & ~dac_busy),
        .data_a(dac_a), .data_b(dac_b), .busy(dac_busy),
        .sync_n(da2_sync_n), .dina(da2_dina), .dinb(da2_dinb), .sclk(da2_sclk));

    // ---------------- capture to PC over USB-UART ----------------
    reg core_rst_d = 1'b1;
    reg [2:0] btn_s = 0;
    always @(posedge clk) begin
        core_rst_d <= core_rst;
        btn_s      <= {btn_s[1:0], btn0};
    end
    wire cap_start  = core_rst_d & ~core_rst;          // filter just started learning
    wire cap_resend = btn_s[1] & ~btn_s[2];            // BTN0 pressed
    wire cap_busy;

    capture_uart #(.N(CAP_N), .W(W), .CLKS_PER_BIT(CLK_HZ / 115200)) cap (
        .clk(clk), .rst(rst), .start(cap_start), .resend(cap_resend),
        .sample_valid(out_valid), .d(d_cur), .e(e_out),
        .tx(uart_tx), .busy(cap_busy));

    // ---------------- LED level meter (DAC B) ----------------
    wire [11:0] mag = dac_b[11] ? (dac_b - 12'h800) : (12'h800 - dac_b);
    always @(posedge clk) begin
        led[0] <= (mag > 12'd16);
        led[1] <= (mag > 12'd64);
        led[2] <= (mag > 12'd256);
        led[3] <= cap_busy;
    end
endmodule
