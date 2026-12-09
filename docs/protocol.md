# Protocol and Timing Reference

Wire-level contract between a host and the MPU (matrix processing unit)
implemented by `rtl/mpu_top.sv`.

This document is normative for the RTL in `rtl/`: everything a host needs in order
to talk to the device is specified here, and internal implementation details are
deliberately left out.

---

## 1. Scope

The MPU is a stateless, frame-oriented accelerator:

1. the host sends one start-of-frame byte, then the elements of matrix **A** and
   matrix **B**, in row-major order;
2. the device computes `C[r][c] = A[r][c] & B[r][c]` element by element and
   returns one start-of-frame byte followed by the elements of **C**, in the same
   row-major order.

There is no addressing, no command opcode, no CRC, no retry and no timeout. One
input frame produces exactly one output frame; the device is ready for the next
input frame as soon as the previous output frame has been handed to the
transmitter.

Because the teaching datapath is 1 bit wide, the element-wise (Hadamard) product
degenerates to a bitwise AND. The frame format and the handshakes are
width-agnostic; see [section 12](#12-parameters-and-constraints).

---

## 2. Layer model

| Layer | Unit | Defined by |
| --- | --- | --- |
| Transaction | one input frame + one output frame | this document, §3–§5 |
| Character | one UART byte (`UART_DATA_BITS` bits, optional parity, 1–2 stop bits) | this document, §6 |
| Bit | start / data LSB-first / parity / stop, 16× oversampling | `rtl/uart/uart_baud.sv`, `uart_rx.sv`, `uart_tx.sv` |

A matrix element always occupies the **whole** data field of one character; it is
never packed or split across characters, so the frame length is fixed and does
not depend on the element values.

---

## 3. Host-to-device frame

Length: `1 + 2 · ROWS · COLS` characters.

```text
 offset   0            1 .. E                        E+1 .. 2E
        +------+---------------------------+---------------------------+
        | A5   | A[0][0] ... A[R-1][C-1]   | B[0][0] ... B[R-1][C-1]   |
        |SOF_IN|        row-major          |        row-major          |
        +------+---------------------------+---------------------------+
```

| Offset | Content | Notes |
| --- | --- | --- |
| `0` | `SOF_IN` (default `0xA5`) | Header; only the low `UART_DATA_BITS` bits are compared |
| `1 … E` | Matrix A | `E = ROWS · COLS`, row-major: `A[0][0] … A[0][C-1], A[1][0] …` |
| `E+1 … 2E` | Matrix B | Same order as A |

Bytes received before `SOF_IN` are discarded by the frame FSM; there is no
pre-header requirement (line idle, preamble bytes, or a partially sent earlier
frame are all harmless).

## 4. Device-to-host frame

Length: `1 + ROWS · COLS` characters.

```text
 offset   0            1 .. E
        +------+---------------------------+
        | 5A   | C[0][0] ... C[R-1][C-1]   |
        |SOF_OUT|        row-major         |
        +------+---------------------------+
```

| Offset | Content | Notes |
| --- | --- | --- |
| `0` | `SOF_OUT` (default `0x5A`) | Header |
| `1 … E` | Matrix C | Row-major, same order as the operands |

## 5. Element encoding

An element is a single bit carried in **bit 0** of one character:

| Field | Value on reception | Value on transmission |
| --- | --- | --- |
| `bit 0` | matrix element (`0` or `1`) | result element |
| `bit 1 … UART_DATA_BITS-1` | ignored (may be anything) | driven to `0` |

Consequences:

- A host may send a full ASCII/hex character stream and simply use the LSB, but
  the least error-prone form is to send `0x00` and `0x01` only.
- The reply bytes are always `0x00` or `0x01`, so `(reply[i] & 0x01)` is the
  element even if the receiver configures 7 data bits.
- The frame is fixed-length in characters regardless of data, which makes
  streaming from a script trivial: write `1 + 2E` bytes, read `1 + E` bytes.

---

## 6. UART character format

```text
 idle(1) | start(0) | D0 | D1 | ... | D(n-1) | [parity] | stop(1) [, stop(1)]
```

- Data bits are transmitted **LSB first**.
- `PARITY = 0` no parity bit; `1` odd; `2` even.
- `STOP_BITS` is 1 or 2; the line returns to idle (high) after the last stop bit.
- `serial_rx_i` and `serial_tx_o` are independent wires, so the link is
  physically full-duplex. The protocol is not: the device handles one frame at a
  time, and while it is computing or replying the receiver is back-pressured
  (see §7), so characters arriving in that window are lost. A host must read the
  complete reply before sending the next frame.

Parity definitions used by both `uart_rx` and `uart_tx`:

| Mode | Transmitted parity bit | Receiver check |
| --- | --- | --- |
| `1` (odd) | `~(D0 ^ … ^ Dn)` | `parity == ~(^data)` |
| `2` (even) | `D0 ^ … ^ Dn` | `parity == ^data` |

### 6.1 Baud generation

`uart_baud` divides the input clock down to a 16× oversampling tick:

```text
DIVISOR      = BAUD_RATE × OVERSAMPLE          (OVERSAMPLE = 16)
CYCLES       = round(CLK_FREQ / DIVISOR)       (integer division, rounded)
baud_tick    = one clock-wide pulse every CYCLES cycles
```

The receiver and the transmitter instantiate the same divider with the same
parameters, so both ends of the link use one bit period derived from one
rounding operation. Rounding error is bounded by `0.5 / CYCLES`; keep it below
2 % (the usual UART limit is 2–3 % per end):

| `CLK_FREQ` | `BAUD_RATE` | `CYCLES` | Effective baud | Error |
| --- | --- | --- | --- | --- |
| 50 MHz | 115200 | 27 | 115740.7 | +0.47 % |
| 50 MHz | 921600 | 3 | 1041666.7 | +13.0 % (out of spec) |
| 20 MHz | 625000 | 2 | 625000.0 | 0 % |
| 20 MHz | 312500 | 4 | 312500.0 | 0 % |

The 921600 row is deliberately out of spec: at 50 MHz there are only three
clock cycles per oversample tick, which is not enough resolution. Raise
`CLK_FREQ`, lower `BAUD_RATE`, or increase `OVERSAMPLE` before using that
combination (see [section 12](#12-parameters-and-constraints)).

### 6.2 Receiver sampling

1. `serial_data_i` passes through a two-stage synchroniser before any edge is
   used, so metastability cannot reach the FSM.
2. A high-to-low transition of the synchronised line starts the frame
   (`S_IDLE → S_START`).
3. The start bit is confirmed by sampling at oversample tick
   `OVERSAMPLE/2 - 1` (= 7): a false start (glitch) returns to `S_IDLE`.
4. Every following field (data, parity, stop) is sampled exactly `OVERSAMPLE`
   ticks later, i.e. at the centre of that field. Sampling therefore walks
   forward by one bit period per field and never re-synchronises to a data edge.
5. A low stop bit sets `framing_error_o`; a parity mismatch sets
   `parity_error_o`. Both are reported with the byte and do not prevent it from
   being delivered.

---

## 7. Handshake contract

Every module in the datapath uses the same valid/ready rule: a transfer happens
on a clock edge where valid and ready are both high, and the producer must hold
valid (and its payload stable) until that edge occurs. The matrix operator has no
handshake at all — see the third row.

| Signal group | Producer | Rule |
| --- | --- | --- |
| `data_valid_o` / `received_data_o` ← `data_ready_i` | `uart_rx` | `data_valid_o` stays high and `received_data_o` stays stable until `data_ready_i` is sampled high; the byte is then retired and `data_valid_o` drops. No byte is ever lost. |
| `data_valid_i` / `transmit_data_i` → `data_ready_o` | `uart_tx` | `data_valid_i` must stay high with a stable `transmit_data_i` until a clock edge with `data_ready_o = 1`; that edge consumes the byte. `data_ready_o` is `1` only in `S_IDLE` (no frame in progress). |
| `matrix_a_i` / `matrix_b_i` → `matrix_result_o` | `operator_and` | Combinational: no valid, no ready, no clock, no latency. The operands are held in `mpu_top` registers, so the result stays stable while it is serialised. |

`mpu_top` asserts `data_ready_i` of the receiver only in `S_WAIT_SOF`,
`S_LOAD_A` and `S_LOAD_B`; while it is replying the receiver is back-pressured,
which is what keeps a single frame atomic. The transmitter's `data_valid_i` is a
level (not a pulse) and is cleared only after the last result byte has been
accepted. The operator is pure combinational logic on registered operands, so
there is nothing to wait for between "last operand stored" and "first result
byte available".

---

## 8. Frame state machine

```text
S_WAIT_SOF ─(SOF_IN)─► S_LOAD_A ─(E bytes)─► S_LOAD_B ─(E bytes)─┐
                                                                  │
S_WAIT_SOF ◄─(reply done)─ S_SEND_DATA ◄─(TX ready)─ S_SEND_SOF ◄─┘
```

The upper row is the receive half of the frame, the lower row (read right to
left) is the reply half. There is no compute state: the operator is
combinational, so the result is already valid in the clock cycle after the last
`B` byte has been stored.

| State | Action | Exit condition |
| --- | --- | --- |
| `S_WAIT_SOF` | RX ready; compare byte with `SOF_IN` | byte equals `SOF_IN` → `S_LOAD_A` |
| `S_LOAD_A` | store `received_byte[0]` at `elem_idx` | `E` bytes stored → `S_LOAD_B` |
| `S_LOAD_B` | store `received_byte[0]` at `elem_idx` | `E` bytes stored → `S_SEND_SOF` |
| `S_SEND_SOF` | present `SOF_OUT` to `uart_tx` | TX ready → `S_SEND_DATA` |
| `S_SEND_DATA` | present `C[0] … C[E-1]` in order | last byte accepted → `S_WAIT_SOF` |

The FSM is declared with `typedef enum logic [2:0]`, so these five encodings
(`0…4`) are what the simulator runs and what Yosys synthesises. Encodings `5…7`
are unused; the `default` branch folds them back into `S_WAIT_SOF`.

Latency, from the moment the last `B` byte is accepted by the receiver to the
moment the first `SOF_OUT` byte is handed to the transmitter: one clock cycle
(the cycle in which `S_SEND_SOF` runs). On the wire, the reply additionally
takes one full character time per byte.

---

## 9. Status and error signals

| Signal | Behaviour | Host-visible meaning |
| --- | --- | --- |
| `frame_busy_o` | High while the FSM is outside `S_WAIT_SOF` | A frame is being received, computed or sent; do not start a new frame |
| `frame_done_o` | One-cycle pulse when the last reply byte has been accepted by `uart_tx` | Reply handover complete; that last character is still being shifted out, so the line is idle only after one further character time (`uart_tx_busy_o` falling) |
| `uart_rx_error_o` | Set by a framing or parity error, **latched**, cleared only by reset | At least one character since reset was malformed |
| `uart_tx_busy_o` | Mirror of `uart_tx.transmitter_busy_o` | Transmitter is shifting a character |

Error policy: the flags are diagnostic only. A malformed character is still
consumed as data, the frame is not aborted, and no automatic resynchronisation
is attempted. A host that sees `uart_rx_error_o` should assert `reset_ni` and
re-send the frame.

`frame_done_o` marks the **handover** to the transmitter, not the end of the
reply on the wire. A host that needs to know when the line is idle again should
wait for `uart_tx_busy_o` to fall, or simply wait one character time after
`frame_done_o`.

---

## 10. Worked example (default 2 × 2)

```text
A = [ 1 0 ]        B = [ 0 1 ]        C = A & B = [ 0 0 ]
    [ 1 1 ]            [ 1 1 ]                  [ 1 1 ]
```

Row-major flattening: `A = 1 0 1 1`, `B = 0 1 1 1`, `C = 0 0 1 1`.

```text
host -> device : A5 01 00 01 01  00 01 01 01          (9 characters)
device -> host : 5A 00 00 01 01                        (5 characters)
```

At 115200 8N1 (10 bits per character, 86.806 µs):

| Phase | Characters | Duration |
| --- | --- | --- |
| Input frame | 9 | 781.3 µs |
| Computation | — | 0 cycles (combinational operator) |
| Output frame | 5 | 434.0 µs |
| End-to-end | 14 | ≈ 1.22 ms |

---

## 11. Host integration

Any terminal or library that can send raw bytes at the configured line format
works; the device never sends anything unsolicited, so the host can use a plain
write-then-read pattern.

```python
import serial

ROWS, COLS = 2, 2
ser = serial.Serial("/dev/ttyUSB0", 115200, timeout=1.0)

a = [1, 0, 1, 1]
b = [0, 1, 1, 1]
ser.write(bytes([0xA5] + a + b))          # SOF_IN + A + B
reply = ser.read(1 + ROWS * COLS)         # SOF_OUT + C
assert reply[0] == 0x5A
c = [byte & 1 for byte in reply[1:]]
```

Notes:

- Flush the host transmit buffer before reading; some USB bridges batch bytes.
- Read exactly `1 + ROWS·COLS` bytes; a short read means the reply is still
  being shifted out or the baud rate is wrong.
- Reset the device after changing parameters; `SOF_IN`/`SOF_OUT` are compared
  using the low `UART_DATA_BITS` bits, so `0xA5`/`0x5A` are `0x25`/`0x5A` at 7
  data bits — either keep 8 data bits, or pass `SOF_IN=0x25`.
- The golden model in `scripts/gen_vectors.py` prints the exact byte sequence
  (hex and UART line levels) for any parameter set, which is the fastest way to
  confirm a host driver.

---

## 12. Parameters and constraints

| Parameter | Default | Valid range | Effect on the protocol |
| --- | --- | --- | --- |
| `ROWS`, `COLS` | 2, 2 | ≥ 1 | Frame lengths `1+2E` / `1+E`, `E = ROWS·COLS` |
| `CLK_FREQ` | 50 MHz | must give `CYCLES ≥ 2` for the chosen baud | Bit period; see §6.1 |
| `BAUD_RATE` | 115200 | line-rate limit | Bit period, character time |
| `UART_DATA_BITS` | 8 | 5 … 9 | Character length; masks `SOF_IN`/`SOF_OUT` |
| `UART_PARITY` | 0 | 0 / 1 / 2 | Adds one bit per character |
| `UART_STOP_BITS` | 1 | 1 / 2 | Adds one bit per character; `2` is checked as two fields |
| `SOF_IN`, `SOF_OUT` | `0xA5`, `0x5A` | any 8-bit value | Frame delimiters; must differ from every possible element payload if `UART_DATA_BITS` is small |

Character time (seconds): `(1 + UART_DATA_BITS + (UART_PARITY != 0) + UART_STOP_BITS) / BAUD_RATE`.

Frame time (seconds): `(1 + 2E) · char_time` in, `(1 + E) · char_time` out, plus
a one-clock reply-start latency (the operator itself adds none).

Because elements are single bits inside a full character, throughput is far
below the UART line rate: the payload is `E` information bits per `8·E` line
bits at 8N1, so widening the datapath is the first thing worth changing when
throughput matters more than readability.

---

## 13. Conformance checklist

A host implementation is compatible if it:

- [ ] sends exactly `1 + 2·ROWS·COLS` characters per frame, `SOF_IN` first;
- [ ] orders elements row by row (first row left to right, then the next row);
- [ ] places each element in bit 0 and does not rely on bits 1+ being read;
- [ ] matches `BAUD_RATE`, `UART_DATA_BITS`, `UART_PARITY` and `UART_STOP_BITS`;
- [ ] reads `1 + ROWS·COLS` characters and checks the header against `SOF_OUT`;
- [ ] does not start a new frame while `frame_busy_o` is high (software that
      waits for the full reply satisfies this automatically).

A device implementation is compatible if it:

- [ ] treats every character's bit 0 as one element and stores exactly `E` of
      them per operand before computing;
- [ ] never drops an accepted byte (the operator is combinational, so it adds no
      valid/latency stage);
- [ ] reports framing/parity errors without changing the byte stream;
- [ ] emits `SOF_OUT` before any result byte and exactly `E` result bytes after
      it.

---

## 14. Related documents

| Document | Content |
| --- | --- |
| [`protocol.zh-Hant.md`](protocol.zh-Hant.md) | Traditional Chinese translation of this reference |
| [`../README.md#6-communication-protocol`](../README.md#6-communication-protocol) | Summary tables and quick-start examples |
| `rtl/mpu_top.sv` | Reference implementation of the frame FSM |
| `scripts/gen_vectors.py` | Golden model for any parameter set |
