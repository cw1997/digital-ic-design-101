// =============================================================================
// tb_chip_top.sv  --  self-checking testbench for the pad-wrapped 2x2 MPU
// -----------------------------------------------------------------------------
// Drives the parallel matrix pins at the pad ring and checks the parallel
// result pins.  This proves the sky130A I/O wrapper does not break the
// combinational data path before the ASIC flow is launched.
// Log format: [INFO ] / [PASS ] / [FAIL ] / [ERROR] <tb_name>: <message>
// =============================================================================
`timescale 1ns / 1ps

module tb_chip_top;

    localparam string TB_NAME = "tb_chip_top";

    int errors = 0;                      // failed check counter
    int checks = 0;                      // total check counter

    logic [1:0][1:0] a_drive;            // stimulus for input pad pins
    logic [1:0][1:0] b_drive;            // stimulus for input pad pins
    wire  [1:0][1:0] matrix_a_pad;       // pad-side A pins
    wire  [1:0][1:0] matrix_b_pad;       // pad-side B pins
    wire  [1:0][1:0] matrix_c_pad;       // pad-side result pins

    assign matrix_a_pad = a_drive;       // testbench drives input pads
    assign matrix_b_pad = b_drive;

    supply1 vccd_sup, vddio_sup;         // supply-pad stimulus
    supply0 vssd_sup, vssio_sup;

    chip_top #(.ROWS(2), .COLS(2)) dut (
        .matrix_a_i(matrix_a_pad),        // parallel matrix A inputs
        .matrix_b_i(matrix_b_pad),        // parallel matrix B inputs
        .matrix_result_o(matrix_c_pad),   // parallel matrix C outputs
        .vccd(vccd_sup), .vssd(vssd_sup),
        .vddio(vddio_sup), .vssio(vssio_sup)
    );

    task automatic check(input logic condition, input string message);
        checks++;
        if (!condition) begin
            $display("[FAIL ] %s: %s", TB_NAME, message);
            errors++;
        end
    endtask

    initial begin
        $display("[INFO ] %s: 2x2 pad-level exhaustive sweep started", TB_NAME);

        for (int av = 0; av < 16; av++) begin
            for (int bv = 0; bv < 16; bv++) begin
                a_drive = av[3:0];
                b_drive = bv[3:0];
                #1;                                   // pad + combinational delay
                check(matrix_c_pad === (a_drive & b_drive),
                      $sformatf("A=%04b B=%04b pad result mismatch", av[3:0], bv[3:0]));
            end
        end

        $display("[INFO ] %s: SUMMARY checks=%0d errors=%0d", TB_NAME, checks, errors);
        if (errors == 0) $display("[PASS ] %s: ALL TESTS PASSED", TB_NAME);
        else             $display("[ERROR] %s: %0d CHECK(S) FAILED", TB_NAME, errors);
        $finish;
    end

endmodule
