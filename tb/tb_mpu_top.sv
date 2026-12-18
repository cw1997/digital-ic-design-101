// =============================================================================
// tb_mpu_top.sv  --  self-checking testbench for the combinational mpu_top
// -----------------------------------------------------------------------------
// Drives packed 2-D matrix inputs directly and checks the parallel result.
// No clock, reset, UART, valid/ready, or status flags exist any more: any
// operand change must appear on the output after combinational settling.
// Log format: [INFO ] / [PASS ] / [FAIL ] / [ERROR] <tb_name>: <message>
// =============================================================================
`timescale 1ns / 1ps

module tb_mpu_top;

    localparam string TB_NAME = "tb_mpu_top";

    int errors = 0;                      // failed check counter
    int checks = 0;                      // total check counter

    // ---------------- DUT A: 2x2 ----------------
    logic [1:0][1:0] matrix_a_a;         // operand A matrix
    logic [1:0][1:0] matrix_b_a;         // operand B matrix
    logic [1:0][1:0] result_matrix_a;    // result matrix

    mpu_top #(.ROWS(2), .COLS(2)) dut_a (
        .matrix_a_i(matrix_a_a),          // matrix A
        .matrix_b_i(matrix_b_a),          // matrix B
        .matrix_result_o(result_matrix_a) // result matrix
    );

    // ---------------- DUT B: 3x2 ----------------
    logic [2:0][1:0] matrix_a_b;         // operand A matrix
    logic [2:0][1:0] matrix_b_b;         // operand B matrix
    logic [2:0][1:0] result_matrix_b;    // result matrix

    mpu_top #(.ROWS(3), .COLS(2)) dut_b (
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

    // Exhaustively sweep every row-major bit pattern for both operands.
    task automatic run_sweep_2x2();
        $display("[INFO ] %s: TC01 2x2 exhaustive sweep started", TB_NAME);
        for (int av = 0; av < 16; av++) begin
            for (int bv = 0; bv < 16; bv++) begin
                matrix_a_a = av[3:0];
                matrix_b_a = bv[3:0];
                #1;                                   // combinational settling
                check(result_matrix_a === (matrix_a_a & matrix_b_a),
                      $sformatf("TC01 A=%04b B=%04b result mismatch", av[3:0], bv[3:0]));
            end
        end
        $display("[PASS ] %s: TC01 completed", TB_NAME);
    endtask

    task automatic run_sweep_3x2();
        $display("[INFO ] %s: TC02 3x2 exhaustive sweep started", TB_NAME);
        for (int av = 0; av < 64; av++) begin
            for (int bv = 0; bv < 64; bv++) begin
                matrix_a_b = av[5:0];
                matrix_b_b = bv[5:0];
                #1;                                   // combinational settling
                check(result_matrix_b === (matrix_a_b & matrix_b_b),
                      $sformatf("TC02 A=%06b B=%06b result mismatch", av[5:0], bv[5:0]));
            end
        end
        $display("[PASS ] %s: TC02 completed", TB_NAME);
    endtask

    initial begin
        run_sweep_2x2();
        run_sweep_3x2();

        // No clock edge is required: a new operand must show up immediately.
        matrix_a_a = 4'b1111;
        matrix_b_a = 4'b1111;
        #1;
        check(result_matrix_a === 4'b1111, "all-ones operand check failed");
        matrix_b_a = 4'b0000;
        #1;
        check(result_matrix_a === 4'b0000, "result must follow operand change without a clock");

        $display("[INFO ] %s: SUMMARY checks=%0d errors=%0d", TB_NAME, checks, errors);
        if (errors == 0) $display("[PASS ] %s: ALL TESTS PASSED", TB_NAME);
        else             $display("[ERROR] %s: %0d CHECK(S) FAILED", TB_NAME, errors);
        $finish;
    end

endmodule
