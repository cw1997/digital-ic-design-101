# 通訊協定與時序參考

本文件定義主機（電腦、微控制器或 testbench）與矩陣處理器（**MPU**，實作於 [`rtl/mpu_top.sv`](../rtl/mpu_top.sv) 並於 [`rtl/chip_top.sv`](../rtl/chip_top.sv) 包上 I/O 焊墊）之間的精確線路層通訊契約。

無論你是要寫 Python 程式跟 FPGA 開發板溝通，還是正在讀 RTL 了解 UART 訊框怎麼運作，需要的所有規範都在這裡。

[English](protocol.md)

---

## 目錄

1. [整體概念（30 秒看懂）](#1-整體概念30-秒看懂)
2. [分層模型](#2-分層模型)
3. [主機 → 裝置訊框](#3-主機--裝置訊框)
4. [裝置 → 主機訊框](#4-裝置--主機訊框)
5. [元素編碼與 Row-Major 順序](#5-元素編碼與-row-major-順序)
6. [UART 字元與位元層格式](#6-uart-字元與位元層格式)
7. [內部握手契約（`valid/ready`）](#7-內部握手契約validready)
8. [訊框狀態機（`mpu_top`）](#8-訊框狀態機mpu_top)
9. [狀態與錯誤訊號](#9-狀態與錯誤訊號)
10. [完整範例（預設 2 × 2）](#10-完整範例預設-2--2)
11. [主機端整合（Python 範例）](#11-主機端整合python-範例)
12. [參數與時序限制](#12-參數與時序限制)
13. [相容性檢查清單](#13-相容性檢查清單)
14. [相關檔案](#14-相關檔案)

---

## 1. 整體概念（30 秒看懂）

MPU 是一個**以訊框（frame）為單位的硬體加速器**，在兩筆交易之間不保留狀態（除了會鎖存到重置為止的診斷旗標 `uart_rx_error_o` 外，每個訊框彼此獨立）：

1. 主機送出**一個輸入訊框**：起始位元組（`0xA5`）、矩陣 **A** 的所有元素、矩陣 **B** 的所有元素。
2. 晶片透過純組合邏輯（`operator_and`）在所有位置計算 `C[r][c] = A[r][c] & B[r][c]`。
3. 晶片回覆**一個輸出訊框**：回覆標頭（`0x5A`），接著是矩陣 **C** 的所有元素。

協定裡沒有記憶體位址、指令 opcode、CRC、重傳或逾時機制——一個輸入訊框固定對應一個輸出訊框。把 `mpu_top` 包進 `chip_top`（ASIC 焊墊環）只會加上實體 I/O 緩衝器（輸入腳 `OE_N = 1`、輸出腳 `OE_N = 0`），不會改變任何協定規則、位元組順序或狀態機時脈行為。

> **為什麼矩陣乘法是用 `&`（AND）？**  
> 本教學版把每個矩陣元素設為 **1 位元**（`0` 或 `1`）。兩個 1 位元無號數相乘，結果就等於位元 AND（`&`）。讓每個元素佔用一個完整 UART 位元組的格式，也能讓你未來輕鬆把資料寬度擴展到多位元（見[第 12 節](#12-參數與時序限制)）。

---

## 2. 分層模型

| 層級 | 單位 | 定義位置 |
| --- | --- | --- |
| **交易（Transaction）** | 一個輸入訊框 + 一個輸出訊框 | 本文件第 3–5 節 |
| **字元（Character）** | 一個 UART 位元組（`UART_DATA_BITS` 位元資料、可選同位元、1–2 停止位） | 本文件第 6 節 |
| **位元（Bit）** | 起始位（`0`）、資料位元（LSB first）、可選同位元、停止位（`1`），16 倍過採樣 | [`uart_baud.sv`](../rtl/uart/uart_baud.sv)、[`uart_rx.sv`](../rtl/uart/uart_rx.sv)、[`uart_tx.sv`](../rtl/uart/uart_tx.sv) |

每個矩陣元素都獨佔**一個完整的 UART 字元**（不會把多個元素塞進同一個位元組）。因此訊框長度只取決於 `ROWS` 與 `COLS`，完全不隨矩陣內容改變。

---

## 3. 主機 → 裝置訊框

總長度：`1 + 2 · E` 個字元，其中 `E = ROWS · COLS`。

```text
偏移：     0             1 .. E                        E+1 .. 2E
        +--------+-------------------------------+-------------------------------+
        | 0xA5   | A[0][0] ... A[ROWS-1][COLS-1] | B[0][0] ... B[ROWS-1][COLS-1] |
        | SOF_IN |          row-major            |          row-major            |
        +--------+-------------------------------+-------------------------------+
```

| 偏移 | 內容 | 行為說明 |
| --- | --- | --- |
| `0` | `SOF_IN`（預設 `8'hA5`） | 訊框標頭；只比對接收字元的低 `UART_DATA_BITS` 個位元 |
| `1 … E` | 矩陣 **A** | `E = ROWS · COLS` 個字元，依 row-major 順序排列 |
| `E+1 … 2E` | 矩陣 **B** | 順序與 **A** 相同 |

狀態機處於等待標頭（`S_WAIT_SOF`）期間，任何不等於 `SOF_IN` 的位元組都會被直接丟棄。因此不需要前導碼，線路上的雜訊或送一半的舊訊框也不會卡住裝置。

---

## 4. 裝置 → 主機訊框

總長度：`1 + E` 個字元，其中 `E = ROWS · COLS`。

```text
偏移：     0             1 .. E
        +---------+-------------------------------+
        |  0x5A   | C[0][0] ... C[ROWS-1][COLS-1] |
        | SOF_OUT |          row-major            |
        +---------+-------------------------------+
```

| 偏移 | 內容 | 行為說明 |
| --- | --- | --- |
| `0` | `SOF_OUT`（預設 `8'h5A`） | 回覆標頭（`SOF_OUT` 的低 `UART_DATA_BITS` 位元） |
| `1 … E` | 矩陣 **C** | Row-major 順序，與輸入矩陣 **A**、**B** 對齊 |

---

## 5. 元素編碼與 Row-Major 順序

### 每個字元內的位元配置

每個矩陣元素都放在該 UART 字元的 **bit 0（最低有效位 LSB）**：

| 位元位置 | 主機 → 裝置（RX 接收） | 裝置 → 主機（TX 發送） |
| --- | --- | --- |
| `bit 0` | 矩陣元素（`0` 或 `1`） | 運算結果（`0` 或 `1`） |
| `bit 1 … UART_DATA_BITS-1` | **忽略**（可為 `0` 或任意值） | **固定驅動為 `0`**（即 `0x00` 或 `0x01`） |

最不易出錯的做法是傳送 `0x00` 代表 `0`、`0x01` 代表 `1`。接收回覆時使用 `(reply_byte & 0x01)`，無論 `UART_DATA_BITS` 設為 `5`–`9` 都能正確取出結果。

### 什麼是 Row-Major（列優先）？

Row-major 會先把第一列從左走到右，再換第二列從左走到右。以 `2 × 2` 矩陣（`ELEMS = 4`）為例，`elem_idx` 對應如下：

```text
矩陣位置：               攤平順序（elem_idx）：
[ [0][0]   [0][1] ]      elem_idx 0 -> [0][0]
[ [1][0]   [1][1] ]      elem_idx 1 -> [0][1]
                         elem_idx 2 -> [1][0]
                         elem_idx 3 -> [1][1]
```

*（在 `mpu_top.sv` 中，`matrix_a_flat` 這個 `[ELEMS-1:0]` 向量直接指定給 packed 二維陣列 `logic [ROWS-1:0][COLS-1:0] matrix_a_view`，因此 `elem_idx = 0` 對應 `[0][0]`，`elem_idx = ELEMS - 1` 對應 `[ROWS-1][COLS-1]`。）*

---

## 6. UART 字元與位元層格式

`serial_rx_i` 與 `serial_tx_o` 上的每個字元都採用標準非同步 UART 格式，**LSB 先傳**：

```text
閒置 (1) | 起始位 (0) | D0 | D1 | ... | D(DATA_BITS-1) | [奇偶位] | 停止位 (1) [, 停止位 (1)]
```

- **閒置狀態（Idle）**：維持高電位（`1`）。
- **起始位（Start）**：拉低（`0`）維持 1 個位元週期。
- **資料位元（Data）**：`UART_DATA_BITS`（`5` 到 `9`，預設 `8`），從 `D0` 送到 `D(n-1)`。
- **奇偶校驗位（Parity）**（由 `UART_PARITY` 控制）：
  - `0` = 無同位元（省略此位元）
  - `1` = 奇同位：`~(D0 ^ D1 ^ ... ^ Dn)`，使資料加同位元的 `1` 總數為奇數
  - `2` = 偶同位：`D0 ^ D1 ^ ... ^ Dn`，使資料加同位元的 `1` 總數為偶數
- **停止位（Stop）**：`UART_STOP_BITS`（`1` 或 `2`），維持高電位（`1`）。

### 如何看懂實際的線路位元串（以 8N1 傳送 `0xA5` 與 `0x01`）

執行 `python3 scripts/gen_vectors.py` 時會印出整串線路電位。前兩個位元組（`0xA5` = `8'b1010_0101` 與 `0x01` = `8'b0000_0001`）在 8N1 線路上長這樣：

```text
位元組 0 (0xA5):  0   1 0 1 0 0 1 0 1   1
                  │   └─ D0..D7 ─────┘  │
                起始位  （LSB 先傳！）  停止位

位元組 1 (0x01):  0   1 0 0 0 0 0 0 0   1
                  │   └─ D0..D7 ─────┘  │
                起始位  （LSB 先傳！）  停止位
```

### 半雙工的操作紀律

雖然 `serial_rx_i` 與 `serial_tx_o` 是兩條獨立訊號線，但**協定一次只處理一個訊框**：當 `mpu_top` 正在回覆（`S_SEND_SOF` 與 `S_SEND_DATA`）時，會把 `rx_data_ready` 拉成 `0`。若在回覆交接完成前就送入下一筆字元，該字元不會被消費而可能遺失。主機務必讀完完整的 `1 + E` 個回覆位元組後，再送出下一個輸入訊框。

### 6.1 波特率產生（`uart_baud`）

[`rtl/uart/uart_baud.sv`](../rtl/uart/uart_baud.sv) 將系統時脈（`CLK_FREQ`）除頻成頻率為 `BAUD_RATE × OVERSAMPLE`（`OVERSAMPLE = 16`）的過採樣節拍（`baud_tick_o`）：

```text
DIVISOR    = BAUD_RATE * OVERSAMPLE
CYCLES_RAW = (CLK_FREQ + DIVISOR / 2) / DIVISOR    （整數四捨五入除法）
CYCLES     = (CYCLES_RAW > 0) ? CYCLES_RAW : 1
```

每經過 `CYCLES` 個時脈，計數器歸零並輸出一個寬度為**單一時脈週期**的 `baud_tick_o`。

- `uart_rx` 直接使用每個 `baud_tick`（每個位元共 16 個節拍）。
- `uart_tx` 再把 `baud_tick` 除以 `OVERSAMPLE`（`16`）產生 `bit_tick`（每個位元 1 個節拍）。

因為收發兩端共用完全相同的 `uart_baud` 公式，兩端計算出的位元週期永遠一致。請讓捨入誤差維持在 $\le 2\%$（一般 UART 每端容許值為 $2\text{–}3\%$）：

| `CLK_FREQ` | `BAUD_RATE` | `CYCLES` | 實際鮑率 | 誤差 | 狀態 |
| --- | --- | ---: | ---: | ---: | --- |
| 50 MHz | 115,200 | 27 | 115,740.7 | +0.47 % | 合法（預設值） |
| 50 MHz | 921,600 | 3 | 1,041,666.7 | +13.0 % | **超出規格**（解析度不足） |
| 20 MHz | 625,000 | 2 | 625,000.0 | 0.00 % | 合法（testbench 使用） |
| 20 MHz | 312,500 | 4 | 312,500.0 | 0.00 % | 合法（testbench 使用） |

### 6.2 接收同步與取樣（`uart_rx`）

外部傳進來的 `serial_data_i` 與晶片內部時脈不同步，因此屬於**非同步訊號**：

1. **兩級同步器**：`serial_data_i` 先經過兩級正反器（`rx_s0`、`rx_s1`）打拍同步，保護後續狀態機免受**亞穩態（metastability）**干擾。
2. **起始邊緣偵測**：在 `S_IDLE` 偵測到下降邊緣（`rx_s1 == 1` 且 `rx_s0 == 0`）時啟動接收（`S_IDLE → S_START`）。
3. **起始位中點確認**：數滿 `OVERSAMPLE/2 - 1`（= `7`）個過採樣節拍，剛好走到起始位正中央。若此時 `rx_s1` 仍是 `0` 就進入資料接收（`S_START → S_DATA`）；若已彈回 `1` 代表只是雜訊突波，直接退回 `S_IDLE`。
4. **每個欄位的中心取樣**：確認起始位之後，每隔 `OVERSAMPLE`（= `16`）個節拍取樣一次資料位元、同位元與停止位，每次都落在位元的正中央。
5. **錯誤旗標**：停止位不是 `1` 會立起 `framing_error_o`；同位元不合會立起 `parity_error_o`。這兩個旗標會跟著位元組一起送出，不會阻擋資料交付。

---

## 7. 內部握手契約（`valid/ready`）

晶片內部在 `uart_rx`、`mpu_top` 與 `uart_tx` 之間傳送位元組時，一律使用 **`valid/ready` 握手規則**：

> **核心規則**：只有在時脈上升邊緣同時看到 **`valid == 1` 且 `ready == 1`** 時，才算完成一次位元組傳遞。生產端必須維持 `valid` 為高且資料線穩定，直到這個時脈邊緣發生。

| 介面 | 生產端 → 消費端 | RTL 實際行為 |
| --- | --- | --- |
| `uart_rx` → `mpu_top` | `data_valid_o` / `received_data_o` ↔ `data_ready_i` | `uart_rx` 進入 `S_DONE` 並拉高 `data_valid_o = 1`，直到取樣到 `data_ready_i == 1` 後才回到 `S_IDLE`。 |
| `mpu_top` → `uart_tx` | `data_valid_i` / `transmit_data_i` ↔ `data_ready_o` | `uart_tx` 只有在 `S_IDLE` 時才輸出 `data_ready_o = 1`。`mpu_top` 維持 `data_valid_i = 1`，在每次 `tx_data_valid && tx_data_ready` 時脈邊緣推進下一個位元組，直到整份回覆交接完畢。 |
| `mpu_top` ↔ `operator_and` | `matrix_a_i`, `matrix_b_i` → `matrix_result_o` | **純組合邏輯**——無時脈、無 `valid`、無 `ready`。因 **A** 與 **B** 穩穩鎖在正反器（`matrix_a_flat`、`matrix_b_flat`）內，整個回覆期間 `matrix_result_o` 都維持穩定。 |

---

## 8. 訊框狀態機（`mpu_top`）

```text
S_WAIT_SOF ──(SOF_IN)──► S_LOAD_A ──(E 個位元組)──► S_LOAD_B ──(E 個位元組)──┐
   ▲                                                                          │
   └──────────────(回覆交接完成)── S_SEND_DATA ◄──(TX ready)── S_SEND_SOF ◄───┘
```

| 狀態（`state_t`） | 編碼 | 動作 | 轉移條件 |
| --- | --- | --- | --- |
| `S_WAIT_SOF` | `3'd0` | `rx_data_ready = 1`；比對收到的位元組 | `rx_data_valid && (received_byte == SOF_IN[UART_DATA_BITS-1:0])` → `S_LOAD_A` |
| `S_LOAD_A` | `3'd1` | `rx_data_ready = 1`；把 `received_byte[0]` 存入 `matrix_a_flat[elem_idx]` | `elem_idx == ELEMS - 1` → `S_LOAD_B` |
| `S_LOAD_B` | `3'd2` | `rx_data_ready = 1`；把 `received_byte[0]` 存入 `matrix_b_flat[elem_idx]` | `elem_idx == ELEMS - 1` → `S_SEND_SOF` |
| `S_SEND_SOF` | `3'd3` | `rx_data_ready = 0`；等待 `tx_data_ready` 後鎖入 `tx_data_valid = 1` 與 `transmit_byte = SOF_OUT` | `tx_data_ready` → `S_SEND_DATA` |
| `S_SEND_DATA` | `3'd4` | `rx_data_ready = 0`；每次 `tx_data_valid && tx_data_ready` 依序送出 `C[0] … C[E-1]`，直到最後一個元素（`send_idx == ELEMS`）被 `uart_tx` 接受 | `send_idx == ELEMS` → 清除 `tx_data_valid`、脈衝 `frame_done_o`、→ `S_WAIT_SOF` |

由於 `state_t` 宣告為 `typedef enum logic [2:0]`，模擬器與 Yosys 合成會使用完全相同的 3 位元編碼（`0`–`4`），未使用的 `5`–`7` 透過 `default` 安全回到 `S_WAIT_SOF`。

**反應延遲**：從接收 **B** 的最後一個位元組到把 `SOF_OUT` 推給 `uart_tx`，中間**沒有等待運算的狀態**——當 `uart_tx` 閒置時，下一個時脈週期就會直接進入 `S_SEND_SOF`（共 1 個時脈週期交接）。

---

## 9. 狀態與錯誤訊號

| 接腳 | 行為 | 使用時機 |
| --- | --- | --- |
| `frame_busy_o` | 只要 `state != S_WAIT_SOF` 就為 `1` | 表示正在接收 A/B 或交付回覆 C；為高時不要送新訊框 |
| `frame_done_o` | 當 `uart_tx` 接受**最後一個**結果位元組時輸出單時脈脈衝 | 代表內部交付完成；注意最後那個位元組仍需 1 個 UART 字元時間才會從 `serial_tx_o` 移出完畢 |
| `uart_rx_error_o` | 若 `rx_data_valid && (rx_framing_error || rx_parity_error)` 則設為 `1`；**鎖存直到 `reset_ni` 拉低** | 診斷 LED／錯誤旗標，代表自上次重置以來至少收到過一個格式錯誤的位元組 |
| `uart_tx_busy_o` | 反映 `uart_tx.transmitter_busy_o`（TX 不在 `S_IDLE` 時為 `1`） | 若需確認實體 `serial_tx_o` 線路已完全閒置，請等此訊號降回 `0` |

**錯誤處理原則**：`uart_rx_error_o` 僅供診斷——狀態機不會中途放棄訊框或自動重新對齊。若外部主機或控制器偵測到 `uart_rx_error_o == 1`，請拉低 `reset_ni = 0` 重置晶片並重送該訊框。

---

## 10. 完整範例（預設 2 × 2）

```text
A = [ 1  0 ]      B = [ 0  1 ]      C = A & B = [ 0  0 ]
    [ 1  1 ]          [ 1  1 ]                  [ 1  1 ]
```

依 row-major 攤平：`A = 1, 0, 1, 1`、`B = 0, 1, 1, 1`、`C = 0, 0, 1, 1`。

```text
主機 -> 裝置（9 位元組）:  A5  01 00 01 01  00 01 01 01
裝置 -> 主機（5 位元組）:  5A  00 00 01 01
```

在 **115200 8N1**（每字元 10 位元 = `86.806 µs/字元`）條件下：

| 階段 | 字元數 | 耗時 |
| --- | ---: | ---: |
| 輸入訊框（`SOF_IN` + A + B） | 9 | `781.3 µs` |
| 矩陣運算（`operator_and`） | — | `0` 時脈（純組合邏輯） |
| 輸出訊框（`SOF_OUT` + C） | 5 | `434.0 µs` |
| **端到端總計** | **14** | **約 1.22 ms** |

---

## 11. 主機端整合（Python 範例）

只要安裝 `pyserial`（`pip install pyserial`），用約 10 行 Python 就能跟燒好 `mpu_top` 的 FPGA 開發板通訊：

```python
import serial

ROWS, COLS = 2, 2
# 依你的 USB-UART 轉接器修改序列埠名稱（Linux/WSL 用 "/dev/ttyUSB0"，Windows 用 "COM3"）
ser = serial.Serial("/dev/ttyUSB0", baudrate=115200, timeout=1.0)
ser.reset_input_buffer()

a = [1, 0, 1, 1]  # row-major: [1 0; 1 1]
b = [0, 1, 1, 1]  # row-major: [0 1; 1 1]

tx_frame = bytes([0xA5] + a + b)
ser.write(tx_frame)
ser.flush()

reply = ser.read(1 + ROWS * COLS)
assert len(reply) == 1 + ROWS * COLS, f"讀取不足：只收到 {len(reply)} bytes"
assert reply[0] == 0x5A, f"非預期的標頭：0x{reply[0]:02X}"

c = [byte & 0x01 for byte in reply[1:]]
print("結果 C (row-major):", c)  # [0, 0, 1, 1]
```

**實務提示**：
- `ser.write()` 後呼叫 `ser.flush()`，避免系統或 USB 驅動把資料留在緩衝區未送出。
- 若 `ser.read()` 讀不到 `1 + ROWS * COLS` 個位元組，請核對雙方的 `BAUD_RATE`、`UART_DATA_BITS`、`UART_PARITY` 與 `UART_STOP_BITS`。
- 若 `UART_DATA_BITS < 8`（例如 `7`），`mpu_top` 只會比對低 `UART_DATA_BITS` 個位元（`0xA5 & 0x7F = 0x25`、`0x5A & 0x7F = 0x5A`）。
- 可隨時用 [`scripts/gen_vectors.py`](../scripts/gen_vectors.py) 產生任意參數組合的正確測試向量。

---

## 12. 參數與時序限制

| 參數 | 預設值 | 有效範圍 | 對協定／時序的影響 |
| --- | --- | --- | --- |
| `ROWS`, `COLS` | `2`, `2` | `>= 1` | 輸入訊框長 `1 + 2E`，輸出訊框長 `1 + E`（`E = ROWS · COLS`） |
| `CLK_FREQ` | `50_000_000` | 需滿足 `CYCLES >= 2` | 決定過採樣節拍週期；請讓鮑率誤差 ≤ 2 % |
| `BAUD_RATE` | `115200` | 受限於 `CLK_FREQ` | 決定位元週期與每字元傳輸時間 |
| `UART_DATA_BITS` | `8` | `5 … 9` | 每字元資料位元數；會遮罩 `SOF_IN`/`SOF_OUT` |
| `UART_PARITY` | `0` | `0 / 1 / 2` | 每字元無／奇／偶同位檢查位元 |
| `UART_STOP_BITS` | `1` | `1 / 2` | 每字元停止位個數 |
| `SOF_IN`, `SOF_OUT` | `0xA5`, `0x5A` | 任意 8 位元常數 | 訊框標頭位元組；避免與資料用的 `0x00`/`0x01` 相同 |

**時間計算公式**：

$$\text{char\_time} = \frac{1 + \text{UART\_DATA\_BITS} + (\text{UART\_PARITY} \neq 0) + \text{UART\_STOP\_BITS}}{\text{BAUD\_RATE}}$$

$$\text{input\_frame\_time} = (1 + 2E) \cdot \text{char\_time}, \qquad \text{output\_frame\_time} = (1 + E) \cdot \text{char\_time}$$

*（關於吞吐量：因為每個 1 位元元素都佔用一個完整的 10 位元 8N1 UART 字元，實際有效資料率為原始線路速率的 $1/10$。若追求更高吞吐量，把多位元打包進同一位元組或加寬 `DATA_W` 是最直接的改進方向。）*

---

## 13. 相容性檢查清單

**主機端實作**符合下列條件即可與本晶片互通：
- [ ] 每個訊框送出 `1 + 2 · ROWS · COLS` 個字元，且第 0 個字元為 `SOF_IN`（以 `UART_DATA_BITS` 遮罩後之值）。
- [ ] 矩陣元素依 row-major 順序排列（第 0 列由左到右，再第 1 列，依此類推）。
- [ ] 每個元素放在該字元的 bit 0。
- [ ] `BAUD_RATE`、`UART_DATA_BITS`、`UART_PARITY` 與 `UART_STOP_BITS` 設定與晶片完全一致。
- [ ] 讀取 `1 + ROWS · COLS` 個回覆字元，並檢查第 0 個字元是否為 `SOF_OUT`。
- [ ] 等完整回覆讀完（或 `frame_busy_o == 0`）才送出下一個訊框。

**裝置端實作**符合下列條件即可與主機互通：
- [ ] 讀取每個輸入元素位元組的 bit 0，先收滿 `E` 個 **A** 再收滿 `E` 個 **B**。
- [ ] 在 RX、緩衝區、組合邏輯運算器與 TX 之間絕不遺漏任何已接受的位元組。
- [ ] 透過 `uart_rx_error_o` 回報訊框／同位元錯誤，但不改變原本的位元組串流。
- [ ] 先輸出 `SOF_OUT`，再依 row-major 順序輸出 `E` 個結果位元組，其中 bit 0 為 `C[r][c]`、其餘高位元為 `0`。

---

## 14. 相關檔案

| 檔案 | 說明 |
| --- | --- |
| [`protocol.md`](protocol.md) | 本文件的英文版 |
| [`../README.zh-Hant.md`](../README.zh-Hant.md) | 專案總覽、模擬、FPGA 與 ASIC 完整教學 |
| [`../rtl/mpu_top.sv`](../rtl/mpu_top.sv) | 協定狀態機的參考 RTL 實作 |
| [`../rtl/chip_top.sv`](../rtl/chip_top.sv) | 包覆 `mpu_top` 的全晶片焊墊環頂層 |
| [`../scripts/gen_vectors.py`](../scripts/gen_vectors.py) | Python 黃金模型與線路位元串產生器 |
