// =============================================================================
// chip_top.sv  --  complete chip wrapper around the MPU core
// -----------------------------------------------------------------------------
// Classic flow hardens the core only (no I/O cells, no seal ring).  This file
// is the top level for LibreLane's Chip flow: every external signal goes
// through a sky130A GPIO pad and the four supply domains enter through
// dedicated power pads.
//
// Pad cells are PDK black boxes for the ASIC flow.  tb/pdk_io_stubs.sv gives
// them behavioural models for simulation and lint only.
//
// Supply domains (teaching convention, not a pad-ring sign-off):
//   vccd / vssd : 1.8 V core supply, also the standard-cell PDN nets
//   vddio / vssio: 3.3 V / 0 V I/O supply used by the GPIO pad ring
//
// Pad-ring rails:
//   Every sky130A I/O pad carries the same twelve power/analogue pins.  In the
//   placed ring, adjacent pads (and the corner/filler cells) stitch each pin
//   into one continuous rail by abutment.  The schematic keeps each rail as a
//   separate net and only connects the pads' bond-pad pins (PAD, VCCD_PAD,
//   VSSD_PAD, VDDIO_PAD, VSSIO_PAD) to the top-level supply ports.  The
//   electrical ties inside the supply-pad cells (for example VCCD_PAD to VCCD)
//   live inside those black-box cells and are intentionally not drawn again at
//   this level.  The core PDN nets vccd_core/vssd_core power the standard
//   cells and connect to the pad ring's VCCD/VSSD rails through the core ring.
// =============================================================================
module chip_top #(
    parameter int unsigned ROWS           = 2,          // matrix row count
    parameter int unsigned COLS           = 2,          // matrix column count
    parameter int unsigned CLK_FREQ       = 50_000_000, // input clock frequency in Hz
    parameter int unsigned BAUD_RATE      = 115200,     // UART baud rate in bit/s
    parameter int unsigned UART_DATA_BITS = 8,          // UART data bits per frame
    parameter int unsigned UART_PARITY    = 0,          // 0=none, 1=odd, 2=even
    parameter int unsigned UART_STOP_BITS = 1,          // number of stop bits
    parameter [7:0]        SOF_IN         = 8'hA5,      // input frame start byte
    parameter [7:0]        SOF_OUT        = 8'h5A       // output frame start byte
) (
    // ---- pad-side pins (bond-pad locations created by PAD_PLACE_IO_TERMINALS)
    inout wire clock_i,          // GPIO pad -> core clock
    inout wire reset_ni,         // GPIO pad -> core reset
    inout wire serial_rx_i,      // GPIO pad -> core UART RX
    inout wire serial_tx_o,      // core UART TX -> GPIO pad
    inout wire frame_busy_o,     // core status -> GPIO pad
    inout wire frame_done_o,     // core status -> GPIO pad
    inout wire uart_rx_error_o,  // core status -> GPIO pad
    inout wire uart_tx_busy_o,   // core status -> GPIO pad

    inout wire vccd,             // core 1.8 V supply pad (VCCD_PAD)
    inout wire vssd,             // core 0 V supply pad (VSSD_PAD)
    inout wire vddio,            // I/O 3.3 V supply pad (VDDIO_PAD)
    inout wire vssio             // I/O 0 V supply pad (VSSIO_PAD)
);

    // -------------------------------------------------------------------------
    // Internal core-side nets
    // -------------------------------------------------------------------------
    // Pad-ring rails stitched by pad abutment.  They are carried around the
    // ring by the sky130 I/O cells; see the header comment.
    wire ring_amuxbus_a;         // analogue mux bus A
    wire ring_amuxbus_b;         // analogue mux bus B
    wire ring_vssa;              // I/O analogue ground rail
    wire ring_vdda;              // I/O analogue supply rail
    wire ring_vswitch;           // I/O switch supply rail
    wire ring_vddio_q;           // I/O quiet supply rail
    wire ring_vcchib;            // I/O high-voltage bias rail
    wire ring_vddio;             // I/O 3.3 V rail
    wire ring_vssio;             // I/O 0 V rail
    wire ring_vssio_q;           // I/O quiet ground rail

    // Core supply nets driven by the PDN.  They tie the standard-cell rails
    // to the pad ring's VCCD/VSSD rails through the core power ring.
    wire vccd_core;
    wire vssd_core;

    // Pad output pins that carry no core signal: tie each to its own net so
    // the disconnected-pin checker does not flag the pad as dead.  They are
    // never read; the PDK models still see a legal load.
    wire unused_pad_in_serial_tx;
    wire unused_pad_in_frame_busy;
    wire unused_pad_in_frame_done;
    wire unused_pad_in_rx_error;
    wire unused_pad_in_tx_busy;

    logic core_clock;            // core clock
    logic core_reset_n;          // core active-low reset
    logic core_serial_rx;        // core UART receive line
    logic core_serial_tx;        // core UART transmit line
    logic core_frame_busy;       // core frame busy
    logic core_frame_done;       // core frame done pulse
    logic core_rx_error;         // core UART RX error flag
    logic core_tx_busy;          // core UART TX busy flag

    mpu_top #(
        .ROWS(ROWS), .COLS(COLS),
        .CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE),
        .UART_DATA_BITS(UART_DATA_BITS),
        .UART_PARITY(UART_PARITY), .UART_STOP_BITS(UART_STOP_BITS),
        .SOF_IN(SOF_IN), .SOF_OUT(SOF_OUT)
    ) u_mpu_top (
        .clock_i(core_clock),                // system clock
        .reset_ni(core_reset_n),             // active-low reset
        .serial_rx_i(core_serial_rx),        // UART receive line
        .serial_tx_o(core_serial_tx),        // UART transmit line
        .frame_busy_o(core_frame_busy),      // frame busy
        .frame_done_o(core_frame_done),      // frame done pulse
        .uart_rx_error_o(core_rx_error),     // RX error flag
        .uart_tx_busy_o(core_tx_busy)        // TX busy flag
    );

    // -------------------------------------------------------------------------
    // GPIO pads
    //   OE_N = 1: input mode,  pad drives IN, core OUT is ignored
    //   OE_N = 0: output mode, core OUT drives pad
    // -------------------------------------------------------------------------
    // South: reset, clock and the two UART lines
    sky130_ef_io__gpiov2_pad_wrapped u_pad_reset_n (
        .PAD(reset_ni), .IN(core_reset_n), .OUT(1'b0), .OE_N(1'b1),
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(),
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0),
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1),
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0),
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0),
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1),
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(),
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

    sky130_ef_io__gpiov2_pad_wrapped u_pad_clock (
        .PAD(clock_i), .IN(core_clock), .OUT(1'b0), .OE_N(1'b1),
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(),
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0),
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1),
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0),
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0),
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1),
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(),
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

    sky130_ef_io__gpiov2_pad_wrapped u_pad_serial_rx (
        .PAD(serial_rx_i), .IN(core_serial_rx), .OUT(1'b0), .OE_N(1'b1),
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(),
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0),
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1),
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0),
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0),
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1),
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(),
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

    sky130_ef_io__gpiov2_pad_wrapped u_pad_serial_tx (
        .PAD(serial_tx_o), .IN(unused_pad_in_serial_tx), .OUT(core_serial_tx), .OE_N(1'b0),
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(),
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0),
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1),
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0),
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0),
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1),
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(),
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

    // North: frame status
    sky130_ef_io__gpiov2_pad_wrapped u_pad_frame_busy (
        .PAD(frame_busy_o), .IN(unused_pad_in_frame_busy), .OUT(core_frame_busy), .OE_N(1'b0),
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(),
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0),
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1),
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0),
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0),
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1),
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(),
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

    sky130_ef_io__gpiov2_pad_wrapped u_pad_frame_done (
        .PAD(frame_done_o), .IN(unused_pad_in_frame_done), .OUT(core_frame_done), .OE_N(1'b0),
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(),
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0),
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1),
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0),
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0),
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1),
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(),
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

    // East: UART status
    sky130_ef_io__gpiov2_pad_wrapped u_pad_rx_error (
        .PAD(uart_rx_error_o), .IN(unused_pad_in_rx_error), .OUT(core_rx_error), .OE_N(1'b0),
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(),
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0),
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1),
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0),
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0),
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1),
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(),
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

    sky130_ef_io__gpiov2_pad_wrapped u_pad_tx_busy (
        .PAD(uart_tx_busy_o), .IN(unused_pad_in_tx_busy), .OUT(core_tx_busy), .OE_N(1'b0),
        .PAD_A_NOESD_H(), .PAD_A_ESD_0_H(), .PAD_A_ESD_1_H(),
        .DM(3'b000), .HLD_H_N(1'b1), .INP_DIS(1'b0), .IB_MODE_SEL(1'b0),
        .ENABLE_H(1'b1), .ENABLE_VDDA_H(1'b1), .ENABLE_INP_H(1'b1),
        .SLOW(1'b0), .VTRIP_SEL(1'b0), .HLD_OVR(1'b0),
        .ANALOG_EN(1'b0), .ANALOG_SEL(1'b0), .ANALOG_POL(1'b0),
        .ENABLE_VDDIO(1'b1), .ENABLE_VSWITCH_H(1'b1),
        .IN_H(), .TIE_HI_ESD(), .TIE_LO_ESD(),
        .AMUXBUS_A(ring_amuxbus_a), .AMUXBUS_B(ring_amuxbus_b),
        .VSSA(ring_vssa), .VDDA(ring_vdda), .VSWITCH(ring_vswitch),
        .VDDIO_Q(ring_vddio_q), .VCCHIB(ring_vcchib), .VDDIO(ring_vddio),
        .VCCD(vccd_core), .VSSIO(ring_vssio), .VSSD(vssd_core),
        .VSSIO_Q(ring_vssio_q)
    );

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
