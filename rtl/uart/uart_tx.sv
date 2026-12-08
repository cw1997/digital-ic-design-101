// =============================================================================
// uart_tx.sv  --  parameterizable UART transmitter
// -----------------------------------------------------------------------------
// Frame format matches uart_rx.sv. data_ready_o=1 accepts a new byte;
// transmitter_busy_o=1 while a frame is in progress. The TX derives its bit
// tick from the same 16x baud clock as the RX to avoid symbol-rate drift.
// =============================================================================
module uart_tx #(
    parameter int unsigned CLK_FREQ   = 50_000_000,  // input clock frequency in Hz
    parameter int unsigned BAUD_RATE  = 115200,      // target baud rate in bit/s
    parameter int unsigned DATA_BITS  = 8,           // data bits per frame (5..9)
    parameter int unsigned PARITY     = 0,           // 0=none, 1=odd, 2=even
    parameter int unsigned STOP_BITS  = 1,           // number of stop bits (1 or 2)
    parameter int unsigned OVERSAMPLE = 16           // oversample ticks per bit
) (
    input  logic                 clock_i,            // system clock
    input  logic                 reset_ni,           // active-low asynchronous reset

    input  logic                 data_valid_i,       // transmit_data_i is valid
    input  logic [DATA_BITS-1:0] transmit_data_i,    // parallel byte to transmit
    output logic                 data_ready_o,       // ready to accept a new byte

    output logic                 transmitter_busy_o, // high during frame transmission
    output logic                 serial_data_o      // UART TX line (idle high)
);

    typedef enum logic [2:0] {
        S_IDLE   = 3'd0,  // wait for a new byte
        S_START  = 3'd1,  // drive start bit
        S_DATA   = 3'd2,  // shift out data bits
        S_PARITY = 3'd3,  // drive parity bit
        S_STOP   = 3'd4   // drive stop bit(s)
    } state_t;

    localparam int unsigned OS   = (OVERSAMPLE > 0) ? OVERSAMPLE : 16;
    localparam int unsigned OS_W = ($clog2(OS) > 0) ? $clog2(OS) : 1;
    localparam int unsigned BC_W = ($clog2(DATA_BITS) > 0) ? $clog2(DATA_BITS) : 1;
    localparam int unsigned ST_W = ($clog2(STOP_BITS+1) > 0) ? $clog2(STOP_BITS+1) : 1;

    logic baud_tick;                        // oversample tick from baud generator
    logic bit_tick;                         // one bit-period tick
    logic [OS_W-1:0] os_cnt;                // oversample-to-bit divider
    state_t state;                          // transmit FSM state
    logic [BC_W-1:0] bit_cnt;               // data-bit index
    logic [ST_W-1:0] stop_cnt;              // stop-bit index
    logic [DATA_BITS-1:0] data_q;           // latched byte to transmit
    logic parity_xor;                       // XOR of data_q bits

    uart_baud #(
        .CLK_FREQ   (CLK_FREQ),
        .BAUD_RATE  (BAUD_RATE),
        .OVERSAMPLE (OS)
    ) u_baud (
        .clock_i     (clock_i),
        .reset_ni    (reset_ni),
        .baud_tick_o (baud_tick)
    );

    always_ff @(posedge clock_i or negedge reset_ni) begin
        if (!reset_ni) begin
            os_cnt <= '0;
        end else if (baud_tick) begin
            if (os_cnt == OS[OS_W-1:0] - 1'b1) os_cnt <= '0;
            else os_cnt <= os_cnt + 1'b1;
        end
    end

    assign bit_tick           = baud_tick && (os_cnt == OS[OS_W-1:0] - 1'b1);
    assign parity_xor         = ^data_q;
    assign data_ready_o       = (state == S_IDLE);
    assign transmitter_busy_o = (state != S_IDLE);

    always_ff @(posedge clock_i or negedge reset_ni) begin
        if (!reset_ni) begin
            state         <= S_IDLE;
            bit_cnt       <= '0;
            stop_cnt      <= '0;
            data_q        <= '0;
            serial_data_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    if (data_valid_i) begin
                        data_q   <= transmit_data_i;
                        bit_cnt  <= '0;
                        stop_cnt <= '0;
                        state    <= S_START;
                    end
                end

                S_START: begin
                    if (bit_tick) begin
                        serial_data_o <= 1'b0;
                        state         <= S_DATA;
                    end
                end

                S_DATA: begin
                    if (bit_tick) begin
                        serial_data_o <= data_q[bit_cnt[BC_W-1:0]];
                        if (bit_cnt == DATA_BITS[BC_W-1:0] - 1'b1) begin
                            state <= (PARITY != 0) ? S_PARITY : S_STOP;
                        end else begin
                            bit_cnt <= bit_cnt + 1'b1;
                        end
                    end
                end

                S_PARITY: begin
                    if (bit_tick) begin
                        serial_data_o <= (PARITY == 1) ? ~parity_xor : parity_xor;
                        state         <= S_STOP;
                    end
                end

                S_STOP: begin
                    if (bit_tick) begin
                        serial_data_o <= 1'b1;
                        stop_cnt      <= stop_cnt + 1'b1;
                        if (stop_cnt == STOP_BITS[ST_W-1:0] - 1'b1) begin
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
