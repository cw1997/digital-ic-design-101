#!/usr/bin/env bash
# Run every self-checking testbench with Icarus Verilog.
# Requirements: iverilog / vvp   (on Windows use MSYS2: mingw-w64-ucrt-x86_64-iverilog)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RTL="$ROOT/rtl"
TB="$ROOT/tb"
OUT="$ROOT/sim_out"
mkdir -p "$OUT"

# The design tops (rtl/mpu_top.sv and rtl/chip_top.sv) are part of the RTL
# tree found below.  PDK I/O cells are black boxes in the ASIC flow, so the
# behavioural stand-ins are compiled only for simulation.
# rtl/pads/sky130_pad_blackbox.sv is synthesis-only; the behavioural stubs in
# tb/ replace it for Icarus simulations.
RTL_FILES="$(find "$RTL" -name '*.sv' ! -path "$RTL/pads/*" | sort | tr '\n' ' ')"
STUB_FILES="$TB/pdk_io_stubs.sv"

for TBNAME in tb_operator_and tb_operator_shift tb_uart tb_mpu_top tb_chip_top; do
    echo "=============================================================="
    echo " Running $TBNAME"
    echo "=============================================================="
    iverilog -g2012 -s "$TBNAME" -o "$OUT/$TBNAME.out" $RTL_FILES $STUB_FILES "$TB/$TBNAME.sv"
    vvp "$OUT/$TBNAME.out"
done

echo "All testbenches finished."
