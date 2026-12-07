// =============================================================================
// uart_baud.sv  --  UART baud-rate tick generator
// -----------------------------------------------------------------------------
// Produces one single-cycle oversample tick every
// CLK_FREQ / (BAUD_RATE * OVERSAMPLE) clock cycles.
// =============================================================================
module uart_baud #(
    parameter int unsigned CLK_FREQ   = 50_000_000,  // input clock frequency in Hz
    parameter int unsigned BAUD_RATE  = 115200,      // target baud rate in bit/s
    parameter int unsigned OVERSAMPLE = 16           // oversample ticks per bit
) (
    input  logic clock_i,      // system clock
    input  logic reset_ni,     // active-low asynchronous reset
    output logic baud_tick_o   // one-cycle oversample tick
);

    localparam int unsigned DIVISOR    = (BAUD_RATE > 0) ? (BAUD_RATE * OVERSAMPLE) : 1;
    localparam int unsigned CYCLES_RAW = (CLK_FREQ + DIVISOR/2) / DIVISOR;
    localparam int unsigned CYCLES     = (CYCLES_RAW > 0) ? CYCLES_RAW : 1;
    localparam int unsigned CNT_W      = $clog2((CYCLES > 1) ? CYCLES : 2);

    logic [CNT_W-1:0] cnt_q;    // baud divide counter

    always_ff @(posedge clock_i or negedge reset_ni) begin
        if (!reset_ni) begin
            cnt_q <= '0;
        end else if (cnt_q == CYCLES[CNT_W-1:0] - 1'b1) begin
            cnt_q <= '0;
        end else begin
            cnt_q <= cnt_q + 1'b1;
        end
    end

    assign baud_tick_o = (cnt_q == CYCLES[CNT_W-1:0] - 1'b1);

endmodule
