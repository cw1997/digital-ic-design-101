// =============================================================================
// tb_uart.sv  --  self-checking testbench for uart_rx / uart_tx
// -----------------------------------------------------------------------------
// Log format: [INFO ] / [PASS ] / [FAIL ] / [ERROR] <tb_name>: <message>
// Configurations: 8N1, 7-bit odd parity with 2 stop bits, 8-bit even parity.
// RX is driven by bit-banging; TX is verified through a TX-to-RX loopback.
// =============================================================================
`timescale 1ns / 1ps

module uart_chk #(
    parameter int unsigned CLK_FREQ  = 20_000_000,  // test clock frequency in Hz
    parameter int unsigned BAUD_RATE = 625_000,     // UART baud rate in bit/s
    parameter int unsigned DATA_BITS = 8,           // UART data bits per frame
    parameter int unsigned PARITY    = 0,           // 0=none, 1=odd, 2=even
    parameter int unsigned STOP_BITS = 1            // number of stop bits
) (
    output int unsigned errors,                     // failed-check count
    output logic        done                        // test-completion flag
);

    localparam int CLK_HALF_NS = 500_000_000 / CLK_FREQ;
    localparam int BAUD_CYCLES = (CLK_FREQ + (BAUD_RATE*16)/2) / (BAUD_RATE*16);
    localparam int BIT_CLKS    = 16 * BAUD_CYCLES;
    localparam logic [7:0] B55 = 8'h55, BA5 = 8'hA5, B3C = 8'h3C, B81 = 8'h81, B5A = 8'h5A;

    logic clock = 1'b0;                             // test clock
    always #(CLK_HALF_NS) clock = ~clock;

    logic reset_n = 1'b0;                           // active-low reset
    int unsigned err = 0;                           // local failed-check count
    assign errors = err;

    logic tb_rx_line = 1'b1;                        // bit-banged RX stimulus
    logic loop_mode = 1'b0;                         // 1 = connect TX output to RX input
    logic rx_input_line;                            // muxed RX input
    assign rx_input_line = loop_mode ? tx_line : tb_rx_line;

    logic rx_ready = 1'b1;                          // always ready to consume RX bytes
    logic rx_valid;                                 // received byte valid
    logic [DATA_BITS-1:0] rx_data;                  // received byte
    logic framing_error, parity_error;              // RX error flags

    logic tx_valid = 1'b0;                          // transmit byte valid
    logic [DATA_BITS-1:0] tx_data = '0;             // byte to transmit
    logic tx_ready;                                 // transmitter ready flag
    logic tx_busy;                                  // transmitter busy flag
    logic tx_line;                                  // UART TX line

    uart_rx #(
        .CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE),
        .DATA_BITS(DATA_BITS), .PARITY(PARITY), .STOP_BITS(STOP_BITS)
    ) dut_rx (
        .clock_i(clock),                            // system clock
        .reset_ni(reset_n),                         // active-low reset
        .serial_data_i(rx_input_line),              // RX line
        .data_ready_i(rx_ready),                    // ready for next byte
        .data_valid_o(rx_valid),                    // byte valid pulse
        .received_data_o(rx_data),                  // received byte
        .framing_error_o(framing_error),            // framing error
        .parity_error_o(parity_error)               // parity error
    );

    uart_tx #(
        .CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE),
        .DATA_BITS(DATA_BITS), .PARITY(PARITY), .STOP_BITS(STOP_BITS)
    ) dut_tx (
        .clock_i(clock),                            // system clock
        .reset_ni(reset_n),                         // active-low reset
        .data_valid_i(tx_valid),                    // transmit byte valid
        .transmit_data_i(tx_data),                  // byte to transmit
        .data_ready_o(tx_ready),                    // ready for next byte
        .transmitter_busy_o(tx_busy),               // transmitter busy
        .serial_data_o(tx_line)                     // TX line
    );

    int unsigned rx_count = 0;                      // received-byte counter
    logic [DATA_BITS-1:0] rx_last = '0;             // most recently received byte
    logic rx_error_seen = 1'b0;                     // latched RX error flag
    always_ff @(posedge clock) begin
        if (rx_valid && rx_ready) begin
            rx_count <= rx_count + 1;
            rx_last  <= rx_data;
            if (framing_error || parity_error) rx_error_seen <= 1'b1;
        end
    end

    task automatic check(input logic condition, input string message);
        if (!condition) begin
            $display("[FAIL ] tb_uart: cfg=%0d/%0d/%0d %s", DATA_BITS, PARITY, STOP_BITS, message);
            err++;
        end
    endtask

    task automatic drive_rx_byte(input logic [DATA_BITS-1:0] byte_value);
        logic expected_parity;                      // parity bit to drive
        expected_parity = (PARITY == 1) ? ~^byte_value : ^byte_value;
        @(negedge clock);
        tb_rx_line = 1'b0;                          // start bit
        repeat (BIT_CLKS) @(posedge clock);
        for (int i = 0; i < DATA_BITS; i++) begin
            @(negedge clock);
            tb_rx_line = byte_value[i];             // LSB first
            repeat (BIT_CLKS) @(posedge clock);
        end
        if (PARITY != 0) begin
            @(negedge clock);
            tb_rx_line = expected_parity;
            repeat (BIT_CLKS) @(posedge clock);
        end
        for (int i = 0; i < STOP_BITS; i++) begin
            @(negedge clock);
            tb_rx_line = 1'b1;
            repeat (BIT_CLKS) @(posedge clock);
        end
        @(negedge clock);
        tb_rx_line = 1'b1;                          // back to idle
    endtask

    task automatic tx_push(input logic [DATA_BITS-1:0] byte_value);
        @(negedge clock);
        wait (tx_ready === 1'b1);
        tx_valid = 1'b1;
        tx_data  = byte_value;
        @(negedge clock);
        tx_valid = 1'b0;
    endtask

    task automatic drive_and_check_rx(input logic [DATA_BITS-1:0] byte_value, input string message);
        int unsigned count_before;
        count_before = rx_count;
        drive_rx_byte(byte_value);
        wait (rx_count > count_before);
        @(negedge clock);
        check(rx_last === byte_value, message);
    endtask

    task automatic tx_and_check(input logic [DATA_BITS-1:0] byte_value, input string message);
        int unsigned count_before;
        count_before = rx_count;
        tx_push(byte_value);
        wait (rx_count > count_before);
        @(negedge clock);
        check(rx_last === byte_value, message);
    endtask

    initial begin
        done = 1'b0;
        repeat (4) @(negedge clock);
        reset_n = 1'b1;
        repeat (3) @(negedge clock);

        $display("[INFO ] tb_uart: CONFIG DATA_BITS=%0d PARITY=%0d STOP_BITS=%0d",
                 DATA_BITS, PARITY, STOP_BITS);

        drive_and_check_rx(B55[DATA_BITS-1:0], "RX byte 0 mismatch");
        drive_and_check_rx(BA5[DATA_BITS-1:0], "RX byte 1 mismatch");
        check(!rx_error_seen, "RX reported an error on valid frames");

        loop_mode = 1'b1;
        tx_and_check(B3C[DATA_BITS-1:0], "TX loopback byte 0 mismatch");
        tx_and_check(B81[DATA_BITS-1:0], "TX loopback byte 1 mismatch");
        tx_and_check(B5A[DATA_BITS-1:0], "TX loopback byte 2 mismatch");
        loop_mode = 1'b0;
        wait (!tx_busy);                    // transmitter has finished the last stop bit
        @(negedge clock);
        check(!tx_busy, "transmitter_busy_o expected 0 once the line is idle");

        done = 1'b1;
    end

endmodule


module tb_uart;
    int unsigned e0, e1, e2;              // per-configuration error counts
    wire d0, d1, d2;                      // per-configuration done flags

    uart_chk #(.CLK_FREQ(20_000_000), .BAUD_RATE(625_000),
               .DATA_BITS(8), .PARITY(0), .STOP_BITS(1)) c0 (.errors(e0), .done(d0));
    uart_chk #(.CLK_FREQ(20_000_000), .BAUD_RATE(625_000),
               .DATA_BITS(7), .PARITY(1), .STOP_BITS(2)) c1 (.errors(e1), .done(d1));
    uart_chk #(.CLK_FREQ(20_000_000), .BAUD_RATE(625_000),
               .DATA_BITS(8), .PARITY(2), .STOP_BITS(1)) c2 (.errors(e2), .done(d2));

    initial begin
        wait (d0 && d1 && d2);
        #1;
        $display("[INFO ] tb_uart: SUMMARY failures=%0d", e0 + e1 + e2);
        if (e0 + e1 + e2 == 0) $display("[PASS ] tb_uart: ALL TESTS PASSED");
        else                   $display("[ERROR] tb_uart: %0d CHECK(S) FAILED", e0 + e1 + e2);
        $finish;
    end

endmodule
