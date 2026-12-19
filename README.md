# Digital IC Design 101 — Combinational Matrix-Product Accelerator

A small, self-contained **SystemVerilog** project that walks through the digital IC design workflow using one clean codebase:

**Simulation & Lint → FPGA Prototyping → MPW ASIC Macro (GDSII)**

The design takes two 1-bit matrices **directly on parallel input pins**, computes their element-wise (Hadamard) product with pure combinational logic, and drives the result **directly on parallel output pins**. There is no UART, clock, reset, FSM, or handshake. Every line of RTL is hand-written—no code generators, no black-box vendor IP—so you can read and understand the whole design in an evening.

The ASIC target is an **MPW (multi-project wafer) core macro**: LibreLane hardens `mpu_top` with the Classic flow, and the shuttle integrates it into its own pad ring, seal ring and supply network. This repository therefore has no chip-top pad wrapper and no peripheral supply pads.

**English** | [繁體中文](README.zh-Hant.md)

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
Parallel A/B pins ──► mpu_top ──► operator_and ──► parallel C pins
                      (wiring)    (C = A & B)
```

1. Drive both operands onto `matrix_a_i` and `matrix_b_i`.
2. `operator_and` computes `C[r][c] = A[r][c] & B[r][c]` for every position.
3. Read `matrix_result_o`. No clock edge is required; the result follows the inputs after combinational propagation delay.

> **Why is multiplication an `&` (AND) gate?**  
> Each matrix element in this teaching design is **1 bit** (`0` or `1`). For 1-bit unsigned numbers, multiplication ($0 \times 0 = 0$, $0 \times 1 = 0$, $1 \times 1 = 1$) is mathematically identical to bitwise AND (`&`). We keep the term **Hadamard product** because the architecture scales to wider elements.

The same core RTL feeds both the FPGA and ASIC toolchains.

---

## 2. How the Repo Maps to a Real IC Flow

| Stage | What happens here | Concepts you will learn | Where |
| --- | --- | --- | --- |
| **1. RTL Design** | Describe hardware behaviour in SystemVerilog | Parameterised packed 2-D arrays, pure combinational logic, reusable operator modules | [`rtl/`](rtl/) (`mpu_top.sv` core) |
| **2. Verification** | Prove the RTL works before touching hardware | Self-checking testbenches, exhaustive input sweeps, Python golden model | [`tb/`](tb/), [`scripts/gen_vectors.py`](scripts/gen_vectors.py) |
| **3. Static Lint** | Catch coding bugs without running a simulator | Verilator `--lint-only`, width matching, multi-driver checks | [`scripts/lint.sh`](scripts/lint.sh) |
| **4. FPGA Prototyping** | Test on a real programmable chip | Synthesis, board pin assignment, path-based timing constraints | [`fpga/quartus/`](fpga/quartus/) |
| **5. ASIC Implementation** | Turn RTL into an MPW-ready macro (GDSII) | Yosys synthesis, relative floorplan, PDN, placement, routing, RC extraction & STA, DRC/LVS | [`asic/librelane/`](asic/librelane/) |

---

## 3. Repository Layout

```text
.
├── rtl/                          # Synthesisable SystemVerilog hardware source
│   ├── mpu_top.sv                # MPW core top: parallel A/B in, parallel C out, no clock
│   └── operator/
│       ├── operator_and.sv       # Combinational 1-bit element-wise product (used by mpu_top)
│       └── operator_shift.sv     # Combinational shift example (standalone, used by its TB)
├── tb/                           # Self-checking simulation testbenches
│   ├── tb_operator_and.sv        # Tests 2x2 and 3x2 element-wise AND
│   ├── tb_operator_shift.sv      # Tests 2x2 and 3x2 element-wise shift
│   └── tb_mpu_top.sv             # Clockless exhaustive sweep of 2x2 and 3x2 cores
├── fpga/quartus/                 # Intel Quartus project for Cyclone IV E FPGA
│   ├── mpu.qpf                   # Quartus project file
│   ├── mpu.qsf                   # Device, source list, parallel-pin assignment template
│   └── mpu.sdc                   # No-clock SDC (commented path-delay example)
├── asic/librelane/               # LibreLane RTL-to-GDSII MPW macro flow
│   ├── config.yaml               # Single Classic-flow config (2x2, one timing corner)
│   ├── config.example.yaml       # 8x8 experiment config (larger floorplan)
│   └── runs/                     # Generated run directories (git-ignored)
├── scripts/
│   ├── run_sim.sh                # Compiles and runs all 3 testbenches (Icarus or Verilator)
│   ├── lint.sh                   # Lints RTL and testbenches with Verilator
│   └── gen_vectors.py            # Python golden model: expected row-major result vectors
├── docs/
│   ├── protocol.md               # Direct parallel interface reference (English)
│   └── protocol.zh-Hant.md       # Traditional Chinese version of the interface reference
├── .gitattributes                # Enforces LF line endings on scripts and HDL sources
├── README.md                     # This file
└── README.zh-Hant.md             # Traditional Chinese version of this README
```

### Why does the ASIC flow have no pad ring?

An MPW shuttle provides its own I/O pad cells, seal ring and power wiring around each user tile. Hardening a pad ring here would duplicate that infrastructure and add external supply pins (`vccd`/`vssd`/`vddio`/`vssio`) that the shuttle must not see. `mpu_top` is therefore hardened as a **core macro** with ordinary standard-cell power rails only, and its parallel ports become the macro's boundary pins.

---

## 4. Project at a Glance

| Item | Value |
| --- | --- |
| HDL Standard | SystemVerilog-2012 (`logic`, packed 2-D arrays, `generate`, parameterised modules) |
| Top / File | `mpu_top` / [`rtl/mpu_top.sv`](rtl/mpu_top.sv) |
| Default Matrix Size | 2 × 2, 1-bit elements |
| Interface | Parallel `matrix_a_i`, `matrix_b_i` inputs; parallel `matrix_result_o` output |
| Clocking | None — combinational, zero-cycle latency |
| Simulation / Lint Tools | Icarus Verilog (preferred) or Verilator `--binary --timing`; Verilator `--lint-only` |
| FPGA Target | Intel Cyclone IV E `EP4CE6E22C8`, Quartus II 13.1+ / Quartus Prime Lite |
| ASIC PDK | sky130A (`sky130_fd_sc_hd` standard cells); no `sky130_fd_io` pads |
| ASIC Flow | LibreLane 3.0.17, `meta.version: 2`, **Classic** (core macro, MPW), one timing corner |

---

## 5. Quick Start: Simulate in Five Minutes

You do **not** need an FPGA board or the ASIC tools to try this project.

### Step 1: Install a simulator

```bash
# Ubuntu / Debian / WSL
sudo apt-get update && sudo apt-get install -y iverilog verilator
```

> **Windows without WSL:** install [MSYS2](https://www.msys2.org/) and use `pacman -S mingw-w64-ucrt-x86_64-iverilog` or the MSYS2 Verilator package. WSL 2 is strongly recommended if you also plan to run the ASIC flow.

### Step 2: Run all 3 testbenches

From the repository root:

```bash
bash scripts/run_sim.sh
```

The script uses Icarus Verilog when available and otherwise falls back to Verilator (the fallback needs `make` and a C++ compiler). Every testbench is **self-checking**. Expected ending:

```text
[PASS ] tb_operator_and: ALL TESTS PASSED
[PASS ] tb_operator_shift: ALL TESTS PASSED
[PASS ] tb_mpu_top: ALL TESTS PASSED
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
| `mpu_top` | `ROWS`, `COLS` | `2`, `2` | Matrix dimensions |
| `operator_and` | `ROWS`, `COLS` | `2`, `2` | Matrix dimensions (1-bit elements) |
| `operator_shift` | `ROWS`, `COLS` | `2`, `2` | Matrix dimensions (1-bit inputs, 2-bit shifted results) |

