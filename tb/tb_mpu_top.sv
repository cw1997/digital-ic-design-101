// =============================================================================
// tb_mpu_top.sv  --  self-checking full-chain testbench for mpu_top
// -----------------------------------------------------------------------------
// Bit-bangs [SOF_IN][A...][B...] into serial_rx_i and monitors serial_tx_o for
// [SOF_OUT][C...], comparing every byte against a software golden model.
// Log format: [INFO ] / [PASS ] / [FAIL ] / [ERROR] <tb_name>: <message>
// =============================================================================
`timescale 1ns / 1ps

module mpu_top_chk #(
    parameter int unsigned ROWS           = 2,          // matrix row count
    parameter int unsigned COLS           = 2,          // matrix column count
    parameter int unsigned CLK_FREQ       = 20_000_000, // test clock frequency in Hz
    parameter int unsigned BAUD_RATE      = 625_000,    // UART baud rate in bit/s
    parameter int unsigned UART_DATA_BITS = 8,          // UART data bits per frame
    parameter int unsigned PARITY         = 0,          // 0=none, 1=odd, 2=even
    parameter int unsigned STOP_BITS      = 1           // number of stop bits
) (
    output int unsigned errors,                         // failed-check count
    output logic        done                            // test-completion flag
);

    localparam int unsigned ELEMS       = ROWS * COLS;  // total matrix elements
    localparam int CLK_HALF_NS = 500_000_000 / CLK_FREQ;
    localparam int BAUD_CYCLES = (CLK_FREQ + (BAUD_RATE*16)/2) / (BAUD_RATE*16);
    localparam int BIT_CLKS    = 16 * BAUD_CYCLES;
    localparam logic [7:0] SOF_IN  = 8'hA5;             // input start byte
    localparam logic [7:0] SOF_OUT = 8'h5A;             // output start byte

    logic clock = 1'b0;                                 // test clock
    always #(CLK_HALF_NS) clock = ~clock;

    logic reset_n = 1'b0;                               // active-low reset
    int unsigned err = 0;                               // local error count
    assign errors = err;

    logic serial_rx = 1'b1;                             // bit-banged RX stimulus
    logic serial_tx;                                    // observed TX line
    logic frame_busy, frame_done, rx_error, tx_busy;    // DUT status outputs
    logic frame_done_seen = 1'b0;                       // latched done pulse

    mpu_top #(
        .ROWS(ROWS), .COLS(COLS),
        .CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE),
        .UART_DATA_BITS(UART_DATA_BITS),
        .UART_PARITY(PARITY), .UART_STOP_BITS(STOP_BITS),
        .SOF_IN(SOF_IN), .SOF_OUT(SOF_OUT)
    ) dut (
        .clock_i(clock),                                // system clock
        .reset_ni(reset_n),                             // active-low reset
        .serial_rx_i(serial_rx),                        // RX line
        .serial_tx_o(serial_tx),                        // TX line
        .frame_busy_o(frame_busy),                      // frame busy
        .frame_done_o(frame_done),                      // frame done pulse
        .uart_rx_error_o(rx_error),                     // RX error flag
        .uart_tx_busy_o(tx_busy)                        // TX busy flag
    );

    // ---------- TX line monitor: collects bytes into monitored_bytes ----------
    logic tx_sync_0 = 1'b1, tx_sync_1 = 1'b1;           // TX line synchronizer
    logic monitor_active = 1'b0;                        // monitor FSM active
    int monitor_cnt = 0;                                // clocks since start edge
    int monitor_bit = 0;                                // data-bit index
    logic [UART_DATA_BITS-2:0] monitor_sr = '0;         // previous data bits, LSB first
    int monitor_idx = 0;                                // byte index in output frame
    logic [7:0] monitored_bytes [ELEMS+1];              // captured frame bytes
    int unsigned monitored_count = 0;                   // captured byte count

    always_ff @(posedge clock) begin
        if (!reset_n) begin
            tx_sync_0 <= 1'b1; tx_sync_1 <= 1'b1;
            monitor_active <= 1'b0;
            monitor_cnt <= 0; monitor_bit <= 0; monitor_idx <= 0;
            monitor_sr <= '0; monitored_count <= 0;
        end else begin
            tx_sync_0 <= serial_tx;
            tx_sync_1 <= tx_sync_0;
            if (!monitor_active && tx_sync_1 && !tx_sync_0) begin
                monitor_active <= 1'b1;
                monitor_cnt <= 0;
                monitor_bit <= 0;
            end else if (monitor_active) begin
                monitor_cnt <= monitor_cnt + 1;
                if (monitor_cnt == BIT_CLKS/2 + BIT_CLKS/4 + BIT_CLKS*(monitor_bit+1)) begin
                    monitor_sr <= {serial_tx, monitor_sr[UART_DATA_BITS-2:1]};
                    if (monitor_bit == UART_DATA_BITS-1) begin
                        monitored_bytes[monitor_idx] <= {serial_tx, monitor_sr};
                        monitor_idx     <= monitor_idx + 1;
                        monitored_count <= monitored_count + 1;
                        monitor_active  <= 1'b0;
                    end else begin
                        monitor_bit <= monitor_bit + 1;
                    end
                end
            end
        end
    end

    task automatic check(input logic condition, input string message);
        if (!condition) begin
            $display("[FAIL ] tb_mpu_top: cfg=%0dx%0d %s", ROWS, COLS, message);
            err++;
        end
    endtask

    task automatic drive_byte(input logic [7:0] byte_value);
        logic expected_parity;                          // parity bit to drive
        expected_parity = (PARITY == 1) ? ~^byte_value : ^byte_value;
        @(negedge clock);
        serial_rx = 1'b0;                               // start bit
        repeat (BIT_CLKS) @(posedge clock);
        for (int i = 0; i < UART_DATA_BITS; i++) begin
            @(negedge clock);
            serial_rx = byte_value[i];                  // LSB first
            repeat (BIT_CLKS) @(posedge clock);
        end
        if (PARITY != 0) begin
            @(negedge clock);
            serial_rx = expected_parity;
            repeat (BIT_CLKS) @(posedge clock);
        end
        for (int i = 0; i < STOP_BITS; i++) begin
            @(negedge clock);
            serial_rx = 1'b1;
            repeat (BIT_CLKS) @(posedge clock);
        end
        @(negedge clock);
        serial_rx = 1'b1;                               // back to idle
    endtask

    initial begin : stim
        logic matrix_a [ELEMS];                         // golden model matrix A
        logic matrix_b [ELEMS];                         // golden model matrix B
        logic expected [ELEMS];                         // golden model results
        logic [7:0] expected_bytes [ELEMS];             // expected reply bytes
        logic [7:0] tx_byte;                            // temporary TX byte

        done = 1'b0;
        for (int i = 0; i < ELEMS; i++) begin
            matrix_a[i] = (i % 2 == 0) ? 1'b0 : 1'b1;
            matrix_b[i] = (i < ELEMS/2) ? 1'b1 : 1'b0;
            expected[i] = matrix_a[i] & matrix_b[i];
            expected_bytes[i] = {7'b0, expected[i]};
        end

        repeat (4) @(negedge clock);
        reset_n = 1'b1;
        repeat (3) @(negedge clock);

        $display("[INFO ] tb_mpu_top: CONFIG %0dx%0d PARITY=%0d STOP=%0d BAUD=%0d",
                 ROWS, COLS, PARITY, STOP_BITS, BAUD_RATE);

        drive_byte(SOF_IN);
        for (int i = 0; i < ELEMS; i++) begin
            tx_byte = '0; tx_byte[0] = matrix_a[i]; drive_byte(tx_byte);
        end
        for (int i = 0; i < ELEMS; i++) begin
            tx_byte = '0; tx_byte[0] = matrix_b[i]; drive_byte(tx_byte);
        end

        wait (frame_done_seen);
        wait (monitored_count >= ELEMS + 1);
        wait (!tx_busy);                                // last stop bit has left the pin
        @(negedge clock);

        check(!rx_error, "unexpected RX error flag");
        check(monitored_bytes[0] === SOF_OUT, "output SOF mismatch");
        for (int i = 0; i < ELEMS; i++) begin
            check(monitored_bytes[i+1] === expected_bytes[i],
                  $sformatf("result byte[%0d]: expected %h, got %h", i, expected_bytes[i], monitored_bytes[i+1]));
        end
        check(frame_busy === 1'b0, "frame_busy_o expected 0 after reply");
        check(tx_busy === 1'b0, "uart_tx_busy_o expected 0 after reply");

        done = 1'b1;
    end

    always_ff @(posedge clock) begin
        if (frame_done) frame_done_seen <= 1'b1;
    end

endmodule


module tb_mpu_top;
    int unsigned e0, e1;                  // per-configuration error counts
    wire d0, d1;                          // per-configuration done flags

    mpu_top_chk #(.ROWS(2), .COLS(2),
              .CLK_FREQ(20_000_000), .BAUD_RATE(625_000),
              .UART_DATA_BITS(8), .PARITY(0), .STOP_BITS(1)) c0 (.errors(e0), .done(d0));
    mpu_top_chk #(.ROWS(3), .COLS(2),
              .CLK_FREQ(20_000_000), .BAUD_RATE(312_500),
              .UART_DATA_BITS(8), .PARITY(2), .STOP_BITS(2)) c1 (.errors(e1), .done(d1));

    initial begin
        wait (d0 && d1);
        #1;
        $display("[INFO ] tb_mpu_top: SUMMARY failures=%0d", e0 + e1);
        if (e0 + e1 == 0) $display("[PASS ] tb_mpu_top: ALL TESTS PASSED");
        else              $display("[ERROR] tb_mpu_top: %0d CHECK(S) FAILED", e0 + e1);
        $finish;
    end

endmodule
