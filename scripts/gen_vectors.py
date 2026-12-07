#!/usr/bin/env python3
"""Golden model for the UART matrix-product project (standard library only).

rtl/mpu_top.sv transmits 1-bit matrix elements: one element per UART byte, carried in
bit 0 of that byte. Each result element is therefore also a single byte that
holds one bit.

Examples:
    python3 scripts/gen_vectors.py --rows 2 --cols 2 --seed 1
    python3 scripts/gen_vectors.py --rows 3 --cols 2 --matrix-a 101011 --matrix-b 110001
    python3 scripts/gen_vectors.py --rows 2 --cols 2 --parity 2 --stop-bits 2

Output:
    TX payload : bytes the host must send to the chip (frame header first)
    RX payload : bytes the chip must return (frame header first)
    Wire bits  : the TX payload expanded to UART line levels
"""
import argparse
import random


def parity_bit(value: int, mode: int) -> int:
    """Return the parity bit for `value`. mode: 0=none, 1=odd, 2=even."""
    xor = bin(value).count("1") & 1
    if mode == 1:          # odd parity: make the total number of ones odd
        return xor ^ 1
    return xor             # even parity


def wire_bits(payload, data_bits, parity, stop_bits):
    """Expand bytes into UART line levels (LSB first, start/parity/stop bits)."""
    bits = []
    for byte in payload:
        value = byte & ((1 << data_bits) - 1)
        bits.append(0)                            # start bit
        for i in range(data_bits):
            bits.append((value >> i) & 1)         # data bits, LSB first
        if parity:
            bits.append(parity_bit(value, parity))
        bits.extend([1] * stop_bits)              # stop bit(s)
    return bits


def parse_bits(text, expected_len, name):
    """Parse a binary string such as '101011' into a list of 0/1 integers."""
    cleaned = text.replace("_", "").replace(" ", "").replace(",", "")
    if len(cleaned) != expected_len or set(cleaned) - {"0", "1"}:
        raise SystemExit(
            f"--{name} must be exactly {expected_len} bits of 0/1 "
            f"(ROWS*COLS = {expected_len}), got {text!r}"
        )
    return [int(bit) for bit in cleaned]


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument("--rows", type=int, default=2, help="matrix rows (default 2)")
    ap.add_argument("--cols", type=int, default=2, help="matrix columns (default 2)")
    ap.add_argument("--data-bits", type=int, default=8, help="UART data bits (default 8)")
    ap.add_argument("--parity", type=int, default=0, choices=[0, 1, 2],
                    help="0=none, 1=odd, 2=even (default 0)")
    ap.add_argument("--stop-bits", type=int, default=1, choices=[1, 2],
                    help="UART stop bits (default 1)")
    ap.add_argument("--sof-in", type=lambda x: int(x, 0), default=0xA5,
                    help="input frame header (default 0xA5)")
    ap.add_argument("--sof-out", type=lambda x: int(x, 0), default=0x5A,
                    help="output frame header (default 0x5A)")
    ap.add_argument("--matrix-a", type=str, default=None,
                    help="explicit bits for matrix A in row-major order")
    ap.add_argument("--matrix-b", type=str, default=None,
                    help="explicit bits for matrix B in row-major order")
    ap.add_argument("--seed", type=int, default=1, help="random seed (default 1)")
    args = ap.parse_args()

    elems = args.rows * args.cols
    rng = random.Random(args.seed)

    a = parse_bits(args.matrix_a, elems, "matrix-a") if args.matrix_a \
        else [rng.randrange(2) for _ in range(elems)]
    b = parse_bits(args.matrix_b, elems, "matrix-b") if args.matrix_b \
        else [rng.randrange(2) for _ in range(elems)]
    c = [x & y for x, y in zip(a, b)]              # Hadamard product of 1-bit data

    tx_payload = [args.sof_in & 0xFF] + a + b
    rx_payload = [args.sof_out & 0xFF] + c

    def bits_text(values):
        return "".join(str(v) for v in values)

    def hex_text(values):
        return " ".join(f"{v:02X}" for v in values)

    print(f"Matrix A ({args.rows}x{args.cols}, row-major): {bits_text(a)}")
    print(f"Matrix B ({args.rows}x{args.cols}, row-major): {bits_text(b)}")
    print(f"Result C = A & B           : {bits_text(c)}")
    print()
    print(f"TX payload (host -> chip), {len(tx_payload)} bytes: {hex_text(tx_payload)}")
    print(f"RX payload (chip -> host), {len(rx_payload)} bytes: {hex_text(rx_payload)}")
    print()
    print("TX payload as UART line levels (start / data LSB-first / parity / stop):")
    print("".join(str(x) for x in wire_bits(
        tx_payload, args.data_bits, args.parity, args.stop_bits)))


if __name__ == "__main__":
    main()
