/// sta-blackbox
// =============================================================================
// sky130_pad_blackbox.sv -- synthesis-only black boxes for sky130A I/O pads
// -----------------------------------------------------------------------------
// The PAD_LIBerty files expose only signal pins to Yosys, while chip_top.sv
// also wires the pad-side power pins.  Reading these black boxes after the
// liberty cells gives Yosys the complete pin list.  The comment above tells
// OpenROAD/STA to skip this file; PnR uses the PDK Verilog models instead.
// =============================================================================

(* blackbox *)
module sky130_ef_io__gpiov2_pad_wrapped (
    input  wire       IN_H,
    inout  wire       PAD_A_NOESD_H,
    inout  wire       PAD_A_ESD_0_H,
    inout  wire       PAD_A_ESD_1_H,
    inout  wire       PAD,
    input  wire [2:0] DM,
    input  wire       HLD_H_N,
    output wire       IN,
    input  wire       INP_DIS,
    input  wire       IB_MODE_SEL,
    input  wire       ENABLE_H,
    input  wire       ENABLE_VDDA_H,
    input  wire       ENABLE_INP_H,
    input  wire       OE_N,
    output wire       TIE_HI_ESD,
    output wire       TIE_LO_ESD,
    input  wire       SLOW,
    input  wire       VTRIP_SEL,
    input  wire       HLD_OVR,
    input  wire       ANALOG_EN,
    input  wire       ANALOG_SEL,
    input  wire       ENABLE_VDDIO,
    input  wire       ENABLE_VSWITCH_H,
    input  wire       ANALOG_POL,
    input  wire       OUT,
    inout  wire       AMUXBUS_A,
    inout  wire       AMUXBUS_B,
    inout  wire       VSSA,
    inout  wire       VDDA,
    inout  wire       VSWITCH,
    inout  wire       VDDIO_Q,
    inout  wire       VCCHIB,
    inout  wire       VDDIO,
    inout  wire       VCCD,
    inout  wire       VSSIO,
    inout  wire       VSSD,
    inout  wire       VSSIO_Q
);
endmodule

(* blackbox *)
module sky130_ef_io__vccd_lvc_clamped_pad (
    inout wire AMUXBUS_A,
    inout wire AMUXBUS_B,
    inout wire VSSA,
    inout wire VDDA,
    inout wire VSWITCH,
    inout wire VDDIO_Q,
    inout wire VCCHIB,
    inout wire VDDIO,
    inout wire VCCD,
    inout wire VCCD_PAD,
    inout wire VSSIO,
    inout wire VSSD,
    inout wire VSSIO_Q
);
endmodule

(* blackbox *)
module sky130_ef_io__vssd_lvc_clamped_pad (
    inout wire AMUXBUS_A,
    inout wire AMUXBUS_B,
    inout wire VSSA,
    inout wire VDDA,
    inout wire VSWITCH,
    inout wire VDDIO_Q,
    inout wire VCCHIB,
    inout wire VDDIO,
    inout wire VCCD,
    inout wire VSSIO,
    inout wire VSSD,
    inout wire VSSD_PAD,
    inout wire VSSIO_Q
);
endmodule

(* blackbox *)
module sky130_ef_io__vddio_hvc_clamped_pad (
    inout wire AMUXBUS_A,
    inout wire AMUXBUS_B,
    inout wire VSSA,
    inout wire VDDA,
    inout wire VSWITCH,
    inout wire VDDIO_Q,
    inout wire VCCHIB,
    inout wire VDDIO,
    inout wire VDDIO_PAD,
    inout wire VCCD,
    inout wire VSSIO,
    inout wire VSSD,
    inout wire VSSIO_Q
);
endmodule

(* blackbox *)
module sky130_ef_io__vssio_hvc_clamped_pad (
    inout wire AMUXBUS_A,
    inout wire AMUXBUS_B,
    inout wire VSSA,
    inout wire VDDA,
    inout wire VSWITCH,
    inout wire VDDIO_Q,
    inout wire VCCHIB,
    inout wire VDDIO,
    inout wire VCCD,
    inout wire VSSIO,
    inout wire VSSIO_PAD,
    inout wire VSSD,
    inout wire VSSIO_Q
);
endmodule
