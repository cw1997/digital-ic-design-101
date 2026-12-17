# 數位 IC 設計 101 — UART 矩陣乘積加速器

這是一個小型、完全自包含的 **SystemVerilog** 教學專案，用同一份程式碼帶你走完整條數位 IC 設計流程：

**模擬與靜態檢查 → FPGA 原型驗證 → 全晶片 ASIC 佈局（GDSII）**

晶片透過 UART 序列埠接收兩個 1 位元矩陣，計算逐元素（Hadamard）乘積後，再把結果回傳給電腦。專案裡沒有任何程式碼產生器或黑盒子 IP，每一行 RTL（暫存器傳輸級）程式碼都是手寫的，份量精簡到一個晚上就能從頭讀完。

[English](README.md) | **繁體中文**

| 檢查項目 | 狀態 | 說明 |
| --- | --- | --- |
| 模擬（Icarus Verilog 12，5 個 testbench） | **5 / 5 通過** | 自我檢測、0 失敗（`bash scripts/run_sim.sh`） |
| 靜態 Lint（Verilator 5.032） | **通過** | RTL 與 testbench 皆 0 錯誤、0 警告（`bash scripts/lint.sh`） |
| ASIC Chip 流程（LibreLane 3.0.17，sky130A） | **已產出 GDSII** | `runs/chip-final`：74 個流程步驟（`01`–`74`），完成 RCX 與 9 個 corner 的 STA |
| 焊墊環簽核（Chip 流程） | **LVS／PDN 乾淨** | Netgen LVS `0` 錯誤（`Circuits match uniquely`）、PDN 檢查 `0`、XOR `0`；抽象視圖的 Magic／KLayout DRC（`150`／`33`）仍屬診斷警告（見 [11.1](#111-全晶片結果現行預設runschip-final)） |
| 僅核心 Classic 流程（舊版比較） | **乾淨簽核** | `runs/RUN_2026-12-07_16-47-43`：DRC 0、LVS 通過、天線 0 |
| 50 MHz 時序（`sky130_fd_sc_hd`） | **達標** | Chip setup `+11.945 ns` / hold `+0.106 ns`；Classic setup `+11.113 ns` / hold `+0.106 ns` |

---

## 目錄

1. [這個設計在做什麼](#1-這個設計在做什麼)
2. [專案目錄如何對應真實 IC 設計流程](#2-專案目錄如何對應真實-ic-設計流程)
3. [專案結構](#3-專案結構)
4. [專案概覽](#4-專案概覽)
5. [快速開始：五分鐘跑完模擬](#5-快速開始五分鐘跑完模擬)
6. [通訊協定](#6-通訊協定)
7. [可調參數](#7-可調參數)
8. [硬體架構](#8-硬體架構)
9. [FPGA 流程（Intel Quartus）](#9-fpga-流程intel-quartus)
10. [ASIC 流程：用 LibreLane 從 RTL 走到全晶片 GDSII](#10-asic-流程用-librelane-從-rtl-走到全晶片-gdsii)
11. [參考結果](#11-參考結果)
12. [疑難排解](#12-疑難排解)
13. [建議閱讀順序](#13-建議閱讀順序)
14. [文件索引](#14-文件索引)

---

## 1. 這個設計在做什麼

```text
外部接腳 ──► chip_top ──► uart_rx ──► 訊框狀態機 ──► A/B 暫存器 ──► operator_and ──► uart_tx ──► 外部接腳
            (I/O 焊墊)   (串列→位元組)               (矩陣緩衝區)     (C = A & B)     (位元組→串列)
```

你可以把這顆晶片想像成一個透過序列埠（UART）接在電腦上的迷你硬體加速器：

1. **主機送出輸入訊框**：以起始位元組 `0xA5` 開頭，依序送出矩陣 **A** 的每個元素，再送出矩陣 **B** 的每個元素。
2. **晶片進行運算**：把兩個矩陣存進暫存器後，逐一計算每個位置的 `C[r][c] = A[r][c] & B[r][c]`。
3. **晶片回傳結果**：送出回覆起始位元組 `0x5A`，接著依序送出矩陣 **C** 的每個元素。

> **為什麼「乘法」會是一個 `&`（AND）閘？**  
> 本教學設計的每個矩陣元素只有 **1 位元**（`0` 或 `1`）。對 1 位元無號數而言，乘法（$0 \times 0 = 0$、$0 \times 1 = 0$、$1 \times 1 = 1$）在數學上就等同於位元 AND（`&`）。我們保留 **Hadamard 乘積**（逐元素矩陣乘積）這個名稱，是因為當你未來想把元素加寬成 8 位元或 16 位元時，整套架構與協定都能直接延用。

矩陣維度、時脈頻率、鮑率、同位元、停止位與訊框標記全部都已參數化，而且**同一份核心 RTL 同時提供給 FPGA 與 ASIC 流程使用**。

---

## 2. 專案目錄如何對應真實 IC 設計流程

如果你是第一次接觸數位 IC 設計，下表說明各個資料夾在業界流程中扮演的角色：

| 階段 | 這個階段在做什麼 | 你會學到的觀念 | 位置 |
| --- | --- | --- | --- |
| **1. RTL 設計** | 用 SystemVerilog 描述硬體行為 | 參數化 packed 二維陣列、`generate` 迴圈、有限狀態機（FSM）、`valid/ready` 握手、同步器 | [`rtl/`](rtl/)（核心 `mpu_top.sv`、全晶片 `chip_top.sv`） |
| **2. 功能驗證** | 在進實體硬體前先用模擬證明功能正確 | 自我檢測 testbench、位元級 UART 激勵、Python 黃金模型、焊墊層級測試 | [`tb/`](tb/)、[`scripts/gen_vectors.py`](scripts/gen_vectors.py) |
| **3. 靜態檢查** | 不跑模擬也能先抓出語法與位寬錯誤 | Verilator `--lint-only`、位寬檢查、latch／多重驅動檢查 | [`scripts/lint.sh`](scripts/lint.sh) |
| **4. FPGA 原型** | 燒錄到桌上的可程式邏輯晶片實測 | 合成、開發板腳位指定、`.sdc` 時序約束、USB-to-TTL 序列埠實測 | [`fpga/quartus/`](fpga/quartus/) |
| **5. ASIC 實作** | 把 RTL 轉成可送交晶圓廠的實體佈局（GDSII） | Yosys 合成、I/O 焊墊環、平面規劃、置放、時脈樹合成（CTS）、繞線、寄生萃取與 STA、DRC/LVS | [`asic/librelane/`](asic/librelane/) |

---

## 3. 專案結構

```text
.
├── rtl/                          # 可合成的 SystemVerilog 硬體原始碼
│   ├── mpu_top.sv                # 核心頂層：協定狀態機、矩陣緩衝區、串接 UART 與運算器
│   ├── chip_top.sv               # ASIC 全晶片頂層：8 個 GPIO 焊墊 + 4 個電源焊墊 + mpu_top
│   ├── operator/
│   │   ├── operator_and.sv       # 純組合邏輯 1 位元逐元素乘積（由 mpu_top 實例化）
│   │   └── operator_shift.sv     # 純組合邏輯 1 位元移位運算器，2 位元輸出（獨立教學範例）
│   ├── uart/
│   │   ├── uart_baud.sv          # 可程式化 16 倍過採樣節拍產生器
│   │   ├── uart_rx.sv            # UART 接收器（兩級同步器、中點取樣、錯誤旗標）
│   │   └── uart_tx.sv            # UART 發送器（LSB first 移位、同位元產生、busy 旗標）
│   └── pads/
│       └── sky130_pad_blackbox.sv# 僅供合成使用的 sky130A 焊墊電源腳位 blackbox 宣告
├── tb/                           # 自我檢測模擬 testbench
│   ├── tb_operator_and.sv        # 測試 2x2 與 3x2 逐元素 AND
│   ├── tb_operator_shift.sv      # 測試 2x2 與 3x2 逐元素移位
│   ├── tb_uart.sv                # 測試 8N1、7-奇-2、8-偶-1 與 TX-to-RX 迴路
│   ├── tb_mpu_top.sv             # 核心全鏈路測試（2x2 與 3x2），比對黃金模型
│   ├── tb_chip_top.sv            # 穿過 sky130 焊墊 wrapper 的全鏈路測試
│   └── pdk_io_stubs.sv           # 供模擬與 lint 使用的 sky130 焊墊行為模型
├── fpga/quartus/                 # Intel Cyclone IV E FPGA 的 Quartus 專案
│   ├── mpu.qpf                   # Quartus 專案檔
│   ├── mpu.qsf                   # 元件型號、原始碼清單與註解好的腳位指定範本
│   └── mpu.sdc                   # 時序約束（50 MHz 時脈與 I/O 延遲）
├── asic/librelane/               # LibreLane RTL-to-GDSII ASIC 流程
│   ├── config.yaml               # 預設 Chip 流程設定（DELAY 0 合成、完整晶粒）
│   ├── config.example.yaml       # 對照用 Chip 流程設定（AREA 0 合成）
│   ├── pad_cfg.tcl               # 自訂焊墊環擺放腳本（R180 旋轉與核心電源橋接）
│   └── runs/                     # 預先保留的參考執行結果（chip-final、Classic 等）
├── scripts/
│   ├── run_sim.sh                # 用 Icarus Verilog 編譯並執行全部 5 個 testbench
│   ├── lint.sh                   # 用 Verilator 檢查 RTL 與 testbench
│   └── gen_vectors.py            # Python 黃金模型：算出預期位元組與 UART 線路位元串
├── docs/
│   ├── protocol.md               # 線路協定、時序與握手規範（英文版）
│   └── protocol.zh-Hant.md       # 線路協定、時序與握手規範（繁體中文版）
├── .gitattributes                # 強制腳本與 HDL 檔案使用 LF 換行
├── README.md                     # 本文件的英文版
└── README.zh-Hant.md             # 本文件
```

### 為什麼會有兩個頂層模組（`mpu_top` 與 `chip_top`）？

- **`mpu_top`**（[`rtl/mpu_top.sv`](rtl/mpu_top.sv)）是**邏輯核心**。在 FPGA 上（FPGA 本身已有實體 I/O 接腳）或要整合進更大的 SoC 時，直接使用它即可。
- **`chip_top`**（[`rtl/chip_top.sv`](rtl/chip_top.sv)）把 `mpu_top` 包在實體 **sky130A I/O 焊墊** 內（提供 ESD 防護、準位轉換與打線焊墊金屬），做成可獨立下線的 ASIC 晶粒。它對外共 12 支接腳：8 支訊號腳（`clock_i`、`reset_ni`、`serial_rx_i`、`serial_tx_o`、`frame_busy_o`、`frame_done_o`、`uart_rx_error_o`、`uart_tx_busy_o`）與 4 支電源／接地腳（`vccd`、`vssd`、`vddio`、`vssio`）。

---

## 4. 專案概覽

| 項目 | 內容 |
| --- | --- |
| 硬體描述語言 | SystemVerilog-2012（`logic`、`always_ff`、packed 二維陣列、`generate`、`typedef enum`） |
| 核心頂層／檔案 | `mpu_top` / `rtl/mpu_top.sv` |
| 全晶片頂層／檔案 | `chip_top` / `rtl/chip_top.sv` |
| 預設矩陣維度 | 2 × 2，1 位元元素 |
| 預設 UART 格式 | 115200 baud、8N1（8 資料位元、無同位元、1 停止位）、LSB first、16 倍過採樣 |
| 預設時脈 | 50 MHz（`CLOCK_PERIOD = 20.0 ns`） |
| 模擬／靜態檢查工具 | Icarus Verilog 12（`-g2012`）、Verilator 5.x |
| FPGA 目標元件 | Intel Cyclone IV E `EP4CE6E22C8`，Quartus II 13.1+ / Quartus Prime Lite |
| ASIC 製程（PDK） | [sky130A](#107-認識-sky130a-pdk)（`sky130_fd_sc_hd` 標準元件庫、`sky130_ef_io` I/O 焊墊） |
| ASIC 流程 | LibreLane 3.0.17（Nix），`meta.version: 2`，**Chip flow**（也支援僅核心的 Classic flow） |

---

## 5. 快速開始：五分鐘跑完模擬

你**不需要**準備 FPGA 開發板或安裝龐大的 ASIC 工具，只要在 Linux、macOS 或 Windows（WSL / MSYS2）上執行幾行指令就能跑完模擬驗證。

### 步驟一：安裝 Icarus Verilog

```bash
# Ubuntu / Debian / WSL
sudo apt-get update && sudo apt-get install -y iverilog
```

> **Windows 若不使用 WSL**：可安裝 [MSYS2](https://www.msys2.org/)，在 MSYS2 UCRT64 shell 執行 `pacman -S mingw-w64-ucrt-x86_64-iverilog`。不過如果你之後也想跑 ASIC 流程，**強烈建議直接安裝 WSL 2**（見[第 10.2 節](#102-windows從零安裝-wsl-2)）。

### 步驟二：執行全部 5 個 testbench

在專案根目錄執行：

```bash
bash scripts/run_sim.sh
```

每個 testbench 都會**自我檢查**：自動送入測試向量並比對輸出，不需靠肉眼看波形。預期輸出結尾如下：

```text
[PASS ] tb_operator_and: ALL TESTS PASSED
[PASS ] tb_operator_shift: ALL TESTS PASSED
[PASS ] tb_uart: ALL TESTS PASSED
[PASS ] tb_mpu_top: ALL TESTS PASSED
[PASS ] tb_chip_top: ALL TESTS PASSED
All testbenches finished.
```

### 步驟三：執行靜態 Lint 與黃金向量產生器

```bash
# 檢查 SystemVerilog 語法、位寬與潛在錯誤（需安裝 Verilator；不需 C++ 編譯器）
bash scripts/lint.sh

# 針對任意矩陣維度與 UART 設定產生預期位元組與線路波形
python3 scripts/gen_vectors.py --rows 2 --cols 2 --matrix-a 1011 --matrix-b 0111
```

`gen_vectors.py` 輸出：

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

## 6. 通訊協定

### 6.1 訊框格式

對於 `ROWS × COLS` 的矩陣（令元素總數 `E = ROWS · COLS`）：

**主機 → 晶片（輸入訊框，共 `1 + 2·E` 個位元組）**

| 位元組索引 | 0 | 1 … E | E+1 … 2·E |
| --- | --- | --- | --- |
| 內容 | `SOF_IN`（預設 `0xA5`） | 矩陣 **A**，row-major | 矩陣 **B**，row-major |

**晶片 → 主機（輸出訊框，共 `1 + E` 個位元組）**

| 位元組索引 | 0 | 1 … E |
| --- | --- | --- |
| 內容 | `SOF_OUT`（預設 `0x5A`） | 矩陣 **C**，row-major |

- **一個元素佔一個 UART 位元組**：每個元素放在該位元組的 **bit 0（最低有效位 LSB）**。接收時忽略高位元（`bit 1 … UART_DATA_BITS-1`）；發送時高位元固定填 `0`。
- **Row-major（列優先）順序**：先第一列由左到右，再第二列由左到右，依此類推。2 × 2 矩陣的順序為 `[0][0], [0][1], [1][0], [1][1]`。

### 6.2 完整範例（預設 2 × 2）

設：

$$
A = \begin{bmatrix} 1 & 0 \\ 1 & 1 \end{bmatrix}, \quad
B = \begin{bmatrix} 0 & 1 \\ 1 & 1 \end{bmatrix} \quad \Longrightarrow \quad
C = A \odot B = \begin{bmatrix} 0 & 0 \\ 1 & 1 \end{bmatrix}
$$

依 row-major 攤平：`A = [1, 0, 1, 1]`、`B = [0, 1, 1, 1]`、`C = [0, 0, 1, 1]`。

```text
主機 -> 晶片（9 bytes）: A5  01 00 01 01  00 01 01 01
晶片 -> 主機（5 bytes）: 5A  00 00 01 01
```

### 6.3 UART 線路格式

每個位元組都以標準非同步串列格式傳送（LSB 先送）：

```text
閒置 (1) | 起始位 (0) | D0 | D1 | ... | D(DATA_BITS-1) | [奇偶位] | 停止位 (1) [, 停止位 (1)]
```

| 參數 | 有效範圍 | 預設值 | 說明 |
| --- | --- | --- | --- |
| `UART_DATA_BITS` | 5 … 9 | 8 | 每字元的資料位元數 |
| `UART_PARITY` | 0 / 1 / 2 | 0 | `0` = 無、`1` = 奇同位、`2` = 偶同位 |
| `UART_STOP_BITS` | 1 / 2 | 1 | 停止位個數 |

`uart_rx` 以 **16 倍過採樣** 在每個位元的正中央取樣；`uart_tx` 從同一顆 16 倍除頻器除出 1 倍位元節拍，確保收發兩端不會因四捨五入差異而累積漂移。

完整時序表、狀態機定義、Python 主機端範例與相容性清單，請參閱 [`docs/protocol.zh-Hant.md`](docs/protocol.zh-Hant.md)（[English](docs/protocol.md)）。

---

## 7. 可調參數

| 模組 | 參數 | 預設值 | 說明 |
| --- | --- | --- | --- |
| `mpu_top` / `chip_top` | `ROWS`, `COLS` | `2`, `2` | 矩陣列數與行數 |
| | `CLK_FREQ` | `50_000_000` | 輸入時脈頻率（Hz） |
| | `BAUD_RATE` | `115200` | UART 鮑率（bit/s） |
| | `UART_DATA_BITS` | `8` | 每字元資料位元數（`5`–`9`） |
| | `UART_PARITY` | `0` | `0` = 無、`1` = 奇、`2` = 偶 |
| | `UART_STOP_BITS` | `1` | `1` 或 `2` 個停止位 |
| | `SOF_IN`, `SOF_OUT` | `8'hA5`, `8'h5A` | 輸入與輸出訊框標頭位元組 |
| `uart_rx` / `uart_tx` | `CLK_FREQ`, `BAUD_RATE`, `DATA_BITS`, `PARITY`, `STOP_BITS`, `OVERSAMPLE` | — | 同上；`OVERSAMPLE = 16` |
| `operator_and` | `ROWS`, `COLS` | `2`, `2` | 矩陣維度（1 位元元素） |
| `operator_shift` | `ROWS`, `COLS` | `2`, `2` | 矩陣維度（1 位元輸入、2 位元移位結果） |

若要客製化參數，請修改 [`rtl/mpu_top.sv`](rtl/mpu_top.sv) 的預設值（並同步更新 [`rtl/chip_top.sv`](rtl/chip_top.sv)），或是另外寫一層薄薄的 wrapper 來覆寫 `mpu_top` 參數。更動 `CLK_FREQ` 時，別忘了同步修改 [`fpga/quartus/mpu.sdc`](fpga/quartus/mpu.sdc) 與 [`asic/librelane/config.yaml`](asic/librelane/config.yaml) 中的 `CLOCK_PERIOD`。

---

## 8. 硬體架構

### 模組一覽

| 檔案 | 模組 | 職責 |
| --- | --- | --- |
| [`rtl/chip_top.sv`](rtl/chip_top.sv) | `chip_top` | ASIC 晶粒頂層：把 `mpu_top` 包進 8 個 `gpiov2_pad_wrapped` 訊號焊墊與 4 個 clamped 電源焊墊（`vccd`/`vssd` 為 LVC、`vddio`/`vssio` 為 HVC）；12 條焊墊環電源軌透過相鄰對接串接，核心電源軌再橋接至 PDN 核心環 |
| [`rtl/mpu_top.sv`](rtl/mpu_top.sv) | `mpu_top` | 核心頂層：5 狀態訊框 FSM、1-D/2-D 矩陣緩衝區、UART 與運算器連接 |
| [`rtl/uart/uart_baud.sv`](rtl/uart/uart_baud.sv) | `uart_baud` | 產生頻率為 `BAUD_RATE × OVERSAMPLE` 的單時脈寬 `baud_tick_o` 脈衝 |
| [`rtl/uart/uart_rx.sv`](rtl/uart/uart_rx.sv) | `uart_rx` | 兩級正反器同步器、起始位抗突波確認、中點取樣、訊框／同位元錯誤偵測 |
| [`rtl/uart/uart_tx.sv`](rtl/uart/uart_tx.sv) | `uart_tx` | 將 `baud_tick` 除 16 得位元節拍、LSB first 移位輸出、插入同位元與停止位 |
| [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) | `operator_and` | 純組合邏輯 `matrix_result_o = matrix_a_i & matrix_b_i`（零時脈延遲） |
| [`rtl/operator/operator_shift.sv`](rtl/operator/operator_shift.sv) | `operator_shift` | 獨立的組合邏輯左移範例（`{1'b0, a} << b`，未在 `mpu_top` 中使用） |

### 頂層訊框狀態機（`mpu_top`）

```text
S_WAIT_SOF ──(SOF_IN)──► S_LOAD_A ──(E 個位元組)──► S_LOAD_B ──(E 個位元組)──► S_SEND_SOF ──(TX ready)──► S_SEND_DATA ──(完成)──► S_WAIT_SOF
```

注意這裡**沒有 `S_COMPUTE` 狀態**：因為 `operator_and` 直接以純組合邏輯接在 `matrix_a` 與 `matrix_b` 暫存器上，當 `B` 的最後一個元素存入後，下一個時脈週期答案 `C` 就已經算好了。

### 全專案共用的 RTL 設計慣例

- **`valid/ready` 握手**：`uart_rx`、`mpu_top`、`uart_tx` 之間傳遞位元組時一律採用 `valid` + `ready` 握手，下游忙碌時不會遺失位元組。
- **明確的 `typedef enum logic [2:0]` 狀態機**：三個狀態機（`mpu_top`、`uart_rx`、`uart_tx`）都用列舉型別宣告狀態，確保模擬與 Yosys 合成看到完全一致的狀態編碼。
- **單一時脈域**：所有正反器都吃同一支 `clock_i`；非同步的 `serial_rx_i` 進入 `uart_rx` 後先經過兩級正反器同步，避免亞穩態（metastability）。
- **可攜式 SystemVerilog**：`mpu_top` 及其子模組完全不綁定任何 FPGA 或 ASIC 廠商原語，能在 Icarus Verilog、Verilator、Quartus 與 Yosys 之間無縫共用。

> **加寬資料位寬的小提醒**：若未來將元素從 1 位元改為 `DATA_W` 位元，相乘前務必先把運算元零擴展或符號擴展到 `2 * DATA_W` 位元，否則 Verilog 會把 `8-bit * 8-bit` 截斷回 8 位元！

---

## 9. FPGA 流程（Intel Quartus）

FPGA 開發板本身已經有實體封裝接腳，因此 Quartus 專案直接合成 **`mpu_top`**（不需要 `chip_top` 與 sky130 焊墊元件）。

1. 使用 **Quartus II 13.1** 或 **Quartus Prime Lite** 開啟 [`fpga/quartus/mpu.qpf`](fpga/quartus/mpu.qpf)。
2. 開啟 [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf)，依你的開發板取消註解並修改腳位指定。範本對應 DE0-Nano 等級的 Cyclone IV E（`EP4CE6E22C8`）板子：
   - `clock_i` → `PIN_R9`（50 MHz 振盪器）
   - `reset_ni` → `PIN_L3`（低態有效按鍵）
   - `serial_rx_i` / `serial_tx_o` → `PIN_T9` / `PIN_R8`（連接至 USB-to-TTL 序列埠轉接器）
   - `frame_busy_o`、`frame_done_o`、`uart_rx_error_o`、`uart_tx_busy_o` → `PIN_A8`–`PIN_D8`（選用的狀態 LED）
3. 點選 **Processing → Start Compilation** 編譯，再用 **Tools → Programmer** 將 `.sof` 燒錄進 FPGA。
4. 開啟序列埠終端機設為 **115200 8N1**，以十六進位送出 `A5 01 00 01 01 00 01 01 01`，確認收到回覆 `5A 00 00 01 01`。

[`fpga/quartus/mpu.sdc`](fpga/quartus/mpu.sdc) 設定了 50 MHz（`20.000 ns`）時脈以及 `reset_ni`、`serial_rx_i` 與各輸出接腳的時序約束。

---

## 10. ASIC 流程：用 LibreLane 從 RTL 走到全晶片 GDSII

**LibreLane** 是 OpenLane 2 的開源後繼工具。它透過單一 YAML 設定檔串聯整套開源 EDA 工具鏈：**Yosys**（合成）、**OpenROAD**（平面規劃、焊墊環、置放、時脈樹、繞線、寄生萃取與 STA）、**Magic** 與 **KLayout**（GDSII 產出與 DRC），以及 **Netgen**（LVS）。

本專案預設使用 **`Chip` flow**（[`asic/librelane/config.yaml`](asic/librelane/config.yaml) 中的 `meta.flow: Chip`），在 `mpu_top` 核心外圍擺上 12 個 **sky130A** 焊墊，輸出整顆晶粒的 GDSII（`chip_top.gds`）。（同時保留對舊版僅核心 **`Classic` flow** 的支援以便對照。）

- LibreLane 官方文件：<https://librelane.readthedocs.io/en/latest/>
- Nix 安裝指南：<https://librelane.readthedocs.io/en/latest/installation/nix_installation/index.html>
- **建議硬體資源**：約 20 GB 可用磁碟空間（Nix store 約 3 GB、sky130A PDK 約 2 GB、run 輸出目錄）、至少 8 GB 記憶體（建議 16 GB）、4 核心以上 CPU。

### 10.1 我該選哪種安裝方式？

| 你的作業系統 | 建議安裝路徑 |
| --- | --- |
| Windows 10（2004+）或 Windows 11 | **WSL 2 + Ubuntu → Nix → LibreLane**（[10.2](#102-windows從零安裝-wsl-2)、[10.3](#103-安裝-nix)、[10.4](#104-安裝-librelane)） |
| Ubuntu 22.04+ / 其他 Linux | **Nix → LibreLane**（[10.3](#103-安裝-nix)、[10.4](#104-安裝-librelane)） |
| macOS 15（Sequoia）以上 | **Nix → LibreLane**（[10.3](#103-安裝-nix)、[10.4](#104-安裝-librelane)） |
| 無法安裝 Nix 的受限環境 | 使用 LibreLane 官方 Docker 映像並於執行時加上 `--dockerized` |

### 10.2 Windows：從零安裝 WSL 2

不需要任何 Linux 經驗即可完成：

1. **確認 Windows 版本**：按 `Win+R` 輸入 `winver`，確認組建編號為 **19041** 以上，並確定主機板 BIOS/UEFI 已開啟虛擬化（`VT-x` / `SVM`）。
2. **以系統管理員身分開啟 PowerShell**，安裝 WSL 與 Ubuntu：

   ```powershell
   wsl --install -d Ubuntu
   ```

   *（較舊的 Windows 10 若無此指令，請先用 `dism.exe` 啟用 `Microsoft-Windows-Subsystem-Linux` 與 `VirtualMachinePlatform`、重新開機、安裝 [WSL 2 核心更新](https://wslstorestorage.blob.core.windows.net/wslblob/wsl_update_x64.msi)、執行 `wsl --set-default-version 2`，再執行 `wsl --install -d Ubuntu`。）*
3. **依提示重新開機**，從開始功能表啟動 **Ubuntu**，設定一組 UNIX 使用者名稱與密碼（輸入密碼時畫面不會顯示任何字元，這是正常的）。
4. **確認版本為 WSL 2**（在 PowerShell 執行）：

   ```powershell
   wsl --list --verbose
   ```

   確認 `VERSION` 顯示 `2`（若為 `1` 請執行 `wsl --set-version Ubuntu 2`）。
5. **在 Ubuntu 內啟用 `systemd`**（Nix 背景服務需要）：

   ```bash
   sudo tee /etc/wsl.conf >/dev/null <<'EOF'
   [boot]
   systemd=true

   [interop]
   appendWindowsPath=true
   EOF
   ```

   接著在 PowerShell 執行 `wsl --shutdown`，重開 Ubuntu 並檢查 `systemctl is-system-running` 是否顯示 `running` 或 `degraded`。
6. **在 Ubuntu 內安裝基礎工具**：

   ```bash
   sudo apt-get update && sudo apt-get upgrade -y
   sudo apt-get install -y git curl wget build-essential python3 python3-pip
   ```

7. **在 WSL 內開啟專案**：
   - **選項 A（最簡單）**：`cd /mnt/d/GitHub/cw1997/digital-ic-design-101`
   - **選項 B（檔案 I/O 較快）**：把專案 clone 或複製到 Linux 家目錄（`~/digital-ic-design-101`）。

### 10.3 安裝 Nix

Nix 會將每個 EDA 工具鎖定在精確版本，並直接從 FOSSi Foundation 下載預先編譯好的二進位檔，免去自行編譯的麻煩。

> **請勿用 `apt` 或 `brew` 安裝 Nix**，發行版內建版本通常過舊，會導致 LibreLane flake 無法載入。

在 Ubuntu（WSL）、Linux 或 macOS 15+ 終端機執行以下指令：

```bash
curl --proto '=https' --tlsv1.2 -fsSL https://artifacts.nixos.org/nix-installer | sh -s -- install --no-confirm --extra-conf "
    extra-substituters = https://nix-cache.fossi-foundation.org
    extra-trusted-public-keys = nix-cache.fossi-foundation.org:3+K59iFwXqKsL7BNu6Guy0v+uTlwsxYQxjspXzqLYQs=
    extra-experimental-features = nix-command flakes
"
```

安裝完成後**關閉並重新開啟終端機**讓 `/nix` 加入 `PATH`，再檢查：

```bash
nix --version
```

*（若先前已安裝過 Nix 但缺少上述三行 `extra-*` 設定，請補進 `/etc/nix/nix.conf` 並執行 `sudo pkill nix-daemon` 重啟服務。）*

### 10.4 安裝 LibreLane

```bash
git clone https://github.com/librelane/librelane ~/librelane
nix-shell ~/librelane/shell.nix
```

第一次執行會下載約 3 GB 工具並切換成 `[nix-shell:~/librelane]$` 提示字元。**之後所有 `librelane` 指令都必須在這個 `nix-shell` 中執行。**

先跑一次官方煙霧測試，驗證工具鏈並順便下載 `sky130A` PDK（約 2 GB 存於 `~/.ciel`）：

```bash
librelane --log-level ERROR --condensed --show-progress-bar --smoke-test
```

看到結尾印出 `Flow complete.` 即代表安裝成功。

### 10.5 建置本專案的 GDSII

在 LibreLane 的 `nix-shell` 中切到 ASIC 設定目錄：

```bash
cd /mnt/d/GitHub/cw1997/digital-ic-design-101/asic/librelane
```

**快速合成檢查**（只跑到 Yosys 把 RTL 映射成 `sky130_fd_sc_hd` 邏輯閘就停）：

```bash
librelane --condensed -T Yosys.Synthesis --run-tag synth-demo config.yaml
```

**完整全晶片 RTL-to-GDSII 流程**：

```bash
librelane --run-tag chip-demo config.yaml
```

產出的晶粒佈局位於 `runs/chip-demo/final/gds/chip_top.gds`（同時會在 `runs/chip-demo/final/render/chip_top.png` 產生預覽圖）。

你也可以試跑 [`config.example.yaml`](asic/librelane/config.example.yaml)（`librelane --run-tag chip-area0 config.example.yaml`），對照 `AREA 0` 與預設 `DELAY 0` 合成策略的差異。

#### Chip 流程各階段在做什麼？

| 階段 | 步驟目錄（於 `chip-final`） | 工作內容 |
| --- | --- | --- |
| 合成與檢查 | `01-yosys-jsonheader` … `08-openroad-staprepnr` | 展開並將 `chip_top` 合成為標準元件（保留 I/O 焊墊為 black box）；檢查無未映射元件、無 latch、無組合迴路 |
| 平面規劃、焊墊環與電源網 | `09-openroad-floorplan` … `21-openroad-globalplacementskipio` | 建立 900 × 900 µm 晶粒與 400 × 400 µm 核心區（`250..650`），透過 `pad_cfg.tcl` 擺放 12 個焊墊 + 4 個角落 + 100 個焊墊填充細胞，建置核心電源網格與核心環 |
| 置放與時脈樹 | `22-odb-applydeftemplate` … `33-openroad-stamidpnr-2` | 標準元件置放、修復斜率／電容違規、合成平衡時脈樹（CTS）、修復 hold/setup 時序 |
| 繞線與天線修復 | `34-openroad-globalrouting` … `48-odb-cellfrequencytables` | 全域與細部繞線、插入天線二極體、填充空位 fill cell |
| 寄生萃取與簽核 STA | `49-openroad-rcx`、`50-openroad-stapostpnr` | 萃取導線電阻電容（SPEF），並在全部 9 個 PVT/RC corner 上做靜態時序分析 |
| GDSII 輸出與驗證 | `51-magic-streamout` … `74-misc-reportmanufacturability` | 以 Magic 與 KLayout 輸出 GDSII、渲染預覽圖、執行 XOR、DRC、SPICE 萃取、Netgen LVS 與各項時序檢查 |

*（註：`config.yaml` 設 `RUN_LINTER: false` 以免重複執行 Verilator，因為 `scripts/lint.sh` 已同時覆蓋 RTL 與 testbench；`KLayout.SealRing`、`KLayout.Filler` 與 `KLayout.Density` 因固定版 sky130A PDK 未附腳本而自動略過。）*

> **目前 `config.yaml` 設定檔：**`SYNTH_PARAMETERS` 改用 **256 × 256** 矩陣。LibreLane 只有在明確設定 `DIE_AREA` 時才會把它匯出給焊墊環步驟，因此本設定固定 4340 × 4340 µm 晶粒與 `250..4090` µm 核心區（利用率約 50%），而 `pad_cfg.tcl` 在未設 `DIE_AREA` 時會改讀平面規劃的晶粒邊界。專案版 [`magicrc`](asic/librelane/magicrc) 會抑制非必要的 sky130 GDS 讀取診斷訊息；`MAGIC_DRC_USE_GDS: false` 則讓 Magic DRC 改查 DEF/LEF 視圖，避開焊墊内部的大量假警報。

> **焊墊環電源佈線：**`chip_top.sv` 把每種焊墊電源腳各自保留為獨立的環狀網路（`ring_*`），讓以 LEF 抽象視圖萃取的 LVS 網表與實際相鄰對接的電源軌一致。`VDD_NETS`/`GND_NETS` 使用內部核心電源 `vccd_core`/`vssd_core`；`PDN_CORE_RING: true` 產生核心環，`pad_cfg.tcl` 再由西側 `u_pad_vccd`／`u_pad_vssd` 的 met3 腳位各加一條 M3M4 中介層橋接至核心環。四個電源腳位接在對應 clamped 電源焊墊的打線接腳（`VCCD_PAD`/`VSSD_PAD`/`VDDIO_PAD`/`VSSIO_PAD`）。

#### 常用 LibreLane CLI 旗標

| 旗標 | 功用 |
| --- | --- |
| `--run-tag <名稱>` | 將結果寫入 `runs/<名稱>/` 而非 `runs/RUN_<時間戳>/` |
| `--last-run` | 沿用最新一次 run 目錄 |
| `-T <步驟>` / `-F <步驟>` | 執行到指定步驟後停止／從指定步驟開始（例如 `-T Yosys.Synthesis`） |
| `--only <步驟>` | 只執行單一步驟 |
| `-c KEY=VALUE` | 從命令列覆寫設定變數（JSON 值，例如 `-c CLOCK_PERIOD=9`） |
| `-j <n>` | 限制平行執行的執行緒數 |
| `--save-views-to <目錄>` | 把 `final/` 交付物複製到指定資料夾 |
| `-f <流程>` | 切換流程：`Classic`、`OpenInKLayout`、`OpenInOpenROAD`、`OpenInMagic` 等 |
| `--condensed` | 精簡終端機輸出，隱藏子工具冗長日誌 |
| `--overwrite` | 允許覆寫既有 `--run-tag` 目錄 |

#### 單核心合成效能基準

於 LibreLane 3.0.17（預設 2 × 2 RTL、已快取 `sky130A` PDK、WSL 限制單核心 `librelane -j 1 --condensed -T Yosys.Synthesis <config>`，三次中位數）：

| 設定檔 | `SYNTH_STRATEGY` | 耗時中位數 | 峰值 RSS |
| --- | --- | ---: | ---: |
| `config.yaml` | `DELAY 0` | **2.36 s** | 68.25 MiB |
| `config.example.yaml` | `AREA 0` | **2.40 s** | 68.35 MiB |

### 10.6 檢視結果

每次完成執行都會產生 `runs/<tag>/final/`（或 `runs/RUN_<時間戳>/final/`）。在 `asic/librelane` 目錄內操作：

#### 10.6.1 `final/` 目錄內的產出檔案

| 路徑 | 說明 |
| --- | --- |
| `gds/chip_top.gds` | **最終 GDSII 佈局檔**（主要 stream-out 成果） |
| `mag_gds/`, `klayout_gds/` | 分別由 Magic 與 KLayout 輸出的 GDSII，供 `KLayout.XOR` 交叉比對 |
| `def/chip_top.def`, `odb/chip_top.odb` | 置放繞線後的 DEF 文字檔與 OpenDB 二進位資料庫 |
| `nl/chip_top.nl.v`, `pnl/chip_top.pnl.v` | 閘級 Verilog 網表（分別為不含與含電源／接地接腳） |
| `sdc/chip_top.sdc` | 實作與 STA 實際套用的時序約束檔 |
| `spef/{nom,min,max}/` | 依內連線 corner 分類的寄生參數萃取檔 |
| `lib/<corner>/`, `sdf/<corner>/` | 各 corner 時序庫與反標延遲檔（SDF） |
| `mag/`, `spice/`, `vh/`, `json_h/` | Magic 佈局資料庫、萃取 SPICE 網表、Verilog header、Yosys JSON |
| `render/chip_top.png` | 整顆晶片的版圖渲染預覽圖 |
| `metrics.json`, `metrics.csv` | 本次執行的完整統計指標 |

*（註：Chip 流程會略過 `Magic.WriteLEF`，因為整顆晶粒不是子巨集模組，所以沒有 `final/lef/` 目錄。）*

#### 10.6.2 一鍵查看關鍵指標

針對 `runs/chip-final` 執行下列 Python 片段（或把 `run` 改成你的 `--run-tag`）：

```bash
python3 - <<'PY'
import json
run = 'runs/chip-final'
m = json.load(open(f'{run}/final/metrics.json'))
T = 20.0  # CLOCK_PERIOD（ns），需與 config.yaml 一致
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

`runs/chip-final` 的輸出：

```text
run            : runs/chip-final
std cells      : 2877
pad cells      : 112
pad area       : 401083.0 um2
die area       : 0.810 mm2
core area      : 0.159 mm2
setup slack    : 11.945 ns
hold  slack    : 0.106 ns
Fmax estimate  : 124.1 MHz
total power    : 7.099 mW
```

`metrics.json` 常用欄位對照：

| 欄位名稱 | 單位 | 意義 |
| --- | --- | --- |
| `design__instance__count` | 個 | 所有實例總數（含 fill cell、tap cell 與焊墊） |
| `design__instance__count__stdcell` | 個 | 核心內的標準元件數（不含 fill cell 與焊墊，含 tap cell） |
| `design__instance__count__class:*` | 個 | 依類型拆分（`sequential_cell`、`clock_buffer`、`timing_repair_buffer`、`tap_cell`、`fill_cell`、`input_output_pad`、`power_pad`、`pad_spacer` 等） |
| `design__die__area`, `design__core__area` | µm² | 晶粒總面積與內圈核心面積 |
| `timing__setup__ws`, `timing__hold__ws` | ns | 橫跨 9 個 corner 的最差 setup 與 hold 餘裕（正值代表通過） |
| `clock__skew__worst_setup`, `clock__skew__worst_hold` | ns | 時脈樹合成後的最差時脈偏斜 |
| `power__total` | W | 預設翻轉率下的總估計功耗 |
| `route__drc_errors` | 個 | 細部繞線階段回報的 DRC 違規數 |
| `magic__drc_error__count`, `klayout__drc_error__count` | 個 | 兩套工具獨立檢查 GDSII 的 DRC 違規數 |
| `design__xor_difference__count` | 個 | Magic 與 KLayout 輸出 GDSII 的幾何差異數 |
| `design__lvs_error__count` | 個 | Netgen LVS 電路與佈局不符的項目數 |
| `design__power_grid_violation__count` | 個 | 電源網格檢查回報的未連接形狀數 |

#### 10.6.3 估算最高工作頻率（$F_{\max}$）

Setup slack 代表在 `CLOCK_PERIOD = 20 ns` 結束前還剩多少時間餘裕，因此最高頻率的一階估算式為：

$$F_{\max} \approx \frac{1}{\text{CLOCK\_PERIOD} - \text{worst setup slack}}$$

以 `chip-final` 為例（`20.0 - 11.945 = 8.055 ns`），最慢 corner 估算為 **~124.1 MHz**，最快 corner（`max_ff_n40C_1v95`，`+14.726 ns`）可達 **~189.6 MHz**：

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

解讀時請留意三點：
1. `IO_DELAY_CONSTRAINT` 是週期的百分比，而 `CLOCK_UNCERTAINTY_CONSTRAINT` 是固定 ns，所以請將 $F_{\max}$ 視為一階估算。
2. STA 是靜態時序模型而非實測矽晶片，務必預留製程變異、壓降與老化的設計餘裕。
3. 若想確認晶片真的能跑在某個目標頻率，請直接用 `-c CLOCK_PERIOD=9` 重跑一次，確認所有 slack 仍為正值。

#### 10.6.4 閱讀時序與其他報告

- **時序總覽**：開啟 `runs/chip-final/50-openroad-stapostpnr/summary.rpt`（或 `*-openroad-stapostpnr/summary.rpt`），一表看盡 9 個 corner 的 setup/hold WNS、TNS 與 cap/slew 違規數。
- **詳細路徑報告**：進入 `*-openroad-stapostpnr/<corner>/`：
  - `max.rpt`：最長 setup 路徑（時脈發射 → 組合邏輯 → 捕獲正反器）
  - `min.rpt`：最短 hold 路徑
  - `checks.rpt`：未被時脈約束覆蓋的路徑（正常應為空）
  - `clock.rpt`：時脈週期、波形與 propagated clock 狀態
- **繞線 DRC**：檢查 `runs/chip-final/39-openroad-detailedrouting/chip_top.drc`（空檔代表 0 繞線違規）。
- **合成統計**：執行 `-T Yosys.Synthesis` 後可看 `runs/<tag>/*-yosys-synthesis/reports/stat.rpt`、`chk.rpt` 與 `latch.rpt`。

#### 10.6.5 視覺化檢視版圖

```bash
librelane --run-tag chip-demo --flow OpenInKLayout  config.yaml   # KLayout：檢視完整 GDS 圖層
librelane --run-tag chip-demo --flow OpenInOpenROAD config.yaml   # OpenROAD GUI：檢視元件、電源網與繞線
librelane --run-tag chip-demo --flow OpenInMagic    config.yaml   # Magic：檢視萃取視圖
```

- Windows 11 內建 **WSLg**，可直接彈出圖形視窗。
- Windows 10 需安裝 X server（如 VcXsrv）並設定 `DISPLAY`。
- 無圖形介面時可直接查看 `final/render/chip_top.png`，或用 Windows 版 KLayout 開啟 `final/gds/chip_top.gds`。

#### 10.6.6 檢視簽核報告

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

各報告路徑（使用萬用字元 `*` 可不受步驟編號變動影響）：
- **Magic DRC**：`runs/<tag>/*-magic-drc/reports/drc.magic.rpt`（與 `.lyrdb`）
- **KLayout DRC**：`runs/<tag>/*-klayout-drc/reports/drc.klayout.json`（與 `.lyrdb`）
- **KLayout XOR**：`runs/<tag>/*-klayout-xor/xor.xml`
- **Netgen LVS**：`runs/<tag>/*-netgen-lvs/netgen-lvs.log` 與 `reports/lvs.netgen.rpt`
- **天線檢查**：`runs/<tag>/*-openroad-checkantennas*/reports/`
- **整次流程日誌**：`flow.log`、`warning.log`、`error.log`

### 10.7 認識 sky130A PDK

**SKY130** 是 SkyWater Technology 於 2020 年以 Apache-2.0 授權釋出的 130 nm CMOS 製程。**sky130A** 是 `open_pdks` 專案為開源 EDA 工具打包的版本，由 LibreLane 透過 CIEL 自動下載至 `~/.ciel/ciel/sky130/versions/<commit>/sky130A/`（約 2 GB，不放進 Git 倉庫）。

- **標準元件庫（`sky130_fd_sc_hd`）**：高密度 1.8 V 邏輯元件（如 `dfrtp_2`、`and2_2`、`clkbuf_16`、`tapvpwrvgnd_1`、`decap_3`、`fill_1`/`fill_2`、`diode_2`、`conb_1`、`clkdlybuf4s25_1`）。
- **I/O 焊墊庫（`sky130_fd_io` / `sky130_ef_io`）**：耐壓 3.3 V 的 I/O 焊墊元件（如 `sky130_ef_io__gpiov2_pad_wrapped`、`vccd_lvc_clamped_pad`、`vssd_lvc_clamped_pad`、`vddio_hvc_clamped_pad`、`vssio_hvc_clamped_pad`、角落細胞與匯流排間距填充細胞）。
- **9 個時序 Corner**：3 個 RC 寄生 corner（`nom`、`min`、`max`）× 3 個 PVT 製程溫度電壓點（`tt_025C_1v80`、`ss_100C_1v60`、`ff_n40C_1v95`）。Setup 時序通常由最慢的 `ss_100C_1v60` 決定；Hold 時序由最快的 `ff_n40C_1v95` 決定。

---

## 11. 參考結果

以下數據實測自本專案（預設 `2 × 2` 矩陣、50 MHz 目標時脈、`sky130A` `sky130_fd_sc_hd` + `sky130_ef_io`）：

### 11.1 全晶片結果（現行預設，`runs/chip-final`）

| 指標 | 數值 |
| --- | --- |
| 流程 | LibreLane 3.0.17 **Chip**，74 個自動化步驟（`01`–`74`），`Flow complete.` |
| 晶粒／核心面積 | 900 × 900 µm（`0.810 mm²`）／`250.24..649.98 × 250.24..647.36 µm`（`0.159 mm²`） |
| 焊墊 | 8 個 `gpiov2_pad_wrapped` + 2 個 LVC 核心電源焊墊（`vccd`/`vssd`）+ 2 個 HVC I/O 電源焊墊（`vddio`/`vssio`）、100 個焊墊填充細胞（`padcells = 112`）、4 個角落細胞（焊墊面積約 `401,083 µm²`） |
| 核心標準元件 | 2,877 個 `stdcell`（78 個循序正反器、386 個多輸入組合邏輯、12 個反相器、145 個時序修復緩衝器、32 個時脈緩衝器、2,220 個 tap cell、4 個角落細胞；1 個天線二極體）+ 41,323 個 fill cell |
| 最差 Setup 餘裕 | `+11.945 ns`（`max_ss_100C_1v60`），setup TNS 為 0 |
| 最差 Hold 餘裕 | `+0.106 ns`（`min_ff_n40C_1v95`），hold TNS 為 0 |
| 估算 $F_{\max}$ | ~124 MHz（慢速 corner）至 ~190 MHz（快速 corner） |
| 細部繞線 DRC／天線 | `0` / `0` |
| KLayout XOR | `0` 差異 |
| 總功耗（預設翻轉率） | `7.099 mW`（含 I/O 焊墊環） |
| Magic／KLayout DRC | 抽象細胞視圖上的 `150`（`nwell.4`）／`33`（`dnwell.2`）井區規則診斷；訊號繞線 DRC 為 `0` |
| Netgen LVS | `0` 錯誤 — `Circuits match uniquely`（兩側皆為 832 條網路、713 個元件）。焊墊環電源軌以獨立原理圖網路對齊相鄰對接，`vccd_core`/`vssd_core` 核心軌則以實體橋接連到焊墊環 |
| 電源網格檢查（PDN） | `0` 個未連接形狀 — 在核心環與焊墊環電源橋接完成後，OpenROAD PSM 對 `vccd_core`/`vssd_core` 檢查乾淨 |

> **教學上的重要區分**：Chip 流程確實跑完了完整的全晶粒實體實作（焊墊環、電源網格、時脈樹、繞線、RCX、9-corner STA 與 GDSII 輸出）。LVS（`Circuits match uniquely`）、XOR、訊號繞線 DRC、天線與 PDN 連通性檢查都已乾淨；剩下的簽核缺口是抽象細胞視圖上的 DRC（Magic `150` 個 `nwell.4`／KLayout `33` 個 `dnwell.2`），因此 `config.yaml` 仍放寬 DRC 錯誤閘（`ERROR_ON_* : false`），本流程仍**不是乾淨的可投片（tape-out）簽核**。若要看 DRC 為 0 的範例，請對照下方僅核心的 Classic 結果。

### 11.2 僅核心 Classic 結果（舊版對照，`runs/RUN_2026-12-07_16-47-43`）

| 指標 | 數值 |
| --- | --- |
| 流程 | LibreLane 3.0.17 **Classic**（僅 `mpu_top` 核心，無焊墊環） |
| 晶粒面積 | `118.76 µm × 129.48 µm`（約 `0.015 mm²`） |
| 標準元件數 | `622`（78 個循序、223 個多輸入組合、7 個反相器、118 個時序修復、32 個時脈緩衝、164 個 tap cell） |
| 核心利用率 | `50.8 %` |
| 最差 Setup／Hold 餘裕 | `+11.113 ns` / `+0.106 ns` |
| 估算 $F_{\max}$ | ~112.5 MHz（慢速）至 ~174.0 MHz（快速） |
| Magic + KLayout DRC | `0` / `0` |
| Netgen LVS／天線／PDN | `0` 錯誤（`Circuits match uniquely`）／`0`／`0` |
| 總功耗 | `0.400 mW` |

---

## 12. 疑難排解

| 現象 | 原因／解法 |
| --- | --- |
| `librelane: command not found` | 目前不在 Nix shell 內。請先執行 `nix-shell ~/librelane/shell.nix`。 |
| `experimental Nix feature 'nix-command' is disabled` | 將[第 10.3 節](#103-安裝-nix)的三行 `extra-*` 加進 `/etc/nix/nix.conf` 後執行 `sudo pkill nix-daemon`。 |
| 安裝 Nix 後在 WSL 報 daemon 錯誤 | 未啟用 `systemd`。在 `/etc/wsl.conf` 寫入 `[boot]\nsystemd=true`，PowerShell 執行 `wsl --shutdown` 再重開 Ubuntu。 |
| `bash: $'\r': command not found` | 腳本出現 Windows CRLF 換行。執行 `sed -i 's/\r$//' scripts/*.sh`（本倉庫 `.gitattributes` 已預設避免此問題）。 |
| 在 `/mnt/d` 執行極慢或 `I/O error` | WSL 跨系統 9p 檔案系統的開銷所致。把專案複製到 WSL 內的 `~/` 再建置即可。 |
| 第一次執行卡在下載 PDK | 正在下載 `sky130A`（約 2 GB）到 `~/.ciel`。確認磁碟剩餘約 20 GB 並重跑即可續傳。 |
| `[PAD-0002] ... touching, but connected to different nets` | 相鄰 sky130 焊墊需要 `R180` 旋轉。請保留 `config.yaml` 的 `PAD_CFG: "dir::pad_cfg.tcl"`。 |
| `Module sky130_ef_io__... does not have a port named ...` | 焊墊 Liberty 檔省略了電源腳，導致 Yosys 讀取報錯。請保留 `EXTRA_VERILOG_MODELS` 指向 `rtl/pads/sky130_pad_blackbox.sv`。 |
| Magic 日誌或 `error.log` 出現 `Error while reading cell ...` | 固定版 sky130 焊墊 GDS 在未使用的類比細胞中有未封閉邊界與重複擺放。專案版 [`magicrc`](asic/librelane/magicrc) 會抑制這些 GDS 讀取診斷；若換回預設 MagicRC，`MAGIC_CAPTURE_ERRORS: false` 仍可避免中斷流程。 |
| `OpenROAD.PadRing` 報 `can't read "::env(DIE_AREA)"` | 自訂 `PAD_CFG` 需要晶粒尺寸。`pad_cfg.tcl` 現在會回退到平面規劃的晶粒邊界；調整 `ROWS`/`COLS` 時請同步更新 `config.yaml` 的 `DIE_AREA`/`CORE_AREA`，讓核心區每側保留約 250 µm 給焊墊環。 |
| Chip 流程的 DRC 警告 | 全晶片流程仍會在抽象細胞視圖回報 `150` 個 Magic（`nwell.4`）／`33` 個 KLayout（`dnwell.2`）井區規則診斷；訊號繞線 DRC、XOR、LVS 與 PDN 都是 `0`（見[11.1](#111-全晶片結果現行預設runschip-final)）。若要看 DRC 為 0 的簽核，可對 `mpu_top` 跑 `Classic` 流程。 |
| 最後一步出現 `One or more deferred errors ... Illegal Overlap ... Hold violations found` | 預設只有兩個 checker 會致命：`Checker.IllegalOverlap`（`ERROR_ON_ILLEGAL_OVERLAPS`）與 `Checker.HoldViolations`（`HOLD_VIOLATION_CORNERS`）。教學用 `config.yaml`／`config.example.yaml` 已設 `ERROR_ON_ILLEGAL_OVERLAPS: false`（這些重疊是 `obsm4`/`metal4` LEF 抽象視圖的產物，LVS 仍比對成功），並設 `HOLD_VIOLATION_CORNERS: ["*tt*"]` 只讓標稱 corner 成為致命條件；其餘 ss corner 的 I/O hold 路徑與 Magic DRC、setup、slew、cap、antenna 都保留為警告。`config.mpw.yaml` 則刻意維持嚴格檢查以利簽核。 |
| 焊墊環電源 LVS 不符 | 保留 `chip_top.sv` 中各自獨立的 `ring_*` 網路，使用 clamped HVC/LVC 電源焊墊，將 `VDD_NETS`/`GND_NETS` 設為 `vccd_core`/`vssd_core`、`PDN_CORE_RING: true`，並讓 `pad_cfg.tcl` 的橋接幾何對齊 PDN 核心環預設值。 |
| KLayout 視窗打不開 | Windows 11 透過 WSLg 自動顯示；Windows 10 需安裝 X server（如 VcXsrv）。也可直接用 Windows 版 KLayout 開啟 `final/gds/chip_top.gds`。 |
| Quartus 報 `Specified license is not valid` | 請安裝有效 license，或改用免費涵蓋 Cyclone IV 的 Quartus Prime Lite。 |
| Testbench 模擬卡住不結束 | 檢查 DUT 與 testbench 的 `CLK_FREQ` 與 `BAUD_RATE` 是否一致；testbench 的位元週期是依此計算的。 |

---

## 13. 建議閱讀順序

依下列順序閱讀 RTL 檔案，每個檔案只依賴它前面的內容，最適合循序漸進學習：

1. [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) — 參數化埠、packed 二維陣列與純組合邏輯。
2. [`rtl/operator/operator_shift.sv`](rtl/operator/operator_shift.sv) — `generate` 迴圈（`for (genvar ...)`）與輸出位寬擴展。
3. [`rtl/uart/uart_baud.sv`](rtl/uart/uart_baud.sv) — 整數四捨五入除頻器與單週期脈衝節拍。
4. [`rtl/uart/uart_rx.sv`](rtl/uart/uart_rx.sv) — 兩級同步器、16 倍過採樣、狀態機設計與 `valid/ready` 握手。
5. [`rtl/uart/uart_tx.sv`](rtl/uart/uart_tx.sv) — 位元節拍除頻、LSB first 序列輸出與同位元產生。
6. [`rtl/mpu_top.sv`](rtl/mpu_top.sv) — 頂層協定狀態機、矩陣儲存與全模組整合。
7. [`rtl/chip_top.sv`](rtl/chip_top.sv) — 用 sky130A 實體 I/O 焊墊與電源域將核心包成完整晶粒。

**讀完這 7 個檔案後的延伸實作建議：**
- 把 `ROWS` 與 `COLS` 改成 `4`，進 LibreLane 比較面積與 $F_{\max}$ 變化（`--run-tag rows4`）。
- 啟用偶同位（`UART_PARITY = 2`）與 2 個停止位（`UART_STOP_BITS = 2`），用 `gen_vectors.py` 與模擬驗證。
- 把矩陣元素從 1 位元加寬成 4 位元或 8 位元（記得先把乘數擴展到 `2 * DATA_W` 位元再相乘）。

---

## 14. 文件索引

| 文件 | 內容 |
| --- | --- |
| [`README.md`](README.md) | 本文件的英文版 |
| [`docs/protocol.md`](docs/protocol.md) | 完整 UART 線路協定、時序計算、FSM 狀態與主機整合（英文） |
| [`docs/protocol.zh-Hant.md`](docs/protocol.zh-Hant.md) | 通訊協定與時序參考（繁體中文） |
| [`asic/librelane/config.yaml`](asic/librelane/config.yaml) | 附完整註解的 LibreLane Chip 流程設定檔（`DELAY 0`） |
| [`asic/librelane/config.example.yaml`](asic/librelane/config.example.yaml) | 獨立對照用的 Chip 流程設定檔（`AREA 0`） |
| [`asic/librelane/pad_cfg.tcl`](asic/librelane/pad_cfg.tcl) | 含 sky130 `R180` 旋轉、晶粒邊界回退與核心電源橋接的焊墊環擺放腳本 |
| [`asic/librelane/magicrc`](asic/librelane/magicrc) | 抑制非必要 PDK GDS 讀取診斷的專案版 Magic 啟動檔 |
| [`rtl/pads/sky130_pad_blackbox.sv`](rtl/pads/sky130_pad_blackbox.sv) | 僅供合成使用的焊墊接腳宣告 |
| [`tb/pdk_io_stubs.sv`](tb/pdk_io_stubs.sv) | 供模擬與 Verilator 使用的焊墊行為模型 |
| [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) | Quartus 專案設定與腳位範本 |
