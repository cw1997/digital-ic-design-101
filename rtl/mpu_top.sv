// =============================================================================
// mpu_top.sv  --  MPU (matrix processing unit) top level
// -----------------------------------------------------------------------------
// Pure combinational element-wise matrix product:
//
//     C[r][c] = A[r][c] & B[r][c]
//
// There is no clock, reset, UART, FSM, or handshake.  Both operand matrices are
// parallel inputs and the result matrix is a parallel output; any change on
// A/B propagates to C after the combinational delay of the AND gates.
// =============================================================================
module mpu_top #(
    parameter int unsigned ROWS = 2,  // matrix row count
    parameter int unsigned COLS = 2   // matrix column count
) (
    input  logic [ROWS-1:0][COLS-1:0] matrix_a_i,       // first 1-bit matrix operand
    input  logic [ROWS-1:0][COLS-1:0] matrix_b_i,       // second 1-bit matrix operand
    output logic [ROWS-1:0][COLS-1:0] matrix_result_o   // element-wise AND result
);

    operator_and #(
        .ROWS(ROWS), .COLS(COLS)
    ) u_operator_and (
        .matrix_a_i(matrix_a_i),          // matrix A operand
        .matrix_b_i(matrix_b_i),          // matrix B operand
        .matrix_result_o(matrix_result_o) // result matrix
    );

endmodule
