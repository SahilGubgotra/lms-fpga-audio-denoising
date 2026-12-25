// =============================================================================
// lms_parallel.v  -  Parallel, pipelined LMS adaptive filter
// -----------------------------------------------------------------------------
// One multiplier per tap for the FIR (N) and, for standard LMS, one more per tap
// for the weight update (N)  ->  2N multipliers.
// With SIGN_ERROR = 1 the update becomes  w += mu*sign(e)*x  -> the N update
// multipliers disappear (only add/subtract + shift remain).
//
// Number formats:  x, d, y, e : signed Q1.(W-1)
//                  w          : signed, WW bits, FW fractional bits
//                  mu         : 2^-MU_SH  (implemented as a shift)
//
// Pipelined schedule (one sample at a time, so pipelining does NOT change the
// LMS algorithm - every weight update finishes before the next sample):
//   S_IDLE : accept sample: shift x_in into delay line, latch d_in
//   S_MUL  : p[k]  <= w[k] * x[k]                     (N filter multipliers)
//   S_ADD1 : s[m]  <= p[4m] + ... + p[4m+3]           (partial sums)
//   S_ADD2 : acc   <= s[0] + ... + s[N/4-1]
//   S_ERR  : y = sat(acc >>> FW), e = sat(d - y)
//   S_UPD1 : dw[k] <= e*x[k] scaled by mu  (or sgn(e)*x[k] for sign-error)
//   S_UPD2 : w[k]  <= sat(w[k] + dw[k]),  out_valid = 1
// Latency: 7 clock cycles per sample (in_valid -> out_valid).
// The registers between stages keep each logic path short, so the core meets
// 100 MHz timing. N must be a multiple of 4.
//
// Bit-exact with python/lms_models.py :: lms_fixed()
// =============================================================================
module lms_parallel #(
    parameter N          = 16,   // taps (multiple of 4)
    parameter W          = 16,   // data width
    parameter WW         = 24,   // weight width
    parameter FW         = 22,   // weight fractional bits
    parameter MU_SH      = 6,    // mu = 2^-MU_SH
    parameter SIGN_ERROR = 0     // 0: standard LMS, 1: sign-error LMS
)(
    input  wire                clk,
    input  wire                rst,        // synchronous, active high
    input  wire                in_valid,
    output wire                in_ready,
    input  wire signed [W-1:0] x_in,       // reference (noise) sample u(n)
    input  wire signed [W-1:0] d_in,       // primary (speech+noise) sample d(n)
    output reg                 out_valid,
    output reg  signed [W-1:0] y_out,      // noise estimate
    output reg  signed [W-1:0] e_out       // error = denoised output
);
    localparam PW     = W + WW;                    // product width
    localparam NG     = N / 4;                     // number of partial sums
    localparam SW     = PW + 2;                    // partial-sum width (4 terms)
    localparam AW     = PW + $clog2(N) + 1;        // accumulator width
    localparam UW     = 2*W + FW + 2;              // update intermediate width
    localparam SH_STD = 2*(W-1) + MU_SH;
    localparam SH_SE  = (W-1) + MU_SH;

    localparam [W-1:0]  DMAX = {1'b0, {(W-1){1'b1}}};
    localparam [W-1:0]  DMIN = {1'b1, {(W-1){1'b0}}};
    localparam [WW-1:0] WMAX = {1'b0, {(WW-1){1'b1}}};
    localparam [WW-1:0] WMIN = {1'b1, {(WW-1){1'b0}}};

    localparam S_IDLE = 3'd0, S_MUL = 3'd1, S_ADD1 = 3'd2, S_ADD2 = 3'd3,
               S_ERR  = 3'd4, S_UPD1 = 3'd5, S_UPD2 = 3'd6;
    reg [2:0] state;

    reg signed [W-1:0]  x  [0:N-1];    // tap delay line
    reg signed [WW-1:0] w  [0:N-1];    // weights
    reg signed [PW-1:0] p  [0:N-1];    // registered products
    reg signed [SW-1:0] s  [0:NG-1];   // registered partial sums
    reg signed [WW:0]   dw [0:N-1];    // registered weight increments
    reg signed [AW-1:0] acc;
    reg signed [W-1:0]  d_r, e_r, y_r;

    assign in_ready = (state == S_IDLE);

    // ---------------- adder tree, stage 1: groups of 4 ---------------------------
    wire signed [SW-1:0] s_c [0:NG-1];
    genvar m;
    generate
        for (m = 0; m < NG; m = m + 1) begin : g_sum
            assign s_c[m] = p[4*m] + p[4*m+1] + p[4*m+2] + p[4*m+3];
        end
    endgenerate

    // ---------------- adder tree, stage 2 ----------------------------------------
    reg signed [AW-1:0] acc_c;
    integer i;
    always @* begin
        acc_c = {AW{1'b0}};
        for (i = 0; i < NG; i = i + 1)
            acc_c = acc_c + s[i];
    end

    // ---------------- y = sat(acc >>> FW), e = sat(d - y) ------------------------
    wire signed [AW-1:0] y_full = acc >>> FW;
    wire y_ovf = ~((&y_full[AW-1:W-1]) | ~(|y_full[AW-1:W-1]));
    wire signed [W-1:0] y_c = y_ovf ? (y_full[AW-1] ? DMIN : DMAX) : y_full[W-1:0];

    wire signed [W:0] e_full = d_r - y_c;
    wire e_ovf = e_full[W] ^ e_full[W-1];
    wire signed [W-1:0] e_c = e_ovf ? (e_full[W] ? DMIN : DMAX) : e_full[W-1:0];

    // ---------------- weight update (one block per tap) --------------------------
    wire signed [WW:0]   dw_c   [0:N-1];   // increment, computed in S_UPD1
    wire signed [WW-1:0] w_next [0:N-1];   // new weight, computed in S_UPD2
    genvar k;
    generate
        for (k = 0; k < N; k = k + 1) begin : g_upd
            wire signed [UW-1:0] dwf;
            if (SIGN_ERROR) begin : g_se
                // sgn(e)*x  (W+1 bits so that -(-2^(W-1)) fits)
                wire signed [W:0]    xe  = {x[k][W-1], x[k]};
                wire signed [W:0]    sx  = (e_r == 0) ? {(W+1){1'b0}} :
                                           (e_r[W-1] ? -xe : xe);
                wire signed [UW-1:0] sxe = sx;
                assign dwf = (sxe <<< FW) >>> SH_SE;
            end else begin : g_std
                wire signed [2*W-1:0] g  = e_r * x[k];      // update multiplier
                wire signed [UW-1:0]  ge = g;
                assign dwf = (ge <<< FW) >>> SH_STD;
            end
            assign dw_c[k] = dwf[WW:0];       // |dw| <= 2^(FW-MU_SH): fits
            wire signed [WW:0] ws   = w[k] + dw[k];
            wire               wovf = ws[WW] ^ ws[WW-1];
            assign w_next[k] = wovf ? (ws[WW] ? WMIN : WMAX) : ws[WW-1:0];
        end
    endgenerate

    // ---------------- control ----------------------------------------------------
    integer j;
    always @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            out_valid <= 1'b0;
            y_out     <= 0;
            e_out     <= 0;
            d_r       <= 0;
            e_r       <= 0;
            y_r       <= 0;
            acc       <= 0;
            for (j = 0; j < N; j = j + 1) begin
                x[j]  <= 0;
                w[j]  <= 0;
                p[j]  <= 0;
                dw[j] <= 0;
            end
            for (j = 0; j < NG; j = j + 1) s[j] <= 0;
        end else begin
            out_valid <= 1'b0;
            case (state)
                S_IDLE: if (in_valid) begin
                    x[0] <= x_in;
                    for (j = 1; j < N; j = j + 1) x[j] <= x[j-1];
                    d_r   <= d_in;
                    state <= S_MUL;
                end
                S_MUL: begin
                    for (j = 0; j < N; j = j + 1) p[j] <= w[j] * x[j];
                    state <= S_ADD1;
                end
                S_ADD1: begin
                    for (j = 0; j < NG; j = j + 1) s[j] <= s_c[j];
                    state <= S_ADD2;
                end
                S_ADD2: begin
                    acc   <= acc_c;
                    state <= S_ERR;
                end
                S_ERR: begin
                    y_r   <= y_c;
                    e_r   <= e_c;
                    state <= S_UPD1;
                end
                S_UPD1: begin
                    for (j = 0; j < N; j = j + 1) dw[j] <= dw_c[j];
                    state <= S_UPD2;
                end
                S_UPD2: begin
                    for (j = 0; j < N; j = j + 1) w[j] <= w_next[j];
                    y_out     <= y_r;
                    e_out     <= e_r;
                    out_valid <= 1'b1;
                    state     <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
