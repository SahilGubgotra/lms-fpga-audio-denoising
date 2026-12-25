// =============================================================================
// capture_uart.v  -  record N audio samples (input d, output e) in block RAM,
//                    then send them to the PC over the Arty's USB-UART.
// -----------------------------------------------------------------------------
// Replaces the Vivado ILA (which needs a paid license).
//
//   start  (1-cycle pulse) : begin recording at the next sample_valid
//   resend (1-cycle pulse) : send the stored record again
//
// After N samples are recorded, they are sent automatically:
//   "LMS1"  then  N records of 4 bytes:  d[15:8] d[7:0] e[15:8] e[7:0]
//   (d and e sign-extended to 16 bits, big-endian), 8N1 at BAUD.
// 32768 samples at 115200 baud take about 11.4 s to send.
// =============================================================================
module capture_uart #(
    parameter N            = 32768,
    parameter W            = 10,
    parameter CLKS_PER_BIT = 868          // 100 MHz / 115200
)(
    input  wire                clk,
    input  wire                rst,
    input  wire                start,
    input  wire                resend,
    input  wire                sample_valid,
    input  wire signed [W-1:0] d,
    input  wire signed [W-1:0] e,
    output wire                tx,
    output wire                busy       // recording or sending
);
    localparam AB = $clog2(N);

    // ---------------- sample memory (block RAM) ----------------
    (* ram_style = "block" *) reg [2*W-1:0] mem [0:N-1];
    reg [AB-1:0]  waddr = 0;
    reg [AB-1:0]  raddr = 0;
    reg [2*W-1:0] rdata = 0;
    reg           we;
    always @(posedge clk) begin
        if (we) mem[waddr] <= {d, e};
        rdata <= mem[raddr];
    end

    // ---------------- UART transmitter ----------------
    reg  [7:0] tx_byte = 0;
    reg        tx_go   = 1'b0;
    wire       tx_busy;
    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
        .clk(clk), .rst(rst), .go(tx_go), .data(tx_byte), .busy(tx_busy), .tx(tx));

    // ---------------- control ----------------
    localparam S_IDLE = 2'd0, S_REC = 2'd1, S_SEND = 2'd2;
    reg [1:0]  state = S_IDLE;
    reg [AB:0] cnt   = 0;          // samples recorded / records sent
    reg [2:0]  bsel  = 0;          // byte within header (0-3) or record (0-3)
    reg        hdr   = 1'b0;       // sending the "LMS1" header
    reg        wait1 = 1'b0;       // one-cycle wait after a byte is started

    wire [15:0] d16 = {{(16-W){rdata[2*W-1]}}, rdata[2*W-1:W]};
    wire [15:0] e16 = {{(16-W){rdata[W-1]}},   rdata[W-1:0]};

    assign busy = (state != S_IDLE);

    always @(posedge clk) begin
        we    <= 1'b0;
        tx_go <= 1'b0;
        if (rst) begin
            state <= S_IDLE; cnt <= 0; waddr <= 0; raddr <= 0;
            bsel <= 0; hdr <= 1'b0; wait1 <= 1'b0;
        end else case (state)
            S_IDLE: begin
                if (start) begin
                    state <= S_REC; cnt <= 0; waddr <= 0;
                end else if (resend) begin
                    state <= S_SEND; hdr <= 1'b1; bsel <= 0; cnt <= 0; raddr <= 0;
                end
            end
            S_REC: begin
                if (we) waddr <= waddr + 1'b1;
                if (sample_valid) begin
                    we  <= 1'b1;
                    cnt <= cnt + 1'b1;
                    if (cnt == N-1) begin
                        state <= S_SEND; hdr <= 1'b1; bsel <= 0; cnt <= 0; raddr <= 0;
                    end
                end
            end
            S_SEND: begin
                if (wait1) begin
                    wait1 <= 1'b0;                 // let tx_busy go high
                end else if (!tx_busy && !tx_go) begin
                    tx_go <= 1'b1;
                    wait1 <= 1'b1;
                    if (hdr) begin
                        case (bsel)
                            3'd0: tx_byte <= "L";
                            3'd1: tx_byte <= "M";
                            3'd2: tx_byte <= "S";
                            default: tx_byte <= "1";
                        endcase
                        if (bsel == 3'd3) begin hdr <= 1'b0; bsel <= 0; end
                        else bsel <= bsel + 1'b1;
                    end else begin
                        case (bsel)
                            3'd0: tx_byte <= d16[15:8];
                            3'd1: tx_byte <= d16[7:0];
                            3'd2: tx_byte <= e16[15:8];
                            default: tx_byte <= e16[7:0];
                        endcase
                        if (bsel == 3'd3) begin
                            bsel  <= 0;
                            cnt   <= cnt + 1'b1;
                            raddr <= raddr + 1'b1;     // next record (read ready long before use)
                            if (cnt == N-1) state <= S_IDLE;
                        end else bsel <= bsel + 1'b1;
                    end
                end
            end
            default: state <= S_IDLE;
        endcase
    end
endmodule


// ---------------- simple 8N1 UART transmitter ----------------
module uart_tx #(
    parameter CLKS_PER_BIT = 868
)(
    input  wire       clk,
    input  wire       rst,
    input  wire       go,
    input  wire [7:0] data,
    output reg        busy,
    output reg        tx
);
    reg [9:0]  sh  = 10'h3FF;
    reg [3:0]  nb  = 0;
    reg [$clog2(CLKS_PER_BIT+1)-1:0] cnt = 0;
    always @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0; tx <= 1'b1; nb <= 0; cnt <= 0;
        end else if (!busy) begin
            tx <= 1'b1;
            if (go) begin
                sh   <= {1'b1, data, 1'b0};        // stop, data (LSB first), start
                busy <= 1'b1; nb <= 0; cnt <= 0;
                tx   <= 1'b0;                      // start bit
            end
        end else if (cnt == CLKS_PER_BIT-1) begin
            cnt <= 0;
            if (nb == 4'd9) begin
                busy <= 1'b0; tx <= 1'b1;
            end else begin
                nb <= nb + 1'b1;
                tx <= sh[nb + 1];
            end
        end else cnt <= cnt + 1'b1;
    end
endmodule
