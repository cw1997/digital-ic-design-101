# Protocol and Timing Reference

This document defines the exact wire-level contract between a host computer (PC, MCU, or testbench) and the Matrix Processing Unit (**MPU**) implemented in [`rtl/mpu_top.sv`](../rtl/mpu_top.sv) and wrapped with I/O pads in [`rtl/chip_top.sv`](../rtl/chip_top.sv).

Whether you are writing a Python driver to talk to an FPGA board or reading the RTL to understand how UART framing works, everything you need is here.

[繁體中文](protocol.zh-Hant.md)

---

## Table of Contents

1. [The Big Picture (30-Second Overview)](#1-the-big-picture-30-second-overview)
2. [Layer Model](#2-layer-model)
3. [Host-to-Device Frame](#3-host-to-device-frame)
4. [Device-to-Host Frame](#4-device-to-host-frame)
5. [Element Encoding & Row-Major Order](#5-element-encoding--row-major-order)
6. [UART Character & Bit-Level Format](#6-uart-character--bit-level-format)
7. [Internal Handshake Contract (`valid/ready`)](#7-internal-handshake-contract-validready)
8. [Frame State Machine (`mpu_top`)](#8-frame-state-machine-mpu_top)
9. [Status and Error Signals](#9-status-and-error-signals)
10. [Worked Example (Default 2 × 2)](#10-worked-example-default-2--2)
11. [Host Integration (Python Example)](#11-host-integration-python-example)
12. [Parameters and Timing Constraints](#12-parameters-and-constraints)
13. [Conformance Checklist](#13-conformance-checklist)
14. [Related Files](#14-related-files)

---

## 1. The Big Picture (30-Second Overview)

The MPU is a **frame-oriented hardware accelerator** that is stateless across transactions (each request is completely independent, aside from the latched `uart_rx_error_o` diagnostic flag):

1. Your host sends **one input frame**: a start-of-frame header (`0xA5`), every element of matrix **A**, and every element of matrix **B**.
2. The chip computes `C[r][c] = A[r][c] & B[r][c]` across all positions using combinational logic (`operator_and`).
3. The chip replies with **one output frame**: a reply header (`0x5A`) followed by every element of matrix **C**.

There are no addresses, command opcodes, CRCs, retries, or timeouts. One input frame always produces one output frame. Wrapping `mpu_top` inside `chip_top` (for the ASIC pad ring) adds physical I/O buffers (`OE_N = 1` for inputs, `OE_N = 0` for outputs) without altering any protocol rule, byte sequence, or cycle-level state machine behaviour.

> **Why `&` for matrix multiplication?**  
> In this teaching version, each matrix element is **1 bit** (`0` or `1`). Multiplying two 1-bit unsigned numbers is identical to a bitwise AND (`&`). Keeping the frame format one element per UART byte makes it easy to widen the datapath later (see [section 12](#12-parameters-and-constraints)).

---

## 2. Layer Model

| Layer | Unit | Defined by |
| --- | --- | --- |
| **Transaction** | One input frame + one output frame | Sections 3–5 of this document |
| **Character** | One UART byte (`UART_DATA_BITS` bits, optional parity, 1–2 stop bits) | Section 6 of this document |
| **Bit** | Start (`0`), data LSB-first, optional parity, stop (`1`), 16× oversampling | [`uart_baud.sv`](../rtl/uart/uart_baud.sv), [`uart_rx.sv`](../rtl/uart/uart_rx.sv), [`uart_tx.sv`](../rtl/uart/uart_tx.sv) |

Each matrix element occupies **one full UART character** (it is never bit-packed across multiple elements in one byte). Because of this, frame lengths depend only on `ROWS` and `COLS`—never on the data values.

---

## 3. Host-to-Device Frame

Total length: `1 + 2 · E` characters, where `E = ROWS · COLS`.

```text
Offset:     0             1 .. E                        E+1 .. 2E
        +--------+-------------------------------+-------------------------------+
        | 0xA5   | A[0][0] ... A[ROWS-1][COLS-1] | B[0][0] ... B[ROWS-1][COLS-1] |
        | SOF_IN |          row-major            |          row-major            |
        +--------+-------------------------------+-------------------------------+
```

| Offset | Content | Behaviour |
| --- | --- | --- |
| `0` | `SOF_IN` (default `8'hA5`) | Frame header; compared against the low `UART_DATA_BITS` bits of the received character |
| `1 … E` | Matrix **A** | `E = ROWS · COLS` characters, stored in row-major order |
| `E+1 … 2E` | Matrix **B** | Same order as **A** |

Any bytes received while the FSM is waiting for `SOF_IN` (in `S_WAIT_SOF`) that do **not** match `SOF_IN` are silently discarded. No preamble is required, and stray noise bytes before a valid `SOF_IN` are harmless.

---

## 4. Device-to-Host Frame

Total length: `1 + E` characters, where `E = ROWS · COLS`.

```text
Offset:     0             1 .. E
        +---------+-------------------------------+
        |  0x5A   | C[0][0] ... C[ROWS-1][COLS-1] |
        | SOF_OUT |          row-major            |
        +---------+-------------------------------+
```

| Offset | Content | Behaviour |
| --- | --- | --- |
| `0` | `SOF_OUT` (default `8'h5A`) | Reply header (low `UART_DATA_BITS` bits of `SOF_OUT`) |
| `1 … E` | Matrix **C** | Row-major order, matching the layout of **A** and **B** |

---

## 5. Element Encoding & Row-Major Order

### Bit Layout Within Each Character

Every matrix element is carried in **bit 0 (LSB)** of its UART character:

| Bits | Host → Device (RX) | Device → Host (TX) |
| --- | --- | --- |
| `bit 0` | Matrix element (`0` or `1`) | Computed result (`0` or `1`) |
| `bit 1 … UART_DATA_BITS-1` | **Ignored** (may be `0` or anything else) | **Driven to `0`** (`0x00` or `0x01`) |

Sending `0x00` for `0` and `0x01` for `1` is the cleanest convention. On reception, `(reply_byte & 0x01)` extracts the result bit reliably under any `UART_DATA_BITS` setting (`5`–`9`).

### What "Row-Major" Means

Row-major order walks across each row from left to right before moving down to the next row. For a `2 × 2` matrix (`ELEMS = 4`), `elem_idx` maps as follows:

```text
Matrix:                  Flattened order (elem_idx):
[ [0][0]   [0][1] ]      elem_idx 0 -> [0][0]
[ [1][0]   [1][1] ]      elem_idx 1 -> [0][1]
                         elem_idx 2 -> [1][0]
                         elem_idx 3 -> [1][1]
```

*(In `mpu_top.sv`, `matrix_a_flat` is a `[ELEMS-1:0]` vector assigned to packed 2-D `logic [ROWS-1:0][COLS-1:0] matrix_a_view`, so `elem_idx = 0` corresponds to `[0][0]` and `elem_idx = ELEMS - 1` corresponds to `[ROWS-1][COLS-1]`.)*

---

## 6. UART Character & Bit-Level Format

Every character on `serial_rx_i` and `serial_tx_o` follows standard asynchronous UART framing, **LSB first**:

```text
idle (1) | start (0) | D0 | D1 | ... | D(DATA_BITS-1) | [parity] | stop (1) [, stop (1)]
```

- **Idle line**: held high (`1`).
- **Start bit**: 1 bit period held low (`0`).
- **Data bits**: `UART_DATA_BITS` (`5` to `9`, default `8`), transmitted LSB first (`D0` first, `D(n-1)` last).
- **Parity bit** (optional, controlled by `UART_PARITY`):
  - `0` = none (bit omitted)
  - `1` = odd parity: `~(D0 ^ D1 ^ ... ^ Dn)` so total `1`s across data + parity is odd
  - `2` = even parity: `D0 ^ D1 ^ ... ^ Dn` so total `1`s across data + parity is even
- **Stop bit(s)**: `UART_STOP_BITS` (`1` or `2`), held high (`1`).

### Reading a Real Wire Bitstream (`0xA5` and `0x01` in 8N1)

If you run `python3 scripts/gen_vectors.py`, it prints the exact UART line levels. Here is how the first two bytes (`0xA5` = `8'b1010_0101` and `0x01` = `8'b0000_0001`) appear on the wire in 8N1:

```text
Byte 0 (0xA5):  0   1 0 1 0 0 1 0 1   1
                │   └─ D0..D7 ─────┘  │
              start   (LSB first!)   stop

Byte 1 (0x01):  0   1 0 0 0 0 0 0 0   1
                │   └─ D0..D7 ─────┘  │
              start   (LSB first!)   stop
```

### Half-Duplex Protocol Discipline

Although `serial_rx_i` and `serial_tx_o` are separate physical wires, the **protocol is one frame at a time**: while `mpu_top` is replying (`S_SEND_SOF` and `S_SEND_DATA`), it de-asserts `rx_data_ready` (`0`). Any incoming characters arriving before the chip finishes handing off its reply are not consumed by `mpu_top` and will be overwritten or missed. Always wait for the full `1 + E` reply bytes before transmitting the next input frame.

### 6.1 Baud Generation (`uart_baud`)

[`rtl/uart/uart_baud.sv`](../rtl/uart/uart_baud.sv) divides the system clock (`CLK_FREQ`) down to an oversampling tick (`baud_tick_o`) running at `BAUD_RATE × OVERSAMPLE` (`OVERSAMPLE = 16`):

```text
DIVISOR    = BAUD_RATE * OVERSAMPLE
CYCLES_RAW = (CLK_FREQ + DIVISOR / 2) / DIVISOR    (integer division, rounded to nearest)
CYCLES     = (CYCLES_RAW > 0) ? CYCLES_RAW : 1
```

Every `CYCLES` clock cycles, `baud_tick_o` pulses high for **one clock cycle**.

- `uart_rx` uses each `baud_tick` directly (16 ticks per bit).
- `uart_tx` divides `baud_tick` by `OVERSAMPLE` (`16`) to create `bit_tick` (1 tick per bit).

Because both modules share the exact same `uart_baud` formula, RX and TX always agree on bit duration. Keep the rounding error $\le 2\%$ (standard UART tolerance is $2\text{–}3\%$ per side):

| `CLK_FREQ` | `BAUD_RATE` | `CYCLES` | Effective Baud | Rounding Error | Status |
| --- | --- | ---: | ---: | ---: | --- |
| 50 MHz | 115,200 | 27 | 115,740.7 | +0.47 % | Valid (default) |
| 50 MHz | 921,600 | 3 | 1,041,666.7 | +13.0 % | **Out of spec** (too few cycles/tick) |
| 20 MHz | 625,000 | 2 | 625,000.0 | 0.00 % | Valid (used in testbenches) |
| 20 MHz | 312,500 | 4 | 312,500.0 | 0.00 % | Valid (used in testbenches) |

### 6.2 Receiver Synchronisation and Sampling (`uart_rx`)

Because the incoming `serial_data_i` wire comes from outside the chip with no shared clock, it is **asynchronous**:

1. **Two-stage synchroniser**: `serial_data_i` passes through two flip-flops (`rx_s0`, `rx_s1`) clocked by `clock_i`. This protects the state machine from **metastability** (an unstable half-way voltage if an input changes right on a clock edge).
2. **Start-edge detection**: In `S_IDLE`, a falling edge (`rx_s1 == 1` and `rx_s0 == 0`) begins reception (`S_IDLE → S_START`).
3. **Start-bit confirmation (middle of bit 0)**: `uart_rx` counts `OVERSAMPLE/2 - 1` (= `7`) oversample ticks to reach the middle of the start bit. If `rx_s1` is still `0`, it is a real start bit (`S_START → S_DATA`); if `rx_s1` bounced back to `1`, it was a noise glitch and the FSM returns to `S_IDLE`.
4. **Centre sampling of every field**: From the middle of the start bit onward, every data bit, parity bit, and stop bit is sampled every `OVERSAMPLE` (= `16`) ticks—landing cleanly in the middle of each bit period.
5. **Error reporting**: A low stop bit sets `framing_error_o`; a parity mismatch sets `parity_error_o`. Both flags accompany the delivered byte and do not suppress delivery.

---

## 7. Internal Handshake Contract (`valid/ready`)

Inside the chip, `uart_rx`, `mpu_top`, and `uart_tx` exchange bytes using a **`valid/ready` handshake**:

> **Rule:** A byte transfer occurs on a rising clock edge where **both `valid` and `ready` are `1`**. The producer holds `valid` high and keeps its data bus stable until that edge happens.

| Interface | Producer → Consumer | Exact Behaviour in RTL |
| --- | --- | --- |
| `uart_rx` → `mpu_top` | `data_valid_o` / `received_data_o` ↔ `data_ready_i` | `uart_rx` enters `S_DONE` and asserts `data_valid_o = 1` until `data_ready_i` is sampled high, then returns to `S_IDLE`. |
| `mpu_top` → `uart_tx` | `data_valid_i` / `transmit_data_i` ↔ `data_ready_o` | `uart_tx` drives `data_ready_o = 1` only while in `S_IDLE`. `mpu_top` holds `data_valid_i = 1` and updates `transmit_data_i` on each `tx_data_valid && tx_data_ready` clock edge until the whole frame is handed off. |
| `mpu_top` ↔ `operator_and` | `matrix_a_i`, `matrix_b_i` → `matrix_result_o` | **Purely combinational**—no clock, no `valid`, no `ready`. Because `mpu_top` holds **A** and **B** in flip-flops (`matrix_a_flat`, `matrix_b_flat`), `matrix_result_o` stays stable throughout reply transmission. |

---

## 8. Frame State Machine (`mpu_top`)

```text
S_WAIT_SOF ──(SOF_IN)──► S_LOAD_A ──(E bytes)──► S_LOAD_B ──(E bytes)──┐
   ▲                                                                    │
   └────────────(reply handed off)── S_SEND_DATA ◄──(TX ready)── S_SEND_SOF
```

| State (`state_t`) | Encoding | Action | Transition Condition |
| --- | --- | --- | --- |
| `S_WAIT_SOF` | `3'd0` | `rx_data_ready = 1`; inspect incoming byte | `rx_data_valid && (received_byte == SOF_IN[UART_DATA_BITS-1:0])` → `S_LOAD_A` |
| `S_LOAD_A` | `3'd1` | `rx_data_ready = 1`; store `received_byte[0]` into `matrix_a_flat[elem_idx]` | `elem_idx == ELEMS - 1` → `S_LOAD_B` |
| `S_LOAD_B` | `3'd2` | `rx_data_ready = 1`; store `received_byte[0]` into `matrix_b_flat[elem_idx]` | `elem_idx == ELEMS - 1` → `S_SEND_SOF` |
| `S_SEND_SOF` | `3'd3` | `rx_data_ready = 0`; wait for `tx_data_ready`, then latch `tx_data_valid = 1` and `transmit_byte = SOF_OUT` | `tx_data_ready` → `S_SEND_DATA` |
| `S_SEND_DATA` | `3'd4` | `rx_data_ready = 0`; on each `tx_data_valid && tx_data_ready`, push `C[0] … C[E-1]` (`send_idx = 0..ELEMS-1`) until final element (`send_idx == ELEMS`) is accepted by `uart_tx` | `send_idx == ELEMS` → clear `tx_data_valid`, pulse `frame_done_o`, → `S_WAIT_SOF` |

Because `state_t` is declared as `typedef enum logic [2:0]`, simulation and Yosys synthesis share identical 3-bit encodings (`0`–`4`), with unused encodings `5`–`7` safely returning to `S_WAIT_SOF` via `default`.

**Turnaround latency:** Between accepting the last byte of **B** and handing `SOF_OUT` to `uart_tx`, there is **no compute wait state**—`S_SEND_SOF` begins immediately on the next clock cycle (`1` cycle for `S_SEND_SOF` when `uart_tx` is idle).

---

## 9. Status and Error Signals

| Port | Behaviour | When to Use It |
| --- | --- | --- |
| `frame_busy_o` | `1` whenever `state != S_WAIT_SOF` | High while receiving A/B and handing off C; do not start a new frame while high |
| `frame_done_o` | Single-clock-cycle pulse when `uart_tx` accepts the **last** result byte | Signals internal reply handover is complete; note the final byte still takes 1 UART character time to shift out of `serial_tx_o` |
| `uart_rx_error_o` | Set to `1` if `rx_data_valid && (rx_framing_error || rx_parity_error)`; **latched until `reset_ni` goes low** | Diagnostic LED / fault flag indicating at least one malformed byte since last reset |
| `uart_tx_busy_o` | Mirrors `uart_tx.transmitter_busy_o` (`1` while TX FSM is not `S_IDLE`) | Wait for `uart_tx_busy_o == 0` if you need to know when the physical `serial_tx_o` wire is completely idle |

**Error policy:** `uart_rx_error_o` is diagnostic only—the FSM does not abort mid-frame or auto-recover on bad stop/parity bits. If a host or controller detects `uart_rx_error_o == 1`, assert active-low reset (`reset_ni = 0`) and resend the frame.

---

## 10. Worked Example (Default 2 × 2)

```text
A = [ 1  0 ]      B = [ 0  1 ]      C = A & B = [ 0  0 ]
    [ 1  1 ]          [ 1  1 ]                  [ 1  1 ]
```

Row-major order: `A = 1, 0, 1, 1`, `B = 0, 1, 1, 1`, `C = 0, 0, 1, 1`.

```text
Host -> Device (9 bytes):  A5  01 00 01 01  00 01 01 01
Device -> Host (5 bytes):  5A  00 00 01 01
```

At **115200 8N1** (10 bits per character = `86.806 µs/char`):

| Phase | Characters | Duration |
| --- | ---: | ---: |
| Input frame (`SOF_IN` + A + B) | 9 | `781.3 µs` |
| Matrix computation (`operator_and`) | — | `0` cycles (combinational) |
| Output frame (`SOF_OUT` + C) | 5 | `434.0 µs` |
| **Total end-to-end** | **14** | **~1.22 ms** |

---

## 11. Host Integration (Python Example)

With `pyserial` installed (`pip install pyserial`), you can talk to an FPGA running `mpu_top` in ~10 lines of Python:

```python
import serial

ROWS, COLS = 2, 2
# Adjust "/dev/ttyUSB0" (Linux/WSL) or "COM3" (Windows) to match your USB-UART adapter
ser = serial.Serial("/dev/ttyUSB0", baudrate=115200, timeout=1.0)
ser.reset_input_buffer()

a = [1, 0, 1, 1]  # row-major: [1 0; 1 1]
b = [0, 1, 1, 1]  # row-major: [0 1; 1 1]

tx_frame = bytes([0xA5] + a + b)
ser.write(tx_frame)
ser.flush()

reply = ser.read(1 + ROWS * COLS)
assert len(reply) == 1 + ROWS * COLS, f"Short read: got {len(reply)} bytes"
assert reply[0] == 0x5A, f"Unexpected header: 0x{reply[0]:02X}"

c = [byte & 0x01 for byte in reply[1:]]
print("Result C (row-major):", c)  # [0, 0, 1, 1]
```

**Practical tips:**
- Call `ser.flush()` after `ser.write()` so the OS/USB driver sends bytes promptly.
- If `ser.read()` returns fewer than `1 + ROWS * COLS` bytes, double-check `BAUD_RATE`, `UART_DATA_BITS`, `UART_PARITY`, and `UART_STOP_BITS` against your RTL parameters.
- If `UART_DATA_BITS < 8` (for example `7`), `mpu_top` masks `SOF_IN` and `SOF_OUT` to `UART_DATA_BITS` bits (`0xA5 & 0x7F = 0x25`, `0x5A & 0x7F = 0x5A`).
- Use [`scripts/gen_vectors.py`](../scripts/gen_vectors.py) to generate known-good test payloads for any parameter combination.

---

## 12. Parameters and Constraints

| Parameter | Default | Valid Range | Effect on Protocol / Timing |
| --- | --- | --- | --- |
| `ROWS`, `COLS` | `2`, `2` | `>= 1` | Frame lengths `1 + 2E` in, `1 + E` out (`E = ROWS · COLS`) |
| `CLK_FREQ` | `50_000_000` | Must yield `CYCLES >= 2` | Sets oversample tick period; keep baud error ≤ 2 % |
| `BAUD_RATE` | `115200` | Limited by `CLK_FREQ` | Sets bit period and character duration |
| `UART_DATA_BITS` | `8` | `5 … 9` | Bits per character; masks `SOF_IN`/`SOF_OUT` |
| `UART_PARITY` | `0` | `0 / 1 / 2` | None / odd / even parity bit per character |
| `UART_STOP_BITS` | `1` | `1 / 2` | Stop bits per character |
| `SOF_IN`, `SOF_OUT` | `0xA5`, `0x5A` | Any 8-bit constant | Frame start bytes; avoid `0x00`/`0x01` if you want headers distinct from element bytes |

**Timing formulas:**

$$\text{char\_time} = \frac{1 + \text{UART\_DATA\_BITS} + (\text{UART\_PARITY} \neq 0) + \text{UART\_STOP\_BITS}}{\text{BAUD\_RATE}}$$

$$\text{input\_frame\_time} = (1 + 2E) \cdot \text{char\_time}, \qquad \text{output\_frame\_time} = (1 + E) \cdot \text{char\_time}$$

*(Note on throughput: because each 1-bit element uses a full 10-bit 8N1 UART character, effective payload efficiency is $1/10$ of the raw bit rate. Packing multiple bits per byte or widening `DATA_W` is the natural next optimisation if you need higher throughput.)*

---

## 13. Conformance Checklist

A **host** is compatible with the MPU if it:
- [ ] Sends `1 + 2 · ROWS · COLS` characters per frame, starting with `SOF_IN` (`0xA5` masked to `UART_DATA_BITS`).
- [ ] Orders matrix elements in row-major order (row 0 left-to-right, then row 1, etc.).
- [ ] Places each element in bit 0 of its character.
- [ ] Matches `BAUD_RATE`, `UART_DATA_BITS`, `UART_PARITY`, and `UART_STOP_BITS`.
- [ ] Reads `1 + ROWS · COLS` reply characters and checks byte 0 against `SOF_OUT`.
- [ ] Waits for the complete reply (or `frame_busy_o == 0`) before sending the next frame.

A **device** is compatible with this protocol if it:
- [ ] Reads bit 0 of each incoming element byte and stores `E` elements for **A** then `E` for **B**.
- [ ] Never drops an accepted byte between RX, buffers, combinational operator, and TX.
- [ ] Reports framing/parity errors via `uart_rx_error_o` without altering the byte stream.
- [ ] Transmits `SOF_OUT` followed by `E` row-major result bytes with bit 0 holding `C[r][c]` and upper bits set to `0`.

---

## 14. Related Files

| File | Description |
| --- | --- |
| [`protocol.zh-Hant.md`](protocol.zh-Hant.md) | Traditional Chinese version of this reference |
| [`../README.md`](../README.md) | Project overview, simulation, FPGA, and ASIC guides |
| [`../rtl/mpu_top.sv`](../rtl/mpu_top.sv) | Reference RTL implementation of the protocol FSM |
| [`../rtl/chip_top.sv`](../rtl/chip_top.sv) | Full-chip pad-ring wrapper around `mpu_top` |
| [`../scripts/gen_vectors.py`](../scripts/gen_vectors.py) | Python golden model and wire-bit generator |
