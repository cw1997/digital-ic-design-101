# Digital IC Design 101 — UART Matrix-Product Accelerator

A small, fully self-contained SystemVerilog project that walks the complete digital
design flow on one piece of RTL: **verification → FPGA prototyping → GDSII**.

The chip receives two 1-bit matrices over a UART link, computes their element-wise
(Hadamard) product, and streams the result back to the host. Nothing is hidden behind
generators or vendor IP: every line of RTL is hand-written and small enough to read in
an evening.

**English** | [繁體中文](README.zh-Hant.md)

| Check | Result |
| --- | --- |
| Simulation (Icarus Verilog 12, 4 testbenches) | 4/4 pass, 0 failures |
| Lint (Verilator 5.x) | No errors, no warnings |
| sky130A sign-off (LibreLane) | DRC 0, LVS "Circuits match uniquely", antenna 0 |
| Timing @ 50 MHz, sky130_fd_sc_hd | Worst setup slack +11.11 ns, worst hold +0.11 ns |

---

## Table of contents

1. [What the design does](#1-what-the-design-does)
2. [What you will learn](#2-what-you-will-learn)
3. [Repository layout](#3-repository-layout)
4. [Project at a glance](#4-project-at-a-glance)
5. [Quick start: simulate in five minutes](#5-quick-start-simulate-in-five-minutes)
6. [Communication protocol](#6-communication-protocol)
7. [Parameters](#7-parameters)
8. [Architecture](#8-architecture)
9. [FPGA flow (Quartus)](#9-fpga-flow-quartus)
10. [ASIC flow: from RTL to GDSII with LibreLane](#10-asic-flow-from-rtl-to-gdsii-with-librelane)
11. [Reference results](#11-reference-results)
12. [Troubleshooting](#12-troubleshooting)
13. [Learning path](#13-learning-path)
14. [Documentation index](#14-documentation-index)

---

## 1. What the design does

```text
Host ──UART──► uart_rx ──► frame FSM ──► matrix A/B buffers ──► operator_and ──► uart_tx ──UART──► Host
                                                                   C = A & B
```

1. The host sends a frame starting with a start-of-frame byte `0xA5`, followed by
   every element of matrix **A** and then every element of matrix **B**.
2. The chip stores both matrices, computes `C[r][c] = A[r][c] & B[r][c]`, and replies
   with `0x5A` followed by the result elements.

Because the teaching data width is **1 bit**, the element-wise product reduces to a
bitwise AND. The name "Hadamard product" is kept deliberately: it is the correct term
for an element-wise product, and it generalises directly to wider data if you widen
the datapath.

Everything is parameterised — matrix dimensions, clock frequency, baud rate, data
bits, parity, stop bits, and the two frame markers — and **one RTL source set feeds
both the FPGA and the ASIC flow**.

## 2. What you will learn

| Stage | Skills exercised | Where |
| --- | --- | --- |
| RTL design | Parameterised packed 2-D arrays, `generate` loops, FSMs, valid/ready handshakes, CDC-safe synchronisers | `rtl/` (design top: `rtl/mpu_top.sv`) |
| Verification | Self-checking testbenches, bit-banged UART stimulus, golden models, protocol monitors | `tb/` |
| Static checks | Verilator lint, timing-construct checks | `scripts/lint.sh` |
| FPGA | Synthesis, pin assignment, SDC constraints, board bring-up | `fpga/quartus/` |
| ASIC | Yosys synthesis, floorplan, placement, CTS, routing, DRC/LVS/STA sign-off, GDSII stream-out | `asic/librelane/` |

## 3. Repository layout

```
.
├── rtl/
│   ├── mpu_top.sv                # Design top: protocol FSM + datapath (module "mpu_top")
│   ├── operator/operator_and.sv  # Element-wise 1-bit matrix product
│   ├── operator/operator_shift.sv# Element-wise 1-bit shift (alternative operator)
│   └── uart/                     # uart_baud.sv, uart_rx.sv, uart_tx.sv
├── tb/
│   ├── tb_operator_and.sv        # 2x2 and 3x2 element-wise product
│   ├── tb_operator_shift.sv      # 2x2 and 3x2 element-wise shift
│   ├── tb_uart.sv                # 8N1 / 7-odd-2 / 8-even-1 + loopback
│   └── tb_mpu_top.sv             # Full-chain, bit-banging, golden-model test
├── fpga/quartus/                 # mpu.qpf / mpu.qsf / mpu.sdc
├── asic/librelane/
│   ├── config.yaml               # LibreLane (OpenLane 2 successor) sign-off configuration
│   └── config.fast.yaml          # Overrides that skip sign-off steps for fast iteration
├── scripts/
│   ├── run_sim.sh                # Run every testbench with Icarus Verilog
│   ├── lint.sh                   # Verilator lint for RTL and testbenches
│   └── gen_vectors.py            # Golden model: what to send, what to expect
├── docs/
│   ├── protocol.md               # Frame layout, timing, handshake conventions
│   └── protocol.zh-Hant.md       # Traditional Chinese version of the protocol reference
├── .gitattributes                # Forces LF endings on scripts and sources
└── README.zh-Hant.md             # Traditional Chinese version of this document
```

`mpu_top.sv` sits at the root of `rtl/` on purpose: the design top is the matrix
processing unit (**MPU**) of the project, it stays next to the leaf modules it
instantiates, and it keeps the `librelane`/Quartus file lists short and easy to audit.

## 4. Project at a glance

| Item | Value |
| --- | --- |
| HDL | SystemVerilog-2012 (`logic`, `always_ff`, packed arrays, `generate`) |
| Top module / file | `mpu_top` / `rtl/mpu_top.sv` (matrix processing unit) |
| Default matrix | 2 × 2, 1-bit elements |
| Default UART | 115200 8N1, LSB first, 16× oversampling |
| Default clock | 50 MHz (`CLOCK_PERIOD = 20 ns`) |
| Simulators | Icarus Verilog 12 (`-g2012`), Verilator 5.x |
| FPGA target | Intel Cyclone IV E `EP4CE6E22C8`, Quartus II 13.1+ |
| ASIC PDK | sky130A, standard cells `sky130_fd_sc_hd` |
| ASIC flow | LibreLane (Nix), `meta.version: 2`, Classic flow |

## 5. Quick start: simulate in five minutes

Linux, macOS and WSL share the same two commands.

```bash
# Debian / Ubuntu / WSL
sudo apt-get update && sudo apt-get install -y iverilog

# From the repository root
bash scripts/run_sim.sh
```

Expected tail of the output:

```text
[PASS ] tb_operator_and: ALL TESTS PASSED
[PASS ] tb_operator_shift: ALL TESTS PASSED
[PASS ] tb_uart: ALL TESTS PASSED
[PASS ] tb_mpu_top: ALL TESTS PASSED
All testbenches finished.
```

Every testbench is self-checking: a mismatch prints `[FAIL ]`/`[ERROR]` with the
offending value, and the final line reports `ALL TESTS PASSED` or the number of failed
checks (`SUMMARY failures=N`). Nothing is inspected by eye.

Two more useful commands:

```bash
# Lint only (no C++ compiler needed)
bash scripts/lint.sh

# Golden model: choose inputs, get the bytes to send and the bytes to expect
python3 scripts/gen_vectors.py --rows 2 --cols 2 --matrix-a 1011 --matrix-b 0111
```

```text
Matrix A (2x2, row-major): 1011
Matrix B (2x2, row-major): 0111
Result C = A & B           : 0011

TX payload (host -> chip), 9 bytes: A5 01 00 01 01 00 01 01 01
RX payload (chip -> host), 5 bytes: 5A 00 00 01 01
```

> **Windows without WSL.** Install MSYS2, then
> `pacman -S mingw-w64-ucrt-x86_64-iverilog` and run the scripts from the MSYS2 shell.
> Installing WSL is still recommended, because the ASIC flow requires Linux anyway
> (see [section 10.2](#102-windows-install-wsl-2-from-scratch)).

## 6. Communication protocol

### 6.1 Frame layout

One input frame, `1 + 2·ROWS·COLS` bytes:

| Index | 0 | 1 … ROWS·COLS | ROWS·COLS+1 … 2·ROWS·COLS |
| --- | --- | --- | --- |
| Meaning | `SOF_IN` (`0xA5`) | matrix A, row-major | matrix B, row-major |

One output frame, `1 + ROWS·COLS` bytes:

| Index | 0 | 1 … ROWS·COLS |
| --- | --- | --- |
| Meaning | `SOF_OUT` (`0x5A`) | matrix C, row-major |

Each matrix element travels in **bit 0 of one UART byte**; the upper bits are ignored
on reception and driven to 0 on transmission. Elements are ordered row by row (first
row left to right, then the second row, and so on).

### 6.2 Worked example (default 2 × 2)

`A = [1 0; 1 1]`, `B = [0 1; 1 1]`, so `C = [0 0; 1 1]`:

```text
Host -> chip : A5 01 00 01 01 00 01 01 01
Chip -> host : 5A 00 00 01 01
```

### 6.3 UART line format

```text
idle(1) | start(0) | D0 | D1 | … | D(DATA_BITS-1) | [parity] | stop(1)[, stop(1)]
```

| Parameter | Range | Notes |
| --- | --- | --- |
| `UART_DATA_BITS` | 5 … 9 | Default 8 |
| `UART_PARITY` | 0 / 1 / 2 | None / odd / even |
| `UART_STOP_BITS` | 1 / 2 | Stop-bit count |

The receiver oversamples the line 16× and samples each field at its centre; the
transmitter derives its bit tick from the same divider, so both ends of the link can
never drift apart by rounding differently. Full timing details, handshake rules and the
FSM state list are in [`docs/protocol.md`](docs/protocol.md)
([繁體中文](docs/protocol.zh-Hant.md)).

## 7. Parameters

| Module | Parameter | Default | Meaning |
| --- | --- | --- | --- |
| `mpu_top` | `ROWS` / `COLS` | 2 / 2 | Matrix dimensions |
| | `CLK_FREQ` | 50_000_000 | Input clock, Hz |
| | `BAUD_RATE` | 115200 | UART baud rate |
| | `UART_DATA_BITS` | 8 | Data bits per character |
| | `UART_PARITY` | 0 | 0 = none, 1 = odd, 2 = even |
| | `UART_STOP_BITS` | 1 | 1 or 2 |
| | `SOF_IN` / `SOF_OUT` | `0xA5` / `0x5A` | Frame markers |
| `uart_rx` / `uart_tx` | `CLK_FREQ`, `BAUD_RATE`, `DATA_BITS`, `PARITY`, `STOP_BITS`, `OVERSAMPLE` | — | Same meaning as above; `OVERSAMPLE = 16` |
| `operator_and` | `ROWS`, `COLS` | 2, 2 | Matrix dimensions (1-bit elements) |
| `operator_shift` | `ROWS`, `COLS` | 2, 2 | Matrix dimensions (2-bit results) |

Change the defaults in `rtl/mpu_top.sv`, or instantiate `mpu_top` from a thin wrapper that
overrides the parameters. Keep `CLK_FREQ`/`BAUD_RATE` in sync with
`fpga/quartus/mpu.sdc` and `asic/librelane/config.yaml` (`CLOCK_PERIOD`).

## 8. Architecture

| File | Module | Responsibility |
| --- | --- | --- |
| `rtl/mpu_top.sv` | `mpu_top` | Frame FSM, byte packing/unpacking, matrix buffers, handshakes to the UART and the operator |
| `rtl/uart/uart_baud.sv` | `uart_baud` | `CLK_FREQ / (BAUD_RATE × OVERSAMPLE)` tick generator |
| `rtl/uart/uart_rx.sv` | `uart_rx` | Two-stage synchroniser, start-bit detection, centre sampling, framing/parity errors |
| `rtl/uart/uart_tx.sv` | `uart_tx` | Bit-tick generation, LSB-first shifting, parity insertion, busy flag |
| `rtl/operator/operator_and.sv` | `operator_and` | Combinational: `C = A & B` element-wise, no clock, no valid, no latency |
| `rtl/operator/operator_shift.sv` | `operator_shift` | Combinational 1-bit shift operator, 2-bit results (not instantiated by `mpu_top`) |

Top-level FSM:

```text
S_WAIT_SOF → S_LOAD_A → S_LOAD_B → S_SEND_SOF → S_SEND_DATA → S_WAIT_SOF
```

Conventions used throughout the RTL:

- **valid/ready** wherever a byte crosses a module boundary; nothing is dropped when
  the consumer is not ready. The operator needs no handshake at all, because it is
  combinational logic fed by registers the FSM already owns.
- **One combinational path between modules**: `operator_and` reading the matrix
  buffers. Everything else that crosses a boundary is registered or hand-shaken.
- **FSM states are `typedef enum` values.** All three state machines declare
  `typedef enum logic [2:0]`, so state names, encodings and `case` labels cannot
  drift apart, and simulation sees exactly the 3-bit encoding Yosys synthesises.
- **Single clock domain.** `serial_rx_i` is synchronised inside `uart_rx`; no other
  signal crosses a clock boundary.
- **No vendor primitives.** The same RTL elaborates in Icarus Verilog, Verilator,
  Quartus and Yosys.

> **Teaching note.** With 1-bit elements, the "product" is an AND. If you widen the
> data, extend the operands to `2·DATA_W` before multiplying — Verilog truncates
> `8 bit * 8 bit` back to 8 bits otherwise.

## 9. FPGA flow (Quartus)

1. Open `fpga/quartus/mpu.qpf` with Quartus II 13.1 or Quartus Prime (Lite is enough).
2. Uncomment and adapt the pin assignments in `mpu.qsf` for your board. The template
   assumes a DE0-Nano class board: 50 MHz on `PIN_R9`, reset on `PIN_L3`, UART RX/TX on
   `PIN_T9`/`PIN_R8` wired to a USB-to-TTL adapter.
3. `Processing → Start Compilation`, then program the device with the Programmer.
4. Open a serial terminal at **115200 8N1**, send `A5 01 00 01 01 00 01 01 01` as hex
   (or use the wire-level bit string from `gen_vectors.py`) and confirm the reply
   `5A 00 00 01 01`.

`fpga/quartus/mpu.sdc` constrains the 50 MHz clock plus input/output delays for the
asynchronous reset, UART RX and the status outputs. If Quartus reports
`Specified license is not valid for this machine`, install a valid license file before
compiling; the Lite edition covers Cyclone IV devices.

The status outputs are handy on a board: `frame_busy_o`, `frame_done_o` (one-cycle
pulse), `uart_rx_error_o` (latched framing/parity error) and `uart_tx_busy_o`.

## 10. ASIC flow: from RTL to GDSII with LibreLane

LibreLane is the open-source successor of OpenLane 2. It drives Yosys, OpenROAD, Magic,
KLayout, Netgen and friends through a single YAML file and produces a sky130 GDSII plus
DRC/LVS/STA sign-off reports.

- Official documentation: <https://librelane.readthedocs.io/en/latest/>
- Nix installation guide: <https://librelane.readthedocs.io/en/latest/installation/nix_installation/index.html>

Budget roughly **20 GB of free disk** (Nix store ~3 GB, sky130 PDK ~2 GB, run
directories a few hundred MB), 8 GB RAM minimum / 16 GB recommended, and a
4-core CPU.

### 10.1 Which path should I take?

| Your machine | Path |
| --- | --- |
| Windows 10 (2004+) or Windows 11 | **WSL 2 + Ubuntu → Nix → LibreLane** ([10.2](#102-windows-install-wsl-2-from-scratch), [10.3](#103-install-nix), [10.4](#104-install-librelane)) |
| macOS 15 (Sequoia) or later | **Nix → LibreLane** ([10.3](#103-install-nix), [10.4](#104-install-librelane)) |
| Ubuntu 22.04+ / other Linux | **Nix → LibreLane** ([10.3](#103-install-nix), [10.4](#104-install-librelane)) |
| No Nix allowed, or corporate laptop | Docker image described in the LibreLane docs (add `--dockerized` to the run command) |

### 10.2 Windows: install WSL 2 from scratch

This turns a stock Windows installation into a Linux development machine. No prior
Linux knowledge is required.

**Requirements:** Windows 10 version 2004 (build 19041) or newer, or Windows 11;
virtualisation enabled in the BIOS/UEFI (`SVM`/`VT-x`).

1. **Check your Windows version.** Press `Win+R`, type `winver`, and confirm build
   19041 or higher.
2. **Open PowerShell as Administrator** (right-click the Start button →
   *Terminal (Admin)* / *Windows PowerShell (Admin)*).
3. **Install WSL and Ubuntu in one step:**

   ```powershell
   wsl --install -d Ubuntu
   ```

   On older Windows 10 builds this command may not exist; in that case run

   ```powershell
   dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart
   dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart
   ```

   then reboot, install the [WSL 2 kernel update](https://wslstorestorage.blob.core.windows.net/wslblob/wsl_update_x64.msi),
   and run `wsl --set-default-version 2` followed by `wsl --install -d Ubuntu`.

4. **Reboot** when Windows asks for it, then launch **Ubuntu** from the Start menu.
   The first launch asks for a UNIX username and password (the password is invisible
   while typing — that is normal). This account is unrelated to your Windows account.
5. **Verify that WSL 2 is in use:**

   ```powershell
   wsl --list --verbose
   ```

   ```text
     NAME      STATE           VERSION
   * Ubuntu    Running         2
   ```

   If `VERSION` shows `1`, convert it: `wsl --set-version Ubuntu 2`.
6. **Enable systemd inside WSL.** Nix's daemon needs it. Create or edit
   `/etc/wsl.conf` inside Ubuntu:

   ```bash
   sudo tee /etc/wsl.conf >/dev/null <<'EOF'
   [boot]
   systemd=true

   [interop]
   appendWindowsPath=true
   EOF
   ```

   Then, from PowerShell: `wsl --shutdown`, reopen Ubuntu, and check:

   ```bash
   systemctl is-system-running   # "running" or "degraded" is fine
   ```

7. **Install the base tools** inside Ubuntu:

   ```bash
   sudo apt-get update && sudo apt-get upgrade -y
   sudo apt-get install -y git curl wget build-essential python3 python3-pip
   ```

8. **Get the project.** Two options:

   ```bash
   # Option A: work directly on the Windows drive (simplest, I/O is slower)
   cd /mnt/d/GitHub/cw1997/digital-ic-design-101

   # Option B: copy into the Linux filesystem (noticeably faster builds)
   git clone <your-fork-url> ~/digital-ic-design-101
   cd ~/digital-ic-design-101
   ```

> **Tip.** Windows files are visible under `/mnt/c`, `/mnt/d`, … from WSL, and WSL
> files under `\\wsl$\Ubuntu\home\<user>` from Explorer. Keep generated artefacts
> (run directories) inside WSL if builds feel slow.

### 10.3 Install Nix

Nix is the package manager LibreLane is built around: it pins every EDA tool to an exact
version and pulls pre-built binaries from a binary cache, so you do not compile
Yosys/OpenROAD/KLayout yourself.

> **Do not install Nix with `apt`, `brew` or a distribution package.** Those versions
> are usually far behind and break the flake evaluation.

The official installer works the same way on WSL/Ubuntu, other Linux distributions and
macOS. In **one** command (copy the whole block, including the quoted part):

```bash
curl --proto '=https' --tlsv1.2 -fsSL https://artifacts.nixos.org/nix-installer | sh -s -- install --no-confirm --extra-conf "
    extra-substituters = https://nix-cache.fossi-foundation.org
    extra-trusted-public-keys = nix-cache.fossi-foundation.org:3+K59iFwXqKsL7BNu6Guy0v+uTlwsxYQxjspXzqLYQs=
    extra-experimental-features = nix-command flakes
"
```

What the three settings do:

- `extra-substituters` — download pre-built LibreLane tooling from the FOSSi Foundation
  cache instead of compiling it.
- `extra-trusted-public-keys` — the signing key for that cache.
- `extra-experimental-features` — enables `nix-command` and `flakes`, which the
  LibreLane flake requires.

Notes per platform:

- **Windows / WSL:** run it inside the Ubuntu terminal, not in PowerShell. Enter your
  password when `sudo` asks. Takes about five minutes. **Close the Ubuntu window and
  open a new one** afterwards so the shell picks up `/nix/...`.
- **Linux:** same command; `curl` must be installed
  (`sudo apt-get install -y curl`). Close and reopen the terminal afterwards.
- **macOS 15+:** same command in `Terminal.app`. The installer creates the `/nix`
  volume and may ask for your password and a reboot. macOS 14 and older are not
  officially supported; Intel Macs will lose support in the next major release — use a
  Linux VM or Docker in that case.

Verify the installation:

```bash
nix --version          # e.g. nix (Nix) 2.31.x
```

If you already had Nix installed, add the same three settings to `/etc/nix/nix.conf`
and restart the daemon:

```bash
sudo pkill nix-daemon
```

### 10.4 Install LibreLane

```bash
git clone https://github.com/librelane/librelane ~/librelane
nix-shell ~/librelane/shell.nix
```

The first invocation downloads about 3 GB of pre-built binaries (allow 10–20 minutes on
a home connection) and then changes the prompt to:

```text
[nix-shell:~/librelane]$
```

**Everything below must run inside that `nix-shell`.** If you open a new terminal, enter
it again with `nix-shell ~/librelane/shell.nix`.

Smoke-test the toolchain (it also fetches the sky130 PDK, a few GB):

```bash
librelane --log-level ERROR --condensed --show-progress-bar --smoke-test
```

A successful smoke test ends with `Flow complete.` and leaves a `runs/` directory inside
`~/librelane`.

### 10.5 Build this project's GDSII

```bash
# still inside the nix-shell
cd /mnt/d/GitHub/cw1997/digital-ic-design-101/asic/librelane    # or ~/digital-ic-design-101/...
librelane config.yaml
```

The flow prints a step-by-step progress bar. With the PDK cached, a full run on a
4-core machine takes roughly 1–3 minutes — most of it in global and detailed routing.
The steps you will see, in order:

| Phase | Representative steps | What happens |
| --- | --- | --- |
| Lint / checks | `verilator-lint`, `checker-*` | Verilator lint, timing-construct and warning gates |
| Synthesis | `yosys-synthesis` | RTL → gate-level netlist mapped to `sky130_fd_sc_hd` |
| Floorplan / PDN | `openroad-floorplan`, `generatepdn` | Die/core sizing, tap cells, power grid |
| Placement | `globalplacement`, `detailedplacement` | Cell placement, timing-driven repair |
| CTS | `openroad-cts` | Clock tree synthesis and skew balancing |
| Routing | `globalrouting`, `detailedrouting` | Signal routing plus antenna repair |
| Sign-off | `magic-drc`, `klayout-drc`, `netgen-lvs`, `stapostpnr` | DRC, LVS, multi-corner STA, IR drop |

Useful variants:

```bash
# Build in a copy inside WSL for faster I/O (paths inside config.yaml stay relative)
cp -r /mnt/d/GitHub/cw1997/digital-ic-design-101 ~/ && cd ~/digital-ic-design-101/asic/librelane

# Pin placement: edit asic/librelane/config.yaml, e.g. add IO_PIN_ORDER_CFG: dir::pin_order.cfg
# Custom run name (useful when comparing parameter sets)
librelane --run-tag rows4 config.yaml
```

Docker instead of Nix? Run the same command with `--dockerized` from the LibreLane
Docker image; no `nix-shell` is needed there.

#### Build speed and iteration profiles

Measured on this repository (2 × 2 design, sky130A cached, 32-thread machine,
LibreLane 3.0.17, `--condensed`). Same RTL in all three cases:

| Profile | Command | Steps run | Wall time |
| --- | --- | --- | --- |
| Synthesis only (syntax, cell count, area) | `librelane -T Yosys.Synthesis config.yaml` | 6 | **5.5 s** |
| Fast layout (GDS + timing, no sign-off) | `librelane config.yaml config.fast.yaml` | 61 | **55 s** |
| Sign-off (adds DRC, LVS, XOR, IR drop) | `librelane config.yaml` | 76 | **73 s** |

[`config.fast.yaml`](asic/librelane/config.fast.yaml) flips the "run this step?"
flags for steps that only verify or polish a layout that has already been built:
Magic/KLayout DRC, LVS, KLayout XOR, antenna repair, fill insertion, IR-drop
report, and the in-flow Verilator lint (use `scripts/lint.sh` instead — it is
more informative). Every step that *builds* the layout still runs, so a fast run
yields the same netlist, placement, routing, GDS and multi-corner STA; only the
sign-off reports are missing, and deliverables differ where the skipped
post-processing would have added something (fill cells, antenna diodes).

Two rules when trimming further:

- keep `RUN_SPEF_EXTRACTION` (RCX) on — `STAPostPNR` consumes its output and the
  flow aborts without it;
- do not disable `RUN_POST_CTS_RESIZER_TIMING` / `RUN_POST_GPL_DESIGN_REPAIR`.
  They cost only ~9 s together and are what keep the reported timing
  representative of a sign-off run.

For reference, the time in a sign-off run goes roughly: detailed routing 12 s,
CTS 7 s, KLayout DRC 5 s, post-CTS resizing 4 s, placement repair 3 s, KLayout XOR
2.5 s, Yosys 2.5 s, Magic DRC 2 s, and under 2 s for each remaining step.

### 10.6 Inspect the results

Every run creates `runs/RUN_<timestamp>/` next to `config.yaml`. The deliverables live
in `final/`:

| Path | Content |
| --- | --- |
| `final/gds/mpu_top.gds` | **GDSII layout** — the tape-out artefact |
| `final/lef/mpu_top.lef`, `final/def/` | Abstract and detailed layout views for integration |
| `final/nl/mpu_top.nl.v`, `final/pnl/` | Gate-level netlist (with power pins for `pnl`) |
| `final/sdc/`, `final/spef/`, `final/lib/` | Timing constraints, parasitics, timing library |
| `final/metrics.json`, `final/metrics.csv` | Area, timing, power and sign-off metrics |
| `final/render/` | PNG renderings of the layout |

View the layout in KLayout (inside the nix-shell):

```bash
librelane --last-run --flow openinklayout config.yaml
```

Windows 11 ships WSLg, so KLayout opens as a normal window. On Windows 10 you need an
X server (e.g. VcXsrv) or you can copy `mpu_top.gds` to Windows and open it with the KLayout
Windows build.

Sign-off reports to read:

- DRC: `runs/RUN_*/<nn>-magic-drc/reports/`, `<nn>-klayout-drc/report/`
- LVS: `runs/RUN_*/<nn>-netgen-lvs/netgen-lvs.log` → look for
  `Circuits match uniquely.`
- STA: `runs/RUN_*/<nn>-openroad-stapostpnr/summary.rpt`
- Overall log: `runs/RUN_*/flow.log`, plus `error.log` / `warning.log`

## 11. Reference results

Measured on this repository (2 × 2 matrices, 50 MHz target, sky130A `sky130_fd_sc_hd`,
Classic flow, `FP_CORE_UTIL: 35`, `PL_TARGET_DENSITY: 0.40`):

| Metric | Value |
| --- | --- |
| Die area | 118.76 µm × 129.48 µm (≈ 0.015 mm²) |
| Standard-cell instances | 622 (78 sequential, 380 combinational, 164 tap) |
| Core utilisation | 50.8 % |
| Worst setup slack | +11.11 ns (`max_ss_100C_1v60`) |
| Worst hold slack | +0.11 ns (`min_ff_n40C_1v95`) |
| Clock skew after CTS | ≤ 0.41 ns worst case, 0 setup/hold violations |
| DRC (Magic + KLayout) | 0 violations |
| LVS (Netgen) | Circuits match uniquely |
| Antenna violations | 0 |
| Total power (default activity) | ≈ 0.40 mW |

The 622 cells are what is left after the cleanup pass: the operator is a single
level of AND gates instead of a registered stage with its own valid flop, and the
two FSM counters are `$clog2`-wide instead of 32-bit integers.

Numbers shift slightly with LibreLane versions, PDK revisions and parameter changes —
always trust the `metrics.json` of your own run.

## 12. Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| `librelane: command not found` | You are outside the nix-shell. Run `nix-shell ~/librelane/shell.nix` first. |
| `error: experimental Nix feature 'nix-command' is disabled` | The installer ran without the extra settings. Add the three `extra-*` lines to `/etc/nix/nix.conf`, then `sudo pkill nix-daemon`. |
| `warning: setlocale: cannot change locale (en_US.UTF-8)` | Missing locale archive. `sudo apt-get install -y locales`, `sudo dpkg-reconfigure locales` (select `en_US.UTF-8`), `sudo locale-gen`, then `export LOCALE_ARCHIVE=/usr/lib/locale/locale-archive`. |
| Nix daemon errors right after installing | systemd is not running in WSL. Set `[boot] systemd=true` in `/etc/wsl.conf`, `wsl --shutdown`, reopen Ubuntu. |
| `bash: $'\r': command not found` | The shell script has CRLF endings. `.gitattributes` in this repository prevents it; otherwise run `sed -i 's/\r$//' scripts/*.sh`. |
| Builds crawl or `Input/output error` on `/mnt/d` | Windows-drive I/O through 9p is slow. Copy the repository into the Linux home (`cp -r /mnt/d/... ~/`) and rerun. |
| Flow stops on the first run while fetching the PDK | It is downloading sky130A into `~/.ciel` (several GB). Re-run; the download resumes. Check free disk space. |
| `[GPL-0302] Target density ... is too low` | Harmless for a small design; raise `PL_TARGET_DENSITY` (e.g. 0.5) if you want it gone. |
| KLayout does not open | No GUI backend: Windows 10 needs an X server, Windows 11 has WSLg. Alternatively open `final/gds/mpu_top.gds` with the KLayout Windows build. |
| `Specified license is not valid for this machine` (Quartus) | Install a valid Quartus license, or use Quartus Prime Lite for Cyclone IV. |
| Testbench hangs instead of finishing | Check `CLK_FREQ`/`BAUD_RATE` consistency between DUT and testbench; the TB computes its bit period from those parameters. |

## 13. Learning path

Read the RTL in this order — each file only depends on the ones before it:

1. `rtl/operator/operator_and.sv` — parameterised ports and packed 2-D arrays in
   their simplest form: one continuous assignment, no state.
2. `rtl/operator/operator_shift.sv` — per-element shifting, `generate` loops and
   result width.
3. `rtl/uart/uart_baud.sv` — divider arithmetic and single-cycle ticks.
4. `rtl/uart/uart_rx.sv` — synchroniser, oversampling, FSM, valid/ready.
5. `rtl/uart/uart_tx.sv` — bit ticks, LSB-first shifting, parity generation.
6. `rtl/mpu_top.sv` — frame FSM, byte packing/unpacking, module handshakes.

Once those six files are clear, the natural next steps are: change `ROWS`/`COLS` to
4 × 4 and compare area and timing in LibreLane (`--run-tag rows4`), switch to even
parity with two stop bits, widen the datapath past 1 bit, or replace the UART framing
with a streaming interface.

## 14. Documentation index

| Document | Content |
| --- | --- |
| [`README.zh-Hant.md`](README.zh-Hant.md) | Traditional Chinese translation of this README |
| [`docs/protocol.md`](docs/protocol.md) | Frame layout, UART timing, valid/ready rules, parameter examples |
| [`docs/protocol.zh-Hant.md`](docs/protocol.zh-Hant.md) | Traditional Chinese version of the protocol reference |
| [`asic/librelane/config.yaml`](asic/librelane/config.yaml) | Commented LibreLane configuration for this design |
| [`asic/librelane/config.fast.yaml`](asic/librelane/config.fast.yaml) | Speed profile: skips sign-off-only steps for fast RTL iteration |
| [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) | Quartus settings with a commented pin-assignment template |

External references:

- LibreLane documentation — <https://librelane.readthedocs.io/en/latest/>
- LibreLane Nix installation — <https://librelane.readthedocs.io/en/latest/installation/nix_installation/index.html>
- sky130 PDK documentation — <https://skywater-pdk.readthedocs.io/>
- WSL installation — <https://learn.microsoft.com/windows/wsl/install>
