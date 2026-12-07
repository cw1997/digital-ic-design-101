# 數位 IC 設計 101 — UART 矩陣乘積加速器

這是一個小型、完全自包含的 SystemVerilog 專案，用同一份 RTL 走完數位設計的完整流程：
**驗證 → FPGA 原型 → GDSII**。

晶片透過 UART 接收兩個 1 位元矩陣，計算逐元素（Hadamard）乘積，再把結果串流回主機。
沒有任何程式碼產生器或廠商 IP 藏在背後：每一行 RTL 都是手寫的，份量小到一個晚上就能讀完。

[English](README.md) | **繁體中文**

| 檢查項目 | 結果 |
| --- | --- |
| 模擬（Icarus Verilog 12，4 個 testbench） | 4/4 通過，0 失敗 |
| Lint（Verilator 5.x） | 無錯誤、也無警告 |
| sky130A 簽核（LibreLane） | DRC 0、LVS「Circuits match uniquely」、天線違規 0 |
| 50 MHz 時序（sky130_fd_sc_hd） | 最差 setup 餘裕 +11.11 ns、最差 hold 餘裕 +0.11 ns |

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
10. [ASIC 流程：用 LibreLane 從 RTL 走到 GDSII](#10-asic-流程用-librelane-從-rtl-走到-gdsii)
11. [參考結果](#11-參考結果)
12. [疑難排解](#12-疑難排解)
13. [學習路徑](#13-學習路徑)
14. [文件索引](#14-文件索引)

---

## 1. 這個設計在做什麼

```text
主機 ──UART──► uart_rx ──► 訊框狀態機 ──► 矩陣 A/B 緩衝區 ──► operator_and ──► uart_tx ──UART──► 主機
                                                                  C = A & B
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
| RTL 設計 | 參數化的 packed 二維陣列、`generate` 迴圈、狀態機、valid/ready 握手、跨時脈域安全的同步器 | `rtl/`（頂層：`rtl/mpu_top.sv`） |
| 驗證 | 自檢測 testbench、位元級 UART 激勵、黃金模型、協定監測器 | `tb/` |
| 靜態檢查 | Verilator lint、時序建構檢查 | `scripts/lint.sh` |
| FPGA | 合成、腳位指定、SDC 時序約束、上板 | `fpga/quartus/` |
| ASIC | Yosys 合成、平面規劃、置放、時脈樹合成、繞線、DRC/LVS/STA 簽核、GDSII 產出 | `asic/librelane/` |

## 3. 專案結構

```
.
├── rtl/
│   ├── mpu_top.sv                # 設計頂層：協定狀態機 + 資料通路（模組 "mpu_top"）
│   ├── operator/operator_and.sv  # 1 位元矩陣逐元素乘積
│   ├── operator/operator_shift.sv# 1 位元矩陣逐元素移位（替代運算器）
│   └── uart/                     # uart_baud.sv、uart_rx.sv、uart_tx.sv
├── tb/
│   ├── tb_operator_and.sv        # 2x2 與 3x2 逐元素乘積
│   ├── tb_operator_shift.sv      # 2x2 與 3x2 逐元素移位
│   ├── tb_uart.sv                # 8N1 / 7-奇-2 / 8-偶-1 + 迴路測試
│   └── tb_mpu_top.sv             # 全鏈路、位元級激勵、黃金模型比對
├── fpga/quartus/                 # mpu.qpf / mpu.qsf / mpu.sdc
├── asic/librelane/
│   ├── config.yaml               # LibreLane（OpenLane 2 的後繼者）簽核設定檔
│   └── config.fast.yaml          # 略過簽核步驟的快速迭代覆寫設定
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

`mpu_top.sv` 刻意放在 `rtl/` 根目錄：設計頂層就是本專案的矩陣處理器（MPU，matrix
processing unit），放在它所實例化的葉層模組旁邊，同時讓 `librelane` 與 Quartus 的
檔案清單簡短、容易核對。

## 4. 專案概覽

| 項目 | 內容 |
| --- | --- |
| 硬體描述語言 | SystemVerilog-2012（`logic`、`always_ff`、packed 陣列、`generate`） |
| 頂層模組／檔案 | `mpu_top` / `rtl/mpu_top.sv`（矩陣處理器） |
| 預設矩陣 | 2 × 2，1 位元元素 |
| 預設 UART | 115200 8N1、LSB first、16 倍過採樣 |
| 預設時脈 | 50 MHz（`CLOCK_PERIOD = 20 ns`） |
| 模擬器 | Icarus Verilog 12（`-g2012`）、Verilator 5.x |
| FPGA 目標 | Intel Cyclone IV E `EP4CE6E22C8`，Quartus II 13.1+ |
| ASIC 製程 | sky130A，標準元件庫 `sky130_fd_sc_hd` |
| ASIC 流程 | LibreLane（Nix），`meta.version: 2`，Classic flow |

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

## 10. ASIC 流程：用 LibreLane 從 RTL 走到 GDSII

LibreLane 是 OpenLane 2 的開源後繼者。它透過單一 YAML 檔驅動 Yosys、OpenROAD、Magic、
KLayout、Netgen 等工具，產出 sky130 GDSII 以及 DRC/LVS/STA 簽核報告。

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

```bash
# 仍在 nix-shell 內
cd /mnt/d/GitHub/cw1997/digital-ic-design-101/asic/librelane    # 或 ~/digital-ic-design-101/...
librelane config.yaml
```

流程會顯示逐步進度。PDK 已快取的情況下，4 核心機器上一次完整執行約需 1–3 分鐘，大部分
時間花在全域與細部繞線。你會依序看到下列階段：

| 階段 | 代表性步驟 | 內容 |
| --- | --- | --- |
| Lint／檢查 | `verilator-lint`、`checker-*` | Verilator lint、時序建構與警告把關 |
| 合成 | `yosys-synthesis` | RTL → 對應到 `sky130_fd_sc_hd` 的閘級網表 |
| 平面規劃／電源網 | `openroad-floorplan`、`generatepdn` | 晶粒／核心尺寸、tap cell、電源網格 |
| 置放 | `globalplacement`、`detailedplacement` | 元件置放、時序導向修復 |
| 時脈樹 | `openroad-cts` | 時脈樹合成與時脈偏斜平衡 |
| 繞線 | `globalrouting`、`detailedrouting` | 訊號繞線與天線修復 |
| 簽核 | `magic-drc`、`klayout-drc`、`netgen-lvs`、`stapostpnr` | DRC、LVS、多 corner STA、IR drop |

常用變化：

```bash
# 複製到 WSL 內部建置以加快 I/O（config.yaml 內的路徑是相對路徑，不受影響）
cp -r /mnt/d/GitHub/cw1997/digital-ic-design-101 ~/ && cd ~/digital-ic-design-101/asic/librelane

# 腳位擺放：編輯 asic/librelane/config.yaml，例如加入 IO_PIN_ORDER_CFG: dir::pin_order.cfg
# 自訂 run 名稱（比較不同參數組合時很方便）
librelane --run-tag rows4 config.yaml
```

想用 Docker 而非 Nix？在 LibreLane Docker 映像內以相同指令加上 `--dockerized` 執行即可，
不需要 `nix-shell`。

#### 建置速度與迭代模式

以下數字實測於本專案（2 × 2 設計、sky130A 已快取、32 執行緒機器、LibreLane 3.0.17、
`--condensed`）。三者使用完全相同的 RTL：

| 模式 | 指令 | 執行步驟數 | 實際耗時 |
| --- | --- | --- | --- |
| 只做合成（語法、元件數、面積） | `librelane -T Yosys.Synthesis config.yaml` | 6 | **5.5 秒** |
| 快速版圖（GDS + 時序，不含簽核） | `librelane config.yaml config.fast.yaml` | 61 | **55 秒** |
| 完整簽核（加上 DRC、LVS、XOR、IR drop） | `librelane config.yaml` | 76 | **73 秒** |

[`config.fast.yaml`](asic/librelane/config.fast.yaml) 只切換「是否執行這個步驟」的旗標，
被關掉的都是「驗證或收尾一個已經建好的版圖」的步驟：Magic/KLayout DRC、LVS、
KLayout XOR、天線修補、填充插入、IR drop 報告，以及流程內建的 Verilator lint（請改用
`scripts/lint.sh`，資訊更有用）。**所有真正負責建置版圖的步驟都會執行**，因此快速版的
網表、置放、繞線、GDS 與多 corner STA 與簽核版一致；差別只在少了簽核報告，以及少了
那些收尾步驟原本會加入的東西（填充 cell、天線二極體）。

若要再往下精簡，請遵守兩條規則：

- 保留 `RUN_SPEF_EXTRACTION`（RCX）：`STAPostPNR` 會消費它的輸出，關掉會讓流程中止；
- 不要關閉 `RUN_POST_CTS_RESIZER_TIMING` / `RUN_POST_GPL_DESIGN_REPAIR`。兩者合計只要
  約 9 秒，卻是讓回報的時序足以代表簽核結果的關鍵。

作為參考，簽核版大致時間分布為：細部繞線 12 秒、CTS 7 秒、KLayout DRC 5 秒、
CTS 後重調整 4 秒、置放後修補 3 秒、KLayout XOR 2.5 秒、Yosys 2.5 秒、Magic DRC 2 秒，
其餘每步都在 2 秒內。

### 10.6 檢視結果

每次執行都會在 `config.yaml` 旁建立 `runs/RUN_<時間戳>/`。交付物位於 `final/`：

| 路徑 | 內容 |
| --- | --- |
| `final/gds/mpu_top.gds` | **GDSII 佈局** — 最終投片產物 |
| `final/lef/mpu_top.lef`、`final/def/` | 供整合使用的抽象與詳細佈局視圖 |
| `final/nl/mpu_top.nl.v`、`final/pnl/` | 閘級網表（`pnl` 含電源腳位） |
| `final/sdc/`、`final/spef/`、`final/lib/` | 時序約束、寄生參數、時序庫 |
| `final/metrics.json`、`final/metrics.csv` | 面積、時序、功耗與簽核指標 |
| `final/render/` | 佈局的 PNG 渲染圖 |

在 KLayout 中檢視佈局（於 nix-shell 內）：

```bash
librelane --last-run --flow openinklayout config.yaml
```

Windows 11 內建 WSLg，KLayout 會像一般視窗一樣開啟。Windows 10 需要 X server（例如 VcXsrv），
或者把 `mpu_top.gds` 複製到 Windows，用 KLayout 的 Windows 版本開啟。

值得閱讀的簽核報告：

- DRC：`runs/RUN_*/<nn>-magic-drc/reports/`、`<nn>-klayout-drc/report/`
- LVS：`runs/RUN_*/<nn>-netgen-lvs/netgen-lvs.log` → 尋找 `Circuits match uniquely.`
- STA：`runs/RUN_*/<nn>-openroad-stapostpnr/summary.rpt`
- 整體日誌：`runs/RUN_*/flow.log`，以及 `error.log` / `warning.log`

## 11. 參考結果

以下數據量測自本專案（2 × 2 矩陣、目標 50 MHz、sky130A `sky130_fd_sc_hd`、Classic flow、
`FP_CORE_UTIL: 35`、`PL_TARGET_DENSITY: 0.40`）：

| 指標 | 數值 |
| --- | --- |
| 晶粒面積 | 118.76 µm × 129.48 µm（約 0.015 mm²） |
| 標準元件數量 | 622（78 個循序、380 個組合、164 個 tap） |
| 核心利用率 | 50.8 % |
| 最差 setup 餘裕 | +11.11 ns（`max_ss_100C_1v60`） |
| 最差 hold 餘裕 | +0.11 ns（`min_ff_n40C_1v95`） |
| 時脈樹合成後偏斜 | 最差 0.41 ns，setup/hold 違規 0 |
| DRC（Magic + KLayout） | 0 個違規 |
| LVS（Netgen） | Circuits match uniquely |
| 天線違規 | 0 |
| 總功耗（預設翻轉率） | 約 0.40 mW |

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
| `[GPL-0302] Target density ... is too low` | 對小型設計無害；想消除警告可把 `PL_TARGET_DENSITY` 調高（例如 0.5）。 |
| KLayout 視窗沒有出現 | 缺少圖形介面：Windows 10 需 X server，Windows 11 有 WSLg。或直接用 KLayout 的 Windows 版本開啟 `final/gds/mpu_top.gds`。 |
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
| [`asic/librelane/config.fast.yaml`](asic/librelane/config.fast.yaml) | 快速迭代用：略過僅供簽核的步驟 |
| [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) | Quartus 設定與註解掉的腳位指定範本 |

外部參考資料：

- LibreLane 文件 — <https://librelane.readthedocs.io/en/latest/>
- LibreLane Nix 安裝 — <https://librelane.readthedocs.io/en/latest/installation/nix_installation/index.html>
- sky130 PDK 文件 — <https://skywater-pdk.readthedocs.io/>
- WSL 安裝 — <https://learn.microsoft.com/windows/wsl/install>
