// =============================================================================
// uart_rx.sv  --  parameterizable UART receiver
// -----------------------------------------------------------------------------
// Frame: [start=0][D0..D(DATA_BITS-1)][parity?][stop=1 ... stop=1], LSB first.
// PARITY: 0=none, 1=odd, 2=even.  STOP_BITS: 1 or 2.
// A two-stage synchronizer removes metastability; each field is sampled at
// its bit centre. data_valid_o/received_data_o use a valid-ready handshake.
// =============================================================================
module uart_rx #(
    parameter int unsigned CLK_FREQ   = 50_000_000,  // input clock frequency in Hz
    parameter int unsigned BAUD_RATE  = 115200,      // target baud rate in bit/s
    parameter int unsigned DATA_BITS  = 8,           // data bits per frame (5..9)
    parameter int unsigned PARITY     = 0,           // 0=none, 1=odd, 2=even
    parameter int unsigned STOP_BITS  = 1,           // number of stop bits (1 or 2)
    parameter int unsigned OVERSAMPLE = 16           // oversample ticks per bit
) (
    input  logic               clock_i,            // system clock
    input  logic               reset_ni,           // active-low asynchronous reset
    input  logic               serial_data_i,      // asynchronous UART RX line

    input  logic               data_ready_i,       // downstream accepts received byte
    output logic               data_valid_o,       // received_data_o is valid
    output logic [DATA_BITS-1:0] received_data_o,  // received parallel data
    output logic               framing_error_o,    // stop-bit violation flag
    output logic               parity_error_o      // parity-check violation flag
);

    typedef enum logic [2:0] {
        S_IDLE   = 3'd0,  // wait for start-bit edge
        S_START  = 3'd1,  // confirm start bit
        S_DATA   = 3'd2,  // sample data bits
        S_PARITY = 3'd3,  // sample parity bit
        S_STOP   = 3'd4,  // sample stop bit(s)
        S_DONE   = 3'd5   // present received byte
    } state_t;

    localparam int unsigned SAMPLE_POS = (OVERSAMPLE > 1) ? (OVERSAMPLE/2 - 1) : 0;
    localparam int unsigned BIT_POS    = (OVERSAMPLE > 0) ? (OVERSAMPLE - 1) : 0;
    localparam int unsigned SC_W = ($clog2(OVERSAMPLE) > 0) ? $clog2(OVERSAMPLE) : 1;
    localparam int unsigned BC_W = ($clog2(DATA_BITS) > 0) ? $clog2(DATA_BITS) : 1;
    localparam int unsigned ST_W = ($clog2(STOP_BITS+1) > 0) ? $clog2(STOP_BITS+1) : 1;

    logic baud_tick;                    // oversample tick from baud generator
    logic rx_s0, rx_s1;                 // two-stage synchronizer
    state_t state;                      // receive FSM state
    logic [SC_W-1:0] sample_cnt;        // oversample tick counter within a field
    logic [BC_W-1:0] bit_cnt;           // data-bit index
    logic [ST_W-1:0] stop_cnt;          // stop-bit index
    logic [DATA_BITS-1:0] data_sr;      // shift register for received data
    logic parity_xor;                   // XOR of received data bits

    uart_baud #(
        .CLK_FREQ   (CLK_FREQ),
        .BAUD_RATE  (BAUD_RATE),
        .OVERSAMPLE (OVERSAMPLE)
    ) u_baud (
        .clock_i    (clock_i),
        .reset_ni   (reset_ni),
        .baud_tick_o(baud_tick)
    );

    assign parity_xor = ^data_sr;

    always_ff @(posedge clock_i or negedge reset_ni) begin
        if (!reset_ni) begin
            rx_s0           <= 1'b1;
            rx_s1           <= 1'b1;
            state           <= S_IDLE;
            sample_cnt      <= '0;
            bit_cnt         <= '0;
            stop_cnt        <= '0;
            data_sr         <= '0;
            received_data_o <= '0;
            data_valid_o    <= 1'b0;
            framing_error_o <= 1'b0;
            parity_error_o  <= 1'b0;
        end else begin
            rx_s0 <= serial_data_i;
            rx_s1 <= rx_s0;

            data_valid_o <= 1'b0;       // default single-cycle pulse

            case (state)
                S_IDLE: begin
                    framing_error_o <= 1'b0;
                    parity_error_o  <= 1'b0;
                    if (rx_s1 && !rx_s0) begin
                        state      <= S_START;
                        sample_cnt <= '0;
                    end
                end

                S_START: begin
                    if (baud_tick) begin
                        if (sample_cnt == SAMPLE_POS[SC_W-1:0]) begin
                            if (rx_s1 == 1'b0) begin
                                state      <= S_DATA;
                                sample_cnt <= '0;
                                bit_cnt    <= '0;
                                data_sr    <= '0;
                            end else begin
                                state <= S_IDLE;
                            end
                        end else begin
                            sample_cnt <= sample_cnt + 1'b1;
                        end
                    end
                end

                S_DATA: begin
                    if (baud_tick) begin
                        if (sample_cnt == BIT_POS[SC_W-1:0]) begin
                            data_sr    <= {rx_s1, data_sr[DATA_BITS-1:1]};
                            sample_cnt <= '0;
                            if (bit_cnt == DATA_BITS[BC_W-1:0] - 1'b1) begin
                                stop_cnt <= '0;
                                state    <= (PARITY != 0) ? S_PARITY : S_STOP;
                            end else begin
                                bit_cnt <= bit_cnt + 1'b1;
                            end
                        end else begin
                            sample_cnt <= sample_cnt + 1'b1;
                        end
                    end
                end

                S_PARITY: begin
                    if (baud_tick) begin
                        if (sample_cnt == BIT_POS[SC_W-1:0]) begin
                            parity_error_o <= (rx_s1 != ((PARITY == 1) ? ~parity_xor : parity_xor));
                            sample_cnt     <= '0;
                            stop_cnt       <= '0;
                            state          <= S_STOP;
                        end else begin
                            sample_cnt <= sample_cnt + 1'b1;
                        end
                    end
                end

                S_STOP: begin
                    if (baud_tick) begin
                        if (sample_cnt == BIT_POS[SC_W-1:0]) begin
                            if (rx_s1 != 1'b1) framing_error_o <= 1'b1;
                            sample_cnt <= '0;
                            stop_cnt   <= stop_cnt + 1'b1;
                            if (stop_cnt == STOP_BITS[ST_W-1:0] - 1'b1) begin
                                received_data_o <= data_sr;
                                state            <= S_DONE;
                            end
                        end else begin
                            sample_cnt <= sample_cnt + 1'b1;
                        end
                    end
                end

                S_DONE: begin
                    data_valid_o <= 1'b1;
                    if (data_ready_i) state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
