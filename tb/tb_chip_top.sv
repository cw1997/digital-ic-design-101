// =============================================================================
// tb_chip_top.sv -- self-checking full-chain testbench for chip_top
// -----------------------------------------------------------------------------
// Drives the chip through its pad-side pins using the behavioural I/O stubs,
// then checks the UART reply frame.  This proves the pad wrapper does not
// break the MPU data path before the ASIC flow is launched.
// =============================================================================
`timescale 1ns / 1ps

module chip_top_chk #(
    parameter int unsigned ROWS           = 2,
    parameter int unsigned COLS           = 2,
    parameter int unsigned CLK_FREQ       = 20_000_000,
    parameter int unsigned BAUD_RATE      = 625_000,
    parameter int unsigned UART_DATA_BITS = 8,
    parameter int unsigned PARITY         = 0,
    parameter int unsigned STOP_BITS      = 1
) (
    output int unsigned errors,
    output logic        done
);
    localparam int unsigned ELEMS       = ROWS * COLS;
    localparam int CLK_HALF_NS = 500_000_000 / CLK_FREQ;
    localparam int BAUD_CYCLES = (CLK_FREQ + (BAUD_RATE*16)/2) / (BAUD_RATE*16);
    localparam int BIT_CLKS    = 16 * BAUD_CYCLES;
    localparam logic [7:0] SOF_IN  = 8'hA5;
    localparam logic [7:0] SOF_OUT = 8'h5A;

    logic clock = 1'b0;
    always #(CLK_HALF_NS) clock = ~clock;

    logic reset_n_drive = 1'b0;
    logic rx_drive      = 1'b1;
    wire  clock_pad     = clock;
    wire  reset_pad     = reset_n_drive;
    wire  rx_pad        = rx_drive;

    wire  tx_pad;
    wire  frame_busy, frame_done, rx_error, tx_busy;
    logic frame_done_seen = 1'b0;
    int unsigned err = 0;
    assign errors = err;

    supply1 vccd_sup, vddio_sup;
    supply0 vssd_sup, vssio_sup;

    chip_top #(
        .ROWS(ROWS), .COLS(COLS),
        .CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE),
        .UART_DATA_BITS(UART_DATA_BITS),
        .UART_PARITY(PARITY), .UART_STOP_BITS(STOP_BITS),
        .SOF_IN(SOF_IN), .SOF_OUT(SOF_OUT)
    ) dut (
        .clock_i(clock_pad),                 // pad-side clock
        .reset_ni(reset_pad),                // pad-side reset
        .serial_rx_i(rx_pad),                // pad-side UART RX
        .serial_tx_o(tx_pad),                // pad-side UART TX
        .frame_busy_o(frame_busy),
        .frame_done_o(frame_done),
        .uart_rx_error_o(rx_error),
        .uart_tx_busy_o(tx_busy),
        .vccd(vccd_sup), .vssd(vssd_sup),
        .vddio(vddio_sup), .vssio(vssio_sup)
    );

    // ---------- TX pad monitor ----------
    logic tx_sync_0 = 1'b1, tx_sync_1 = 1'b1;
    logic monitor_active = 1'b0;
    int monitor_cnt = 0;
    int monitor_bit = 0;
    logic [UART_DATA_BITS-2:0] monitor_sr = '0;
    int monitor_idx = 0;
    logic [7:0] monitored_bytes [ELEMS+1];
    int unsigned monitored_count = 0;

    always_ff @(posedge clock) begin
        if (!reset_n_drive) begin
            tx_sync_0 <= 1'b1; tx_sync_1 <= 1'b1;
            monitor_active <= 1'b0;
            monitor_cnt <= 0; monitor_bit <= 0; monitor_idx <= 0;
            monitor_sr <= '0; monitored_count <= 0;
        end else begin
            tx_sync_0 <= tx_pad;
            tx_sync_1 <= tx_sync_0;
            if (!monitor_active && tx_sync_1 && !tx_sync_0) begin
                monitor_active <= 1'b1;
                monitor_cnt <= 0;
                monitor_bit <= 0;
            end else if (monitor_active) begin
                monitor_cnt <= monitor_cnt + 1;
                if (monitor_cnt == BIT_CLKS/2 + BIT_CLKS/4 + BIT_CLKS*(monitor_bit+1)) begin
                    monitor_sr <= {tx_pad, monitor_sr[UART_DATA_BITS-2:1]};
                    if (monitor_bit == UART_DATA_BITS-1) begin
                        monitored_bytes[monitor_idx] <= {tx_pad, monitor_sr};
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
            $display("[FAIL ] tb_chip_top: %s", message);
            err++;
        end
    endtask

    task automatic drive_byte(input logic [7:0] byte_value);
        logic expected_parity;
        expected_parity = (PARITY == 1) ? ~^byte_value : ^byte_value;
        @(negedge clock);
        rx_drive = 1'b0;
        repeat (BIT_CLKS) @(posedge clock);
        for (int i = 0; i < UART_DATA_BITS; i++) begin
            @(negedge clock);
            rx_drive = byte_value[i];
            repeat (BIT_CLKS) @(posedge clock);
        end
        if (PARITY != 0) begin
            @(negedge clock);
            rx_drive = expected_parity;
            repeat (BIT_CLKS) @(posedge clock);
        end
        for (int i = 0; i < STOP_BITS; i++) begin
            @(negedge clock);
            rx_drive = 1'b1;
            repeat (BIT_CLKS) @(posedge clock);
        end
        @(negedge clock);
        rx_drive = 1'b1;
    endtask

    initial begin : stim
        logic matrix_a [ELEMS];
        logic matrix_b [ELEMS];
        logic expected [ELEMS];
        logic [7:0] expected_bytes [ELEMS];
        logic [7:0] tx_byte;

        done = 1'b0;
        for (int i = 0; i < ELEMS; i++) begin
            matrix_a[i] = (i % 2 == 0) ? 1'b0 : 1'b1;
            matrix_b[i] = (i < ELEMS/2) ? 1'b1 : 1'b0;
            expected[i] = matrix_a[i] & matrix_b[i];
            expected_bytes[i] = {7'b0, expected[i]};
        end

        repeat (4) @(negedge clock);
        reset_n_drive = 1'b1;
        repeat (3) @(negedge clock);

        $display("[INFO ] tb_chip_top: CONFIG %0dx%0d PARITY=%0d STOP=%0d BAUD=%0d",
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
        wait (!tx_busy);
        @(negedge clock);

        check(!rx_error, "unexpected RX error flag");
        check(monitored_bytes[0] === SOF_OUT, "output SOF mismatch");
        for (int i = 0; i < ELEMS; i++) begin
            check(monitored_bytes[i+1] === expected_bytes[i],
                  $sformatf("result byte[%0d]: expected %h, got %h",
                            i, expected_bytes[i], monitored_bytes[i+1]));
        end
        check(frame_busy === 1'b0, "frame_busy expected 0 after reply");
        check(tx_busy === 1'b0, "tx_busy expected 0 after reply");

        done = 1'b1;
    end

    always_ff @(posedge clock) begin
        if (frame_done) frame_done_seen <= 1'b1;
    end
endmodule


module tb_chip_top;
    int unsigned errors;
    wire done;

    chip_top_chk #(.ROWS(2), .COLS(2),
                   .CLK_FREQ(20_000_000), .BAUD_RATE(625_000),
                   .UART_DATA_BITS(8), .PARITY(0), .STOP_BITS(1)) chk (
        .errors(errors), .done(done)
    );

    initial begin
        wait (done);
        #1;
        $display("[INFO ] tb_chip_top: SUMMARY failures=%0d", errors);
        if (errors == 0) $display("[PASS ] tb_chip_top: ALL TESTS PASSED");
        else             $display("[ERROR] tb_chip_top: %0d CHECK(S) FAILED", errors);
        $finish;
    end
endmodule