To customise, edit the defaults in [`rtl/mpu_top.sv`](rtl/mpu_top.sv) and mirror them in `SYNTH_PARAMETERS` in [`asic/librelane/config.yaml`](asic/librelane/config.yaml). For the FPGA flow, update the pin map in `mpu.qsf`. There is no clock frequency or UART setting to keep in sync.

---

## 8. Hardware Architecture

| File | Module | Role |
| --- | --- | --- |
| [`rtl/mpu_top.sv`](rtl/mpu_top.sv) | `mpu_top` | Core top: wires the parallel matrix ports straight to `operator_and`; hardened as the MPW macro |
| [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) | `operator_and` | Pure combinational `matrix_result_o = matrix_a_i & matrix_b_i` (zero clock latency) |
| [`rtl/operator/operator_shift.sv`](rtl/operator/operator_shift.sv) | `operator_shift` | Standalone combinational left-shift example (`{1'b0, a} << b`, not used by `mpu_top`) |

There is **no FSM and no state**: the result is a direct function of the current inputs. `mpu_top` contains no `always_ff`, no registers, and no sequential elements.

> **Widening Tip:** when moving from 1-bit elements to `N`-bit integers (`DATA_W > 1`), zero-extend or sign-extend both operands to `2 * DATA_W` bits before multiplying, otherwise Verilog truncates `8-bit * 8-bit` back down to 8 bits.

