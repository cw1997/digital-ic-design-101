// =============================================================================
// mpu_top.sv  --  MPU (matrix processing unit) top level
// -----------------------------------------------------------------------------
// UART -> element-wise matrix product -> UART.
// Host frame : [SOF_IN][A00..A(M-1,N-1)][B00..B(M-1,N-1)]
// Chip frame : [SOF_OUT][C00..C(M-1,N-1)]
// Every matrix element/result is 1 bit carried in bit0 of one UART byte.
// =============================================================================
module mpu_top #(
    parameter int unsigned ROWS           = 2,          // matrix row count
    parameter int unsigned COLS           = 2,          // matrix column count
    parameter int unsigned CLK_FREQ       = 50_000_000, // input clock frequency in Hz
    parameter int unsigned BAUD_RATE      = 115200,     // UART baud rate in bit/s
    parameter int unsigned UART_DATA_BITS = 8,          // UART data bits per frame
    parameter int unsigned UART_PARITY    = 0,          // 0=none, 1=odd, 2=even
    parameter int unsigned UART_STOP_BITS = 1,          // number of stop bits
    parameter [7:0]        SOF_IN         = 8'hA5,      // input frame start byte
    parameter [7:0]        SOF_OUT        = 8'h5A       // output frame start byte
) (
    input  logic clock_i,          // system clock
    input  logic reset_ni,         // active-low asynchronous reset

    input  logic serial_rx_i,      // UART receive line from host
    output logic serial_tx_o,      // UART transmit line to host

    output logic frame_busy_o,     // high while a frame is being processed
    output logic frame_done_o,     // single-cycle pulse: reply frame complete
    output logic uart_rx_error_o,  // latched RX framing/parity error
    output logic uart_tx_busy_o    // UART transmitter busy indicator
);

    localparam int unsigned ELEMS = ROWS * COLS;  // total matrix elements

    // Protocol FSM: receive A and B, then stream C back.
    typedef enum logic [2:0] {
        S_WAIT_SOF  = 3'd0,  // wait for input start byte
        S_LOAD_A    = 3'd1,  // receive matrix A
        S_LOAD_B    = 3'd2,  // receive matrix B
        S_SEND_SOF  = 3'd3,  // send output start byte
        S_SEND_DATA = 3'd4   // send result bytes
    } state_t;

    // elem_idx counts 0..ELEMS-1; send_idx counts 0..ELEMS (SOF plus the results).
    localparam int unsigned ELEM_W = (ELEMS > 1) ? $clog2(ELEMS) : 1;
    localparam int unsigned SEND_W = $clog2(ELEMS + 1);

    state_t            state;                    // protocol FSM state
    logic [ELEM_W-1:0] elem_idx;                 // row-major element index
    logic [SEND_W-1:0] send_idx;                 // 0=SOF, 1..ELEMS=result bytes

    logic [ELEMS-1:0]          matrix_a_flat;      // flat storage for matrix A
    logic [ELEMS-1:0]          matrix_b_flat;      // flat storage for matrix B
    logic [ELEMS-1:0]          matrix_result_flat; // flat storage for result matrix
    logic [ROWS-1:0][COLS-1:0] matrix_a_view;      // packed 2-D view of matrix A
    logic [ROWS-1:0][COLS-1:0] matrix_b_view;      // packed 2-D view of matrix B
    logic [ROWS-1:0][COLS-1:0] matrix_result_view; // packed 2-D view of result

    assign matrix_a_view      = matrix_a_flat;
    assign matrix_b_view      = matrix_b_flat;
    assign matrix_result_flat = matrix_result_view;

    logic rx_data_valid;                 // UART RX: byte available
    logic rx_data_ready;                 // UART RX: handshake ready
    logic [UART_DATA_BITS-1:0] received_byte;      // byte from UART RX
    logic rx_framing_error;              // UART RX: stop-bit error
    logic rx_parity_error;               // UART RX: parity error

    logic tx_data_valid;                 // UART TX: byte to send is valid
    logic tx_data_ready;                 // UART TX: handshake ready
    logic [UART_DATA_BITS-1:0] transmit_byte;     // byte for UART TX

    // ---------- UART receiver ----------
    uart_rx #(
        .CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE),
        .DATA_BITS(UART_DATA_BITS), .PARITY(UART_PARITY),
        .STOP_BITS(UART_STOP_BITS), .OVERSAMPLE(16)
    ) u_uart_rx (
        .clock_i(clock_i),                // system clock
        .reset_ni(reset_ni),              // active-low reset
        .serial_data_i(serial_rx_i),      // RX line
        .data_ready_i(rx_data_ready),     // ready for next byte
        .data_valid_o(rx_data_valid),     // byte valid pulse
        .received_data_o(received_byte),  // received byte
        .framing_error_o(rx_framing_error), // framing error flag
        .parity_error_o(rx_parity_error)  // parity error flag
    );

    // ---------- UART transmitter ----------
    uart_tx #(
        .CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE),
        .DATA_BITS(UART_DATA_BITS), .PARITY(UART_PARITY),
        .STOP_BITS(UART_STOP_BITS), .OVERSAMPLE(16)
    ) u_uart_tx (
        .clock_i(clock_i),                // system clock
        .reset_ni(reset_ni),              // active-low reset
        .data_valid_i(tx_data_valid),     // transmit byte valid
        .transmit_data_i(transmit_byte),  // byte to transmit
        .data_ready_o(tx_data_ready),     // ready for next byte
        .transmitter_busy_o(uart_tx_busy_o), // transmitter busy
        .serial_data_o(serial_tx_o)       // TX line
    );

    // ---------- Matrix operator: combinational, no clock or handshake ----------
    operator_and #(.ROWS(ROWS), .COLS(COLS)) u_operator_and (
        .matrix_a_i(matrix_a_view),          // matrix A operand
        .matrix_b_i(matrix_b_view),          // matrix B operand
        .matrix_result_o(matrix_result_view) // result matrix
    );

    assign rx_data_ready = (state == S_WAIT_SOF) || (state == S_LOAD_A) || (state == S_LOAD_B);
    assign frame_busy_o  = (state != S_WAIT_SOF);

    always_ff @(posedge clock_i or negedge reset_ni) begin
        if (!reset_ni) begin
            state           <= S_WAIT_SOF;
            elem_idx        <= '0;
            send_idx        <= '0;
            tx_data_valid   <= 1'b0;
            transmit_byte   <= '0;
            frame_done_o    <= 1'b0;
            uart_rx_error_o <= 1'b0;
            matrix_a_flat   <= '0;
            matrix_b_flat   <= '0;
        end else begin
            frame_done_o <= 1'b0;
            if (rx_data_valid && (rx_framing_error || rx_parity_error)) uart_rx_error_o <= 1'b1;

            case (state)
                S_WAIT_SOF: begin
                    if (rx_data_valid && (received_byte == SOF_IN[UART_DATA_BITS-1:0])) begin
                        elem_idx <= '0;
                        state    <= S_LOAD_A;
                    end
                end

                S_LOAD_A: begin
                    if (rx_data_valid) begin
                        matrix_a_flat[elem_idx] <= received_byte[0];
                        if (elem_idx == ELEMS[ELEM_W-1:0] - 1'b1) begin
                            elem_idx <= '0;
                            state    <= S_LOAD_B;
                        end else begin
                            elem_idx <= elem_idx + 1'b1;
                        end
                    end
                end

                S_LOAD_B: begin
                    if (rx_data_valid) begin
                        matrix_b_flat[elem_idx] <= received_byte[0];
                        if (elem_idx == ELEMS[ELEM_W-1:0] - 1'b1) begin
                            elem_idx <= '0;
                            state    <= S_SEND_SOF;
                        end else begin
                            elem_idx <= elem_idx + 1'b1;
                        end
                    end
                end

                S_SEND_SOF: begin
                    if (tx_data_ready) begin
                        tx_data_valid <= 1'b1;
                        transmit_byte <= SOF_OUT[UART_DATA_BITS-1:0];
                        send_idx      <= '0;
                        state         <= S_SEND_DATA;
                    end
                end

                S_SEND_DATA: begin
                    if (tx_data_valid && tx_data_ready) begin
                        if (send_idx == ELEMS[SEND_W-1:0]) begin
                            tx_data_valid <= 1'b0;
                            frame_done_o  <= 1'b1;
                            state         <= S_WAIT_SOF;
                        end else begin
                            send_idx         <= send_idx + 1'b1;
                            transmit_byte    <= {{(UART_DATA_BITS-1){1'b0}},
                                                 matrix_result_flat[send_idx[ELEM_W-1:0]]};
                        end
                    end
                end

                default: state <= S_WAIT_SOF;
            endcase
        end
    end

endmodule
