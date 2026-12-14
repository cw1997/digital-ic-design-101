# 數位 IC 設計 101 — UART 矩陣乘積加速器

這是一個小型、完全自包含的 SystemVerilog 專案，用同一份 RTL 走完數位設計的完整流程：
**驗證 → FPGA 原型 → 全晶片 GDSII**。ASIC 路徑現在使用 LibreLane 的 **Chip flow**：
MPU 核心被包在 sky130A 焊墊環內，搭配獨立電源焊墊，再完成繞線與 GDSII 產出。

晶片透過 UART 接收兩個 1 位元矩陣，計算逐元素（Hadamard）乘積，再把結果串流回主機。
沒有任何程式碼產生器或廠商 IP 藏在背後：每一行 RTL 都是手寫的，份量小到一個晚上就能讀完。

[English](README.md) | **繁體中文**

| 檢查項目 | 結果 |
| --- | --- |
| 模擬（Icarus Verilog 12，5 個 testbench） | 5/5 通過，0 失敗 |
| Lint（Verilator 5.x） | 無錯誤、也無警告 |
| sky130A Chip flow（LibreLane 3.0.17） | 完整晶粒 GDS 已產出、83 步、RCX/STA 完成 |
| 焊墊環簽核 | 此 PDK 版本有已知焊墊視圖問題：DRC/LVS 報告保留但未全數通過（見 [11](#11-參考結果)） |
| 僅核心的 Classic flow（舊版） | DRC 0、LVS「Circuits match uniquely」、天線違規 0 |
| 50 MHz 時序（sky130_fd_sc_hd） | Chip setup +10.99 ns / hold +0.10 ns；Classic setup +11.11 ns / hold +0.11 ns |

---

## 目錄

1. [這個設計在做什麼](#1-這個設計在做什麼)
2. [你會學到什麼](#2-你會學到什麼)
3. [專案結構](#3-專案結構)
4. [專案概覽](#4-專案概覽)
5. [快速開始：五分鐘完成模擬](#5-快速開始五分鐘完成模擬)
6. [通訊協定](#6-通訊協定)
7. [參數](#7-參數)
8. [架構說明](#8-架構說明)
9. [FPGA 流程（Quartus）](#9-fpga-流程quartus)
10. [ASIC 流程：用 LibreLane 從 RTL 走到全晶片 GDSII](#10-asic-流程用-librelane-從-rtl-走到全晶片-gdsii)
11. [參考結果](#11-參考結果)
12. [疑難排解](#12-疑難排解)
13. [學習路徑](#13-學習路徑)
14. [文件索引](#14-文件索引)

---

## 1. 這個設計在做什麼

```text
焊墊 ──► chip_top ──► uart_rx ──► 訊框狀態機 ──► 矩陣 A/B 緩衝區 ──► operator_and ──► uart_tx ──► 焊墊
         (I/O 環)                                          C = A & B
```

1. 主機送出一個以訊框起始位元組 `0xA5` 開頭的訊框，接著依序送出矩陣 **A** 的所有元素，
   再送出矩陣 **B** 的所有元素。
2. 晶片儲存兩個矩陣，計算 `C[r][c] = A[r][c] & B[r][c]`，然後回覆 `0x5A` 與結果元素。

由於教學用的資料寬度是 **1 位元**，逐元素乘積退化為位元 AND。這裡刻意保留
「Hadamard 乘積」這個名稱：它是逐元素乘積的正確術語，只要把資料通路加寬，
就能直接推廣到更寬的資料。

所有東西都可參數化 — 矩陣維度、時脈頻率、鮑率、資料位元數、奇偶校驗、停止位，以及兩個
訊框標記 — 而且**同一份 RTL 同時餵給 FPGA 與 ASIC 流程**。

## 2. 你會學到什麼

| 階段 | 練習到的技能 | 位置 |
| --- | --- | --- |
| RTL 設計 | 參數化的 packed 二維陣列、`generate` 迴圈、狀態機、valid/ready 握手、跨時脈域安全的同步器 | `rtl/`（核心：`rtl/mpu_top.sv`，全晶片：`rtl/chip_top.sv`） |
| 驗證 | 自檢測 testbench、位元級 UART 激勵、黃金模型、協定監測器、焊墊層wrapper 測試 | `tb/` |
| 靜態檢查 | Verilator lint、時序建構檢查 | `scripts/lint.sh` |
| FPGA | 合成、腳位指定、SDC 時序約束、上板 | `fpga/quartus/` |
| ASIC | Yosys 合成、焊墊環、平面規劃、置放、時脈樹合成、繞線、RCX/STA、GDSII 產出與簽核報告 | `asic/librelane/` |

## 3. 專案結構

```
.
├── rtl/
│   ├── chip_top.sv               # 全晶片頂層：8 個 GPIO 焊墊 + 4 個電源焊墊 + mpu_top
│   ├── mpu_top.sv                # 核心頂層：協定狀態機 + 資料通路（模組 "mpu_top"）
│   ├── operator/operator_and.sv  # 1 位元矩陣逐元素乘積
│   ├── operator/operator_shift.sv# 1 位元矩陣逐元素移位（替代運算器）
│   ├── uart/                     # uart_baud.sv、uart_rx.sv、uart_tx.sv
│   └── pads/sky130_pad_blackbox.sv # 僅供合成使用的 PDK 焊墊 blackbox 腳位表
├── tb/
│   ├── tb_operator_and.sv        # 2x2 與 3x2 逐元素乘積
│   ├── tb_operator_shift.sv      # 2x2 與 3x2 逐元素移位
│   ├── tb_uart.sv                # 8N1 / 7-奇-2 / 8-偶-1 + 迴路測試
│   ├── tb_mpu_top.sv             # 核心全鏈路、位元級激勵、黃金模型比對
│   ├── tb_chip_top.sv            # 通過焊墊 wrapper 的同一條鏈路測試
│   └── pdk_io_stubs.sv           # 供 Icarus/Verilator 使用的焊墊行為模型
├── fpga/quartus/                 # mpu.qpf / mpu.qsf / mpu.sdc
├── asic/librelane/
│   ├── config.yaml               # LibreLane Chip flow 設定檔（完整晶粒）
│   ├── config.example.yaml       # 採用 AREA 0 的獨立 Chip 比較設定
│   └── pad_cfg.tcl               # 本專案的焊墊環腳本，包含 sky130 R180 旋轉設定
├── scripts/
│   ├── run_sim.sh                # 用 Icarus Verilog 跑所有 testbench
│   ├── lint.sh                   # 對 RTL 與 testbench 做 Verilator lint
│   └── gen_vectors.py            # 黃金模型：該送什麼、該收到什麼
├── docs/
│   ├── protocol.md               # 訊框格式、時序、握手慣例
│   └── protocol.zh-Hant.md       # 通訊協定參考的繁體中文版
├── .gitattributes                # 強制腳本與原始碼使用 LF 換行
└── README.md                     # 本文件的全英文版
```

`mpu_top.sv` 刻意放在 `rtl/` 根目錄：它是本專案的矩陣處理器（MPU，matrix
processing unit）核心，放在它所實例化的葉層模組旁邊。`chip_top.sv` 則把這個核心包進
sky130A I/O 焊墊，供 ASIC Chip flow 使用；Quartus 仍直接合成 `mpu_top`，因為 FPGA
腳位不需要物理焊墊單元。

## 4. 專案概覽

| 項目 | 內容 |
| --- | --- |
| 硬體描述語言 | SystemVerilog-2012（`logic`、`always_ff`、packed 陣列、`generate`） |
| 核心模組／檔案 | `mpu_top` / `rtl/mpu_top.sv`（矩陣處理器） |
| 全晶片模組／檔案 | `chip_top` / `rtl/chip_top.sv`（焊墊環 + MPU 核心） |
| 預設矩陣 | 2 × 2，1 位元元素 |
| 預設 UART | 115200 8N1、LSB first、16 倍過採樣 |
| 預設時脈 | 50 MHz（`CLOCK_PERIOD = 20 ns`） |
| 模擬器 | Icarus Verilog 12（`-g2012`）、Verilator 5.x |
| FPGA 目標 | Intel Cyclone IV E `EP4CE6E22C8`，Quartus II 13.1+ |
| ASIC 製程 | [sky130A](#107-sky130a-pdk-說明)，標準元件庫 `sky130_fd_sc_hd`，I/O 細胞 `sky130_ef_io` |
| ASIC 流程 | LibreLane（Nix），`meta.version: 2`，**Chip flow**（Classic 可作為僅核心的比較版本） |

## 5. 快速開始：五分鐘完成模擬

Linux、macOS 與 WSL 都用同樣的兩道指令。

```bash
# Debian / Ubuntu / WSL
sudo apt-get update && sudo apt-get install -y iverilog

# 在專案根目錄執行
bash scripts/run_sim.sh
```

預期輸出結尾：

```text
[PASS ] tb_operator_and: ALL TESTS PASSED
[PASS ] tb_operator_shift: ALL TESTS PASSED
[PASS ] tb_uart: ALL TESTS PASSED
[PASS ] tb_mpu_top: ALL TESTS PASSED
[PASS ] tb_chip_top: ALL TESTS PASSED
All testbenches finished.
```

每個 testbench 都會自我檢查：比對不符時會印出 `[FAIL ]`/`[ERROR]` 與出錯的值，最後一行
回報 `ALL TESTS PASSED` 或失敗筆數（`SUMMARY failures=N`）。不需要靠肉眼判斷波形。

另外兩個常用指令：

```bash
# 只做 lint（不需要 C++ 編譯器）
bash scripts/lint.sh

# 黃金模型：指定輸入，取得要送的位元組與預期的回覆
python3 scripts/gen_vectors.py --rows 2 --cols 2 --matrix-a 1011 --matrix-b 0111
```

```text
Matrix A (2x2, row-major): 1011
Matrix B (2x2, row-major): 0111
Result C = A & B           : 0011

TX payload (host -> chip), 9 bytes: A5 01 00 01 01 00 01 01 01
RX payload (chip -> host), 5 bytes: 5A 00 00 01 01
```

> **不想用 WSL 的 Windows 使用者**：可安裝 MSYS2，執行
> `pacman -S mingw-w64-ucrt-x86_64-iverilog`，並在 MSYS2 shell 中跑這些腳本。
> 但仍建議安裝 WSL，因為 ASIC 流程本來就需要 Linux
> （見[第 10.2 節](#102-windows從零安裝-wsl-2)）。

## 6. 通訊協定

### 6.1 訊框格式

一個輸入訊框共 `1 + 2·ROWS·COLS` 個位元組：

| 索引 | 0 | 1 … ROWS·COLS | ROWS·COLS+1 … 2·ROWS·COLS |
| --- | --- | --- | --- |
| 意義 | `SOF_IN`（`0xA5`） | 矩陣 A，row-major | 矩陣 B，row-major |

一個輸出訊框共 `1 + ROWS·COLS` 個位元組：

| 索引 | 0 | 1 … ROWS·COLS |
| --- | --- | --- |
| 意義 | `SOF_OUT`（`0x5A`） | 矩陣 C，row-major |

每個矩陣元素都放在**某個 UART 位元組的第 0 位元**；接收時忽略其餘高位元，發送時高位元
固定為 0。元素順序為逐列（第一列由左至右，接著第二列，依此類推）。

### 6.2 完整範例（預設 2 × 2）

`A = [1 0; 1 1]`、`B = [0 1; 1 1]`，因此 `C = [0 0; 1 1]`：

```text
主機 -> 晶片 : A5 01 00 01 01 00 01 01 01
晶片 -> 主機 : 5A 00 00 01 01
```

### 6.3 UART 線路格式

```text
閒置(1) | 起始位(0) | D0 | D1 | … | D(DATA_BITS-1) | [奇偶位] | 停止位(1)[, 停止位(1)]
```

| 參數 | 範圍 | 說明 |
| --- | --- | --- |
| `UART_DATA_BITS` | 5 … 9 | 預設 8 |
| `UART_PARITY` | 0 / 1 / 2 | 無 / 奇 / 偶 |
| `UART_STOP_BITS` | 1 / 2 | 停止位個數 |

接收器以 16 倍過採樣，並在每個位元的中點取樣；發送器的位元節拍來自同一個除頻器，因此
兩端不會因為四捨五入方式不同而累積漂移。完整的時序、握手規則與狀態機列表見
[`docs/protocol.md`](docs/protocol.md)（[繁體中文](docs/protocol.zh-Hant.md)）。

## 7. 參數

| 模組 | 參數 | 預設值 | 意義 |
| --- | --- | --- | --- |
| `mpu_top` | `ROWS` / `COLS` | 2 / 2 | 矩陣維度 |
| | `CLK_FREQ` | 50_000_000 | 輸入時脈，單位 Hz |
| | `BAUD_RATE` | 115200 | UART 鮑率 |
| | `UART_DATA_BITS` | 8 | 每字元資料位元數 |
| | `UART_PARITY` | 0 | 0 = 無、1 = 奇、2 = 偶 |
| | `UART_STOP_BITS` | 1 | 1 或 2 |
| | `SOF_IN` / `SOF_OUT` | `0xA5` / `0x5A` | 訊框標記 |
| `uart_rx` / `uart_tx` | `CLK_FREQ`、`BAUD_RATE`、`DATA_BITS`、`PARITY`、`STOP_BITS`、`OVERSAMPLE` | — | 同上；`OVERSAMPLE = 16` |
| `operator_and` | `ROWS`、`COLS` | 2、2 | 矩陣維度（1 位元元素） |
| `operator_shift` | `ROWS`、`COLS` | 2、2 | 矩陣維度（2 位元結果） |

修改 `rtl/mpu_top.sv` 的預設值，或以薄薄一層 wrapper 覆寫參數來實例化 `mpu_top`。調整
`CLK_FREQ`/`BAUD_RATE` 時，記得同步修改 `fpga/quartus/mpu.sdc` 與
`asic/librelane/config.yaml` 中的 `CLOCK_PERIOD`。

## 8. 架構說明

| 檔案 | 模組 | 職責 |
| --- | --- | --- |
| `rtl/chip_top.sv` | `chip_top` | 全晶片 wrapper：8 個 GPIO 焊墊、4 個電源焊墊、焊墊環匯流排、MPU 核心實例 |
| `rtl/mpu_top.sv` | `mpu_top` | 訊框狀態機、位元組打包／解包、矩陣緩衝、與 UART 及運算器的握手 |
| `rtl/uart/uart_baud.sv` | `uart_baud` | `CLK_FREQ / (BAUD_RATE × OVERSAMPLE)` 節拍產生器 |
| `rtl/uart/uart_rx.sv` | `uart_rx` | 兩級同步器、起始位偵測、中點取樣、框架／奇偶錯誤 |
| `rtl/uart/uart_tx.sv` | `uart_tx` | 位元節拍、LSB first 移位、奇偶位插入、busy 旗標 |
| `rtl/operator/operator_and.sv` | `operator_and` | 純組合邏輯：逐元素 `C = A & B`，沒有時脈、沒有 valid、沒有延遲 |
| `rtl/operator/operator_shift.sv` | `operator_shift` | 純組合邏輯的 1 位元移位運算子，結果 2 位元（`mpu_top` 未實例化） |

頂層狀態機：

```text
S_WAIT_SOF → S_LOAD_A → S_LOAD_B → S_SEND_SOF → S_SEND_DATA → S_WAIT_SOF
```

整份 RTL 共用的慣例：

- 任何位元組跨越模組邊界時都使用 **valid/ready**；下游未就緒時不會丟掉資料。運算器本身
  不需要握手，因為它只是由狀態機擁有的暫存器推導出來的組合邏輯。
- **模組之間只有一條組合邏輯路徑**：`operator_and` 直接讀取矩陣緩衝區；其餘跨
  越邊界的都是已寄存或已握手的訊號。
- **狀態機的狀態使用 `typedef enum`。** 三個狀態機都以 `typedef enum logic [2:0]`
  宣告，狀態名稱、編碼與 `case` 標籤不會彼此脫節，模擬看到的 3 位元編碼與 Yosys
  合成出來的完全一致。
- **單一時脈域。** `serial_rx_i` 在 `uart_rx` 內部完成同步，沒有其他訊號跨越時脈邊界。
- **不使用廠商原語。** 同一份 RTL 在 Icarus Verilog、Verilator、Quartus 與 Yosys 都能
  完成 elaboration。

> **教學重點。** 元素為 1 位元時，「乘積」就是 AND。若把資料加寬，必須先把運算元擴展到
> `2·DATA_W` 再相乘，否則 Verilog 會把 `8 bit * 8 bit` 截斷回 8 位元。

## 9. FPGA 流程（Quartus）

1. 用 Quartus II 13.1 或 Quartus Prime（Lite 版即可）開啟 `fpga/quartus/mpu.qpf`。
2. 依你的開發板取消註解並調整 `mpu.qsf` 中的腳位指定。範本假設 DE0-Nano 等級的板子：
   50 MHz 時脈在 `PIN_R9`、重置在 `PIN_L3`、UART RX/TX 分別在 `PIN_T9`/`PIN_R8`，
   接上 USB-to-TTL 轉接器。
3. `Processing → Start Compilation`，再用 Programmer 燒錄。
4. 開啟序列埠終端機，設定 **115200 8N1**，以十六進位送出
   `A5 01 00 01 01 00 01 01 01`（或使用 `gen_vectors.py` 產生的線路位元字串），
   確認回覆為 `5A 00 00 01 01`。

`fpga/quartus/mpu.sdc` 約束了 50 MHz 時脈，以及非同步重置、UART RX 與狀態輸出的
輸入／輸出延遲。若 Quartus 回報 `Specified license is not valid for this machine`，
請先安裝有效的 license；Lite 版已涵蓋 Cyclone IV 元件。

狀態輸出在上板時很好用：`frame_busy_o`、`frame_done_o`（單一拍脈衝）、
`uart_rx_error_o`（鎖存的框架／奇偶錯誤）與 `uart_tx_busy_o`。

## 10. ASIC 流程：用 LibreLane 從 RTL 走到全晶片 GDSII

LibreLane 是 OpenLane 2 的開源後繼者。它透過單一 YAML 檔驅動 Yosys、OpenROAD、Magic、
KLayout、Netgen 等工具。本專案選擇 **Chip flow**（`meta.flow: Chip`），它會在 MPU 核心外
產生焊墊環、加入 seal ring／filler／density 步驟，並為 I/O 終端預留位置。舊的
**Classic flow** 只硬化核心，仍可作為比較：把 `meta.flow` 改回 `Classic` 即可。
Chip 執行會產出整顆晶粒的 sky130 GDSII 以及 DRC/LVS/STA 報告。

- 官方文件：<https://librelane.readthedocs.io/en/latest/>
- Nix 安裝指南：<https://librelane.readthedocs.io/en/latest/installation/nix_installation/index.html>

請預留約 **20 GB 可用磁碟空間**（Nix store 約 3 GB、sky130 PDK 約 2 GB、run 目錄數百 MB），
記憶體至少 8 GB（建議 16 GB），以及 4 核心 CPU。

### 10.1 該走哪條路？

| 你的機器 | 路徑 |
| --- | --- |
| Windows 10（2004+）或 Windows 11 | **WSL 2 + Ubuntu → Nix → LibreLane**（[10.2](#102-windows從零安裝-wsl-2)、[10.3](#103-安裝-nix)、[10.4](#104-安裝-librelane)） |
| macOS 15（Sequoia）以上 | **Nix → LibreLane**（[10.3](#103-安裝-nix)、[10.4](#104-安裝-librelane)） |
| Ubuntu 22.04+ / 其他 Linux | **Nix → LibreLane**（[10.3](#103-安裝-nix)、[10.4](#104-安裝-librelane)） |
| 不能裝 Nix，或是公司電腦 | LibreLane 文件所述的 Docker 映像（執行指令加上 `--dockerized`） |

### 10.2 Windows：從零安裝 WSL 2

這一節把出廠狀態的 Windows 變成一台 Linux 開發機，不需要任何 Linux 基礎。

**需求：** Windows 10 版本 2004（組建 19041）以上，或 Windows 11；主機板 BIOS/UEFI 已
開啟虛擬化（`SVM`／`VT-x`）。

1. **確認 Windows 版本。** 按 `Win+R`，輸入 `winver`，確認組建為 19041 以上。
2. **以系統管理員身分開啟 PowerShell**（在開始按鈕上按右鍵 → *終端機（系統管理員）*／
   *Windows PowerShell（系統管理員）*）。
3. **一行指令同時安裝 WSL 與 Ubuntu：**

   ```powershell
   wsl --install -d Ubuntu
   ```

   較舊的 Windows 10 組建可能沒有這個指令，此時依序執行：

   ```powershell
   dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart
   dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart
   ```

   接著重新開機、安裝 [WSL 2 核心更新](https://wslstorestorage.blob.core.windows.net/wslblob/wsl_update_x64.msi)，
   再執行 `wsl --set-default-version 2` 與 `wsl --install -d Ubuntu`。

4. Windows 要求時**重新開機**，然後從開始功能表啟動 **Ubuntu**。第一次啟動會要求 UNIX
   使用者名稱與密碼（輸入密碼時不會顯示字元，這是正常的）。這個帳號與 Windows 帳號無關。
5. **確認使用 WSL 2：**

   ```powershell
   wsl --list --verbose
   ```

   ```text
     NAME      STATE           VERSION
   * Ubuntu    Running         2
   ```

   若 `VERSION` 顯示 `1`，請轉換：`wsl --set-version Ubuntu 2`。
6. **在 WSL 內啟用 systemd。** Nix 的背景服務需要它。在 Ubuntu 內建立或編輯
   `/etc/wsl.conf`：

   ```bash
   sudo tee /etc/wsl.conf >/dev/null <<'EOF'
   [boot]
   systemd=true

   [interop]
   appendWindowsPath=true
   EOF
   ```

   接著在 PowerShell 執行 `wsl --shutdown`，重新開啟 Ubuntu，再確認：

   ```bash
   systemctl is-system-running   # 顯示 "running" 或 "degraded" 都算正常
   ```

7. **在 Ubuntu 內安裝基礎工具：**

   ```bash
   sudo apt-get update && sudo apt-get upgrade -y
   sudo apt-get install -y git curl wget build-essential python3 python3-pip
   ```

8. **取得專案。** 兩種選擇：

   ```bash
   # 選項 A：直接在 Windows 磁碟上工作（最簡單，I/O 較慢）
   cd /mnt/d/GitHub/cw1997/digital-ic-design-101

   # 選項 B：複製到 Linux 檔案系統（建置明顯較快）
   git clone <你的 fork 網址> ~/digital-ic-design-101
   cd ~/digital-ic-design-101
   ```

> **小提醒。** 在 WSL 中可透過 `/mnt/c`、`/mnt/d`… 看到 Windows 檔案；在檔案總管中可透過
> `\\wsl$\Ubuntu\home\<使用者>` 看到 WSL 檔案。若覺得建置很慢，把產出（run 目錄）放在
> WSL 內部。

### 10.3 安裝 Nix

Nix 是 LibreLane 所建構於其上的套件管理器：它把每個 EDA 工具鎖定在確切版本，並從
binary cache 下載預先編譯好的二進位檔，因此你不必自己編譯 Yosys/OpenROAD/KLayout。

> **請勿用 `apt`、`brew` 或各發行版套件安裝 Nix。** 那些版本通常落後許多，會讓 flake
> 評估失敗。

官方安裝器在 WSL/Ubuntu、其他 Linux 發行版與 macOS 上的用法完全相同。請用**一行**指令
（整段複製，包含引號內的部分）：

```bash
curl --proto '=https' --tlsv1.2 -fsSL https://artifacts.nixos.org/nix-installer | sh -s -- install --no-confirm --extra-conf "
    extra-substituters = https://nix-cache.fossi-foundation.org
    extra-trusted-public-keys = nix-cache.fossi-foundation.org:3+K59iFwXqKsL7BNu6Guy0v+uTlwsxYQxjspXzqLYQs=
    extra-experimental-features = nix-command flakes
"
```

這三個設定的作用：

- `extra-substituters` — 從 FOSSi Foundation 的 cache 下載預先建置好的 LibreLane 工具鏈，
  而不是自己編譯。
- `extra-trusted-public-keys` — 該 cache 的簽章金鑰。
- `extra-experimental-features` — 啟用 `nix-command` 與 `flakes`，LibreLane 的 flake 需要它們。

各平台注意事項：

- **Windows / WSL：** 請在 Ubuntu 終端機內執行，不要用 PowerShell。`sudo` 要求密碼時請輸入。
  整個過程約五分鐘。完成後**關閉 Ubuntu 視窗再開一個新的**，讓 shell 取得 `/nix/...`。
- **Linux：** 同樣的指令；需先安裝 `curl`（`sudo apt-get install -y curl`）。完成後關閉並
  重開終端機。
- **macOS 15+：** 在 `Terminal.app` 執行同樣的指令。安裝器會建立 `/nix` 卷宗，可能要求
  密碼與重新開機。macOS 14 及更舊版本未正式支援；Intel Mac 在下一版主要版本將失去支援，
  屆時請改用 Linux 虛擬機或 Docker。

驗證安裝：

```bash
nix --version          # 例如 nix (Nix) 2.31.x
```

若你原本就裝過 Nix，請把同樣三個設定加入 `/etc/nix/nix.conf` 並重啟服務：

```bash
sudo pkill nix-daemon
```

### 10.4 安裝 LibreLane

```bash
git clone https://github.com/librelane/librelane ~/librelane
nix-shell ~/librelane/shell.nix
```

第一次執行會下載約 3 GB 的預先編譯二進位檔（家用網路約需 10–20 分鐘），完成後提示字元會變成：

```text
[nix-shell:~/librelane]$
```

**以下所有指令都必須在那個 `nix-shell` 內執行。** 若開了新終端機，請再次進入：
`nix-shell ~/librelane/shell.nix`。

對工具鏈做煙霧測試（同時會下載 sky130 PDK，數 GB）：

```bash
librelane --log-level ERROR --condensed --show-progress-bar --smoke-test
```

成功的煙霧測試會以 `Flow complete.` 結束，並在 `~/librelane` 內留下一個 `runs/` 目錄。

### 10.5 建置本專案的 GDSII

在 LibreLane 的 Nix shell 內進入 ASIC 設定目錄：

```bash
cd /mnt/d/GitHub/cw1997/digital-ic-design-101/asic/librelane
```

社課修改 RTL 後，執行合成並在 Yosys 結束後停止：

```bash
librelane --condensed -T Yosys.Synthesis --run-tag synth-demo config.yaml
```

閘級網表位於 `runs/synth-demo/final/nl/chip_top.nl.v`。要建立完整晶粒版圖和報告，執行：

```bash
librelane --run-tag chip-demo config.yaml
```

GDSII 位於 `runs/chip-demo/final/gds/chip_top.gds`。
[`config.example.yaml`](asic/librelane/config.example.yaml) 可獨立執行，保留原始
`AREA 0` 合成策略供比較。使用 `librelane --run-tag chip-area0 config.example.yaml`
可另行產生完整晶粒版圖。

完整 Chip 流程依序執行下列階段：

| 階段 | 代表性步驟 | 內容 |
| --- | --- | --- |
| 檢查 | `checker-*`、`yosys-jsonheader` | 網表／巨集檢查（流程內 lint 由 `scripts/lint.sh` 取代） |
| 合成 | `yosys-synthesis` | `chip_top` → 閘級網表，焊墊細胞保留為 black box |
| 平面規劃／電源網 | `openroad-floorplan`、`openroad-padring`、`generatepdn` | 900 × 900 µm 晶粒、400 × 400 µm 核心島、12 個焊墊、角落／填充細胞、電源網格 |
| 置放 | `globalplacement`、`detailedplacement` | 元件置放、時序導向修復 |
| 時脈樹 | `openroad-cts` | 時脈樹合成與時脈偏斜平衡 |
| 繞線 | `globalrouting`、`detailedrouting` | 訊號繞線與天線修復 |
| 萃取／STA | `openroad-rcx`、`stapostpnr` | SPEF、九個 corner 的時序與功耗 |
| Stream-out／收尾 | `magic-streamout`、`klayout-streamout`、`klayout-sealring`、`klayout-filler`、`klayout-density` | 兩套工具的 GDSII；後三步因這版 PDK 沒有腳本而略過 |
| 簽核 | `magic-drc`、`klayout-drc`、`netgen-lvs`、`klayout-xor` | 報告會產生；已知的焊墊視圖限制降級為警告（見 [11](#11-參考結果)） |

常用變化：

```bash
# 複製到 WSL 內部建置以加快 I/O（config.yaml 內的路徑是相對路徑，不受影響）
cp -r /mnt/d/GitHub/cw1997/digital-ic-design-101 ~/ && cd ~/digital-ic-design-101/asic/librelane

# 焊墊順序／邊：編輯 config.yaml 中的 PAD_SOUTH / PAD_EAST / PAD_NORTH / PAD_WEST
# （IO_PIN_ORDER_CFG 僅供 Classic flow 使用；Chip flow 使用焊墊實例）
# 自訂 run 名稱（比較不同參數組合時很方便）
librelane --run-tag rows4 config.yaml
```

想用 Docker 而非 Nix？在 LibreLane Docker 映像內以相同指令加上 `--dockerized` 執行即可，
不需要 `nix-shell`。

#### 執行控制旗標

以下皆為 LibreLane 命令列選項，可自由組合。

| 旗標 | 作用 |
| --- | --- |
| `--run-tag <名稱>` | 寫入 `runs/<名稱>/` 而非 `runs/RUN_<時間戳>/`，便於並列比較不同參數組合 |
| `--last-run` | 沿用最新一次 run 目錄。若最新一次只有合成，開啟版圖時請指定完整 Chip 的 run tag |
| `-T <步驟>` / `-F <步驟>` | 在指定步驟 ID 之後停止／從該步驟開始，例如 `-T Yosys.Synthesis` |
| `--only <步驟>` | 只執行該步驟 ID |
| `-c KEY=VALUE` | 僅對本次執行覆寫單一設定變數（值為 JSON） |
| `-j <n>` | 限制底層工具可用的執行緒數 |
| `--save-views-to <目錄>` | 一次把所有最終視圖複製出 run 目錄 |
| `-f <流程>` | 改用其他流程：`classic`、`openinklayout`、`openinopenroad`、`openinmagic` 等 |
| `--condensed` | 精簡日誌輸出，抑制子程序日誌 |
| `--overwrite` | 覆寫同名的既有 run，而不是拒絕啟動 |

#### 單核心合成實測

使用 LibreLane 3.0.17、預設 2 × 2 RTL 與已快取的 sky130A PDK，在 WSL 將程序限制於單一 CPU 核心。
每份設定各執行三次，表中列出整體耗時中位數及單一程序的最高 RSS。

| 設定檔 | ABC 策略 | 耗時中位數 | 峰值 RSS |
| --- | --- | ---: | ---: |
| `config.yaml` | `DELAY 0` | **2.36 秒** | 68.25 MiB |
| `config.example.yaml` | `AREA 0` | **2.40 秒** | 68.35 MiB |

可用 `librelane -j 1 --condensed -T Yosys.Synthesis <設定檔>` 重跑。兩份設定產出的閘級網表
都沒有未映射元件，並通過 UART 矩陣測試。兩份設定也都跑完完整 Chip 流程並產生 GDSII
與報告，DRC 與 LVS 診斷仍可在報告中查閱。

### 10.6 檢視結果

每次執行都會在 `config.yaml` 旁建立 `runs/RUN_<時間戳>/`（加上 `--run-tag <名稱>` 則為
`runs/<名稱>/`）。步驟目錄依流程順序編號（`01-verilator-lint` … `77-klayout-opengui`），
任何階段的日誌、設定與中間視圖都只差一個 `ls`。以下指令均在 `asic/librelane`、於
nix-shell 內執行；程式片段會挑選最新的 `runs/RUN_*` 目錄，若你使用 `--run-tag`，請把
路徑換成 `runs/<名稱>/`。

#### 10.6.1 交付物

| 路徑 | 內容 |
| --- | --- |
| `gds/chip_top.gds` | **GDSII 佈局** — 最終投片產物（主要 stream-out） |
| `mag_gds/`、`klayout_gds/` | 供 XOR 檢查比對的兩份各工具 GDSII |
| `def/chip_top.def`、`odb/chip_top.odb` | 詳細佈局的 DEF 文字檔與 OpenDB 二進位檔 |
| `nl/`、`pnl/` | 閘級網表，分別為不含／含電源腳位 |

Chip flow 會略過 `Magic.WriteLEF`（整顆晶粒不是 macro），所以沒有 `final/lef/` 目錄；
若需要 macro LEF，請使用 GDS/DEF 或改跑 Classic flow。
| `sdc/chip_top.sdc` | 實作與 STA 實際使用的約束 |
| `spef/{nom,min,max}/` | 各 RC corner 的寄生參數 |
| `lib/<corner>/`、`sdf/<corner>/` | 各 corner 的時序庫與反標延遲 |
| `mag/`、`spice/`、`vh/`、`json_h/` | Magic 資料庫、SPICE 網表、Verilog header、Yosys JSON |
| `render/chip_top.png` | 佈局的 PNG 渲染圖 |
| `metrics.json`、`metrics.csv` | 該次執行的所有指標 |

#### 10.6.2 一行指令取得指標摘要

`metrics.json` 是扁平的 `key: value` 對照表；`metrics.csv` 以 `Metric,Value` 兩欄提供相同
資料，可直接匯入試算表。下列程式片段印出本設計真正在意的數字：

```bash
python3 - <<'PY'
import glob, json
run = sorted(glob.glob('runs/RUN_*') + glob.glob('runs/chip-*'))[-1]
m = json.load(open(f'{run}/final/metrics.json'))
T = 20.0                                   # CLOCK_PERIOD [ns], keep in sync with config.yaml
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

除上述之外，其他值得知道的鍵：

| 鍵 | 單位 | 意義 |
| --- | --- | --- |
| `design__instance__count` | 個 | 所有實例，含填充與 tap cell |
| `design__instance__count__stdcell` | 個 | 僅功能性標準元件（不含填充／tap） |
| `design__instance__count__class:*` | 個 | 依類別拆分：`sequential_cell`、`clock_buffer`、`timing_repair_buffer`、`tap_cell`、`fill_cell` |
| `design__instance__area__stdcell` | µm² | 元件面積，即利用率的分子 |
| `design__die__area`、`design__core__area` | µm² | 晶粒總面積與核心邊界內的面積 |
| `timing__setup__ws`、`timing__hold__ws` | ns | 所有 corner 的最差餘裕；正值代表有餘裕 |
| `timing__setup__ws__corner:<corner>` | ns | 同上，但逐 corner 列出 |
| `clock__skew__worst_setup`、`clock__skew__worst_hold` | ns | CTS 後的最差時脈偏斜 |
| `power__total` | W | 在預設翻轉率假設下的總功耗 |
| `route__drc_errors` | 個 | 細部繞線本身回報的違規 |
| `magic__drc_error__count`、`klayout__drc_error__count` | 個 | 兩套獨立 DRC 簽核結果 |
| `design__xor_difference__count` | 個 | Magic 與 KLayout 輸出的幾何差異 |
| `design__lvs_error__count` | 個 | LVS 不匹配數 |
| `design__power_grid_violation__count` | 個 | 電源網格中未連接的節點 |

#### 10.6.3 估算 Fmax

`timing__setup__ws` 是最慢 corner 上，最長暫存器對暫存器路徑計時後剩下的餘裕。把時脈週期
縮短正好這麼多，臨界路徑便剛好零餘裕，因此

```text
Fmax ≈ 1 / (CLOCK_PERIOD − worst setup slack)
```

本設計在 `CLOCK_PERIOD = 20 ns`、最差餘裕 10.992 ns 下：`1 / 9.008 ns ≈ 111.0 MHz`。

```bash
python3 - <<'PY'
import glob, json
run = sorted(glob.glob('runs/RUN_*') + glob.glob('runs/chip-*'))[-1]
m = json.load(open(f'{run}/final/metrics.json'))
T = 20.0
for key, slack in sorted(m.items()):
    if key.startswith('timing__setup__ws__corner:'):
        corner = key.split(':', 1)[1]
        print(f'{corner:22s} setup {slack:7.3f} ns  ->  {1000 / (T - slack):7.1f} MHz')
PY
```

```text
max_ff_n40C_1v95       setup  14.364 ns  ->    177.4 MHz
max_ss_100C_1v60       setup  10.992 ns  ->    111.0 MHz
nom_tt_025C_1v80       setup  13.648 ns  ->    157.4 MHz
...
```

請把它讀成一個區間，而不是單一標題數字：製程 corner 決定你看到的是 111 MHz（慢速、高溫、
低電壓）還是 177 MHz（快速、低溫、高電壓）。三點但書：

- 公式假設只有時脈週期改變。`IO_DELAY_CONSTRAINT` 是週期的**百分比**，而
  `CLOCK_UNCERTAINTY_CONSTRAINT` 是絕對值，因此真實值會有數個百分點的差距：請把結果
  視為一階估算，而不是保證。
- 這是佈線後、多 corner、使用實際傳遞時脈的 STA — 不是矽晶量測。請為片上變異、電壓壓降
  與老化保留餘裕。
- 以估算出的週期重跑一次，確認餘裕仍為正，即可驗證：

  ```bash
  librelane config.yaml -c CLOCK_PERIOD=9 --run-tag fmax-9ns --condensed
  ```

#### 10.6.4 讀懂時序報告

`55-openroad-stapostpnr/summary.rpt` 是最快的一覽方式：每個 corner 一列，含最差 hold／
setup 餘裕、TNS、違規數與 max-cap／max-slew 違規。`Overall` 列是所有 corner 中的最差值。

`55-openroad-stapostpnr/<corner>/` 內是對應的 OpenSTA 報告：

| 檔案 | 內含的 OpenSTA 指令 | 觀察重點 |
| --- | --- | --- |
| `max.rpt` | `report_checks -path_delay max` | 完整的啟動到捕獲 setup 路徑：閘名稱、扇出、電容、斜率、累積延遲、餘裕 |
| `min.rpt` | `report_checks -path_delay min` | hold 分析的同一組資訊 |
| `checks.rpt` | `report_checks -unconstrained` | 沒有任何時脈約束涵蓋的路徑 — 簽核要乾淨就必須為空 |
| `clock.rpt` | `report_clock_properties` | 週期、波形、時脈為傳遞或理想 |

每份報告開頭都有 `Corner` 標示，即使把檔案複製出 run 目錄，仍能看出它描述的是哪個
corner。

在 `max.rpt` 中，開頭幾行是時脈網路與 4.000 ns 的 `input external delay` — 那是
`IO_DELAY_CONSTRAINT: 20`，也就是週期的 20 %。最後幾行會標示 `slack (MET)` ／
`slack (VIOLATED)` 以及資料到達與要求時間。

繞線違規與元件層 DRC 是兩件事：`44-openroad-detailedrouting/mpu_top.drc` 必須為空，
`47-checker-trdrc` 會把非空檔案轉成流程錯誤。

#### 10.6.5 合成結果

執行社課指令後，可在 `runs/synth-demo/*-yosys-synthesis/reports/` 檢視報告。
步驟目錄的編號會隨流程而異。

| 檔案 | 內容 |
| --- | --- |
| `stat.rpt` | 各類元件的映射數量、估算面積、連線及接腳統計 |
| `stat.json` | `chip_top` 的機器可讀統計 |
| `pre_synth_chk.rpt`、`chk.rpt` | 網表檢查，包含組合迴路與驅動問題 |
| `latch.rpt` | 閂鎖器推導紀錄 |

```bash
cat runs/synth-demo/*-yosys-synthesis/reports/stat.rpt
```

閘級模擬可使用 `runs/synth-demo/final/nl/chip_top.nl.v`。

#### 10.6.6 檢視佈局

以 `--run-tag chip-demo` 開啟完整 Chip 執行結果。

```bash
librelane --run-tag chip-demo --flow openinklayout  config.yaml   # KLayout: GDS, full layer stack
librelane --run-tag chip-demo --flow openinopenroad config.yaml   # OpenROAD GUI: ODB, placement and routing
librelane --run-tag chip-demo --flow openinmagic    config.yaml   # Magic: extraction-level view
```

三者互補：KLayout 顯示實際繪製的幾何與 sky130 圖層屬性，OpenROAD 顯示元件、腳位、電源網格
與繞線（附設計資料庫），Magic 顯示萃取／LVS 流程真正看到的內容。

- Windows 11 內建 WSLg，視窗會像原生應用程式一樣出現。
- Windows 10 需要 X server（例如 VcXsrv），並在 WSL 內設定 `DISPLAY`。
- 完全沒有圖形介面？每次執行都會產生 `final/render/chip_top.png`，或把
  `final/gds/chip_top.gds` 複製到 Windows，用 KLayout 的 Windows 版本開啟。

#### 10.6.7 簽核總覽

```bash
RUN=$(ls -d runs/RUN_*/ | tail -1)     # newest timestamped run; use runs/<tag>/ otherwise
python3 - "$RUN" <<'PY'
import json, sys
m = json.load(open(f'{sys.argv[1]}final/metrics.json'))
for key in ('magic__drc_error__count', 'klayout__drc_error__count',
            'design__xor_difference__count', 'design__lvs_error__count',
            'design__power_grid_violation__count', 'design__violations'):
    print(f'{key:38s} {m.get(key)}')
PY
grep -i "Circuits match uniquely" "${RUN}70-netgen-lvs/netgen-lvs.log"
```

| 檢查 | 報告 |
| --- | --- |
| DRC（Magic） | `<nn>-magic-drc/reports/drc.magic.rpt`、`.lyrdb`（用 Magic／KLayout 開 `.lyrdb` 可看到實際圖形） |
| DRC（KLayout） | `<nn>-klayout-drc/reports/drc.klayout.json`、`.lyrdb` |
| LVS（Netgen） | `70-netgen-lvs/netgen-lvs.log` → `Circuits match uniquely.` |
| XOR（Magic 對 KLayout） | `62-klayout-xor/xor.xml` — 差異集合為空才是通過條件 |
| 天線 | `<nn>-openroad-checkantennas/reports/` |
| 流程日誌 | `flow.log`，以及整次執行的 `error.log` 與 `warning.log` |

### 10.7 sky130A PDK 說明

#### 它是什麼

SkyWater **SKY130** 是 SkyWater Technology 於 2020 年在 Apache-2.0 授權下公開的 130 nm
bulk CMOS 製程，也是第一個具備完整開源設計套件、並已在真實晶圓上驗證過的開放製程。
**sky130A** 是把該製程打包給開源 EDA 工具使用的版本：Liberty 時序模型、LEF 抽象視圖、
GDS 佈局、SPICE 模型與各工具規則檔，由 `open_pdks` 專案組裝，並由 CIEL 為 LibreLane
鎖定版本。

本專案不內嵌 PDK。LibreLane 會在首次執行時下載到 `~/.ciel`（約 2 GB），之後每次執行重複
使用。

> SKY130 是真實量產製程，但開放版本是為原型開發、研究與教學而釋出：沒有晶圓廠支援、
> 不附 PDK 保固，模型也未經量產簽核認證。

#### 在磁碟上的位置

```text
~/.ciel/ciel/sky130/versions/<commit>/sky130A/
├── SOURCES                        # 以哪些上游修訂建置而成
├── libs.ref/                      # 各元件庫的設計資料
│   ├── sky130_fd_sc_hd/           # 本專案使用的標準元件
│   │   ├── lib/                   # Liberty：*_tt_025C_1v80、*_ss_100C_1v60、*_ff_n40C_1v95
│   │   ├── lef/, techlef/         # 元件抽象視圖與技術 LEF
│   │   ├── gds/                   # stream-out 所需的元件佈局
│   │   ├── cdl/, spice/           # LVS 與萃取所需的電晶體層視圖
│   │   └── verilog/, mag/, maglef/
│   ├── sky130_fd_io/              # I/O pad 細胞；Chip flow 使用其 Verilog/Liberty/GDS/CDL 視圖
│   ├── sky130_fd_pr/              # 基本元件
│   ├── sky130_fd_sc_hvl/          # 高壓元件
│   ├── sky130_ml_xx_hd/           # 輔助用元件庫（本專案未使用）
│   └── sky130_sram_macros/        # SRAM macro（本專案未使用）
└── libs.tech/                     # 規則檔與工具設定
    ├── magic/                     # sky130A.tech、sky130A.magicrc
    ├── klayout/                   # tech/*.lyt、*.lyp、*.map、drc/、lvs/
    ├── netgen/                    # sky130A_setup.tcl（LVS 元件比對）
    ├── openlane/                  # 各元件庫的流程預設值與 OpenRCX 規則
    └── ngspice/, irsim/, xschem/, qflow/
```

`PDK_ROOT` 指向**版本目錄**（`.../versions/<commit>`），而不是 `~/.ciel` 本身。啟用 CIEL
（預設）時傳 `--pdk-root ~/.ciel`，LibreLane 會自行挑選並匯出該版本目錄；使用
`--manual-pdk` 時，則把 `--pdk-root` 指向直接包含 `sky130A/` 的目錄。

#### 標準元件庫系列

PDK 以同一組 1.8 V 元件提供多個系列，本專案使用 `sky130_fd_sc_hd`：

| 元件庫 | 特性 |
| --- | --- |
| `sky130_fd_sc_hd` | **高密度** — 元件最小，是預設值，也是本專案所用 |
| `sky130_fd_sc_hdll` | 高密度、低漏電 — 較慢，靜態功耗較低 |
| `sky130_fd_sc_hs` | 高速 — 元件較大、驅動力較強 |
| `sky130_fd_sc_hvl` | 高壓 — 厚氧化層元件，可用於較高電源 |
| `sky130_fd_sc_ms`／`ls` | 中速與低速系列 |

只有當你的 PDK 版本中確實存在 `libs.ref/<元件庫>` 目錄時才能使用該系列
（`ls $PDK_ROOT/sky130A/libs.ref`）。`config.yaml` 明確設定了 `STD_CELL_LIBRARY`，因此
單靠 `-s/--scl` 旗標不會改變它 — 請直接修改該變數。

元件名稱讀作 `sky130_fd_sc_hd__<功能>_<驅動力>`，例如 `and2_2`（2 輸入 AND、驅動力 2）、
`dfrtp_2`（具非同步 reset 的 D 正反器）、`clkbuf_16`（16 倍驅動力時脈緩衝器）。本流程中
會用到的元件家族：

| 元件 | 角色 |
| --- | --- |
| `conb_1` | 定態高／低電位產生器（`HI`／`LO` 腳位） |
| `tapvpwrvgnd_1` | well tap cell，將 n-well 與基體接地 |
| `decap_3` | 去耦電容，同時作為端點（end-cap）元件 |
| `fill_1`、`fill_2` | 填充 cell，維持擴散區密度合法 |
| `diode_2` | 天線二極體，由天線修復插入 |
| `clkdlybuf4s25_1` | 延遲緩衝器，由重調整器插入以修 hold |

每個 cell 除了 `VPWR`／`VGND` 電源腳位，另有 `VPB`／`VNB` 基體偏壓腳位 — 這正是 PDK 宣告
`SCL_POWER_PINS: [VPWR, VPB]` 與 `SCL_GROUND_PINS: [VGND, VNB]` 的原因。

#### Corner

corner 名稱格式為 `<RC>_<製程>_<溫度>_<電壓>`，例如 `nom_ss_100C_1v60` 代表 nominal 寄生
參數、slow-slow 製程、100 °C、1.60 V。

| 欄位 | 值 | 意義 |
| --- | --- | --- |
| RC | `nom`、`min`、`max` | 導線電阻／電容 corner（OpenRCX 規則） |
| 製程 | `tt`、`ss`、`ff` | typical、slow、fast 電晶體模型 |
| 溫度 | `025C`、`100C`、`n40C` | 25 °C、100 °C、−40 °C |
| 電壓 | `1v80`、`1v60`、`1v95` | 1.8 V 核心電源的標稱值與 ±10 % |

溫度與電壓是與製程 corner 綁定，而非獨立掃描：`tt` 配 25 °C／1.80 V、`ss` 配 100 °C／
1.60 V、`ff` 配 −40 °C／1.95 V。如此得到三個 PVT 點，再乘上三個 RC corner，共 **9 個
corner**，正好就是 `config.yaml` 中的 `STA_CORNERS`。`DEFAULT_CORNER`
（`nom_tt_025C_1v80`）是合成與單 corner 步驟使用的 corner。setup 由慢速 corner 決定
（`ss`、100 °C、1.60 V），hold 由快速 corner 決定（`ff`、−40 °C、1.95 V）— 這就是
[10.6.3](#1063-估算-fmax) 給出區間而非單一頻率的原因。

#### 流程實際取用的內容

| PDK 產物 | 檔案（位於 `sky130A/` 下） | 使用步驟 |
| --- | --- | --- |
| 技術 LEF | `libs.ref/sky130_fd_sc_hd/techlef/*__nom.tlef` | 平面規劃、置放、繞線、STA |
| 元件 LEF | `libs.ref/sky130_fd_sc_hd/lef/sky130_fd_sc_hd.lef` | 置放、細部繞線 |
| Liberty | `libs.ref/sky130_fd_sc_hd/lib/*.lib` | Yosys 對應、OpenSTA、CTS、重調整 |
| GDS | `libs.ref/sky130_fd_sc_hd/gds/*.gds` | Magic 與 KLayout stream-out |
| CDL、SPICE | `libs.ref/sky130_fd_sc_hd/cdl/`、`spice/` | Netgen LVS、Magic 萃取 |
| Magic 技術檔 | `libs.tech/magic/sky130A.tech`、`sky130A.magicrc` | Magic DRC、萃取、stream-out |
| KLayout 技術檔 | `libs.tech/klayout/tech/*.lyt`、`*.lyp`、`*.map` | KLayout DRC、XOR、渲染 |
| Netgen 設定 | `libs.tech/netgen/sky130A_setup.tcl` | LVS 元件比對與腳位互換 |
| OpenRCX 規則 | `libs.tech/openlane/rules.openrcx.sky130A.{nom,min,max}.spef_extractor` | 寄生參數萃取（SPEF） |
| 元件黑名單 | `libs.tech/openlane/sky130_fd_sc_hd/no_synth.cells`、`drc_exclude.cells` | 合成與 PnR 排除 |
| 軌道資訊 | `libs.tech/openlane/sky130_fd_sc_hd/tracks.info` | 平面規劃的繞線軌道 |
| 流程預設值 | `libs.tech/openlane/config.tcl`、`sky130_fd_sc_hd/config.tcl` | 電源網格間距／寬度、tap 距離、CTS 緩衝器清單、IO 腳位層 |

最後一列就是 [`config.yaml`](asic/librelane/config.yaml) 內那些數字的來源：例如
`FP_TAPCELL_DIST: 13`、`PDN_VPITCH: 153.6`、`CTS_ROOT_BUFFER: sky130_fd_sc_hd__clkbuf_16`、
`IO_PIN_H_LAYER: met3`、`GRT_LAYER_ADJUSTMENTS: 0.99,0,0,0,0,0`。在設計設定中覆寫 PDK
預設值是允許的，`MAX_FANOUT_CONSTRAINT: 6` 正是如此。

#### 實務注意事項

- **版本鎖定。** 每次 `~/.ciel` 下載都會落在自己的 `versions/<commit>` 目錄，因此升級
  PDK 不會悄悄改變舊的 run。`SOURCES` 記錄上游修訂；LibreLane 會在 `flow.log` 印出所選
  路徑。
- **磁碟與時間。** PDK 約 2 GB、Nix store 約 3 GB；首次執行需數分鐘解包，之後立即可用。
- **其他製程或元件庫。** `-p/--pdk` 可選用其他 PDK，但本專案的 `config.yaml` 是為
  sky130A／`sky130_fd_sc_hd` 撰寫的；換製程時請預期需要重新調整平面規劃與電源網變數。
- **參考資料。** SkyWater PDK 文件 <https://skywater-pdk.readthedocs.io/>、`open_pdks`
  <https://github.com/RTimothyEdwards/open_pdks>、CIEL
  <https://github.com/efabless/ciel>。

## 11. 參考結果

以下數據量測自本專案（2 × 2 矩陣、目標 50 MHz、sky130A `sky130_fd_sc_hd` +
`sky130_ef_io`、`--run-tag chip-final`）：

### 11.1 全晶片結果（現行預設）

| 指標 | 數值 |
| --- | --- |
| 流程 | LibreLane 3.0.17 **Chip**，82 步，`Flow complete.` |
| 晶粒／核心 | 900 × 900 µm（0.810 mm²）／250.24–649.98 × 250.24–647.36 µm（0.159 mm²） |
| 焊墊 | 10 個 GPIO + 2 個電源焊墊、90 個 IO filler、4 個角落細胞；焊墊面積約 403 163 µm² |
| 標準元件 | 2877 個功能元件（78 個循序）、41437 個 fill cell、2220 個 tap cell |
| 最差 setup 餘裕 | +10.992 ns（`max_ss_100C_1v60`） |
| 最差 hold 餘裕 | +0.105 ns |
| 估算 Fmax | 慢速約 111 MHz、快速約 177 MHz（[10.6.3](#1063-估算-fmax)） |
| 繞線 DRC／天線 | 0／0 |
| RCX + 九 corner STA | 完成，setup/hold TNS 為 0 |
| 總功耗（預設翻轉率） | 約 12.2 mW（含焊墊） |
| Magic／KLayout DRC | 512 619／230 個回報 — 來自固定版 PDK 視圖的焊墊內部規則 |
| Netgen LVS | 14 個回報錯誤 — 焊墊環抽取視圖中一條電源網被改名（`vccd`/`vssd`） |
| 電源網格檢查 | 560 496 個回報 — 未提供 `VSRC_LOC_FILES`／封裝模型 |
| KLayout seal ring／density／antenna | 步驟存在但略過：這版 PDK 沒有提供腳本 |
| IR drop 報告 | 已關閉：它需要 `VSRC_LOC_FILES`，且先前回報假性連通失敗 |

因此 Chip flow 是一個完整的**實作**流程：它確實擺放焊墊環、完成晶粒繞線、萃取寄生、
收斂時序並產出 GDSII。但以這版 PDK 而言，它**不是乾淨的投片簽核**；DRC/LVS/PDN
數字都保留在 `final/` 供檢查，而 `config.yaml` 中已如實放寬相對應的錯誤閘。
僅核心的 Classic 執行仍然是乾淨的。

### 11.2 僅核心 Classic 結果（舊版比較）

以舊的 `meta.flow: Classic` 設定量測同一個 2 × 2 核心：

| 指標 | 數值 |
| --- | --- |
| 晶粒面積 | 118.76 µm × 129.48 µm（約 0.015 mm²） |
| 標準元件數量 | 622（78 個循序、380 個組合、164 個 tap） |
| 核心利用率 | 50.8 % |
| 最差 setup／hold 餘裕 | +11.11 ns／+0.11 ns |
| 估算 Fmax | 慢速約 112 MHz、快速約 174 MHz |
| Magic + KLayout DRC | 0 |
| LVS／天線 | Circuits match uniquely／0 |
| 總功耗 | 約 0.40 mW |

622 個元件是清理後的結果：運算器從「帶 valid 打拍的寄存階段」變成單一層 AND 閘，
兩個狀態機計數器也從 32 位元整數收窄成 `$clog2` 寬度。

數字會隨 LibreLane 版本、PDK 修訂與參數調整略有變化 — 請以你自己那次執行的
`metrics.json` 為準。

## 12. 疑難排解

| 症狀 | 原因／解法 |
| --- | --- |
| `librelane: command not found` | 目前不在 nix-shell 內。先執行 `nix-shell ~/librelane/shell.nix`。 |
| `error: experimental Nix feature 'nix-command' is disabled` | 安裝時少了額外設定。把三行 `extra-*` 加入 `/etc/nix/nix.conf`，再執行 `sudo pkill nix-daemon`。 |
| `warning: setlocale: cannot change locale (en_US.UTF-8)` | 缺少 locale archive。執行 `sudo apt-get install -y locales`、`sudo dpkg-reconfigure locales`（勾選 `en_US.UTF-8`）、`sudo locale-gen`，然後 `export LOCALE_ARCHIVE=/usr/lib/locale/locale-archive`。 |
| 剛安裝完 Nix 就出現 daemon 錯誤 | WSL 沒有執行 systemd。在 `/etc/wsl.conf` 設定 `[boot] systemd=true`，執行 `wsl --shutdown`，再重開 Ubuntu。 |
| `bash: $'\r': command not found` | 腳本使用 CRLF 換行。本專案的 `.gitattributes` 已避免此問題；否則執行 `sed -i 's/\r$//' scripts/*.sh`。 |
| 在 `/mnt/d` 上建置極慢或出現 `Input/output error` | Windows 磁碟透過 9p 的 I/O 很慢。把專案複製到 Linux home（`cp -r /mnt/d/... ~/`）後重跑。 |
| 第一次執行在下載 PDK 時停住 | 正在把 sky130A 下載到 `~/.ciel`（數 GB）。重跑即可續傳，並確認磁碟空間足夠。 |
| `[GPL-0302] Target density ... is too low` | 對小型設計無害；想消除警告可把 `PL_TARGET_DENSITY_PCT` 調高（例如 50）。 |
| `[PAD-0002] ... touching, but connected to different nets` | 相鄰焊墊的電源／類比軌不一致。請使用專案內的 `pad_cfg.tcl`（R180 旋轉），並讓所有 `AMUXBUS_A/B` 接在同一網路上。 |
| Yosys 顯示 `Module sky130_ef_io__... does not have a port named ...` | PDK liberty 把 `pg_pin` 電源腳藏起來。`EXTRA_VERILOG_MODELS` 指向 `rtl/pads/sky130_pad_blackbox.sv`，請勿移除。 |
| Magic 顯示 `Cell ... is an abstract view; cannot write GDS` | 請把該焊墊的獨立 GDS 加進 `PAD_GDS`，例如 `sky130_ef_io__gpiov2_pad_wrapped.gds`。 |
| Magic 回報 `Encountered one or more fatal errors while running Magic` | 來自固定版 sky130 類比細胞的已知非致命讀取錯誤；已設定 `MAGIC_CAPTURE_ERRORS: false`。 |
| Chip 執行末尾出現大量 DRC/LVS/電源網格計數 | 固定版焊墊視圖的已知限制，見 [11.1](#111-全晶片結果現行預設)；僅核心的 Classic 仍然乾淨。 |
| KLayout 視窗沒有出現 | 缺少圖形介面：Windows 10 需 X server，Windows 11 有 WSLg。或直接用 KLayout 的 Windows 版本開啟 `final/gds/chip_top.gds`。 |
| `Specified license is not valid for this machine`（Quartus） | 安裝有效的 Quartus license，或改用 Quartus Prime Lite（支援 Cyclone IV）。 |
| testbench 卡住不結束 | 檢查 DUT 與 testbench 的 `CLK_FREQ`/`BAUD_RATE` 是否一致；TB 的位元週期是由這些參數計算出來的。 |

## 13. 學習路徑

依下列順序閱讀 RTL — 每個檔案只依賴它前面的檔案：

1. `rtl/operator/operator_and.sv` — 參數化埠與 packed 二維陣列最簡潔的寫法：
   一行指令、沒有任何狀態。
2. `rtl/operator/operator_shift.sv` — 逐元素移位、`generate` 迴圈與結果位寬。
3. `rtl/uart/uart_baud.sv` — 除頻算術與單一拍節拍。
4. `rtl/uart/uart_rx.sv` — 同步器、過採樣、狀態機、valid/ready。
5. `rtl/uart/uart_tx.sv` — 位元節拍、LSB first 移位、奇偶位產生。
6. `rtl/mpu_top.sv` — 訊框狀態機、位元組打包／解包、模組握手。
7. `rtl/chip_top.sv` — 焊墊實例、電源域與焊墊環匯流排，把核心變成完整晶粒。

看懂這六個檔案之後，最自然的下一步是：把 `ROWS`/`COLS` 改成 4 × 4，在 LibreLane 中比較
面積與時序（`--run-tag rows4`）；改成偶同位元搭配兩個停止位；把資料通路加寬成每個元素
超過 1 位元；或把 UART 的訊框封裝換成串流介面。

## 14. 文件索引

| 文件 | 內容 |
| --- | --- |
| [`README.md`](README.md) | 本文件的全英文版 |
| [`docs/protocol.md`](docs/protocol.md) | 訊框格式、UART 時序、valid/ready 規則、參數範例 |
| [`docs/protocol.zh-Hant.md`](docs/protocol.zh-Hant.md) | 通訊協定參考的繁體中文版 |
| [`asic/librelane/config.yaml`](asic/librelane/config.yaml) | 附註解的 LibreLane 設定檔 |
| [`asic/librelane/config.example.yaml`](asic/librelane/config.example.yaml) | 可獨立執行的 Chip 參考設定，使用 `AREA 0` |
| [`asic/librelane/pad_cfg.tcl`](asic/librelane/pad_cfg.tcl) | 含 sky130 所需 R180 旋轉的焊墊環腳本 |
| [`rtl/pads/sky130_pad_blackbox.sv`](rtl/pads/sky130_pad_blackbox.sv) | 僅供合成使用的完整焊墊 blackbox 腳位表 |
| [`tb/pdk_io_stubs.sv`](tb/pdk_io_stubs.sv) | 供 Icarus／Verilator 使用的焊墊行為模型 |
| [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) | Quartus 設定與註解掉的腳位指定範本 |

外部參考資料：

- LibreLane 文件 — <https://librelane.readthedocs.io/en/latest/>
- LibreLane Nix 安裝 — <https://librelane.readthedocs.io/en/latest/installation/nix_installation/index.html>
- sky130 PDK 文件 — <https://skywater-pdk.readthedocs.io/>
- WSL 安裝 — <https://learn.microsoft.com/windows/wsl/install>