---

## 9. FPGA Flow (Intel Quartus)

FPGAs already provide physical I/O pins, so the Quartus project synthesises **`mpu_top`** directly.

1. Open [`fpga/quartus/mpu.qpf`](fpga/quartus/mpu.qpf) in Quartus II 13.1+ or Quartus Prime Lite.
2. Edit [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) and uncomment/adjust the pin assignments for your board. The template maps twelve GPIOs to the 2 × 2 A/B/C matrix pins.
3. Run **Processing → Start Compilation**, then flash the `.sof` using **Tools → Programmer**.
4. Drive A/B with switches (or another FPGA) and observe the four result bits on LEDs. No serial terminal is involved.

[`fpga/quartus/mpu.sdc`](fpga/quartus/mpu.sdc) has no `create_clock`; it only contains commented `set_max_delay` / `set_min_delay` examples for path-based timing closure.

---

## 10. ASIC Flow: RTL to GDSII with LibreLane

**LibreLane** orchestrates Yosys (synthesis), OpenROAD (floorplan, placement, routing, RCX, STA), Magic & KLayout (GDSII and DRC), and Netgen (LVS) from one YAML file.

[`asic/librelane/config.yaml`](asic/librelane/config.yaml) uses the **Classic** flow (`meta.flow: Classic`) to produce the MPW core macro `mpu_top.gds`. There is no pad ring, no `sky130_fd_io` library and no external supply pad—only the standard-cell power rails that the shuttle will connect.

- LibreLane docs: <https://librelane.readthedocs.io/en/latest/>
- Recommended resources: ~10 GB free disk, 8 GB RAM, 4+ CPU cores.

### 10.1 Build the GDSII

Inside the LibreLane `nix-shell`:

```bash
cd /mnt/d/GitHub/cw1997/digital-ic-design-101/asic/librelane

# Fast synthesis check
librelane --condensed -T Yosys.Synthesis --run-tag mpw-synth config.yaml

# Full RTL-to-GDSII macro with signoff checks
librelane --condensed --run-tag mpw config.yaml

# 8x8 matrix experiment (scaled floorplan + diode-only antenna repair)
librelane --condensed --run-tag dim_8 ./config.example.yaml
```

Output: `runs/mpw/final/gds/mpu_top.gds`, `runs/mpw/final/lef/mpu_top.lef` and `runs/mpw/final/nl/mpu_top.nl.v`. Use `--overwrite` when reusing an existing run tag.

### 10.2 Speed policy and config settings

The full Classic flow and its signoff checks (PDN, Magic DRC, KLayout DRC, XOR, LVS, setup/hold) are kept. Runtime is reduced by removing work, not by skipping verification:

| Setting | Value | Effect |
| --- | --- | --- |
| `meta.flow` | `Classic` | Core macro only: no `OpenROAD.PadRing` or pad-library loading |
| `DESIGN_NAME` | `mpu_top` | Four-input/four-output AND array; no pad wrapper |
| `VERILOG_FILES` | `mpu_top.sv`, `operator_and.sv` | Only the sources reachable from the macro |
| `STA_CORNERS` | `nom_tt_025C_1v80` | One timing corner instead of nine for PNR/RCX/STA |
| `SYNTH_STRATEGY` | `AREA 0` | Fastest ABC mapping preset |
| `SYNTH_PARAMETERS` | `ROWS=2`, `COLS=2` | Four AND cells, no timing repair pressure |
| `CLOCK_PORT` | `null` | No clock tree synthesis |
| `FP_SIZING` | `absolute`, 100 × 100 µm die / 60 × 60 µm core | Fixed small MPW slot: a 2 × 2 core at relative sizing is too narrow for the PDK's PDN straps |
| `PDN_MULTILAYER` | `false` | Single-layer core rails; the shuttle builds the upper-level grid |
| `RUN_LINTER` / `RUN_EQY` / `RUN_IRDROP_REPORT` | `false` | Already covered outside the flow or not meaningful for a core macro |
| `YOSYS_LOG_LEVEL` | `WARNING` | Less log I/O |

A CLI override can be used for one-off experiments, e.g. `-c STA_CORNERS='["nom_ss_100C_1v60"]'`.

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

A full verified run is saved in [`runs/mpw-verify/`](asic/librelane/runs/mpw-verify/). It completed the 71-step Classic flow in **34 s** on WSL2 (32 threads), `Flow complete.`, with GDSII, LEF, netlist, RCX, STA and DRC/LVS views under `final/`.

