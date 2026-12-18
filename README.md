# Digital IC Design 101 — Combinational Matrix-Product Accelerator

A small, self-contained **SystemVerilog** project that walks through the entire digital IC design workflow using one clean codebase:

**Simulation & Lint → FPGA Prototyping → Full-Chip ASIC Layout (GDSII)**

The chip takes two 1-bit matrices **directly on parallel input pins**, computes their element-wise (Hadamard) product with pure combinational logic, and drives the result **directly on parallel output pins**. There is no UART, clock, reset, FSM, or handshake. Every line of RTL is hand-written—no code generators, no black-box vendor IP—so you can read and understand the whole chip in an evening.

**English** | [繁體中文](README.zh-Hant.md)

> **Design change:** the previous UART-framed version has been removed. The `uart/` RTL folder and `tb_uart.sv` no longer exist. Old LibreLane runs under `asic/librelane/runs/` were produced from the UART design and are kept only as historical reference; their metrics do **not** describe the current combinational RTL.

---

## Table of Contents

1. [What This Design Does](#1-what-this-design-does)
2. [How the Repo Maps to a Real IC Flow](#2-how-the-repo-maps-to-a-real-ic-flow)
3. [Repository Layout](#3-repository-layout)
4. [Project at a Glance](#4-project-at-a-glance)
5. [Quick Start: Simulate in Five Minutes](#5-quick-start-simulate-in-five-minutes)
6. [Direct Parallel Interface](#6-direct-parallel-interface)
7. [Configurable Parameters](#7-configurable-parameters)
8. [Hardware Architecture](#8-hardware-architecture)
9. [FPGA Flow (Intel Quartus)](#9-fpga-flow-intel-quartus)
10. [ASIC Flow: RTL to GDSII with LibreLane](#10-asic-flow-rtl-to-gdsii-with-librelane)
11. [Reference Results](#11-reference-results)
12. [Troubleshooting](#12-troubleshooting)
13. [Suggested Reading Order](#13-suggested-reading-order)
14. [Documentation Index](#14-documentation-index)

---

## 1. What This Design Does

```text
Parallel A/B pins ──► chip_top ──► mpu_top ──► operator_and ──► chip_top ──► parallel C pins
                     (I/O pads)   (wiring)    (C = A & B)      (I/O pads)
```

1. Drive both operands onto `matrix_a_i` and `matrix_b_i`.
2. `operator_and` computes `C[r][c] = A[r][c] & B[r][c]` for every position.
3. Read `matrix_result_o`. No clock edge is required; the result follows the inputs after combinational propagation delay.

> **Why is multiplication an `&` (AND) gate?**  
> Each matrix element in this teaching design is **1 bit** (`0` or `1`). For 1-bit unsigned numbers, multiplication ($0 \times 0 = 0$, $0 \times 1 = 0$, $1 \times 1 = 1$) is mathematically identical to bitwise AND (`&`). We keep the term **Hadamard product** because the architecture scales directly if you later widen the datapath to 8-bit or 16-bit numbers.

The same core RTL feeds both the FPGA and ASIC toolchains.

---

## 2. How the Repo Maps to a Real IC Flow

| Stage | What happens here | Concepts you will learn | Where |
| --- | --- | --- | --- |
| **1. RTL Design** | Describe hardware behaviour in SystemVerilog | Parameterised packed 2-D arrays, `generate` loops, combinational logic, reusable operator modules | [`rtl/`](rtl/) (`mpu_top.sv` core, `chip_top.sv` full die) |
| **2. Verification** | Prove the RTL works before touching hardware | Self-checking testbenches, exhaustive input sweeps, Python golden model, pad-level wrapper tests | [`tb/`](tb/), [`scripts/gen_vectors.py`](scripts/gen_vectors.py) |
| **3. Static Lint** | Catch coding bugs without running a simulator | Verilator `--lint-only`, width matching, driver/latch checks | [`scripts/lint.sh`](scripts/lint.sh) |
| **4. FPGA Prototyping** | Test on a real programmable chip | Synthesis, board pin assignment, path-based timing constraints | [`fpga/quartus/`](fpga/quartus/) |
| **5. ASIC Implementation** | Turn RTL into silicon layout (GDSII) | Yosys synthesis, I/O pad ring, floorplan, placement, routing, RC extraction & STA, DRC/LVS | [`asic/librelane/`](asic/librelane/) |

---

## 3. Repository Layout

```text
.
├── rtl/                          # Synthesisable SystemVerilog hardware source
│   ├── mpu_top.sv                # Core top: parallel A/B in, parallel C out, no clock
│   ├── chip_top.sv               # ASIC full-chip top: 12 GPIO pads + 4 clamped supply pads
│   ├── operator/
│   │   ├── operator_and.sv       # Combinational 1-bit element-wise product (used by mpu_top)
│   │   └── operator_shift.sv     # Combinational 1-bit shift operator, 2-bit output (standalone)
│   └── pads/
│       └── sky130_pad_blackbox.sv# Synthesis-only black-box declarations for sky130A pad power pins
├── tb/                           # Self-checking simulation testbenches
│   ├── tb_operator_and.sv        # Tests 2x2 and 3x2 element-wise AND
│   ├── tb_operator_shift.sv      # Tests 2x2 and 3x2 element-wise shift
│   ├── tb_mpu_top.sv             # Exhaustive combinational sweep of 2x2 and 3x2 cores
│   ├── tb_chip_top.sv            # Pad-level exhaustive sweep of the 2x2 full-chip wrapper
│   └── pdk_io_stubs.sv           # Behavioural pad models for simulation/lint
├── fpga/quartus/                 # Intel Quartus project for Cyclone IV E FPGA
│   ├── mpu.qpf                   # Quartus project file
│   ├── mpu.qsf                   # Device, source list, and parallel-pin assignment template
│   └── mpu.sdc                   # No-clock SDC (optional path-delay example)
├── asic/librelane/               # LibreLane RTL-to-GDSII ASIC flow
│   ├── config.yaml               # Default Chip-flow config (DELAY 0 synthesis, full die)
│   ├── config.example.yaml       # Comparison Chip-flow config (AREA 0 synthesis)
│   ├── config.mpw.yaml           # Core-only MPW profile
│   ├── pad_cfg.tcl               # Custom pad-ring placement (R180 rotations + core supply bridges)
│   └── runs/                     # Legacy runs from the old UART design (historical only)
├── scripts/
│   ├── run_sim.sh                # Compiles and runs all 4 testbenches (Icarus or Verilator)
│   ├── lint.sh                   # Lints RTL and testbenches with Verilator
│   └── gen_vectors.py            # Python golden model: expected row-major result vectors
├── docs/
│   ├── protocol.md               # Direct parallel interface reference (English)
│   └── protocol.zh-Hant.md       # Traditional Chinese version of the interface reference
├── .gitattributes                # Enforces LF line endings on scripts and HDL sources
├── README.md                     # This file
└── README.zh-Hant.md             # Traditional Chinese version of this README
```

### Why are there two top-level modules (`mpu_top` vs `chip_top`)?

- **`mpu_top`** ([`rtl/mpu_top.sv`](rtl/mpu_top.sv)) is the **logic core**. Use it for FPGA synthesis or when integrating the accelerator inside a larger SoC.
- **`chip_top`** ([`rtl/chip_top.sv`](rtl/chip_top.sv)) wraps `mpu_top` in physical **sky130A I/O pads** for a standalone ASIC die. For the default 2 × 2 matrix it exposes 12 signal pins (4 A + 4 B + 4 C) and 4 supply pins (`vccd`, `vssd`, `vddio`, `vssio`).

---

## 4. Project at a Glance

| Item | Value |
| --- | --- |
| HDL Standard | SystemVerilog-2012 (`logic`, packed 2-D arrays, `generate`, parameterised modules) |
| Core Top / File | `mpu_top` / `rtl/mpu_top.sv` |
| Full-Chip Top / File | `chip_top` / `rtl/chip_top.sv` |
| Default Matrix Size | 2 × 2, 1-bit elements |
| Interface | Parallel `matrix_a_i`, `matrix_b_i` inputs; parallel `matrix_result_o` output |
| Clocking | None — combinational, zero-cycle latency |
| Simulation / Lint Tools | Icarus Verilog (preferred) or Verilator `--binary --timing`; Verilator `--lint-only` |
| FPGA Target | Intel Cyclone IV E `EP4CE6E22C8`, Quartus II 13.1+ / Quartus Prime Lite |
| ASIC PDK | sky130A (`sky130_fd_sc_hd` std cells, `sky130_ef_io` pads) |
| ASIC Flow | LibreLane 3.0.17, `meta.version: 2`, **Chip flow** (Classic/MPW configs also provided) |

---

## 5. Quick Start: Simulate in Five Minutes

You do **not** need an FPGA board or the ASIC tools to try this project.

### Step 1: Install a simulator

```bash
# Ubuntu / Debian / WSL
sudo apt-get update && sudo apt-get install -y iverilog verilator
```

> **Windows without WSL:** install [MSYS2](https://www.msys2.org/) and use `pacman -S mingw-w64-ucrt-x86_64-iverilog` or the MSYS2 Verilator package. WSL 2 is strongly recommended if you also plan to run the ASIC flow.

### Step 2: Run all 4 testbenches

From the repository root:

```bash
bash scripts/run_sim.sh
```

The script uses Icarus Verilog when available and otherwise falls back to Verilator (the fallback needs `make` and a C++ compiler). Every testbench is **self-checking**. Expected ending:

```text
[PASS ] tb_operator_and: ALL TESTS PASSED
[PASS ] tb_operator_shift: ALL TESTS PASSED
[PASS ] tb_mpu_top: ALL TESTS PASSED
[PASS ] tb_chip_top: ALL TESTS PASSED
All testbenches finished.
```

### Step 3: Lint and generate golden vectors

```bash
# Syntax, width, and driver checks (no C++ compiler needed)
bash scripts/lint.sh

# Expected results for any matrix dimensions
python3 scripts/gen_vectors.py --rows 2 --cols 2 --matrix-a 1011 --matrix-b 0111
```

Example output:

```text
Matrix A (2x2, row-major): 1011
  1  1
  0  1
Matrix B (2x2, row-major): 0111
  0  1
  1  1
Result C = A & B           : 0011
  0  1
  0  1
```

---

## 6. Direct Parallel Interface

| Port | Direction | Width | Meaning |
| --- | --- | --- | --- |
| `matrix_a_i` | input | `[ROWS-1:0][COLS-1:0]` | First 1-bit matrix operand |
| `matrix_b_i` | input | `[ROWS-1:0][COLS-1:0]` | Second 1-bit matrix operand |
| `matrix_result_o` | output | `[ROWS-1:0][COLS-1:0]` | `C[r][c] = A[r][c] & B[r][c]` |

There is no `clock_i`, `reset_ni`, `valid`, `ready`, `frame_busy_o`, or UART line. Row-major order walks row 0 left-to-right, then row 1, and so on. For 2 × 2: `[0][0]`, `[0][1]`, `[1][0]`, `[1][1]`.

```text
A = [ 1  0 ]      B = [ 0  1 ]      C = A & B = [ 0  0 ]
    [ 1  1 ]          [ 1  1 ]                  [ 1  1 ]

A = 4'b1011, B = 4'b0111  ->  C = 4'b0011
```

For complete details, read [`docs/protocol.md`](docs/protocol.md) ([繁體中文](docs/protocol.zh-Hant.md)).

---

## 7. Configurable Parameters

| Module | Parameter | Default | Description |
| --- | --- | --- | --- |
| `mpu_top` / `chip_top` | `ROWS`, `COLS` | `2`, `2` | Matrix dimensions |
| `operator_and` | `ROWS`, `COLS` | `2`, `2` | Matrix dimensions (1-bit elements) |
| `operator_shift` | `ROWS`, `COLS` | `2`, `2` | Matrix dimensions (1-bit inputs, 2-bit shifted results) |

To customise, edit the defaults in [`rtl/mpu_top.sv`](rtl/mpu_top.sv) and keep [`rtl/chip_top.sv`](rtl/chip_top.sv) in sync. For the ASIC flow, changing `ROWS`/`COLS` also requires adding/removing GPIO pad instances and updating `PAD_SOUTH` / `PAD_EAST` / `PAD_NORTH` in the LibreLane configs. There is no clock frequency or UART setting to keep in sync.

---

## 8. Hardware Architecture

| File | Module | Role |
| --- | --- | --- |
| [`rtl/chip_top.sv`](rtl/chip_top.sv) | `chip_top` | ASIC die top: 12 `gpiov2_pad_wrapped` signal pads (4 A, 4 B, 4 C) + 4 clamped supply pads; pad-ring rails stitched by abutment and bridged into the core PDN |
| [`rtl/mpu_top.sv`](rtl/mpu_top.sv) | `mpu_top` | Combinational top: wires the parallel matrix ports straight to `operator_and` |
| [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) | `operator_and` | Pure combinational `matrix_result_o = matrix_a_i & matrix_b_i` (zero clock latency) |
| [`rtl/operator/operator_shift.sv`](rtl/operator/operator_shift.sv) | `operator_shift` | Standalone combinational left-shift example (`{1'b0, a} << b`, not used by `mpu_top`) |

There is **no FSM and no state**: the result is a direct function of the current inputs. `mpu_top` contains no `always_ff`, no registers, and no sequential elements.

> **Widening Tip:** when moving from 1-bit elements to `N`-bit integers (`DATA_W > 1`), zero-extend or sign-extend both operands to `2 * DATA_W` bits before multiplying, otherwise Verilog truncates `8-bit * 8-bit` back down to 8 bits.

---

## 9. FPGA Flow (Intel Quartus)

FPGAs already provide physical I/O pins, so the Quartus project synthesises **`mpu_top`** directly (without `chip_top` or sky130 pad cells).

1. Open [`fpga/quartus/mpu.qpf`](fpga/quartus/mpu.qpf) in Quartus II 13.1+ or Quartus Prime Lite.
2. Edit [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) and uncomment/adjust the pin assignments for your board. The template maps twelve GPIOs to the 2 × 2 A/B/C matrix pins.
3. Run **Processing → Start Compilation**, then flash the `.sof` using **Tools → Programmer**.
4. Drive A/B with switches (or another FPGA) and observe the four result bits on LEDs. No serial terminal is involved.

[`fpga/quartus/mpu.sdc`](fpga/quartus/mpu.sdc) has no `create_clock`; it only contains commented `set_max_delay` / `set_min_delay` examples for path-based timing closure.

---

## 10. ASIC Flow: RTL to GDSII with LibreLane

**LibreLane** orchestrates Yosys (synthesis), OpenROAD (floorplan, pad ring, placement, routing, RCX, STA), Magic & KLayout (GDSII and DRC), and Netgen (LVS) from one YAML file.

The default [`asic/librelane/config.yaml`](asic/librelane/config.yaml) uses the **Chip flow** (`meta.flow: Chip`) to place a 16-pad sky130A ring (12 signal + 4 supply) around `mpu_top` and emit `chip_top.gds`.

- LibreLane docs: <https://librelane.readthedocs.io/en/latest/>
- Recommended resources: ~20 GB free disk, 8 GB RAM (16 GB recommended), 4+ CPU cores.

### 10.1 Build the GDSII

Inside the LibreLane `nix-shell`:

```bash
cd /mnt/d/GitHub/cw1997/digital-ic-design-101/asic/librelane

# Fast synthesis check
librelane --condensed -T Yosys.Synthesis --run-tag synth-demo config.yaml

# Full-chip RTL-to-GDSII
librelane --run-tag chip-demo config.yaml
```

Output: `runs/chip-demo/final/gds/chip_top.gds` and `runs/chip-demo/final/render/chip_top.png`.

### 10.2 What changed in the configs

| Setting | Old UART design | Current design |
| --- | --- | --- |
| `VERILOG_FILES` | included `rtl/uart/*.sv` | only `chip_top.sv`, `mpu_top.sv`, `operator_and.sv`, `operator_shift.sv` |
| `SYNTH_PARAMETERS` | `CLK_FREQ`, `BAUD_RATE`, UART format, `SOF_*` | only `ROWS` and `COLS` |
| `CLOCK_PORT` | `"clock_i"` | `null` (no clock) |
| `CLOCK_PERIOD` | 50 MHz clock period | 20 ns **combinational budget** |
| `PAD_SOUTH` | reset/clock/UART + supplies | A matrix + supplies |
| `PAD_EAST` / `PAD_NORTH` | UART/status pads | B matrix / C matrix pads |

The pad ring still uses the custom [`pad_cfg.tcl`](asic/librelane/pad_cfg.tcl) for sky130 `R180` rotations and the core-supply bridges from `u_pad_vccd` / `u_pad_vssd`.

### 10.3 Handy LibreLane CLI flags

| Flag | Purpose |
| --- | --- |
| `--run-tag <name>` | Save outputs under `runs/<name>/` |
| `--last-run` | Reuse the most recent run directory |
| `-T <step>` / `-F <step>` | Stop after / start from a step (e.g. `-T Yosys.Synthesis`) |
| `-c KEY=VALUE` | Override a config value from the CLI |
| `-j <n>` | Limit parallel threads |
| `--save-views-to <dir>` | Copy `final/` deliverables elsewhere |
| `-f <flow>` | Switch flow (`Classic`, `OpenInKLayout`, etc.) |
| `--condensed` | Suppress verbose subprocess logs |
| `--overwrite` | Allow reusing an existing run tag |

---

## 11. Reference Results

The existing `asic/librelane/runs/` directories were generated from the **old UART design**. They remain useful as examples of a completed LibreLane run (74 Chip-flow steps, GDSII, RCX, 9-corner STA, DRC/LVS reports), but their cell counts, pad counts, timing slack, and power numbers no longer match the current combinational RTL. Re-run `librelane --run-tag chip-demo config.yaml` to regenerate reference results for the new design.

---

## 12. Troubleshooting

| Symptom | Cause / Solution |
| --- | --- |
| `librelane: command not found` | You are outside the Nix shell. Run `nix-shell ~/librelane/shell.nix` first. |
| `bash: $'\r': command not found` | Windows CRLF line endings in scripts. Run `sed -i 's/\r$//' scripts/*.sh` (`.gitattributes` prevents this on fresh clones). |
| Verilator fallback says `make is not recognized` | The `--binary` flow needs `make` and a C++ compiler; install a build toolchain or use Icarus Verilog. |
| Verilator wrapper fails with `Can't locate Pod/Usage.pm` | Install the Perl `Pod::Usage` module (standard on most Linux/WSL Perl installs). |
| Quartus reports unused/unassigned pins | Check that `mpu.qsf` pin names match the packed ports, e.g. `matrix_a_i[0][0]`. |
| `[PAD-0002] ... touching, but connected to different nets` | Keep `PAD_CFG: "dir::pad_cfg.tcl"` for sky130 `R180` rotations. |
| `can't read "::env(DIE_AREA)"` in `OpenROAD.PadRing` | `pad_cfg.tcl` falls back to the floorplan die boundary; set `DIE_AREA`/`CORE_AREA` if you change the pad count. |
| Result does not change when inputs change | This design has no clock: sample after combinational settling; check that A/B are actually driven. |

---

## 13. Suggested Reading Order

1. [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) — parameterised ports, packed 2-D arrays, pure combinational logic.
2. [`rtl/mpu_top.sv`](rtl/mpu_top.sv) — the smallest possible top: passing parallel matrices through an operator.
3. [`rtl/chip_top.sv`](rtl/chip_top.sv) — wrapping the core in sky130A I/O pads and power domains for a full die.
4. [`tb/tb_mpu_top.sv`](tb/tb_mpu_top.sv) — exhaustive combinational verification without a clock.
5. [`tb/tb_chip_top.sv`](tb/tb_chip_top.sv) — pad-level verification with behavioural I/O stubs.

**Hands-on experiments:**
- Change `ROWS`/`COLS` to `4` and compare synthesis area in LibreLane (`--run-tag rows4`); remember to update the pad ring.
- Widen matrix elements from 1 bit to 4 or 8 bits (extend operands to `2 * DATA_W` before multiplying).
- Replace `operator_and` with a different combinational operator and re-run the testbenches.

---

## 14. Documentation Index

| Document | Content |
| --- | --- |
| [`README.zh-Hant.md`](README.zh-Hant.md) | Traditional Chinese version of this README |
| [`docs/protocol.md`](docs/protocol.md) | Direct parallel interface, row-major ordering, timing, pad pin map |
| [`docs/protocol.zh-Hant.md`](docs/protocol.zh-Hant.md) | Traditional Chinese version of the interface reference |
| [`asic/librelane/config.yaml`](asic/librelane/config.yaml) | Commented LibreLane Chip-flow configuration (`DELAY 0`) |
| [`asic/librelane/config.example.yaml`](asic/librelane/config.example.yaml) | Comparison Chip-flow configuration (`AREA 0`) |
| [`asic/librelane/config.mpw.yaml`](asic/librelane/config.mpw.yaml) | Core-only MPW profile |
| [`asic/librelane/pad_cfg.tcl`](asic/librelane/pad_cfg.tcl) | Pad-ring placement script with sky130 `R180` rotations and core-supply bridges |
| [`rtl/pads/sky130_pad_blackbox.sv`](rtl/pads/sky130_pad_blackbox.sv) | Synthesis-only pad pin declarations |
| [`tb/pdk_io_stubs.sv`](tb/pdk_io_stubs.sv) | Behavioural pad models for simulation & Verilator |
| [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) | Quartus project settings & parallel-pin template |
