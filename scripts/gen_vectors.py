#!/usr/bin/env python3
"""Golden model for the combinational matrix-product MPU (standard library only).

rtl/mpu_top.sv takes two parallel 1-bit matrices and returns C = A & B
combinationally.  This script generates the expected row-major result vector
and prints it both flat and as a matrix.  No UART frames, byte payloads, or
serial line levels are involved any more.

Examples:
    python3 scripts/gen_vectors.py --rows 2 --cols 2 --seed 1
    python3 scripts/gen_vectors.py --rows 3 --cols 2 --matrix-a 101011 --matrix-b 110001
"""
import argparse
import random


def parse_bits(text, expected_len, name):
    """Parse a binary string such as '101011' into a list of 0/1 integers."""
    cleaned = text.replace("_", "").replace(" ", "").replace(",", "")
    if len(cleaned) != expected_len or set(cleaned) - {"0", "1"}:
        raise SystemExit(
            f"--{name} must be exactly {expected_len} bits of 0/1 "
            f"(ROWS*COLS = {expected_len}), got {text!r}"
        )
    return [int(bit) for bit in cleaned]


def bits_text(values):
    return "".join(str(v) for v in values)


def matrix_text(values, cols):
    return "\n".join(
        "  " + "  ".join(str(v) for v in values[i:i + cols])
        for i in range(0, len(values), cols)
    )


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument("--rows", type=int, default=2, help="matrix rows (default 2)")
    ap.add_argument("--cols", type=int, default=2, help="matrix columns (default 2)")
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

    print(f"Matrix A ({args.rows}x{args.cols}, row-major): {bits_text(a)}")
    print(matrix_text(a, args.cols))
    print(f"Matrix B ({args.rows}x{args.cols}, row-major): {bits_text(b)}")
    print(matrix_text(b, args.cols))
    print(f"Result C = A & B           : {bits_text(c)}")
    print(matrix_text(c, args.cols))
    print()
    print("Drive these bits directly onto matrix_a_i / matrix_b_i;")
    print("matrix_result_o is C after only combinational propagation delay.")


if __name__ == "__main__":
    main()
