// =============================================================================
// tb_operator_and.sv  --  self-checking testbench for operator_and
// -----------------------------------------------------------------------------
// Log format: [INFO ] / [PASS ] / [FAIL ] / [ERROR] <tb_name>: <message>
// Two parameter sets: 2x2 and 3x2, both with 1-bit unsigned elements.
// The operator is combinational, so the result is checked one time unit after
// the operands are driven (no clock, no valid handshake).
// =============================================================================
`timescale 1ns / 1ps

module tb_operator_and;

    localparam string TB_NAME = "tb_operator_and";

    int errors = 0;                      // failed check counter
    int checks = 0;                      // total check counter

    // ---------------- DUT A: 2x2 ----------------
    logic [1:0][1:0] matrix_a_a;         // operand A matrix
    logic [1:0][1:0] matrix_b_a;         // operand B matrix
    logic [1:0][1:0] result_matrix_a;    // result matrix

    operator_and #(.ROWS(2), .COLS(2)) dut_a (
        .matrix_a_i(matrix_a_a),          // matrix A
        .matrix_b_i(matrix_b_a),          // matrix B
        .matrix_result_o(result_matrix_a) // result matrix
    );

    // ---------------- DUT B: 3x2 ----------------
    logic [2:0][1:0] matrix_a_b;         // operand A matrix
    logic [2:0][1:0] matrix_b_b;         // operand B matrix
    logic [2:0][1:0] result_matrix_b;    // result matrix

    operator_and #(.ROWS(3), .COLS(2)) dut_b (
        .matrix_a_i(matrix_a_b),          // matrix A
        .matrix_b_i(matrix_b_b),          // matrix B
        .matrix_result_o(result_matrix_b) // result matrix
    );

    task automatic check(input logic condition, input string message);
        checks++;
        if (!condition) begin
            $display("[FAIL ] %s: %s", TB_NAME, message);
            errors++;
        end
    endtask

    task automatic run_case_2x2();
        $display("[INFO ] %s: TC01 2x2 element-wise AND started", TB_NAME);
        matrix_a_a[0][0] = 1; matrix_a_a[0][1] = 1;   // row 0 of A
        matrix_a_a[1][0] = 0; matrix_a_a[1][1] = 1;   // row 1 of A
        matrix_b_a[0][0] = 1; matrix_b_a[0][1] = 1;   // row 0 of B
        matrix_b_a[1][0] = 0; matrix_b_a[1][1] = 1;   // row 1 of B
        #1;                                           // combinational settling

        check(result_matrix_a[0][0] === 1'b1, "TC01 result[0][0] expected 1");
        check(result_matrix_a[0][1] === 1'b1, "TC01 result[0][1] expected 1");
        check(result_matrix_a[1][0] === 1'b0, "TC01 result[1][0] expected 0");
        check(result_matrix_a[1][1] === 1'b1, "TC01 result[1][1] expected 1");

        // No clock edge is required: a new operand must show up immediately.
        matrix_b_a[0][0] = 1'b0;
        #1;
        check(result_matrix_a[0][0] === 1'b0, "TC01 result[0][0] must follow operand change without a clock");
        $display("[PASS ] %s: TC01 completed", TB_NAME);
    endtask

    task automatic run_case_3x2();
        $display("[INFO ] %s: TC02 3x2 element-wise AND started", TB_NAME);
        matrix_a_b[0][0] = 1; matrix_a_b[0][1] = 1;   // row 0 of A
        matrix_a_b[1][0] = 0; matrix_a_b[1][1] = 1;   // row 1 of A
        matrix_a_b[2][0] = 1; matrix_a_b[2][1] = 1;   // row 2 of A
        matrix_b_b[0][0] = 1; matrix_b_b[0][1] = 1;   // row 0 of B
        matrix_b_b[1][0] = 1; matrix_b_b[1][1] = 0;   // row 1 of B
        matrix_b_b[2][0] = 0; matrix_b_b[2][1] = 1;   // row 2 of B
        #1;                                           // combinational settling

        check(result_matrix_b[0][0] === 1'b1, "TC02 result[0][0] expected 1");
        check(result_matrix_b[0][1] === 1'b1, "TC02 result[0][1] expected 1");
        check(result_matrix_b[1][0] === 1'b0, "TC02 result[1][0] expected 0");
        check(result_matrix_b[1][1] === 1'b0, "TC02 result[1][1] expected 0");
        check(result_matrix_b[2][0] === 1'b0, "TC02 result[2][0] expected 0");
        check(result_matrix_b[2][1] === 1'b1, "TC02 result[2][1] expected 1");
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
