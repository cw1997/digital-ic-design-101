// =============================================================================
// pdk_io_stubs.sv -- behavioural stand-ins for sky130A I/O pad black boxes
// -----------------------------------------------------------------------------
// Used ONLY by Icarus Verilog and Verilator.  The ASIC flow reads the real
// PDK Verilog models via PAD_VERILOG_MODELS in asic/librelane/config.yaml.
// =============================================================================

/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off UNDRIVEN */

module sky130_ef_io__gpiov2_pad_wrapped (
    input  logic       IN_H,
    inout  wire        PAD_A_NOESD_H,
    inout  wire        PAD_A_ESD_0_H,
    inout  wire        PAD_A_ESD_1_H,
    inout  wire        PAD,
    input  logic [2:0] DM,
    input  logic       HLD_H_N,
    output logic       IN,
    input  logic       INP_DIS,
    input  logic       IB_MODE_SEL,
    input  logic       ENABLE_H,
    input  logic       ENABLE_VDDA_H,
    input  logic       ENABLE_INP_H,
    input  logic       OE_N,
    output logic       TIE_HI_ESD,
    output logic       TIE_LO_ESD,
    input  logic       SLOW,
    input  logic       VTRIP_SEL,
    input  logic       HLD_OVR,
    input  logic       ANALOG_EN,
    input  logic       ANALOG_SEL,
    input  logic       ENABLE_VDDIO,
    input  logic       ENABLE_VSWITCH_H,
    input  logic       ANALOG_POL,
    input  logic       OUT,
    inout  wire        AMUXBUS_A,
    inout  wire        AMUXBUS_B,
    inout  wire        VSSA,
    inout  wire        VDDA,
    inout  wire        VSWITCH,
    inout  wire        VDDIO_Q,
    inout  wire        VCCHIB,
    inout  wire        VDDIO,
    inout  wire        VCCD,
    inout  wire        VSSIO,
    inout  wire        VSSD,
    inout  wire        VSSIO_Q
);
    // Simple behavioural model: input path always drives IN; output path
    // drives PAD only when OE_N is low.  Configuration pins are ignored.
    assign IN         = PAD;
    assign TIE_HI_ESD = 1'b1;
    assign TIE_LO_ESD = 1'b0;
    assign PAD        = (OE_N === 1'b0) ? OUT : 1'bz;
endmodule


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
    // Physical-only pad: no digital behaviour to model.
endmodule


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
    // Physical-only pad: no digital behaviour to model.
endmodule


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
    // Physical-only pad: no digital behaviour to model.
endmodule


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
    // Physical-only pad: no digital behaviour to model.
endmodule

/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on UNDRIVEN */
