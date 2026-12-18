#!/usr/bin/env bash
# Run every self-checking testbench.  Icarus Verilog is preferred; when it is
# not installed the script falls back to Verilator's --binary --timing mode.
# Requirements: iverilog + vvp  OR  verilator
# (on Windows use MSYS2: mingw-w64-ucrt-x86_64-iverilog / verilator)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RTL="$ROOT/rtl"
TB="$ROOT/tb"
OUT="$ROOT/sim_out"
mkdir -p "$OUT"

# The design tops are rtl/mpu_top.sv and rtl/chip_top.sv.  PDK I/O cells are
# black boxes in the ASIC flow, so the behavioural stand-ins in tb/ are used
# for simulation only.  rtl/pads/sky130_pad_blackbox.sv stays synthesis-only.
RTL_FILES="$(find "$RTL" -name '*.sv' ! -path "$RTL/pads/*" | sort | tr '\n' ' ')"
STUB_FILES="$TB/pdk_io_stubs.sv"

TESTBENCHES="tb_operator_and tb_operator_shift tb_mpu_top tb_chip_top"

if command -v iverilog >/dev/null 2>&1; then
    for TBNAME in $TESTBENCHES; do
        echo "=============================================================="
        echo " Running $TBNAME (Icarus Verilog)"
        echo "=============================================================="
        iverilog -g2012 -s "$TBNAME" -o "$OUT/$TBNAME.out" $RTL_FILES $STUB_FILES "$TB/$TBNAME.sv"
        vvp "$OUT/$TBNAME.out"
    done
elif command -v verilator >/dev/null 2>&1; then
    if ! command -v make >/dev/null 2>&1 || ! command -v c++ >/dev/null 2>&1; then
        echo "ERROR: Verilator --binary needs make and a C++ compiler, neither was found." >&2
        echo "Install a build toolchain or use Icarus Verilog instead." >&2
        exit 1
    fi
    for TBNAME in $TESTBENCHES; do
        echo "=============================================================="
        echo " Running $TBNAME (Verilator)"
        echo "=============================================================="
        OBJDIR="$OUT/obj_$TBNAME"
        verilator --binary --timing -Wno-fatal \
            -Wno-TIMESCALEMOD -Wno-DECLFILENAME -Wno-PINCONNECTEMPTY \
            --Mdir "$OBJDIR" --top-module "$TBNAME" \
            $RTL_FILES $STUB_FILES "$TB/$TBNAME.sv"
        "$OBJDIR/V$TBNAME"
    done
else
    echo "ERROR: neither iverilog nor verilator was found on PATH." >&2
    exit 1
fi

echo "All testbenches finished."
