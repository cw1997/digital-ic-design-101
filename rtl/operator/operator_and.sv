// =============================================================================
// operator_and.sv  --  element-wise matrix AND (Hadamard product, 1-bit data)
// -----------------------------------------------------------------------------
// Every element of matrix_a_i is ANDed with the corresponding element of
// matrix_b_i, so each of the ROWS x COLS logic cells performs its own AND:
//   C[r][c] = A[r][c] & B[r][c]
// Purely combinational: no clock, no valid handshake, no latency. Operands
// arrive directly on the top-level parallel input pins; each result follows
// after only the propagation delay of its own AND gate.
// =============================================================================
module operator_and #(
    parameter int unsigned ROWS = 2,  // number of matrix rows
    parameter int unsigned COLS = 2   // number of matrix columns
) (
    input  logic [ROWS-1:0][COLS-1:0] matrix_a_i,       // first 1-bit matrix operand
    input  logic [ROWS-1:0][COLS-1:0] matrix_b_i,       // second 1-bit matrix operand

    output logic [ROWS-1:0][COLS-1:0] matrix_result_o   // element-wise AND result
);

    for (genvar row_idx = 0; row_idx < ROWS; row_idx++) begin : g_row
        for (genvar col_idx = 0; col_idx < COLS; col_idx++) begin : g_col
            assign matrix_result_o[row_idx][col_idx] =
                matrix_a_i[row_idx][col_idx] & matrix_b_i[row_idx][col_idx];
        end
    end

endmodule
