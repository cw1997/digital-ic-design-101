# 直接輸入介面參考

本文件定義矩陣處理單元（**MPU**）的硬體介面，實作於 [`rtl/mpu_top.sv`](../rtl/mpu_top.sv)，並由 [`rtl/chip_top.sv`](../rtl/chip_top.sv) 加上 I/O PAD 封裝。

此設計為**純組合邏輯**：沒有 UART、時脈、重置、訊框標頭、狀態機、握手訊號或狀態旗標。運算元直接由平行輸入埠輸入，結果由平行輸出埠輸出。

[English](protocol.md)

---

## 1. `mpu_top` 介面

| 埠 | 方向 | 位寬 | 說明 |
| --- | --- | --- | --- |
| `matrix_a_i` | 輸入 | `[ROWS-1:0][COLS-1:0]` | 第一個 1-bit 矩陣運算子，列優先順序 |
| `matrix_b_i` | 輸入 | `[ROWS-1:0][COLS-1:0]` | 第二個 1-bit 矩陣運算子，列優先順序 |
| `matrix_result_o` | 輸出 | `[ROWS-1:0][COLS-1:0]` | 逐元素乘積 `C[r][c] = A[r][c] & B[r][c]` |

參數：

| 參數 | 預設值 | 說明 |
| --- | --- | --- |
| `ROWS` | `2` | 矩陣列數 |
| `COLS` | `2` | 矩陣行數 |

每個元素只有 **1 bit**。由於 1-bit 無號數乘法等同於 AND，Hadamard（逐元素）乘積由 `operator_and` 實作：

```systemverilog
assign matrix_result_o = matrix_a_i & matrix_b_i;
```

沒有延遲：A/B 穩定後，C 只需經過 AND 閘與輸出連線的傳播延遲即為有效。

---

## 2. 列優先位元順序

打包的二維埠以第一維表示列、第二維表示行：

```text
        [0]       [1]
[0]   A[0][0]   A[0][1]
[1]   A[1][0]   A[1][1]
```

預設 2 × 2 矩陣攤平成列優先順序如下：

| 平坦索引 | 矩陣元素 |
| ---: | --- |
| 0 | `[0][0]` |
| 1 | `[0][1]` |
| 2 | `[1][0]` |
| 3 | `[1][1]` |

Python golden model [`scripts/gen_vectors.py`](../scripts/gen_vectors.py) 輸出順序與此完全一致。

---

## 3. 範例（預設 2 × 2）

```text
A = [ 1  0 ]      B = [ 0  1 ]      C = A & B = [ 0  0 ]
    [ 1  1 ]          [ 1  1 ]                  [ 1  1 ]
```

列優先向量：

```text
A = 1 0 1 1
B = 0 1 1 1
C = 0 0 1 1
```

輸入 `matrix_a_i = 4'b1011`、`matrix_b_i = 4'b0111`，`matrix_result_o` 即為 `4'b0011`，不需要任何時脈邊緣。

---

## 4. PAD 層介面（`chip_top`，2 × 2）

`chip_top` 保留 sky130A PAD ring，但把原本的 UART／狀態接腳換成平行矩陣接腳：

| 邊 | PAD | 訊號 |
| --- | --- | --- |
| 南 | `u_pad_a_0_0`、`u_pad_a_0_1`、`u_pad_a_1_0`、`u_pad_a_1_1` | 矩陣 A 輸入 |
| 東 | `u_pad_b_0_0`、`u_pad_b_0_1`、`u_pad_b_1_0`、`u_pad_b_1_1` | 矩陣 B 輸入 |
| 北 | `u_pad_c_0_0`、`u_pad_c_0_1`、`u_pad_c_1_0`、`u_pad_c_1_1` | 結果 C 輸出 |
| 南 | `u_pad_vssio`、`u_pad_vddio` | 3.3 V I/O 電源 PAD |
| 西 | `u_pad_vccd`、`u_pad_vssd` | 1.8 V core 電源 PAD |

輸入 PAD 使用 `OE_N = 1`（PAD 驅動 core），輸出 PAD 使用 `OE_N = 0`（core 驅動 PAD）。變更 `ROWS`/`COLS` 時，必須同步增減 PAD 實例，並更新 [`asic/librelane/config.yaml`](../asic/librelane/config.yaml) 中的 `PAD_SOUTH`／`PAD_EAST`／`PAD_NORTH`。

---

## 5. 時序

資料路徑中沒有任何順序邏輯：

- **延遲：** 0 個週期；C 直接跟隨 A/B 的組合變化。
- **時脈：** 無。LibreLane 設定中 `CLOCK_PORT` 為 `null`。
- **ASIC 時序預算：** 設定中的 `CLOCK_PERIOD: 20.0` 僅作為組合路徑的教學時序預算（20 ns），不是實際時脈週期。
- **FPGA SDC：** [`fpga/quartus/mpu.sdc`](../fpga/quartus/mpu.sdc) 沒有 `create_clock`；`set_max_delay` 範例以註解保留。

---

## 6. 相容性檢查

**呼叫端**若符合以下條件即與 MPU 相容：

- [ ] 每個 `matrix_a_i[r][c]`、`matrix_b_i[r][c]` 驅動一個 1-bit 值。
- [ ] 對外攤平／序列化矩陣時使用列優先順序。
- [ ] 取樣 `matrix_result_o` 前等待組合邏輯穩定。
- [ ] 不預期任何時脈、重置、valid/ready 或狀態握手。

**裝置端**若符合以下條件即與此介面相容：

- [ ] 每個元素皆滿足 `C[r][c] = A[r][c] & B[r][c]`。
- [ ] A/B → C 路徑中沒有順序邏輯。
- [ ] A/B 穩定時，結果保持穩定。

---

## 7. 相關檔案

| 檔案 | 說明 |
| --- | --- |
| [`../README.md`](../README.md) | 專案總覽、模擬、FPGA 與 ASIC 指南 |
| [`../rtl/mpu_top.sv`](../rtl/mpu_top.sv) | 純組合邏輯頂層實作 |
| [`../rtl/operator/operator_and.sv`](../rtl/operator/operator_and.sv) | 純組合逐元素 AND |
| [`../rtl/chip_top.sv`](../rtl/chip_top.sv) | 全晶片 PAD ring 封裝 |
| [`../scripts/gen_vectors.py`](../scripts/gen_vectors.py) | Python golden model |
