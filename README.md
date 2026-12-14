# Digital IC Design 101 — UART Matrix-Product Accelerator

A small, self-contained **SystemVerilog** project that walks you through the entire digital IC design workflow using one clean codebase:

**Simulation & Lint → FPGA Prototyping → Full-Chip ASIC Layout (GDSII)**

The chip receives two 1-bit matrices over a UART serial link, computes their element-wise (Hadamard) product, and streams the result back to your computer. Every line of RTL (Register-Transfer Level) code is hand-written—no code generators, no black-box vendor IP—so you can read and understand the entire chip in an evening.

**English** | [繁體中文](README.zh-Hant.md)

| Check | Status | Notes |
| --- | --- | --- |
| Simulation (Icarus Verilog 12, 5 testbenches) | **5 / 5 pass** | Self-checking, 0 failures (`bash scripts/run_sim.sh`) |
| Static Lint (Verilator 5.032) | **Pass** | 0 errors, 0 warnings across RTL and testbenches (`bash scripts/lint.sh`) |
| ASIC Chip Flow (LibreLane 3.0.17, sky130A) | **GDSII generated** | `runs/chip-final`: 74 flow steps (`01`–`74`), RCX + 9-corner STA complete |
| Pad-Ring Sign-off (Chip Flow) | **Diagnostic warnings** | Pinned PDK pad views report Magic/KLayout DRC, Netgen LVS, and PDN errors (see [11.1](#111-full-chip-result-current-default-runschip-final)) |
| Core-Only Classic Flow (Legacy Reference) | **Clean sign-off** | `runs/RUN_2026-12-07_16-47-43`: DRC 0, LVS clean, antenna 0 |
| Timing @ 50 MHz (`sky130_fd_sc_hd`) | **Met** | Chip setup `+10.992 ns` / hold `+0.105 ns`; Classic setup `+11.113 ns` / hold `+0.106 ns` |

---

## Table of Contents

1. [What This Design Does](#1-what-this-design-does)
2. [How the Repo Maps to a Real IC Flow](#2-how-the-repo-maps-to-a-real-ic-flow)
3. [Repository Layout](#3-repository-layout)
4. [Project at a Glance](#4-project-at-a-glance)
5. [Quick Start: Simulate in Five Minutes](#5-quick-start-simulate-in-five-minutes)
6. [Communication Protocol](#6-communication-protocol)
7. [Configurable Parameters](#7-configurable-parameters)
8. [Hardware Architecture](#8-hardware-architecture)
9. [FPGA Flow (Intel Quartus)](#9-fpga-flow-intel-quartus)
10. [ASIC Flow: RTL to Full-Chip GDSII with LibreLane](#10-asic-flow-rtl-to-full-chip-gdsii-with-librelane)
11. [Reference Results](#11-reference-results)
12. [Troubleshooting](#12-troubleshooting)
13. [Suggested Reading Order](#13-suggested-reading-order)
14. [Documentation Index](#14-documentation-index)

---

## 1. What This Design Does

```text
External Pin ──► chip_top ──► uart_rx ──► Frame FSM ──► A/B Registers ──► operator_and ──► uart_tx ──► External Pin
                (I/O Pads)   (Serial→Byte)              (Matrix Buffers)   (C = A & B)     (Byte→Serial)
```

Think of this chip as a tiny hardware coprocessor attached to your PC over a serial (UART) cable:

1. **You send an input frame**: starting with a header byte `0xA5`, followed by every element of matrix **A**, then every element of matrix **B**.
2. **The chip computes**: it stores both matrices and calculates `C[r][c] = A[r][c] & B[r][c]` for every position `(r, c)`.
3. **The chip replies**: it sends back a reply header byte `0x5A`, followed by every element of matrix **C**.

> **Why is multiplication an `&` (AND) gate?**  
> Each matrix element in this teaching design is **1 bit** (`0` or `1`). For 1-bit unsigned numbers, multiplication ($0 \times 0 = 0$, $0 \times 1 = 0$, $1 \times 1 = 1$) is mathematically identical to a bitwise AND (`&`). We keep the term **Hadamard product** (element-wise matrix multiplication) because the architecture and protocol scale directly if you later widen the data path to 8-bit or 16-bit numbers.

Everything—matrix size, clock speed, UART baud rate, parity, stop bits, and frame markers—is parameterised in SystemVerilog, and **the exact same core RTL feeds both the FPGA and ASIC toolchains**.

---

## 2. How the Repo Maps to a Real IC Flow

If you are new to digital IC design, here is how each folder in this repository corresponds to an industry design stage:

| Stage | What happens here | Concepts you will learn | Where |
| --- | --- | --- | --- |
| **1. RTL Design** | Describe hardware behaviour in SystemVerilog | Parameterised 2-D packed arrays, `generate` loops, finite state machines (FSM), `valid/ready` handshakes, synchronisers | [`rtl/`](rtl/) (`mpu_top.sv` core, `chip_top.sv` full die) |
| **2. Verification** | Prove the RTL works before touching hardware | Self-checking testbenches, bit-banged UART stimulus, Python golden models, pad-level wrapper tests | [`tb/`](tb/), [`scripts/gen_vectors.py`](scripts/gen_vectors.py) |
| **3. Static Lint** | Catch coding bugs without running a simulator | Verilator `--lint-only`, width matching, latch/driver checks | [`scripts/lint.sh`](scripts/lint.sh) |
| **4. FPGA Prototyping** | Test on a real programmable chip on your desk | Synthesis, board pin assignment, `.sdc` timing constraints, USB-to-TTL serial testing | [`fpga/quartus/`](fpga/quartus/) |
| **5. ASIC Implementation** | Turn RTL into a physical silicon layout (GDSII) | Logic synthesis (Yosys), I/O pad ring, floorplan, placement, clock tree synthesis (CTS), routing, RC extraction & STA, DRC/LVS | [`asic/librelane/`](asic/librelane/) |

---

## 3. Repository Layout

```text
.
├── rtl/                          # Synthesisable SystemVerilog hardware source
│   ├── mpu_top.sv                # Core top: protocol FSM, matrix buffers, UART + operator wiring
│   ├── chip_top.sv               # ASIC full-chip top: 10 GPIO pads + 2 core power pads + mpu_top
│   ├── operator/
│   │   ├── operator_and.sv       # Combinational 1-bit element-wise product (used by mpu_top)
│   │   └── operator_shift.sv     # Combinational 1-bit shift operator, 2-bit output (standalone example)
│   ├── uart/
│   │   ├── uart_baud.sv          # Programmable 16x oversampling tick generator
│   │   ├── uart_rx.sv            # UART receiver (2-stage synchroniser, centre sampling, error flags)
│   │   └── uart_tx.sv            # UART transmitter (LSB-first shifter, parity, busy flag)
│   └── pads/
│       └── sky130_pad_blackbox.sv# Synthesis-only black-box declarations for sky130A pad power pins
├── tb/                           # Self-checking simulation testbenches
│   ├── tb_operator_and.sv        # Tests 2x2 and 3x2 element-wise AND
│   ├── tb_operator_shift.sv      # Tests 2x2 and 3x2 element-wise shift
│   ├── tb_uart.sv                # Tests 8N1, 7-odd-2, 8-even-1, and TX-to-RX loopback
│   ├── tb_mpu_top.sv             # Full-chain core test (2x2 and 3x2) against golden expectations
│   ├── tb_chip_top.sv            # Full-chain test through the sky130 pad wrapper
│   └── pdk_io_stubs.sv           # Behavioural Verilog models for sky130 pads during simulation/lint
├── fpga/quartus/                 # Intel Quartus project for Cyclone IV E FPGA
│   ├── mpu.qpf                   # Quartus project file
│   ├── mpu.qsf                   # Device, source list, and commented pin-assignment template
│   └── mpu.sdc                   # Timing constraints (50 MHz clock + I/O delays)
├── asic/librelane/               # LibreLane RTL-to-GDSII ASIC flow
│   ├── config.yaml               # Default Chip-flow config (DELAY 0 synthesis, full die)
│   ├── config.example.yaml       # Comparison Chip-flow config (AREA 0 synthesis)
│   ├── pad_cfg.tcl               # Custom pad-ring placement script (adds sky130 R180 rotations)
│   └── runs/                     # Pre-generated reference runs (chip-final, Classic, etc.)
├── scripts/
│   ├── run_sim.sh                # Compiles and runs all 5 testbenches with Icarus Verilog
│   ├── lint.sh                   # Lints RTL and testbenches with Verilator
│   └── gen_vectors.py            # Python golden model: computes expected bytes and UART wire bits
├── docs/
│   ├── protocol.md               # Normative wire protocol, timing, and handshake reference
│   └── protocol.zh-Hant.md       # Traditional Chinese version of the protocol reference
├── .gitattributes                # Enforces LF line endings on scripts and HDL sources
├── README.md                     # This file
└── README.zh-Hant.md             # Traditional Chinese version of this README
```

### Why are there two top-level modules (`mpu_top` vs `chip_top`)?

- **`mpu_top`** (`rtl/mpu_top.sv`) is the **logic core**. Use it for FPGA synthesis (FPGAs already have built-in I/O pins) or when integrating this accelerator inside a larger SoC.
- **`chip_top`** (`rtl/chip_top.sv`) wraps `mpu_top` inside physical **sky130A I/O pads** (ESD protection, level shifting, and bondable pad metal) for a standalone ASIC die. It exposes 12 chip pins: 8 signal pins (`clock_i`, `reset_ni`, `serial_rx_i`, `serial_tx_o`, `frame_busy_o`, `frame_done_o`, `uart_rx_error_o`, `uart_tx_busy_o`) and 4 power/ground pins (`vccd`, `vssd`, `vddio`, `vssio`).

---

## 4. Project at a Glance

| Item | Value |
| --- | --- |
| HDL Standard | SystemVerilog-2012 (`logic`, `always_ff`, packed 2-D arrays, `generate`, `typedef enum`) |
| Core Top / File | `mpu_top` / `rtl/mpu_top.sv` |
| Full-Chip Top / File | `chip_top` / `rtl/chip_top.sv` |
| Default Matrix Size | 2 × 2, 1-bit elements |
| Default UART Format | 115200 baud, 8N1 (8 data bits, no parity, 1 stop bit), LSB first, 16× oversampling |
| Default Clock | 50 MHz (`CLOCK_PERIOD = 20.0 ns`) |
| Simulation / Lint Tools | Icarus Verilog 12 (`-g2012`), Verilator 5.x |
| FPGA Target | Intel Cyclone IV E `EP4CE6E22C8`, Quartus II 13.1+ / Quartus Prime Lite |
| ASIC PDK | [sky130A](#107-understanding-the-sky130a-pdk) (`sky130_fd_sc_hd` std cells, `sky130_ef_io` pads) |
| ASIC Flow | LibreLane 3.0.17 (Nix), `meta.version: 2`, **Chip flow** (Classic flow also supported for core-only) |

---

## 5. Quick Start: Simulate in Five Minutes

You do **not** need an FPGA board or the ASIC tools to try this project. Everything can be simulated on Linux, macOS, or Windows (WSL / MSYS2) in a couple of minutes.

### Step 1: Install Icarus Verilog

```bash
# Ubuntu / Debian / WSL
sudo apt-get update && sudo apt-get install -y iverilog
```

> **Windows without WSL:** Install [MSYS2](https://www.msys2.org/), open the MSYS2 UCRT64 shell, and run `pacman -S mingw-w64-ucrt-x86_64-iverilog`. However, **WSL 2 is strongly recommended** if you also plan to run the ASIC flow later (see [10.2](#102-windows-install-wsl-2-from-scratch)).

### Step 2: Run all 5 testbenches

From the repository root:

```bash
bash scripts/run_sim.sh
```

Every testbench is **self-checking**: it drives inputs, compares outputs against expected values automatically, and reports `[PASS ]` or `[FAIL ]`. You should see all five finish like this:

```text
[PASS ] tb_operator_and: ALL TESTS PASSED
[PASS ] tb_operator_shift: ALL TESTS PASSED
[PASS ] tb_uart: ALL TESTS PASSED
[PASS ] tb_mpu_top: ALL TESTS PASSED
[PASS ] tb_chip_top: ALL TESTS PASSED
All testbenches finished.
```

### Step 3: Run static lint & try the golden vector generator

```bash
# Check SystemVerilog syntax, widths, and potential bugs (requires Verilator; no C++ compiler needed)
bash scripts/lint.sh

# Generate test bytes for any matrix dimensions and UART settings
python3 scripts/gen_vectors.py --rows 2 --cols 2 --matrix-a 1011 --matrix-b 0111
```

Output of `gen_vectors.py`:

```text
Matrix A (2x2, row-major): 1011
Matrix B (2x2, row-major): 0111
Result C = A & B           : 0011

TX payload (host -> chip), 9 bytes: A5 01 00 01 01 00 01 01 01
RX payload (chip -> host), 5 bytes: 5A 00 00 01 01

TX payload as UART line levels (start / data LSB-first / parity / stop):
010100101101000000010000000001010000000101000000010000000001010000000101000000010100000001
```

---

## 6. Communication Protocol

### 6.1 Frame Format

For a matrix of size `ROWS × COLS` (let `E = ROWS · COLS` be the number of elements):

**Host → Chip (Input Frame, `1 + 2·E` bytes)**

| Byte Index | 0 | 1 … E | E+1 … 2·E |
| --- | --- | --- | --- |
| Content | `SOF_IN` (default `0xA5`) | Matrix **A**, row-major | Matrix **B**, row-major |

**Chip → Host (Output Frame, `1 + E` bytes)**

| Byte Index | 0 | 1 … E |
| --- | --- | --- |
| Content | `SOF_OUT` (default `0x5A`) | Matrix **C**, row-major |

- **One element per UART byte**: each matrix element travels in **bit 0 (LSB)** of its byte. Upper bits (`bit 1 … UART_DATA_BITS-1`) are ignored on input and driven to `0` on output.
- **Row-major order**: top row left-to-right, then second row left-to-right, and so on. For a 2 × 2 matrix: `[0][0], [0][1], [1][0], [1][1]`.

### 6.2 Worked Example (Default 2 × 2)

Let:

$$
A = \begin{bmatrix} 1 & 0 \\ 1 & 1 \end{bmatrix}, \quad
B = \begin{bmatrix} 0 & 1 \\ 1 & 1 \end{bmatrix} \quad \Longrightarrow \quad
C = A \odot B = \begin{bmatrix} 0 & 0 \\ 1 & 1 \end{bmatrix}
$$

Flattened row-by-row: `A = [1, 0, 1, 1]`, `B = [0, 1, 1, 1]`, `C = [0, 0, 1, 1]`.

```text
Host -> Chip (9 bytes): A5  01 00 01 01  00 01 01 01
Chip -> Host (5 bytes): 5A  00 00 01 01
```

### 6.3 UART Line Format

Each byte is sent over the wire in standard asynchronous serial format (LSB first):

```text
idle (1) | start (0) | D0 | D1 | ... | D(DATA_BITS-1) | [parity] | stop (1) [, stop (1)]
```

| Parameter | Valid Range | Default | Notes |
| --- | --- | --- | --- |
| `UART_DATA_BITS` | 5 … 9 | 8 | Data bits per character |
| `UART_PARITY` | 0 / 1 / 2 | 0 | `0` = none, `1` = odd, `2` = even |
| `UART_STOP_BITS` | 1 / 2 | 1 | Number of stop bits |

`uart_rx` oversamples the incoming line **16×** per bit and samples at the center of every bit. `uart_tx` divides the exact same 16× tick down to a 1× bit tick so RX and TX never drift apart due to rounding.

For complete timing tables, state transitions, Python host code, and conformance rules, read [`docs/protocol.md`](docs/protocol.md) ([繁體中文](docs/protocol.zh-Hant.md)).

---

## 7. Configurable Parameters

| Module | Parameter | Default | Description |
| --- | --- | --- | --- |
| `mpu_top` / `chip_top` | `ROWS`, `COLS` | `2`, `2` | Matrix dimensions |
| | `CLK_FREQ` | `50_000_000` | Input clock frequency in Hz |
| | `BAUD_RATE` | `115200` | UART baud rate in bit/s |
| | `UART_DATA_BITS` | `8` | UART data bits per byte (`5`–`9`) |
| | `UART_PARITY` | `0` | `0` = none, `1` = odd, `2` = even |
| | `UART_STOP_BITS` | `1` | `1` or `2` stop bits |
| | `SOF_IN`, `SOF_OUT` | `8'hA5`, `8'h5A` | Start-of-frame header bytes |
| `uart_rx` / `uart_tx` | `CLK_FREQ`, `BAUD_RATE`, `DATA_BITS`, `PARITY`, `STOP_BITS`, `OVERSAMPLE` | — | Same meaning; `OVERSAMPLE = 16` |
| `operator_and` | `ROWS`, `COLS` | `2`, `2` | Matrix dimensions (1-bit elements) |
| `operator_shift` | `ROWS`, `COLS` | `2`, `2` | Matrix dimensions (1-bit inputs, 2-bit shifted results) |

To customise parameters, either edit the defaults in [`rtl/mpu_top.sv`](rtl/mpu_top.sv) (and keep [`rtl/chip_top.sv`](rtl/chip_top.sv) in sync), or wrap `mpu_top` in your own module with parameter overrides. Whenever you change `CLK_FREQ`, also update [`fpga/quartus/mpu.sdc`](fpga/quartus/mpu.sdc) and `CLOCK_PERIOD` in [`asic/librelane/config.yaml`](asic/librelane/config.yaml).

---

## 8. Hardware Architecture

### Module Breakdown

| File | Module | Role |
| --- | --- | --- |
| [`rtl/chip_top.sv`](rtl/chip_top.sv) | `chip_top` | ASIC die top: instantiates `mpu_top` inside 10 `gpiov2_pad_wrapped` pads (8 signal I/Os + `vddio`/`vssio`) and 2 core supply pads (`vccd`/`vssd`), stitched via `pad_ring_bus` |
| [`rtl/mpu_top.sv`](rtl/mpu_top.sv) | `mpu_top` | Core top: 5-state frame FSM, 1-D/2-D matrix buffers, UART & operator wiring |
| [`rtl/uart/uart_baud.sv`](rtl/uart/uart_baud.sv) | `uart_baud` | Generates a 1-clock-wide `baud_tick_o` pulse at `BAUD_RATE × OVERSAMPLE` |
| [`rtl/uart/uart_rx.sv`](rtl/uart/uart_rx.sv) | `uart_rx` | 2-flip-flop synchroniser, glitch-rejecting start-bit check, centre sampling, framing/parity error detection |
| [`rtl/uart/uart_tx.sv`](rtl/uart/uart_tx.sv) | `uart_tx` | Divides `baud_tick` by 16 for bit timing, shifts out LSB first, inserts parity & stop bits |
| [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) | `operator_and` | Pure combinational `matrix_result_o = matrix_a_i & matrix_b_i` (zero clock latency) |
| [`rtl/operator/operator_shift.sv`](rtl/operator/operator_shift.sv) | `operator_shift` | Standalone combinational left-shift matrix example (`{1'b0, a} << b`, not used by `mpu_top`) |

### Top-Level Frame FSM (`mpu_top`)

```text
S_WAIT_SOF ──(SOF_IN)──► S_LOAD_A ──(E bytes)──► S_LOAD_B ──(E bytes)──► S_SEND_SOF ──(TX ready)──► S_SEND_DATA ──(done)──► S_WAIT_SOF
```

Notice there is **no `S_COMPUTE` state**: because `operator_and` is pure combinational logic wired directly to the registered `matrix_a` and `matrix_b` buffers, the answer `C` is ready on the very next clock cycle after the last element of `B` is stored.

### Design Conventions Used Across the RTL

- **`valid/ready` handshaking**: Every byte crossing between `uart_rx`, `mpu_top`, and `uart_tx` uses `valid` + `ready` so bytes are never silently dropped when a consumer is busy.
- **Explicit `typedef enum logic [2:0]` FSMs**: All three state machines (`mpu_top`, `uart_rx`, `uart_tx`) use named `enum` states so simulation and Yosys synthesis agree on exact state encodings.
- **Single clock domain**: Every flip-flop runs on `clock_i`; the asynchronous `serial_rx_i` wire enters through a two-stage flip-flop synchroniser inside `uart_rx` to guard against metastability.
- **Portable SystemVerilog**: No vendor-specific FPGA or ASIC primitives appear inside `mpu_top` or its submodules, so the same core works across Icarus Verilog, Verilator, Quartus, and Yosys.

> **Widening Tip:** When expanding this design from 1-bit elements to `N`-bit integers (`DATA_W > 1`), remember to zero-extend or sign-extend operands to `2 * DATA_W` bits before multiplying—otherwise Verilog truncates `8-bit * 8-bit` back down to 8 bits!

---

## 9. FPGA Flow (Intel Quartus)

Because FPGAs already provide physical I/O pins on the chip package, the Quartus project synthesises **`mpu_top`** directly (without `chip_top` or the sky130 pad cells).

1. Open [`fpga/quartus/mpu.qpf`](fpga/quartus/mpu.qpf) in **Quartus II 13.1** or **Quartus Prime Lite**.
2. Open [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) and uncomment/adjust the pin assignments for your FPGA board. The commented template targets a DE0-Nano-class Cyclone IV E (`EP4CE6E22C8`) board:
   - `clock_i` → `PIN_R9` (50 MHz oscillator)
   - `reset_ni` → `PIN_L3` (active-low push button)
   - `serial_rx_i` / `serial_tx_o` → `PIN_T9` / `PIN_R8` (connected to a USB-to-TTL serial adapter)
   - `frame_busy_o`, `frame_done_o`, `uart_rx_error_o`, `uart_tx_busy_o` → `PIN_A8`–`PIN_D8` (optional status LEDs)
3. Run **Processing → Start Compilation**, then flash the `.sof` bitstream to the board using **Tools → Programmer**.
4. Open a serial terminal at **115200 8N1**, send the hex bytes `A5 01 00 01 01 00 01 01 01`, and verify the chip replies `5A 00 00 01 01`.

[`fpga/quartus/mpu.sdc`](fpga/quartus/mpu.sdc) defines the 50 MHz (`20.000 ns`) clock plus input/output timing constraints for `reset_ni`, `serial_rx_i`, and the output pins.

---

## 10. ASIC Flow: RTL to Full-Chip GDSII with LibreLane

**LibreLane** (the successor to OpenLane 2) orchestrates an entire open-source ASIC toolchain—**Yosys** (synthesis), **OpenROAD** (floorplan, pad ring, placement, clock tree, routing, parasitics, STA), **Magic** & **KLayout** (GDSII stream-out & DRC), and **Netgen** (LVS)—driven by a single YAML file.

This project uses LibreLane's **`Chip` flow** (`meta.flow: Chip` in [`asic/librelane/config.yaml`](asic/librelane/config.yaml)), which places a 12-pad **sky130A** I/O ring around the `mpu_top` core and outputs a full-die GDSII layout (`chip_top.gds`). (The legacy core-only **`Classic` flow** is also supported for comparison.)

- LibreLane Docs: <https://librelane.readthedocs.io/en/latest/>
- Nix Installation Guide: <https://librelane.readthedocs.io/en/latest/installation/nix_installation/index.html>
- **Recommended resources**: ~20 GB free disk space (Nix store ~3 GB, sky130A PDK ~2 GB, run outputs), 8 GB RAM minimum (16 GB recommended), 4+ CPU cores.

### 10.1 Which Installation Path Should I Take?

| Your OS | Recommended Setup |
| --- | --- |
| Windows 10 (2004+) or Windows 11 | **WSL 2 + Ubuntu → Nix → LibreLane** ([10.2](#102-windows-install-wsl-2-from-scratch), [10.3](#103-install-nix), [10.4](#104-install-librelane)) |
| Ubuntu 22.04+ / Other Linux | **Nix → LibreLane** ([10.3](#103-install-nix), [10.4](#104-install-librelane)) |
| macOS 15 (Sequoia)+ | **Nix → LibreLane** ([10.3](#103-install-nix), [10.4](#104-install-librelane)) |
| Restricted / Corporate machine (no Nix) | Use LibreLane's official Docker image with `--dockerized` |

### 10.2 Windows: Install WSL 2 from Scratch

No prior Linux experience needed:

1. **Check Windows build**: Press `Win+R`, type `winver`, confirm build **19041** or newer, and ensure CPU virtualisation (`VT-x` / `SVM`) is enabled in BIOS/UEFI.
2. **Open PowerShell as Administrator** and install Ubuntu on WSL 2:

   ```powershell
   wsl --install -d Ubuntu
   ```

   *(On older Windows 10 builds without `wsl --install`, enable `Microsoft-Windows-Subsystem-Linux` and `VirtualMachinePlatform` via `dism.exe`, reboot, install the [WSL 2 kernel update](https://wslstorestorage.blob.core.windows.net/wslblob/wsl_update_x64.msi), run `wsl --set-default-version 2`, then `wsl --install -d Ubuntu`.)*
3. **Reboot** if prompted, launch **Ubuntu** from the Start menu, and create a UNIX username and password (nothing prints as you type passwords—that is normal).
4. **Verify WSL 2** in PowerShell:

   ```powershell
   wsl --list --verbose
   ```

   Ensure `VERSION` is `2` (otherwise run `wsl --set-version Ubuntu 2`).
5. **Enable `systemd` inside Ubuntu** (required by the Nix daemon):

   ```bash
   sudo tee /etc/wsl.conf >/dev/null <<'EOF'
   [boot]
   systemd=true

   [interop]
   appendWindowsPath=true
   EOF
   ```

   Then run `wsl --shutdown` in PowerShell, reopen Ubuntu, and verify `systemctl is-system-running` prints `running` or `degraded`.
6. **Install base utilities** in Ubuntu:

   ```bash
   sudo apt-get update && sudo apt-get upgrade -y
   sudo apt-get install -y git curl wget build-essential python3 python3-pip
   ```

7. **Open the repo inside WSL**:
   - **Option A (simplest):** `cd /mnt/d/GitHub/cw1997/digital-ic-design-101`
   - **Option B (faster disk I/O):** clone or copy the repo into your Linux home directory (`~/digital-ic-design-101`).

### 10.3 Install Nix

Nix pins every EDA tool to an exact version and downloads pre-built binaries from the FOSSi Foundation cache so you do not have to compile anything from source.

> **Do not install Nix via `apt` or `brew`**—distro packages are too old for LibreLane's flake.

Run this single command inside Ubuntu (WSL), Linux, or macOS 15+:

```bash
curl --proto '=https' --tlsv1.2 -fsSL https://artifacts.nixos.org/nix-installer | sh -s -- install --no-confirm --extra-conf "
    extra-substituters = https://nix-cache.fossi-foundation.org
    extra-trusted-public-keys = nix-cache.fossi-foundation.org:3+K59iFwXqKsL7BNu6Guy0v+uTlwsxYQxjspXzqLYQs=
    extra-experimental-features = nix-command flakes
"
```

After installation, **close and reopen your terminal** so `/nix` is on your `PATH`, then check:

```bash
nix --version
```

*(If Nix was already installed earlier without those three `extra-*` settings, append them to `/etc/nix/nix.conf` and restart the daemon with `sudo pkill nix-daemon`.)*

### 10.4 Install LibreLane

```bash
git clone https://github.com/librelane/librelane ~/librelane
nix-shell ~/librelane/shell.nix
```

The first entry downloads ~3 GB of pre-built EDA binaries and drops you into a `[nix-shell:~/librelane]$` prompt. **Run all `librelane` commands inside this `nix-shell`.**

Run the built-in smoke test once to verify the installation and fetch the `sky130A` PDK (~2 GB into `~/.ciel`):

```bash
librelane --log-level ERROR --condensed --show-progress-bar --smoke-test
```

A successful smoke test ends with `Flow complete.`.

### 10.5 Build This Project's GDSII

Inside the LibreLane `nix-shell`, navigate to the ASIC config folder:

```bash
cd /mnt/d/GitHub/cw1997/digital-ic-design-101/asic/librelane
```

**Fast synthesis check** (stops right after Yosys maps RTL to `sky130_fd_sc_hd` gates):

```bash
librelane --condensed -T Yosys.Synthesis --run-tag synth-demo config.yaml
```

**Full-chip RTL-to-GDSII run** (runs the entire Chip flow and generates reports):

```bash
librelane --run-tag chip-demo config.yaml
```

Your finished layout is written to `runs/chip-demo/final/gds/chip_top.gds` (and a preview PNG to `runs/chip-demo/final/render/chip_top.png`).

You can also run [`config.example.yaml`](asic/librelane/config.example.yaml) (`librelane --run-tag chip-area0 config.example.yaml`) to compare Yosys's `AREA 0` synthesis strategy against `config.yaml`'s `DELAY 0`.

#### What happens during the Chip flow?

| Phase | Step IDs (in `chip-final`) | What happens |
| --- | --- | --- |
| Synthesis & Checks | `01-yosys-jsonheader` … `08-openroad-staprepnr` | Elaborates & maps `chip_top` to standard cells (keeping I/O pads as black boxes); verifies no unmapped cells, no latches, no combinational loops |
| Floorplan, Pad Ring & PDN | `09-openroad-floorplan` … `21-openroad-globalplacementskipio` | Creates a 900 × 900 µm die with a 400 × 400 µm core island (`250..650`), places 12 pads + 4 corners + 90 pad fillers using `pad_cfg.tcl`, builds power grid |
| Placement & CTS | `22-odb-applydeftemplate` … `33-openroad-stamidpnr-2` | Places standard cells, repairs slew/cap, synthesises balanced clock tree, fixes hold/setup timing |
| Routing & Antennas | `34-openroad-globalrouting` … `48-odb-cellfrequencytables` | Global & detailed signal routing, antenna diode repair, fill insertion |
| RCX & Sign-off STA | `49-openroad-rcx`, `50-openroad-stapostpnr` | Extracts wire resistance/capacitance (SPEF) and analyses timing across all 9 process/voltage/temperature/RC corners |
| Stream-out & Verification | `51-magic-streamout` … `74-misc-reportmanufacturability` | Exports GDSII via Magic & KLayout, renders PNG, runs XOR, DRC, SPICE extraction, Netgen LVS, and timing/DRV checkers |

*(Note: `RUN_LINTER: false` in `config.yaml` skips in-flow Verilator because `scripts/lint.sh` already covers both RTL and testbenches; `KLayout.SealRing`, `KLayout.Filler`, and `KLayout.Density` are skipped because the pinned sky130A PDK revision provides no runsets for them.)*

#### Handy LibreLane CLI Flags

| Flag | Purpose |
| --- | --- |
| `--run-tag <name>` | Save outputs under `runs/<name>/` instead of `runs/RUN_<timestamp>/` |
| `--last-run` | Reuse the most recent run directory |
| `-T <step>` / `-F <step>` | Stop after / start from a specific step (e.g. `-T Yosys.Synthesis`) |
| `--only <step>` | Execute a single step |
| `-c KEY=VALUE` | Override a config variable from the CLI (JSON value, e.g. `-c CLOCK_PERIOD=9`) |
| `-j <n>` | Limit parallel threads |
| `--save-views-to <dir>` | Copy `final/` deliverables to another folder |
| `-f <flow>` | Switch flow: `Classic`, `OpenInKLayout`, `OpenInOpenROAD`, `OpenInMagic`, etc. |
| `--condensed` | Suppress verbose subprocess logs on stdout |
| `--overwrite` | Allow reusing an existing `--run-tag` directory |

#### Single-Core Synthesis Benchmark

Measured on LibreLane 3.0.17 (default 2 × 2 RTL, cached `sky130A` PDK, WSL 1 core, median of 3 runs via `librelane -j 1 --condensed -T Yosys.Synthesis <config>`):

| Config File | `SYNTH_STRATEGY` | Median Wall Time | Peak RSS |
| --- | --- | ---: | ---: |
| `config.yaml` | `DELAY 0` | **2.36 s** | 68.25 MiB |
| `config.example.yaml` | `AREA 0` | **2.40 s** | 68.35 MiB |

### 10.6 Inspecting Your Results

Every completed run writes `runs/<tag>/final/` (or `runs/RUN_<timestamp>/final/`). Inside `asic/librelane`:

#### 10.6.1 Deliverables in `final/`

| Path | What it is |
| --- | --- |
| `gds/chip_top.gds` | **Final GDSII layout** (primary stream-out) |
| `mag_gds/`, `klayout_gds/` | Separate Magic and KLayout GDSIIs compared by `KLayout.XOR` |
| `def/chip_top.def`, `odb/chip_top.odb` | Placed-and-routed design in DEF text and OpenDB binary formats |
| `nl/chip_top.nl.v`, `pnl/chip_top.pnl.v` | Gate-level Verilog netlists (without and with power/ground pins) |
| `sdc/chip_top.sdc` | Actual timing constraints used during implementation & STA |
| `spef/{nom,min,max}/` | Extracted parasitic RC files per interconnect corner |
| `lib/<corner>/`, `sdf/<corner>/` | Characterised timing libraries and back-annotated SDF delay files |
| `mag/`, `spice/`, `vh/`, `json_h/` | Magic layout DB, extracted SPICE netlist, Verilog header, Yosys JSON |
| `render/chip_top.png` | Rendered layout preview image |
| `metrics.json`, `metrics.csv` | Complete summary metrics for the run |

*(Note: Chip flow skips `Magic.WriteLEF` because a full die is not a reusable sub-macro, so there is no `final/lef/` folder.)*

#### 10.6.2 Quick Metric Summary

Run this one-liner against `runs/chip-final` (or change `RUN` to your `--run-tag`):

```bash
python3 - <<'PY'
import json
run = 'runs/chip-final'
m = json.load(open(f'{run}/final/metrics.json'))
T = 20.0  # CLOCK_PERIOD in ns (keep in sync with config.yaml)
ws = m['timing__setup__ws']
print(f'run            : {run}')
print(f'std cells      : {m["design__instance__count__stdcell"]}')
print(f'pad cells      : {m["design__instance__count__padcells"]}')
print(f'pad area       : {m["design__instance__area__padcells"]:.1f} um2')
print(f'die area       : {m["design__die__area"] / 1e6:.3f} mm2')
print(f'core area      : {m["design__core__area"] / 1e6:.3f} mm2')
print(f'setup slack    : {ws:.3f} ns')
print(f'hold  slack    : {m["timing__hold__ws"]:.3f} ns')
print(f'Fmax estimate  : {1000 / (T - ws):.1f} MHz')
print(f'total power    : {m["power__total"] * 1e3:.3f} mW')
PY
```

Output on `runs/chip-final`:

```text
run            : runs/chip-final
std cells      : 2877
pad cells      : 102
pad area       : 403163.0 um2
die area       : 0.810 mm2
core area      : 0.159 mm2
setup slack    : 10.992 ns
hold  slack    : 0.105 ns
Fmax estimate  : 111.0 MHz
total power    : 12.214 mW
```

Key `metrics.json` fields to know:

| Key | Unit | Meaning |
| --- | --- | --- |
| `design__instance__count` | count | All instances including fill cells, tap cells, and pads |
| `design__instance__count__stdcell` | count | Standard cells in the core (excluding fill cells and pad cells; includes tap cells) |
| `design__instance__count__class:*` | count | Breakdown by cell class (`sequential_cell`, `clock_buffer`, `timing_repair_buffer`, `tap_cell`, `fill_cell`, `input_output_pad`, `power_pad`, `pad_spacer`, etc.) |
| `design__die__area`, `design__core__area` | µm² | Total die area vs inner core area |
| `timing__setup__ws`, `timing__hold__ws` | ns | Worst-case setup and hold slack across all 9 corners (positive = timing met) |
| `clock__skew__worst_setup`, `clock__skew__worst_hold` | ns | Worst clock skew after CTS |
| `power__total` | W | Total estimated power at default switching activity |
| `route__drc_errors` | count | Detailed-routing DRC errors |
| `magic__drc_error__count`, `klayout__drc_error__count` | count | Independent GDSII DRC error counts |
| `design__xor_difference__count` | count | Geometric differences between Magic and KLayout stream-outs |
| `design__lvs_error__count` | count | Netgen LVS mismatches |
| `design__power_grid_violation__count` | count | Unconnected nodes reported by the PDN check |

#### 10.6.3 Estimating Maximum Clock Frequency ($F_{\max}$)

Because setup slack tells you how much time is left over at the end of a `CLOCK_PERIOD = 20 ns` cycle:

$$F_{\max} \approx \frac{1}{\text{CLOCK\_PERIOD} - \text{worst setup slack}}$$

Using `chip-final` (`20.0 - 10.992 = 9.008 ns`), the worst-case slow-corner estimate is **~111.0 MHz**, while the fast corner reaches **~177.4 MHz**:

```bash
python3 - <<'PY'
import json
m = json.load(open('runs/chip-final/final/metrics.json'))
T = 20.0
for key, slack in sorted(m.items()):
    if key.startswith('timing__setup__ws__corner:'):
        corner = key.split(':', 1)[1]
        print(f'{corner:22s} setup {slack:7.3f} ns  ->  {1000 / (T - slack):7.1f} MHz')
PY
```

Keep three caveats in mind:
1. `IO_DELAY_CONSTRAINT` scales as a percentage of `CLOCK_PERIOD`, whereas `CLOCK_UNCERTAINTY_CONSTRAINT` is fixed in ns—so treat $F_{\max}$ as a first-order estimate.
2. Static Timing Analysis (STA) is a model, not physical silicon; always leave margin for variation, IR drop, and ageing.
3. Verify any target frequency directly by re-running with `-c CLOCK_PERIOD=9` and confirming slacks stay positive.

#### 10.6.4 Reading Timing & Report Files

- **Timing summary**: open `runs/chip-final/50-openroad-stapostpnr/summary.rpt` (or `*-openroad-stapostpnr/summary.rpt`) to view every corner's setup/hold WNS, TNS, and cap/slew violations in one table.
- **Detailed path reports**: inside `*-openroad-stapostpnr/<corner>/`:
  - `max.rpt`: longest setup paths (clock launch → combinational logic → capture flop)
  - `min.rpt`: shortest hold paths
  - `checks.rpt`: unconstrained paths (should be empty)
  - `clock.rpt`: clock period, waveform, and propagated clock status
- **Routing DRC**: check `runs/chip-final/39-openroad-detailedrouting/chip_top.drc` (empty = 0 routing violations).
- **Synthesis stats**: after running `-T Yosys.Synthesis`, read `runs/<tag>/*-yosys-synthesis/reports/stat.rpt`, `chk.rpt`, and `latch.rpt`.

#### 10.6.5 Viewing the Layout Visually

```bash
librelane --run-tag chip-demo --flow OpenInKLayout  config.yaml   # KLayout: full GDS layers
librelane --run-tag chip-demo --flow OpenInOpenROAD config.yaml   # OpenROAD GUI: cells, power grid, routing
librelane --run-tag chip-demo --flow OpenInMagic    config.yaml   # Magic: extraction view
```

- Windows 11 includes **WSLg**, so GUI windows open natively on your desktop.
- Windows 10 requires an X server (e.g., VcXsrv) with `DISPLAY` configured.
- Headless fallback: inspect `final/render/chip_top.png` or open `final/gds/chip_top.gds` in the Windows build of KLayout.

#### 10.6.6 Checking Sign-off Reports

```bash
python3 - <<'PY'
import json
m = json.load(open('runs/chip-final/final/metrics.json'))
for key in ('magic__drc_error__count', 'klayout__drc_error__count',
            'design__xor_difference__count', 'design__lvs_error__count',
            'design__power_grid_violation__count', 'design__violations'):
    print(f'{key:38s} {m.get(key)}')
PY
```

Report paths (using globs so they work regardless of step numbering):
- **Magic DRC**: `runs/<tag>/*-magic-drc/reports/drc.magic.rpt` (and `.lyrdb`)
- **KLayout DRC**: `runs/<tag>/*-klayout-drc/reports/drc.klayout.json` (and `.lyrdb`)
- **KLayout XOR**: `runs/<tag>/*-klayout-xor/xor.xml`
- **Netgen LVS**: `runs/<tag>/*-netgen-lvs/netgen-lvs.log` and `reports/lvs.netgen.rpt`
- **Antenna**: `runs/<tag>/*-openroad-checkantennas*/reports/`
- **Run-wide logs**: `flow.log`, `warning.log`, `error.log`

### 10.7 Understanding the sky130A PDK

**SKY130** is SkyWater Technology's 130 nm CMOS process open-sourced in 2020 under the Apache-2.0 license. **sky130A** is the `open_pdks` packaging of that PDK for open-source EDA tools, managed automatically by CIEL under `~/.ciel/ciel/sky130/versions/<commit>/sky130A/` (~2 GB, downloaded on first LibreLane run, never vendored into Git).

- **Standard cell library (`sky130_fd_sc_hd`)**: high-density 1.8 V logic cells (`dfrtp_2`, `and2_2`, `clkbuf_16`, `tapvpwrvgnd_1`, `decap_3`, `fill_1`/`fill_2`, `diode_2`, `conb_1`, `clkdlybuf4s25_1`).
- **I/O pad library (`sky130_fd_io` / `sky130_ef_io`)**: 3.3 V-tolerant I/O ring cells (`sky130_ef_io__gpiov2_pad_wrapped`, `vccd_lvc_clamped_pad`, `vssd_lvc_clamped_pad`, corner pads, and bus-slice spacers).
- **9 Timing Corners**: 3 RC interconnect corners (`nom`, `min`, `max`) × 3 PVT points (`tt_025C_1v80`, `ss_100C_1v60`, `ff_n40C_1v95`). Setup timing is gated by `ss_100C_1v60` (slow, hot, low voltage); hold timing is gated by `ff_n40C_1v95` (fast, cold, high voltage).

---

## 11. Reference Results

Measured on this repository (default `2 × 2` matrix, 50 MHz target clock, `sky130A` `sky130_fd_sc_hd` + `sky130_ef_io`):

### 11.1 Full-Chip Result (Current Default, `runs/chip-final`)

| Metric | Value |
| --- | --- |
| Flow | LibreLane 3.0.17 **Chip**, 74 automated steps (`01`–`74`), `Flow complete.` |
| Die / Core Area | 900 × 900 µm (`0.810 mm²`) / `250.24..649.98 × 250.24..647.36 µm` (`0.159 mm²`) |
| Pads | 10 `gpiov2_pad_wrapped` + 2 core power pads (`vccd`/`vssd`), 90 pad spacers (`padcells = 102`), 4 corner pads (`403,163 µm²` pad area) |
| Core Standard Cells | 2,877 `stdcell` (78 sequential flops, 402 multi-input comb, 14 inverters, 128 timing-repair buffers, 29 clock buffers, 2 antenna diodes, 2,220 tap cells, 4 corners) + 41,437 fill cells |
| Worst Setup Slack | `+10.992 ns` (`max_ss_100C_1v60`), 0 setup TNS |
| Worst Hold Slack | `+0.105 ns` (`min_ff_n40C_1v95`), 0 hold TNS |
| Estimated $F_{\max}$ | ~111.0 MHz (slow) to ~177.4 MHz (fast) |
| Detailed Route DRC / Antenna | `0` / `0` |
| KLayout XOR | `0` differences |
| Total Power (default activity) | `12.214 mW` (including I/O pad ring) |
| Magic / KLayout DRC | `512,619` / `230` reported — caused by pad-internal rules in the pinned PDK pad views |
| Netgen LVS | `14` reported errors — net mismatches (`13` net differences, `1` unmatched net) in the extracted pad ring |
| PDN Check | `560,496` reported unconnected shapes — no `VSRC_LOC_FILES`/package supply model provided |

> **Important teaching distinction:** The Chip flow executes a genuine full-die physical implementation (pad ring, power grid, CTS, routing, RCX, 9-corner STA, and GDSII stream-out), **but it is not a clean foundry tape-out sign-off** with this pinned sky130A pad view—the DRC/LVS/PDN gates are intentionally relaxed (`ERROR_ON_* : false`) in `config.yaml` so you can inspect the full reports in `final/`. For a DRC-0 / LVS-clean sign-off example, compare with the core-only Classic run below.

### 11.2 Core-Only Classic Result (Legacy Comparison, `runs/RUN_2026-12-07_16-47-43`)

| Metric | Value |
| --- | --- |
| Flow | LibreLane 3.0.17 **Classic** (`mpu_top` only, no pad ring) |
| Die Area | `118.76 µm × 129.48 µm` (~`0.015 mm²`) |
| Standard-Cell Instances | `622` (78 sequential, 223 multi-input comb, 7 inverters, 118 timing-repair, 32 clock buffers, 164 tap cells) |
| Core Utilisation | `50.8 %` |
| Worst Setup / Hold Slack | `+11.113 ns` / `+0.106 ns` |
| Estimated $F_{\max}$ | ~112.5 MHz (slow) to ~174.0 MHz (fast) |
| Magic + KLayout DRC | `0` / `0` |
| Netgen LVS / Antenna / PDN | `0` errors (`Circuits match uniquely`) / `0` / `0` |
| Total Power | `0.400 mW` |

---

## 12. Troubleshooting

| Symptom | Cause / Solution |
| --- | --- |
| `librelane: command not found` | You are outside the Nix shell. Run `nix-shell ~/librelane/shell.nix` first. |
| `experimental Nix feature 'nix-command' is disabled` | Add the three `extra-*` lines from [10.3](#103-install-nix) to `/etc/nix/nix.conf` and run `sudo pkill nix-daemon`. |
| Nix daemon fails right after install on WSL | `systemd` is not active. Add `[boot]\nsystemd=true` to `/etc/wsl.conf`, run `wsl --shutdown` in PowerShell, and reopen Ubuntu. |
| `bash: $'\r': command not found` | Shell script has Windows CRLF line endings. Run `sed -i 's/\r$//' scripts/*.sh` (note `.gitattributes` prevents this on fresh clones). |
| Very slow builds or `I/O error` under `/mnt/d` | Cross-OS 9p filesystem overhead on WSL. Copy the repo into `~/` inside WSL and build there. |
| First run pauses while fetching PDK | Downloading `sky130A` (~2 GB) into `~/.ciel`. Wait or rerun; ensure ~20 GB free disk space. |
| `[PAD-0002] ... touching, but connected to different nets` | Adjacent sky130 pads require `R180` orientation. Keep `PAD_CFG: "dir::pad_cfg.tcl"` in `config.yaml`. |
| `Module sky130_ef_io__... does not have a port named ...` | Pad Liberty views omit `pg_pin` power ports during Yosys read. Keep `EXTRA_VERILOG_MODELS` pointing at `rtl/pads/sky130_pad_blackbox.sv`. |
| Magic errors when reading pad GDS | Pinned sky130 pad GDS has non-fatal boundary warnings in unused analogue cells (`MAGIC_CAPTURE_ERRORS: false` handles this). |
| Large DRC/LVS/PDN error counts in Chip flow | Expected with this PDK pad view; see [11.1](#111-full-chip-result-current-default-runschip-final). Switch to `Classic` on `mpu_top` for clean core-only sign-off. |
| KLayout GUI does not open | Windows 11 uses WSLg automatically; Windows 10 needs an X server (e.g. VcXsrv). Otherwise open `final/gds/chip_top.gds` with Windows KLayout. |
| Quartus `Specified license is not valid` | Install a valid Quartus license or use Quartus Prime Lite (free for Cyclone IV devices). |
| Testbench hangs | Ensure `CLK_FREQ` and `BAUD_RATE` match between DUT and testbench; the testbench derives bit timing from those parameters. |

---

## 13. Suggested Reading Order

Read the RTL files in this order—each file introduces one new concept and only depends on the ones before it:

1. [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) — Parameterised ports, packed 2-D arrays, pure combinational logic.
2. [`rtl/operator/operator_shift.sv`](rtl/operator/operator_shift.sv) — `generate` loops (`for (genvar ...)`) and output bit-width expansion.
3. [`rtl/uart/uart_baud.sv`](rtl/uart/uart_baud.sv) — Clock division with integer rounding and single-cycle tick pulses.
4. [`rtl/uart/uart_rx.sv`](rtl/uart/uart_rx.sv) — Two-stage synchroniser, 16× oversampling, FSM design, `valid/ready` handshaking.
5. [`rtl/uart/uart_tx.sv`](rtl/uart/uart_tx.sv) — Bit-tick division, LSB-first serialisation, parity generation.
6. [`rtl/mpu_top.sv`](rtl/mpu_top.sv) — Top-level protocol FSM, matrix storage, wiring all submodules together.
7. [`rtl/chip_top.sv`](rtl/chip_top.sv) — Wrapping the core in physical sky130A I/O pads and power domains for full-die tape-out.

**Suggested hands-on experiments once you finish reading:**
- Change `ROWS` and `COLS` to `4` and compare synthesis cell count, area, and $F_{\max}$ in LibreLane (`--run-tag rows4`).
- Enable even parity (`UART_PARITY = 2`) and two stop bits (`UART_STOP_BITS = 2`), verify with `gen_vectors.py` and simulation.
- Widen matrix elements from 1 bit to 4 or 8 bits (remembering to widen the multiplier output to `2 * DATA_W`).

---

## 14. Documentation Index

| Document | Content |
| --- | --- |
| [`README.zh-Hant.md`](README.zh-Hant.md) | Traditional Chinese version of this README |
| [`docs/protocol.md`](docs/protocol.md) | Complete UART wire protocol, timing math, FSM states, and host integration |
| [`docs/protocol.zh-Hant.md`](docs/protocol.zh-Hant.md) | Traditional Chinese version of the protocol reference |
| [`asic/librelane/config.yaml`](asic/librelane/config.yaml) | Commented LibreLane Chip-flow configuration (`DELAY 0`) |
| [`asic/librelane/config.example.yaml`](asic/librelane/config.example.yaml) | Standalone Chip-flow configuration (`AREA 0`) |
| [`asic/librelane/pad_cfg.tcl`](asic/librelane/pad_cfg.tcl) | Pad-ring placement script with sky130 `R180` rotations |
| [`rtl/pads/sky130_pad_blackbox.sv`](rtl/pads/sky130_pad_blackbox.sv) | Synthesis-only pad pin declarations |
| [`tb/pdk_io_stubs.sv`](tb/pdk_io_stubs.sv) | Behavioural pad models for simulation & Verilator |
| [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) | Quartus project settings & pin template |
