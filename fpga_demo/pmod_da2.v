// =============================================================================
// pmod_da2.v  -  driver for Digilent Pmod DA2 (two DAC121S101, 12-bit each)
// -----------------------------------------------------------------------------
// On 'start', sends data_a to DAC A and data_b to DAC B at the same time.
// SPI frame per DAC (16 bits, MSB first): 00 | PD1 PD0 = 00 (normal) | D11..D0
// The DAC samples DIN on the FALLING edge of SCLK. SCLK idles high.
// Each bit: DIN changes, SCLK high for HALF cycles, SCLK low for HALF cycles.
// SCLK = clk / (2*HALF) -> 100 MHz / 8 = 12.5 MHz (DAC max 30 MHz).
// One frame = 16 * 2 * HALF = 128 clock cycles (1.28 us).
// =============================================================================
module pmod_da2 #(
    parameter HALF = 4
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire [11:0] data_a,         // unsigned, 0 .. 4095  (0 V .. 3.3 V)
    input  wire [11:0] data_b,
    output reg         busy,
    output reg         sync_n,         // Pmod pin 1
    output reg         dina,           // Pmod pin 2
    output reg         dinb,           // Pmod pin 3
    output reg         sclk            // Pmod pin 4
);
    reg [15:0] sh_a, sh_b;
    reg [4:0]  bitn;                   // bits still to send (incl. current)
    reg [7:0]  cnt;
    reg        low;                    // 0: SCLK-high half, 1: SCLK-low half

    always @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0; sync_n <= 1'b1; sclk <= 1'b1;
            dina <= 1'b0; dinb <= 1'b0;
            bitn <= 0; cnt <= 0; low <= 1'b0;
        end else if (!busy) begin
            if (start) begin
                busy   <= 1'b1;
                sync_n <= 1'b0;
                sclk   <= 1'b1;
                dina   <= 1'b0;                     // bit 15 of {4'b0, data}
                dinb   <= 1'b0;
                sh_a   <= {4'b0000, data_a} << 1;   // remaining bits 14..0
                sh_b   <= {4'b0000, data_b} << 1;
                bitn   <= 5'd16;
                cnt    <= 0;
                low    <= 1'b0;
            end
        end else if (cnt != HALF-1) begin
            cnt <= cnt + 1'b1;
        end else begin
            cnt <= 0;
            if (!low) begin
                sclk <= 1'b0;                       // falling edge: DAC samples DIN
                low  <= 1'b1;
            end else begin
                sclk <= 1'b1;                       // rising edge
                low  <= 1'b0;
                if (bitn == 1) begin
                    busy   <= 1'b0;                 // 16 bits done
                    sync_n <= 1'b1;
                end else begin
                    dina <= sh_a[15];               // next bit
                    dinb <= sh_b[15];
                    sh_a <= {sh_a[14:0], 1'b0};
                    sh_b <= {sh_b[14:0], 1'b0};
                    bitn <= bitn - 1'b1;
                end
            end
        end
    end
endmodule
