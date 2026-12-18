// =============================================================================
// chip_top.sv  --  complete chip wrapper around the combinational MPU core
// -----------------------------------------------------------------------------
// LibreLane Chip-flow top level.  Every external signal goes through a
// sky130A GPIO pad and the four supply domains enter through dedicated power
// pads.  The core itself is purely combinational: A and B arrive on parallel
// input pins and C leaves on parallel output pins.
//
// Default 2x2 matrix pin map:
//   south : A[0][0], A[0][1], A[1][0], A[1][1], VSSIO, VDDIO
//   east  : B[0][0], B[0][1], B[1][0], B[1][1]
//   north : C[0][0], C[0][1], C[1][0], C[1][1]
//   west  : VCCD, VSSD
//
// Pad cells are PDK black boxes for the ASIC flow.  tb/pdk_io_stubs.sv gives
// them behavioural models for simulation and lint only.
//
// Supply domains (teaching convention, not a pad-ring sign-off):
//   vccd / vssd  : 1.8 V core supply, also the standard-cell PDN nets
//   vddio / vssio: 3.3 V / 0 V I/O supply used by the GPIO pad ring
//
// Pad-ring rails are stitched by abutment.  The schematic keeps each rail as
// a separate net and only connects the pads' bond-pad pins to the top-level
// supply ports; core PDN nets vccd_core/vssd_core reach the ring through the
// core power ring and the bridges added by asic/librelane/pad_cfg.tcl.
// =============================================================================

// GPIO pad used as a plain input: OE_N = 1, pad drives IN into the core.
`define GPIO_INPUT_PAD(NAME, CORE_SIG, PAD_SIG) \
    sky130_ef_io__gpiov2_pad_wrapped NAME ( \
        .PAD(PAD_SIG), .IN(CORE_SIG), .OUT(1'b0), .OE_N(1'b1), \
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(), \
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0), \
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1), \
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0), \
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0), \
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1), \
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(), \
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b), \
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch), \
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio), \
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core), \
        .VSSIO_Q(ring_vssio_q) \
    );

// GPIO pad used as a plain output: OE_N = 0, core OUT drives the pad.
`define GPIO_OUTPUT_PAD(NAME, CORE_SIG, PAD_SIG, UNUSED_IN) \
    sky130_ef_io__gpiov2_pad_wrapped NAME ( \
        .PAD(PAD_SIG), .IN(UNUSED_IN), .OUT(CORE_SIG), .OE_N(1'b0), \
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(), \
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0), \
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1), \
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0), \
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0), \
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1), \
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(), \
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b), \
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch), \
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio), \
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core), \
        .VSSIO_Q(ring_vssio_q) \
    );

module chip_top #(
    parameter int unsigned ROWS = 2,  // matrix row count
    parameter int unsigned COLS = 2   // matrix column count
) (
    // ---- pad-side pins (bond-pad locations created by PAD_PLACE_IO_TERMINALS)
    inout wire [ROWS-1:0][COLS-1:0] matrix_a_i,       // parallel matrix A inputs
    inout wire [ROWS-1:0][COLS-1:0] matrix_b_i,       // parallel matrix B inputs
    inout wire [ROWS-1:0][COLS-1:0] matrix_result_o,  // parallel matrix C outputs

    inout wire vccd,                                   // core 1.8 V supply pad
    inout wire vssd,                                   // core 0 V supply pad
    inout wire vddio,                                  // I/O 3.3 V supply pad
    inout wire vssio                                   // I/O 0 V supply pad
);

    localparam int unsigned ELEMS = ROWS * COLS;

    // Pad-ring rails stitched by pad abutment (see header comment).
    wire ring_amuxbus_a;
    wire ring_amuxbus_b;
    wire ring_vssa;
    wire ring_vdda;
    wire ring_vswitch;
    wire ring_vddio_q;
    wire ring_vcchib;
    wire ring_vddio;
    wire ring_vssio;
    wire ring_vssio_q;

    // Core supply nets driven by the PDN.
    wire vccd_core;
    wire vssd_core;

    // Core-side copies of the pad-side matrices.  Every output pad also has an
    // unused IN pin; keep one net per pad so no two pad outputs share a driver.
    wire [ELEMS-1:0] core_a;
    wire [ELEMS-1:0] core_b;
    wire [ELEMS-1:0] core_result;
    wire [ELEMS-1:0] unused_pad_in;

    mpu_top #(
        .ROWS(ROWS), .COLS(COLS)
    ) u_mpu_top (
        .matrix_a_i(core_a),          // matrix A from input pads
        .matrix_b_i(core_b),          // matrix B from input pads
        .matrix_result_o(core_result) // result matrix to output pads
    );

    // -------------------------------------------------------------------------
    // GPIO pads
    //   Input pads  : OE_N = 1, pad drives IN
    //   Output pads : OE_N = 0, core OUT drives pad
    // -------------------------------------------------------------------------
    // South: matrix A
    `GPIO_INPUT_PAD(u_pad_a_0_0, core_a[0], matrix_a_i[0][0])
    `GPIO_INPUT_PAD(u_pad_a_0_1, core_a[1], matrix_a_i[0][1])
    `GPIO_INPUT_PAD(u_pad_a_1_0, core_a[2], matrix_a_i[1][0])
    `GPIO_INPUT_PAD(u_pad_a_1_1, core_a[3], matrix_a_i[1][1])

    // East: matrix B
    `GPIO_INPUT_PAD(u_pad_b_0_0, core_b[0], matrix_b_i[0][0])
    `GPIO_INPUT_PAD(u_pad_b_0_1, core_b[1], matrix_b_i[0][1])
    `GPIO_INPUT_PAD(u_pad_b_1_0, core_b[2], matrix_b_i[1][0])
    `GPIO_INPUT_PAD(u_pad_b_1_1, core_b[3], matrix_b_i[1][1])

    // North: result matrix C
    `GPIO_OUTPUT_PAD(u_pad_c_0_0, core_result[0], matrix_result_o[0][0], unused_pad_in[0])
    `GPIO_OUTPUT_PAD(u_pad_c_0_1, core_result[1], matrix_result_o[0][1], unused_pad_in[1])
    `GPIO_OUTPUT_PAD(u_pad_c_1_0, core_result[2], matrix_result_o[1][0], unused_pad_in[2])
    `GPIO_OUTPUT_PAD(u_pad_c_1_1, core_result[3], matrix_result_o[1][1], unused_pad_in[3])

    // South: dedicated I/O supply pads (3.3 V / 0 V)
    sky130_ef_io__vddio_hvc_clamped_pad u_pad_vddio (
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VDDIO_PAD(vddio),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

    sky130_ef_io__vssio_hvc_clamped_pad u_pad_vssio (
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSIO_PAD(vssio),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

    // West: dedicated core supply pads (1.8 V / 0 V)
    sky130_ef_io__vccd_lvc_clamped_pad u_pad_vccd (
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VCCD_PAD(vccd), .VCCD(vccd_core), .VCCHIB(ring_vcchib),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VDDIO(ring_vddio),
        .VSSIO(ring_vssio), .VSSD(vssd_core), .VSSIO_Q(ring_vssio_q)
    );

    sky130_ef_io__vssd_lvc_clamped_pad u_pad_vssd (
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSD_PAD(vssd), .VSSD(vssd_core),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSIO_Q(ring_vssio_q)
    );

endmodule

`undef GPIO_INPUT_PAD
`undef GPIO_OUTPUT_PAD
