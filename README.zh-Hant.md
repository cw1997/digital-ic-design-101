# 數位 IC 設計 101 — 純組合矩陣乘積加速器

這是一個小型、完全自包含的 **SystemVerilog** 教學專案，用同一份程式碼帶你走過數位 IC 設計流程：

**模擬與靜態檢查 → FPGA 原型驗證 → MPW ASIC 巨集（GDSII）**

電路透過**平行輸入接腳**直接接收兩個 1 位元矩陣，以純組合邏輯計算逐元素（Hadamard）乘積，再從**平行輸出接腳**直接輸出結果。沒有 UART、時脈、重置、狀態機或握手訊號。專案裡沒有任何程式碼產生器或黑盒子 IP，每一行 RTL 都是手寫的。

ASIC 目標是 **MPW（multi-project wafer）核心巨集**：LibreLane 以 Classic 流程硬化 `mpu_top`，由 shuttle 負責外圍 I/O 焊墊環、密封環與供電網路。因此本專案沒有全晶片焊墊封裝，也沒有外部電源焊墊。

[English](README.md) | **繁體中文**

---

## 目錄

1. [這個設計在做什麼](#1-這個設計在做什麼)
2. [專案目錄如何對應真實 IC 設計流程](#2-專案目錄如何對應真實-ic-設計流程)
3. [專案結構](#3-專案結構)
4. [專案概覽](#4-專案概覽)
5. [快速開始：五分鐘跑完模擬](#5-快速開始五分鐘跑完模擬)
6. [直接平行介面](#6-直接平行介面)
7. [可調參數](#7-可調參數)
8. [硬體架構](#8-硬體架構)
9. [FPGA 流程（Intel Quartus）](#9-fpga-流程intel-quartus)
10. [ASIC 流程：用 LibreLane 從 RTL 走到 GDSII](#10-asic-流程用-librelane-從-rtl-走到-gdsii)
11. [參考結果](#11-參考結果)
12. [疑難排解](#12-疑難排解)
13. [建議閱讀順序](#13-建議閱讀順序)
14. [文件索引](#14-文件索引)

---

## 1. 這個設計在做什麼

```text
平行 A/B 接腳 ──► mpu_top ──► operator_and ──► 平行 C 接腳
                  (連線)      (C = A & B)
```

1. 把兩個運算元分別驅動到 `matrix_a_i` 與 `matrix_b_i`。
2. `operator_and` 在每個位置計算 `C[r][c] = A[r][c] & B[r][c]`。
3. 讀取 `matrix_result_o`。不需要時脈邊緣；結果在組合邏輯傳播延遲後即跟隨輸入。

> **為什麼「乘法」會是一個 `&`（AND）閘？**  
> 本教學設計的每個矩陣元素只有 **1 位元**（`0` 或 `1`）。對 1 位元無號數而言，乘法在數學上等同於位元 AND（`&`）。我們保留 **Hadamard 乘積**這個名稱，是因為未來把資料寬度加寬時架構可以直接延用。

同一份核心 RTL 同時提供給 FPGA 與 ASIC 流程使用。

---

## 2. 專案目錄如何對應真實 IC 設計流程

| 階段 | 這個階段在做什麼 | 你會學到的觀念 | 位置 |
| --- | --- | --- | --- |
| **1. RTL 設計** | 用 SystemVerilog 描述硬體行為 | 參數化 packed 二維陣列、純組合邏輯、可重複使用的運算模組 | [`rtl/`](rtl/)（`mpu_top.sv` 核心） |
| **2. 功能驗證** | 進實體硬體前先用模擬證明功能正確 | 自我檢測 testbench、窮舉輸入掃描、Python 黃金模型 | [`tb/`](tb/)、[`scripts/gen_vectors.py`](scripts/gen_vectors.py) |
| **3. 靜態檢查** | 不跑模擬也能抓出錯誤 | Verilator `--lint-only`、位寬檢查、多重驅動檢查 | [`scripts/lint.sh`](scripts/lint.sh) |
| **4. FPGA 原型** | 燒到可程式邏輯晶片實測 | 合成、開發板腳位指定、路徑延遲約束 | [`fpga/quartus/`](fpga/quartus/) |
| **5. ASIC 實作** | 把 RTL 轉成可供 MPW 投片的巨集（GDSII） | Yosys 合成、相對尺寸平面規劃、PDN、置放、繞線、寄生萃取與 STA、DRC/LVS | [`asic/librelane/`](asic/librelane/) |

---

## 3. 專案結構

```text
.
├── rtl/                          # 可合成的 SystemVerilog 原始碼
│   ├── mpu_top.sv                # MPW 核心頂層：平行 A/B 輸入、平行 C 輸出、無時脈
│   └── operator/
│       ├── operator_and.sv       # 純組合 1 位元逐元素乘積（由 mpu_top 使用）
│       └── operator_shift.sv     # 純組合移位範例（獨立測試用）
├── tb/                           # 自我檢測 testbench
│   ├── tb_operator_and.sv        # 測試 2x2 與 3x2 逐元素 AND
│   ├── tb_operator_shift.sv      # 測試 2x2 與 3x2 逐元素移位
│   └── tb_mpu_top.sv             # 無時脈的 2x2 / 3x2 窮舉組合掃描
├── fpga/quartus/                 # Intel Cyclone IV E FPGA 的 Quartus 專案
│   ├── mpu.qpf                   # Quartus 專案檔
│   ├── mpu.qsf                   # 元件、原始碼清單與平行腳位範本
│   └── mpu.sdc                   # 無時脈 SDC（僅含註解的路徑延遲範例）
├── asic/librelane/               # LibreLane MPW 巨集流程
│   ├── config.yaml               # 單一 Classic 流程設定（2x2、單一時序角）
│   ├── config.example.yaml       # 8x8 實驗設定（放大平面規劃）
│   └── runs/                     # 執行結果目錄（git 忽略）
├── scripts/
│   ├── run_sim.sh                # 編譯並執行全部 3 個 testbench（Icarus 或 Verilator）
│   ├── lint.sh                   # 用 Verilator 檢查 RTL 與 testbench
│   └── gen_vectors.py            # Python 黃金模型：預期 row-major 結果向量
├── docs/
│   ├── protocol.md               # 直接平行介面參考（英文）
│   └── protocol.zh-Hant.md       # 直接平行介面參考（繁體中文）
├── .gitattributes                # 強制腳本與 HDL 檔案使用 LF 換行
├── README.md                     # 本文件的英文版
└── README.zh-Hant.md             # 本文件
```

### 為什麼 ASIC 流程沒有焊墊環？

MPW shuttle 會在每個使用者區塊外圍提供自己的 I/O 焊墊、密封環與電源配置。在這裡再硬化一層焊墊環不只重複，還會產生 shuttle 不該看到的外部電源腳（`vccd`/`vssd`/`vddio`/`vssio`）。因此 `mpu_top` 只以**核心巨集**形式硬化，僅保留標準元件電源軌，其平行埠就是巨集的邊界接腳。

---

## 4. 專案概覽

| 項目 | 內容 |
| --- | --- |
| 硬體描述語言 | SystemVerilog-2012（`logic`、packed 二維陣列、`generate`、參數化模組） |
| 頂層／檔案 | `mpu_top` / [`rtl/mpu_top.sv`](rtl/mpu_top.sv) |
| 預設矩陣維度 | 2 × 2，1 位元元素 |
| 介面 | 平行 `matrix_a_i`、`matrix_b_i` 輸入；平行 `matrix_result_o` 輸出 |
| 時脈 | 無 — 純組合邏輯，零週期延遲 |
| 模擬／靜態檢查 | Icarus Verilog（優先）或 Verilator `--binary --timing`；Verilator `--lint-only` |
| FPGA 目標 | Intel Cyclone IV E `EP4CE6E22C8`，Quartus II 13.1+ / Quartus Prime Lite |
| ASIC 製程（PDK） | sky130A（`sky130_fd_sc_hd` 標準元件）；不使用 `sky130_fd_io` 焊墊 |
| ASIC 流程 | LibreLane 3.0.17，`meta.version: 2`，**Classic**（MPW 核心巨集），單一時序角 |

---

## 5. 快速開始：五分鐘跑完模擬

不需要 FPGA 開發板，也不需要安裝龐大的 ASIC 工具。

### 步驟一：安裝模擬器

```bash
# Ubuntu / Debian / WSL
sudo apt-get update && sudo apt-get install -y iverilog verilator
```

> **Windows 若不使用 WSL**：可安裝 [MSYS2](https://www.msys2.org/)，再用 `pacman -S mingw-w64-ucrt-x86_64-iverilog` 安裝 Icarus。若之後想跑 ASIC 流程，強烈建議使用 WSL 2。

### 步驟二：執行全部 3 個 testbench

在專案根目錄執行：

```bash
bash scripts/run_sim.sh
```

腳本優先使用 Icarus Verilog，沒有時會改採 Verilator（此模式需要 `make` 與 C++ 編譯器）。每個 testbench 都會**自我檢查**。預期結尾如下：

```text
[PASS ] tb_operator_and: ALL TESTS PASSED
[PASS ] tb_operator_shift: ALL TESTS PASSED
[PASS ] tb_mpu_top: ALL TESTS PASSED
All testbenches finished.
```

### 步驟三：執行 Lint 與黃金向量產生器

```bash
# 語法、位寬與多重驅動檢查（不需 C++ 編譯器）
bash scripts/lint.sh

# 針對任意矩陣維度產生預期結果
python3 scripts/gen_vectors.py --rows 2 --cols 2 --matrix-a 1011 --matrix-b 0111
```

範例輸出：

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

## 6. 直接平行介面

| 埠 | 方向 | 位寬 | 說明 |
| --- | --- | --- | --- |
| `matrix_a_i` | 輸入 | `[ROWS-1:0][COLS-1:0]` | 第一個 1-bit 矩陣運算子 |
| `matrix_b_i` | 輸入 | `[ROWS-1:0][COLS-1:0]` | 第二個 1-bit 矩陣運算子 |
| `matrix_result_o` | 輸出 | `[ROWS-1:0][COLS-1:0]` | `C[r][c] = A[r][c] & B[r][c]` |

沒有 `clock_i`、`reset_ni`、`valid`、`ready`、`frame_busy_o` 或 UART 訊號線。列優先順序：先第 0 列由左到右，再第 1 列。以 2 × 2 為例：`[0][0]`、`[0][1]`、`[1][0]`、`[1][1]`。

```text
A = [ 1  0 ]      B = [ 0  1 ]      C = A & B = [ 0  0 ]
    [ 1  1 ]          [ 1  1 ]                  [ 1  1 ]

A = 4'b1011, B = 4'b0111  ->  C = 4'b0011
```

完整細節請見 [`docs/protocol.zh-Hant.md`](docs/protocol.zh-Hant.md)（[English](docs/protocol.md)）。

---

## 7. 可調參數

| 模組 | 參數 | 預設值 | 說明 |
| --- | --- | --- | --- |
| `mpu_top` | `ROWS`, `COLS` | `2`, `2` | 矩陣列數與行數 |
| `operator_and` | `ROWS`, `COLS` | `2`, `2` | 矩陣維度（1 位元元素） |
| `operator_shift` | `ROWS`, `COLS` | `2`, `2` | 矩陣維度（1 位元輸入、2 位元移位結果） |

若要客製化，請修改 [`rtl/mpu_top.sv`](rtl/mpu_top.sv) 的預設值，並同步更新 [`asic/librelane/config.yaml`](asic/librelane/config.yaml) 中的 `SYNTH_PARAMETERS`；FPGA 流程則更新 `mpu.qsf` 的腳位。現在已經沒有時脈頻率或 UART 參數需要同步。

---

## 8. 硬體架構

| 檔案 | 模組 | 職責 |
| --- | --- | --- |
| [`rtl/mpu_top.sv`](rtl/mpu_top.sv) | `mpu_top` | 核心頂層：把平行矩陣埠直接接到 `operator_and`；硬化為 MPW 巨集 |
| [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) | `operator_and` | 純組合 `matrix_result_o = matrix_a_i & matrix_b_i`（零時脈延遲） |
| [`rtl/operator/operator_shift.sv`](rtl/operator/operator_shift.sv) | `operator_shift` | 獨立組合左移範例（`{1'b0, a} << b`，`mpu_top` 未使用） |

這裡**沒有狀態機也沒有狀態**：結果只是目前輸入的函數。`mpu_top` 中沒有 `always_ff`、暫存器或任何順序邏輯。

> **加寬資料位寬的小提醒：** 若把元素從 1 位元改為 `DATA_W` 位元，相乘前請先將兩個運算元零擴展或符號擴展到 `2 * DATA_W` 位元，否則 Verilog 會把 `8-bit * 8-bit` 截斷回 8 位元。

---

## 9. FPGA 流程（Intel Quartus）

FPGA 本身已有實體接腳，因此 Quartus 專案直接合成 **`mpu_top`**。

1. 用 Quartus II 13.1+ 或 Quartus Prime Lite 開啟 [`fpga/quartus/mpu.qpf`](fpga/quartus/mpu.qpf)。
2. 依開發板修改 [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) 的腳位指定；範本把 12 個 GPIO 對應到 2 × 2 的 A/B/C 矩陣接腳。
3. 執行 **Processing → Start Compilation**，再用 **Tools → Programmer** 燒錄 `.sof`。
4. 用撥開關（或另一片 FPGA）輸入 A/B，在 LED 上觀察四個結果位元。全程不需序列埠終端機。

[`fpga/quartus/mpu.sdc`](fpga/quartus/mpu.sdc) 沒有 `create_clock`；只保留註解掉的 `set_max_delay` / `set_min_delay` 範例供路徑時序收斂使用。

---

## 10. ASIC 流程：用 LibreLane 從 RTL 走到 GDSII

**LibreLane** 透過單一 YAML 設定檔串聯 Yosys（合成）、OpenROAD（平面規劃、置放、繞線、RCX、STA）、Magic／KLayout（GDSII 與 DRC）與 Netgen（LVS）。

[`asic/librelane/config.yaml`](asic/librelane/config.yaml) 使用 **Classic** 流程（`meta.flow: Classic`）產生 MPW 核心巨集 `mpu_top.gds`。沒有焊墊環、沒有 `sky130_fd_io` 函式庫、也沒有外部電源焊墊，只有 shuttle 會連接的標準元件電源軌。

- LibreLane 官方文件：<https://librelane.readthedocs.io/en/latest/>
- 建議資源：約 10 GB 可用磁碟、8 GB 記憶體、4 核心以上 CPU。

### 10.1 建置 GDSII

在 LibreLane 的 `nix-shell` 中：

```bash
cd /mnt/d/GitHub/cw1997/digital-ic-design-101/asic/librelane

# 快速合成檢查
librelane --condensed -T Yosys.Synthesis --run-tag mpw-synth config.yaml

# 完整 RTL 到 GDSII 巨集（含簽核檢查）
librelane --condensed --run-tag mpw config.yaml

# 8x8 矩陣實驗（放大平面規劃、二極體專用天線修復）
librelane --condensed --run-tag dim_8 ./config.example.yaml
```

產出位於 `runs/mpw/final/gds/mpu_top.gds`、`runs/mpw/final/lef/mpu_top.lef` 與 `runs/mpw/final/nl/mpu_top.nl.v`。重用既有 run tag 時請加 `--overwrite`。

### 10.2 提速策略與設定

完整 Classic 流程與其簽核檢查（PDN、Magic DRC、KLayout DRC、XOR、LVS、setup/hold）全部保留。加速方式是移除不必要的工作，而非跳過驗證：

| 設定 | 值 | 效果 |
| --- | --- | --- |
| `meta.flow` | `Classic` | 僅核心巨集：不執行 `OpenROAD.PadRing`，也不載入焊墊函式庫 |
| `DESIGN_NAME` | `mpu_top` | 四輸入／四輸出 AND 陣列，沒有焊墊封裝 |
| `VERILOG_FILES` | `mpu_top.sv`、`operator_and.sv` | 只讀取巨集所需的來源 |
| `STA_CORNERS` | `nom_tt_025C_1v80` | PNR／RCX／STA 只用一個時序角，而非九個 |
| `SYNTH_STRATEGY` | `AREA 0` | 最快的 ABC 映射預設 |
| `SYNTH_PARAMETERS` | `ROWS=2`、`COLS=2` | 四個 AND  cell，沒有時序修復壓力 |
| `CLOCK_PORT` | `null` | 不進行 CTS |
| `FP_SIZING` | `absolute`，100 × 100 µm 晶粒／60 × 60 µm 核心 | 固定的小型 MPW 區塊：2 × 2 核心若用相對尺寸會太窄，無法容納 PDK 的 PDN strap |
| `PDN_MULTILAYER` | `false` | 只用單層核心電源軌；上層電網由 shuttle 建立 |
| `RUN_LINTER` / `RUN_EQY` / `RUN_IRDROP_REPORT` | `false` | 已在流程外檢查，或對核心巨集無意義 |
| `YOSYS_LOG_LEVEL` | `WARNING` | 減少日誌輸出 |

單次實驗可用命令列覆寫，例如 `-c STA_CORNERS='["nom_ss_100C_1v60"]'`。

### 10.3 常用 LibreLane CLI 旗標

| 旗標 | 功用 |
| --- | --- |
| `--run-tag <名稱>` | 結果寫入 `runs/<名稱>/` |
| `--last-run` | 沿用最近一次 run 目錄 |
| `-T <步驟>` / `-F <步驟>` | 執行到指定步驟後停止／從指定步驟開始 |
| `-c KEY=VALUE` | 從命令列覆寫設定值 |
| `-j <n>` | 限制平行執行緒數 |
| `--save-views-to <目錄>` | 複製 `final/` 交付物 |
| `-f <流程>` | 切換流程（`Classic`、`OpenInKLayout` 等） |
| `--condensed` | 精簡終端機輸出 |
| `--overwrite` | 允許覆寫既有 run tag |

---

## 11. 參考結果

完整的驗證執行結果位於 [`runs/mpw-verify/`](asic/librelane/runs/mpw-verify/)。在 WSL2（32 執行緒）上，71 步驟的 Classic 流程於 **34 秒**完成並顯示 `Flow complete.`；`final/` 內含 GDSII、LEF、網表、RCX、STA 與 DRC/LVS 報告。

| 指標 | 數值 |
| --- | --- |
| 晶粒／核心面積 | 100 × 100 µm／3389.5 µm² |
| 標準元件數 | 62（4 個 AND、12 個修復緩衝器、46 個 tap）；880 個 fill cell；0 個焊墊 |
| Setup／hold 餘裕 | +10.81 ns／+8.54 ns；setup 與 hold 違例皆為 0 |
| Max slew／cap 違例 | 0／0 |
| Magic DRC、KLayout DRC、illegal overlap、LVS | 全部通過 |
| 總功耗 | 約 3.54 µW |

`asic/librelane/runs/` 中較舊的目錄來自早期版本（全晶片焊墊環或 UART），**不**代表目前的 MPW 設定。

---

## 12. 疑難排解

| 現象 | 原因／解法 |
| --- | --- |
| `librelane: command not found` | 目前不在 Nix shell 內，請先執行 `nix-shell ~/librelane/shell.nix`。 |
| `bash: $'\r': command not found` | 腳本出現 Windows CRLF 換行，執行 `sed -i 's/\r$//' scripts/*.sh`。 |
| Verilator fallback 報 `make is not recognized` | `--binary` 模式需要 `make` 與 C++ 編譯器；請安裝編譯工具鏈，或改用 Icarus Verilog。 |
| Verilator wrapper 報 `Can't locate Pod/Usage.pm` | 請安裝 Perl 的 `Pod::Usage` 模組（大多數 Linux/WSL Perl 已內建）。 |
| Quartus 回報腳位未指定 | 檢查 `mpu.qsf` 的腳位名稱是否與 packed 埠一致，例如 `matrix_a_i[0][0]`。 |
| 輸入改變但結果不變 | 本設計沒有時脈：請在組合邏輯穩定後再取樣；並確認 A/B 確實有被驅動。 |
| 簽核檢查回報違例 | MPW 設定保持嚴格簽核；請檢查 `runs/mpw/` 下的報告，而不是停用檢查器。 |
| `[PPL-0024] Number of IO pins (...) exceeds maximum number of available positions (...)` | die 周長不足以容納平行埠腳位（相對尺寸不會考慮腳位數量）。請改用絕對尺寸：`config.example.yaml` 以 100 × 100 µm die / 60 × 60 µm core 容納 8×8（192 腳）；16×16（768 腳）需要 300 × 300 µm die / 240 × 240 µm core；32×32（3072 腳）使用 1000 × 1000 µm / 800 × 800 µm。每腳約需 1.36 µm die 周長。 |
| `[GPL-0301] Utilization ... exceeds 100%` | `config.yaml` 中 100 × 100 µm die / 60 × 60 µm core 是為 2×2 設計。加大矩陣時必須同步放大 `DIE_AREA` / `CORE_AREA` 與 `SYNTH_PARAMETERS`；實測平面規劃值見 `[PPL-0024]` 一列。 |
| 天線修復出現 `[GRT-0183] heap underflow during 3D maze routing` | 32×32 密集網表中，jumper 式天線修復可能崩潰。`config.example.yaml` 已啟用 `GRT_ANTENNA_REPAIR_DIODE_ONLY: true`（DRT 亦同），天線簽核仍可通過。 |

---

## 13. 建議閱讀順序

1. [`rtl/operator/operator_and.sv`](rtl/operator/operator_and.sv) — 參數化埠、packed 二維陣列與純組合邏輯。
2. [`rtl/mpu_top.sv`](rtl/mpu_top.sv) — 最精簡的頂層：把平行矩陣直接通過運算器。
3. [`tb/tb_mpu_top.sv`](tb/tb_mpu_top.sv) — 沒有時脈的窮舉組合驗證。
4. [`asic/librelane/config.yaml`](asic/librelane/config.yaml) — 濃縮在一個簡短檔案中的完整 MPW Classic 流程。

**延伸實作建議：**
- 把 RTL 與 `SYNTH_PARAMETERS` 中的 `ROWS`/`COLS` 改成 `4`，比較合成面積（`--run-tag rows4`）。
- 把矩陣元素從 1 位元加寬成 4 或 8 位元（相乘前先擴展到 `2 * DATA_W`）。
- 把 `operator_and` 換成其他純組合運算器，再重跑 testbench。

---

## 14. 文件索引

| 文件 | 內容 |
| --- | --- |
| [`README.md`](README.md) | 本文件的英文版 |
| [`docs/protocol.md`](docs/protocol.md) | 直接平行介面與 row-major 順序（英文） |
| [`docs/protocol.zh-Hant.md`](docs/protocol.zh-Hant.md) | 直接平行介面參考（繁體中文） |
| [`asic/librelane/config.yaml`](asic/librelane/config.yaml) | 單一 LibreLane Classic 流程 MPW 巨集設定 |
| [`asic/librelane/config.example.yaml`](asic/librelane/config.example.yaml) | Classic 流程設定的 8×8 實驗版本 |
| [`fpga/quartus/mpu.qsf`](fpga/quartus/mpu.qsf) | Quartus 專案設定與平行腳位範本 |
