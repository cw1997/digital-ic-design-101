// =============================================================================
// operator_shift.sv  --  element-wise 1-bit matrix shift operator
// -----------------------------------------------------------------------------
// Every element of matrix_a_i is shifted left by the corresponding element of
// shift_amount_i. Both operands are 1-bit; each result is 2-bit wide so the
// shifted-out bit is preserved:
//   amount = 0 -> result = {1'b0, value}
//   amount = 1 -> result = {value, 1'b0}
// Purely combinational: no clock, no valid handshake, no latency.
// =============================================================================
module operator_shift #(
    parameter int unsigned ROWS = 2,  // number of matrix rows
    parameter int unsigned COLS = 2   // number of matrix columns
) (
    input  logic [ROWS-1:0][COLS-1:0]      matrix_a_i,       // 1-bit values to shift
    input  logic [ROWS-1:0][COLS-1:0]      shift_amount_i,   // per-element shift amount

    output logic [ROWS-1:0][COLS-1:0][1:0] shifted_matrix_o  // 2-bit shifted results
);

    for (genvar row_idx = 0; row_idx < ROWS; row_idx++) begin : g_row
        for (genvar col_idx = 0; col_idx < COLS; col_idx++) begin : g_col
            assign shifted_matrix_o[row_idx][col_idx] =
                {1'b0, matrix_a_i[row_idx][col_idx]} << shift_amount_i[row_idx][col_idx];
        end
    end

endmodule
