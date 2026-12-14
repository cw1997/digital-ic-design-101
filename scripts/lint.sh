#!/usr/bin/env bash
# Lint all RTL and testbench sources with Verilator (no C++ compiler required).
# Usage: VERILATOR=/path/to/verilator ./scripts/lint.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERILATOR="${VERILATOR:-verilator}"
FILES=(
    "$ROOT/rtl/mpu_top.sv"
    "$ROOT/rtl/chip_top.sv"
    "$ROOT/rtl/operator/operator_and.sv"
    "$ROOT/rtl/operator/operator_shift.sv"
    "$ROOT/rtl/uart/uart_baud.sv"
    "$ROOT/rtl/uart/uart_rx.sv"
    "$ROOT/rtl/uart/uart_tx.sv"
    "$ROOT/tb/pdk_io_stubs.sv"
    "$ROOT/tb/tb_operator_and.sv"
    "$ROOT/tb/tb_operator_shift.sv"
    "$ROOT/tb/tb_uart.sv"
    "$ROOT/tb/tb_mpu_top.sv"
    "$ROOT/tb/tb_chip_top.sv"
)

COMMON=(
    --lint-only
    --timing
    -Wall
    -Wno-fatal
    -Wno-TIMESCALEMOD
    -Wno-DECLFILENAME
    -Wno-BLKSEQ
    -Wno-SYNCASYNCNET
    # PDK pad black boxes expose analogue/ESD pins intentionally left open in RTL
    -Wno-PINCONNECTEMPTY
)

"$VERILATOR" "${COMMON[@]}" --top-module mpu_top "${FILES[@]}"
"$VERILATOR" "${COMMON[@]}" --top-module chip_top "${FILES[@]}"
echo "[lint] RTL OK"

for TBNAME in tb_operator_and tb_operator_shift tb_uart tb_mpu_top tb_chip_top; do
    "$VERILATOR" "${COMMON[@]}" --top-module "$TBNAME" "${FILES[@]}"
    echo "[lint] $TBNAME OK"
done
