// =============================================================================
// tb_operator_shift.sv  --  self-checking testbench for operator_shift
// -----------------------------------------------------------------------------
// Log format: [INFO ] / [PASS ] / [FAIL ] / [ERROR] <tb_name>: <message>
// Verifies element-wise matrix shifting for 2x2 and 3x2 parameter sets.
// Expected element result = {1'b0, matrix_a[r][c]} << shift_amount[r][c].
// The operator is combinational, so results are checked one time unit after the
// operands are driven.
// =============================================================================
`timescale 1ns / 1ps

module tb_operator_shift;

    localparam string TB_NAME = "tb_operator_shift";

    int errors = 0;                      // failed check counter
    int checks = 0;                      // total check counter

    // ---------------- DUT A: 2x2 ----------------
    logic [1:0][1:0] matrix_a_a;         // values to shift
    logic [1:0][1:0] shift_amount_a;     // per-element shift amounts
    logic [1:0][1:0][1:0] result_a;      // 2-bit shifted results

    operator_shift #(.ROWS(2), .COLS(2)) dut_a (
        .matrix_a_i(matrix_a_a),          // value matrix
        .shift_amount_i(shift_amount_a),  // shift-amount matrix
        .shifted_matrix_o(result_a)       // shifted result matrix
    );

    // ---------------- DUT B: 3x2 ----------------
    logic [2:0][1:0] matrix_a_b;         // values to shift
    logic [2:0][1:0] shift_amount_b;     // per-element shift amounts
    logic [2:0][1:0][1:0] result_b;      // 2-bit shifted results

    operator_shift #(.ROWS(3), .COLS(2)) dut_b (
        .matrix_a_i(matrix_a_b),          // value matrix
        .shift_amount_i(shift_amount_b),  // shift-amount matrix
        .shifted_matrix_o(result_b)       // shifted result matrix
    );

    task automatic check(input logic condition, input string message);
        checks++;
        if (!condition) begin
            $display("[FAIL ] %s: %s", TB_NAME, message);
            errors++;
        end
    endtask

    task automatic run_case_2x2();
        $display("[INFO ] %s: TC01 2x2 matrix shift started", TB_NAME);
        // A = [1,0; 0,1], amount = [0,1; 1,1] -> result = [01,00; 00,10]
        matrix_a_a[0][0] = 1; matrix_a_a[0][1] = 0;
        matrix_a_a[1][0] = 0; matrix_a_a[1][1] = 1;
        shift_amount_a[0][0] = 0; shift_amount_a[0][1] = 1;
        shift_amount_a[1][0] = 1; shift_amount_a[1][1] = 1;
        #1;                                           // combinational settling

        check(result_a[0][0] === 2'b01, "TC01 result[0][0] expected 2'b01");
        check(result_a[0][1] === 2'b00, "TC01 result[0][1] expected 2'b00");
        check(result_a[1][0] === 2'b00, "TC01 result[1][0] expected 2'b00");
        check(result_a[1][1] === 2'b10, "TC01 result[1][1] expected 2'b10");

        // No clock edge is required: changing the amount must take effect at once.
        shift_amount_a[0][0] = 1'b1;
        #1;
        check(result_a[0][0] === 2'b10, "TC01 result[0][0] must follow amount change without a clock");
        $display("[PASS ] %s: TC01 completed", TB_NAME);
    endtask

    task automatic run_case_3x2();
        $display("[INFO ] %s: TC02 3x2 matrix shift started", TB_NAME);
        // A = [1,1; 0,1; 1,0], amount = [1,0; 1,1; 0,1]
        // result = [10,01; 00,10; 01,00]
        matrix_a_b[0][0] = 1; matrix_a_b[0][1] = 1;
        matrix_a_b[1][0] = 0; matrix_a_b[1][1] = 1;
        matrix_a_b[2][0] = 1; matrix_a_b[2][1] = 0;
        shift_amount_b[0][0] = 1; shift_amount_b[0][1] = 0;
        shift_amount_b[1][0] = 1; shift_amount_b[1][1] = 1;
        shift_amount_b[2][0] = 0; shift_amount_b[2][1] = 1;
        #1;                                           // combinational settling

        check(result_b[0][0] === 2'b10, "TC02 result[0][0] expected 2'b10");
        check(result_b[0][1] === 2'b01, "TC02 result[0][1] expected 2'b01");
        check(result_b[1][0] === 2'b00, "TC02 result[1][0] expected 2'b00");
        check(result_b[1][1] === 2'b10, "TC02 result[1][1] expected 2'b10");
        check(result_b[2][0] === 2'b01, "TC02 result[2][0] expected 2'b01");
        check(result_b[2][1] === 2'b00, "TC02 result[2][1] expected 2'b00");
        $display("[PASS ] %s: TC02 completed", TB_NAME);
    endtask

    initial begin
        run_case_2x2();
        run_case_3x2();

        $display("[INFO ] %s: SUMMARY checks=%0d errors=%0d", TB_NAME, checks, errors);
        if (errors == 0) $display("[PASS ] %s: ALL TESTS PASSED", TB_NAME);
        else             $display("[ERROR] %s: %0d CHECK(S) FAILED", TB_NAME, errors);
        $finish;
    end

endmodule
