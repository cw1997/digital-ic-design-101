// =============================================================================
// operator_and.sv  --  element-wise matrix AND (Hadamard product, 1-bit data)
// -----------------------------------------------------------------------------
// C[r][c] = A[r][c] & B[r][c], purely combinational: no clock, no valid handshake
// and no latency. Operands arrive directly on the top-level parallel input pins;
// the result follows them after only the propagation delay of the AND gates.
// =============================================================================
module operator_and #(
    parameter int unsigned ROWS = 2,  // number of matrix rows
    parameter int unsigned COLS = 2   // number of matrix columns
) (
    input  logic [ROWS-1:0][COLS-1:0] matrix_a_i,       // first 1-bit matrix operand
    input  logic [ROWS-1:0][COLS-1:0] matrix_b_i,       // second 1-bit matrix operand

    output logic [ROWS-1:0][COLS-1:0] matrix_result_o   // element-wise AND result
);

    assign matrix_result_o = matrix_a_i & matrix_b_i;

endmodule
