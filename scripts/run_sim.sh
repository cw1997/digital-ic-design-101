#!/usr/bin/env bash
# Run every self-checking testbench with Icarus Verilog.
# Requirements: iverilog / vvp   (on Windows use MSYS2: mingw-w64-ucrt-x86_64-iverilog)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RTL="$ROOT/rtl"
TB="$ROOT/tb"
OUT="$ROOT/sim_out"
mkdir -p "$OUT"

# The design top (rtl/mpu_top.sv) is part of the RTL tree found below.
RTL_FILES="$(find "$RTL" -name '*.sv' | sort | tr '\n' ' ')"

for TBNAME in tb_operator_and tb_operator_shift tb_uart tb_mpu_top; do
    echo "=============================================================="
    echo " Running $TBNAME"
    echo "=============================================================="
    iverilog -g2012 -s "$TBNAME" -o "$OUT/$TBNAME.out" $RTL_FILES "$TB/$TBNAME.sv"
    vvp "$OUT/$TBNAME.out"
done

echo "All testbenches finished."