| Metric | Value |
| --- | --- |
| Die / core area | 100 × 100 µm / 3389.5 µm² |
| Standard cells | 62 (4 AND cells, 12 repair buffers, 46 taps); 880 fill cells; 0 pad cells |
| Setup / hold slack | +10.81 ns / +8.54 ns; 0 setup and 0 hold violations |
| Max slew / cap violations | 0 / 0 |
| Magic DRC, KLayout DRC, illegal overlap, LVS | all clear |
| Total power | ≈ 3.54 µW |

Older directories under `asic/librelane/runs/` were produced by earlier versions of the project (full-chip pad ring or UART) and are **not** representative of this MPW-only configuration.

---

## 12. Troubleshooting

| Symptom | Cause / Solution |
| --- | --- |
| `librelane: command not found` | You are outside the Nix shell. Run `nix-shell ~/librelane/shell.nix` first. |
| `bash: $'\r': command not found` | Windows CRLF line endings in scripts. Run `sed -i 's/\r$//' scripts/*.sh` (`.gitattributes` prevents this on fresh clones). |
| Verilator fallback says `make is not recognized` | The `--binary` flow needs `make` and a C++ compiler; install a build toolchain or use Icarus Verilog. |
| Verilator wrapper fails with `Can't locate Pod/Usage.pm` | Install the Perl `Pod::Usage` module (standard on most Linux/WSL Perl installs). |
| Quartus reports unused/unassigned pins | Check that `mpu.qsf` pin names match the packed ports, e.g. `matrix_a_i[0][0]`. |
| Result does not change when inputs change | This design has no clock: sample after combinational settling; check that A/B are actually driven. |
| Signoff reports a violation | Unlike the old teaching profiles, the MPW config keeps the signoff checks strict; investigate the report under `runs/mpw/` instead of disabling the checker. |
| `[PPL-0024] Number of IO pins (...) exceeds maximum number of available positions (...)` | The die perimeter is too small for the parallel ports (relative sizing does not account for pins). Use absolute sizing: `config.example.yaml` uses 100 × 100 µm die / 60 × 60 µm core for 8×8 (192 pins); 16×16 (768 pins) needs a 300 × 300 µm die / 240 × 240 µm core; 32×32 (3072 pins) uses 1000 × 1000 µm / 800 × 800 µm. A die perimeter of about 1.36 µm per pin is required. |
| `[GPL-0301] Utilization ... exceeds 100%` | The fixed 100 × 100 µm die / 60 × 60 µm core in `config.yaml` is sized for 2×2. For bigger matrices, scale `DIE_AREA` / `CORE_AREA` together with `SYNTH_PARAMETERS`; see the `[PPL-0024]` row for tested floorplans. |
| `[GRT-0183] heap underflow during 3D maze routing` in antenna repair | On the dense 32×32 netlist, jumper-based antenna repair can crash. `config.example.yaml` already sets `GRT_ANTENNA_REPAIR_DIODE_ONLY: true` (and the DRT equivalent); antenna signoff is still clean. |

---

## 13. Suggested Reading Order

1. [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) — parameterised ports, packed 2-D arrays, pure combinational logic.
2. [`rtl/mpu_top.sv`](rtl/mpu_top.sv) — the smallest possible top: passing parallel matrices through an operator.
3. [`tb/tb_mpu_top.sv`](tb/tb_mpu_top.sv) — exhaustive combinational verification without a clock.
4. [`asic/librelane/config.yaml`](asic/librelane/config.yaml) — the whole MPW Classic flow in one short file.

**Hands-on experiments:**
- Change `ROWS`/`COLS` to `4` in the RTL and `SYNTH_PARAMETERS`, then compare synthesis area (`--run-tag rows4`).
- Widen matrix elements from 1 bit to 4 or 8 bits (extend operands to `2 * DATA_W` before multiplying).
- Replace `operator_and` with a different combinational operator and re-run the testbenches.

---

## 14. Documentation Index

| Document | Content |
| --- | --- |
| [`README.zh-Hant.md`](README.zh-Hant.md) | Traditional Chinese version of this README |
| [`docs/protocol.md`](docs/protocol.md) | Direct parallel interface and row-major ordering (English) |
| [`docs/protocol.zh-Hant.md`](docs/protocol.zh-Hant.md) | Traditional Chinese version of the interface reference |
| [`asic/librelane/config.yaml`](asic/librelane/config.yaml) | Single LibreLane Classic-flow MPW macro configuration |
| [`asic/librelane/config.example.yaml`](asic/librelane/config.example.yaml) | 8×8 experiment variant of the Classic-flow configuration |
| [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) | Quartus project settings and parallel-pin template |
