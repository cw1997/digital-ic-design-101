# Direct-Interface Reference

This document defines the hardware interface of the Matrix Processing Unit (**MPU**) implemented in [`rtl/mpu_top.sv`](../rtl/mpu_top.sv) and hardened as an MPW core macro with the LibreLane Classic flow.

The design is **purely combinational**. There is no UART, clock, reset, frame header, FSM, handshake, or status flag. Operands are driven directly on parallel input ports and the result appears on a parallel output port.

[繁體中文](protocol.zh-Hant.md)

---

## 1. Interface (`mpu_top`)

| Port | Direction | Width | Meaning |
| --- | --- | --- | --- |
| `matrix_a_i` | input | `[ROWS-1:0][COLS-1:0]` | First 1-bit matrix operand, row-major |
| `matrix_b_i` | input | `[ROWS-1:0][COLS-1:0]` | Second 1-bit matrix operand, row-major |
| `matrix_result_o` | output | `[ROWS-1:0][COLS-1:0]` | Element-wise product `C[r][c] = A[r][c] & B[r][c]` |

Parameters:

| Parameter | Default | Meaning |
| --- | --- | --- |
| `ROWS` | `2` | Number of matrix rows |
| `COLS` | `2` | Number of matrix columns |

Every element is **one bit**. Because 1-bit unsigned multiplication is identical to AND, the Hadamard (element-wise) product is implemented by `operator_and`:

```systemverilog
assign matrix_result_o = matrix_a_i & matrix_b_i;
```

There is no latency: after A/B settle, C is valid after the propagation delay of the AND gates and output wiring.

---

## 2. Row-Major Bit Ordering

Packed 2-D ports map the first dimension to rows and the second to columns:

```text
        [0]       [1]
[0]   A[0][0]   A[0][1]
[1]   A[1][0]   A[1][1]
```

Flattened row-major order for the default 2 × 2 matrix is:

| Flat index | Matrix element |
| ---: | --- |
| 0 | `[0][0]` |
| 1 | `[0][1]` |
| 2 | `[1][0]` |
| 3 | `[1][1]` |

The Python golden model [`scripts/gen_vectors.py`](../scripts/gen_vectors.py) prints operands and results in exactly this order.

---

## 3. Worked Example (Default 2 × 2)

```text
A = [ 1  0 ]      B = [ 0  1 ]      C = A & B = [ 0  0 ]
    [ 1  1 ]          [ 1  1 ]                  [ 1  1 ]
```

Row-major vectors:

```text
A = 1 0 1 1
B = 0 1 1 1
C = 0 0 1 1
```

Drive `matrix_a_i = 4'b1011` and `matrix_b_i = 4'b0111`; `matrix_result_o` becomes `4'b0011` with no clock edge.

---

## 4. MPW Macro Boundary

The ASIC flow hardens `mpu_top` directly as a **core macro** (`meta.flow: Classic`). Its boundary pins are exactly the three ports in §1: `matrix_a_i`, `matrix_b_i` and `matrix_result_o`. There are no I/O pad instances, no seal ring and no external supply pins—the MPW shuttle supplies those around the macro and connects the standard-cell power rails.

| Macro pins | Direction | Default 2 × 2 count |
| --- | --- | --- |
| `matrix_a_i` | input | 4 |
| `matrix_b_i` | input | 4 |
| `matrix_result_o` | output | 4 |

Changing `ROWS`/`COLS` only requires editing the RTL defaults and `SYNTH_PARAMETERS` in [`asic/librelane/config.yaml`](../asic/librelane/config.yaml); no pad map needs updating.

---

## 5. Timing

There is no sequential element in the data path:

- **Latency:** 0 cycles; C follows A/B combinationally.
- **Clock:** none. `CLOCK_PORT` is `null` in the LibreLane config.
- **ASIC timing budget:** `CLOCK_PERIOD: 20.0` in the config is used only as a convenient combinational path budget (20 ns teaching target), not as a real clock period. `STA_CORNERS` is limited to `nom_tt_025C_1v80` for a fast full flow.
- **FPGA SDC:** [`fpga/quartus/mpu.sdc`](../fpga/quartus/mpu.sdc) contains no `create_clock`; optional `set_max_delay` examples are commented out.

---

## 6. Conformance Checklist

A **caller** is compatible with the MPU if it:

- [ ] Drives one 1-bit value per `matrix_a_i[r][c]` and `matrix_b_i[r][c]`.
- [ ] Uses row-major order when flattening/serialising matrices externally.
- [ ] Waits for combinational settling before sampling `matrix_result_o`.
- [ ] Does not expect a clock, reset, valid/ready, or status handshake.

A **device** is compatible with this interface if it:

- [ ] Produces `C[r][c] = A[r][c] & B[r][c]` for every element.
- [ ] Contains no sequential logic in the A/B → C path.
- [ ] Keeps the result stable while A/B are stable.

---

## 7. Related Files

| File | Description |
| --- | --- |
| [`../README.md`](../README.md) | Project overview, simulation, FPGA, and ASIC guides |
| [`../rtl/mpu_top.sv`](../rtl/mpu_top.sv) | Combinational top-level implementation |
| [`../rtl/operator/operator_and.sv`](../rtl/operator/operator_and.sv) | Pure combinational element-wise AND |
| [`../asic/librelane/config.yaml`](../asic/librelane/config.yaml) | MPW Classic-flow configuration |
| [`../scripts/gen_vectors.py`](../scripts/gen_vectors.py) | Python golden model |
