# Moneybook ZIP Import — Design Spec

## Overview

完整匯入 Moneybook 匯出的 ZIP 檔（含密碼保護），將帳戶、交易明細、月帳單摘要、電子發票及品項全部持久化到後端，並在 Flutter 端提供對應的 UI。

## 決策紀錄

| 問題 | 決策 |
|------|------|
| 匯入資料怎麼對接後端 | 每家銀行建獨立 bank_connection（`import_{bankCode}`） |
| 匯入哪些 CSV | 全部 5 個（帳戶、明細、帳單、發票、發票品項） |
| 分類對應 | 能對應的對應現有分類，無法對應的建新 category |
| 停用 / 外幣帳戶 | 跳過 |
| 發票 UI | 底部導航新增獨立「發票」tab |
| 帳單 UI | 分析頁新增「帳單」tab，可篩選銀行 |
| 架構方案 | 方案 3：交易類走現有 sync 路徑，新資料類型走新 endpoint |

## 1. 資料庫 Schema

### 新增 table

#### `bill_summaries`

```sql
CREATE TABLE IF NOT EXISTS bill_summaries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    bank_connection_id UUID NOT NULL REFERENCES bank_connections(id) ON DELETE CASCADE,
    bill_type TEXT NOT NULL CHECK (bill_type IN ('credit_card', 'telecom')),
    amount NUMERIC(18, 2) NOT NULL,
    min_payment NUMERIC(18, 2) NOT NULL,
    due_date DATE NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (bank_connection_id, bill_type, due_date)
);
CREATE INDEX IF NOT EXISTS idx_bill_summaries_user_due_date
    ON bill_summaries(user_id, due_date DESC);
```

#### `invoices`

```sql
CREATE TABLE IF NOT EXISTS invoices (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    carrier_number TEXT NOT NULL,
    carrier_name TEXT NOT NULL,
    purchase_time TIMESTAMPTZ NOT NULL,
    merchant_name TEXT NOT NULL,
    amount NUMERIC(18, 2) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, carrier_number, purchase_time, merchant_name)
);
CREATE INDEX IF NOT EXISTS idx_invoices_user_purchase_time
    ON invoices(user_id, purchase_time DESC);
```

#### `invoice_items`

```sql
CREATE TABLE IF NOT EXISTS invoice_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    invoice_id UUID NOT NULL REFERENCES invoices(id) ON DELETE CASCADE,
    item_name TEXT NOT NULL,
    quantity NUMERIC(10, 2) NOT NULL,
    unit_price NUMERIC(18, 2) NOT NULL,
    total_price NUMERIC(18, 2) NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_invoice_items_invoice_id
    ON invoice_items(invoice_id);
```

## 2. 後端 API

### 複用現有 endpoints（交易類資料）

對每家銀行：

1. `POST /bank-connections` — 建立 `bank_code: "import_{bankCode}"`, `display_name: "{銀行名}（匯入）"`, credential: `{"source": "moneybook_import"}`
2. `POST /sync-runs` — 建立 sync run
3. `POST /sync-runs/{id}/result` — 提交 `ScrapeResult`（transactions, credit_card_bills, loans）

分類對應在 Flutter 端先處理好，無法對應的先 `POST /categories` 建新分類。交易的 category 利用現有 `matchCategoryID` 自動配對。

### 新增 endpoints

#### `POST /bill-summaries/import`

```json
{
  "items": [
    {
      "bank_connection_id": "uuid",
      "bill_type": "credit_card",
      "amount": 53840.00,
      "min_payment": 5555.00,
      "due_date": "2026-04-18"
    }
  ]
}
```

批量 upsert，用 `(bank_connection_id, bill_type, due_date)` 去重。Timeout 30 秒。

#### `POST /invoices/import`

```json
{
  "items": [
    {
      "carrier_number": "/AXH+.R2",
      "carrier_name": "手機條碼-雲端發票",
      "purchase_time": "2019-11-05T12:56:00",
      "merchant_name": "南仁湖育樂股份有限公司中壢營業所",
      "amount": 29.00,
      "items": [
        { "item_name": "台鹽海洋鹼性水", "quantity": 1, "unit_price": 29.00, "total_price": 29.00 }
      ]
    }
  ]
}
```

批量 upsert，用 `(user_id, carrier_number, purchase_time, merchant_name)` 去重。品項隨發票一起寫入（先刪舊品項再 insert）。分批每 500 筆。Timeout 30 秒。

#### `GET /bill-summaries`

Query params: `bank_connection_id`（可選，篩選銀行）

回傳按 `due_date DESC` 排序的帳單列表。

#### `GET /invoices`

Query params: `from`, `to`, `merchant`（都可選）

回傳按 `purchase_time DESC` 排序的發票列表。

#### `GET /invoices/{id}/items`

回傳指定發票的品項列表。

## 3. Flutter 匯入流程

### 入口

設定頁「匯入 Moneybook」按鈕 → FilePicker 選 ZIP → 輸入密碼（身分證字號）→ 解壓 → 匯入。

### 解壓 + 解析

1. `archive` package 解壓 ZIP（密碼保護）
2. 從檔名 pattern 辨識 CSV：
   - `*帳戶*.csv` → 帳戶
   - `*明細*.csv` → 明細
   - `*帳單*.csv` → 帳單
   - `*發票_*.csv`（不含「品項」）→ 發票
   - `*發票品項*.csv` → 品項
3. 跳過停用帳戶（帳戶停用時間非空）和外幣帳戶（幣別 != TWD）

### 匯入順序

```
1. 解析帳戶 CSV → 按「機構名稱」分組
2. 處理分類：
   a. GET /categories 取得現有分類
   b. 建立 Moneybook → picabobook 分類 mapping
   c. 無法對應的 → POST /categories 建新分類
   d. 「尚未分類」→ null
3. 對每家銀行：
   a. POST /bank-connections（建「{銀行名}（匯入）」）
   b. POST /sync-runs
   c. 收集該銀行的交易/信用卡帳單/貸款，組裝 ScrapeResult
   d. POST /sync-runs/{id}/result
4. POST /bill-summaries/import（帳單，按銀行對應 bank_connection_id）
5. POST /invoices/import（發票 + 品項，分批 500 筆）
6. 刷新本地資料
```

### 明細 → ScrapeResult 轉換

明細 CSV 欄位對應：

| Moneybook 欄位 | ScrapeResult 欄位 | 邏輯 |
|----------------|-------------------|------|
| 明細描述 | description | 直接對應 |
| 金額 | amount | 直接對應 |
| 消費日 | date (transactions) / transaction_date (bills) | 直接對應 |
| 入帳日 | — (transactions) / posting_date (bills) | 明細只有交易，帳單才有入帳日 |
| 分類 | — | 用於分類 mapping，不直接存入 |

帳戶名稱含「信用卡」的明細 → 歸入 `credit_card_bills`（card_last_four 設空字串，Moneybook 明細無卡號資訊）。其餘 → 歸入 `transactions`。帳戶名稱含「貸款」「放款」的 → 從帳戶 CSV 的金額（負數）建 `loans`。

`external_txn_key` 生成：`mb_{消費日}_{金額}_{描述hash}` 確保去重。

### 分類對應

```dart
const moneybookCategoryMapping = {
  // 直接對應
  '飲食': '飲食',
  '交通': '交通',
  '娛樂': '娛樂',
  '醫療': '醫療',
  '教育': '教育',
  '日用品': '日用品',
  '服飾': '服飾',
  '保險': '保險',
  '訂閱': '訂閱',
  '旅遊': '旅遊',
  '美容保養': '美容保養',
  '寵物': '寵物',
  '3C 電子': '3C 電子',
  '捐款': '捐款',
  '人情禮金': '人情禮金',
  '薪資': '薪資',
  '獎金': '獎金',
  '利息所得': '利息所得',
  '投資收益': '投資收益',
  '退款': '退款',
};
```

不在 mapping 中且不是「尚未分類」的 → 建新 category。Direction 根據金額正負判斷：正 = income，負 = expense。

### 進度 UI

用 `_statusMessage` + `_showStatusBanner`：

- 「解壓縮中...」
- 「處理分類中...」
- 「匯入帳戶 (1/8)...」
- 「匯入交易 (3,200/12,122)...」
- 「匯入帳單 (100/209)...」
- 「匯入發票 (1,500/3,332)...」
- 「匯入完成：8 個帳戶、12,122 筆交易、209 筆帳單、3,332 張發票」

## 4. Flutter UI

### 4a. 底部導航

新增第 5 個 tab「發票」，icon: `Icons.receipt_long_rounded`。順序：總覽、交易、發票、分析、設定。

### 4b. 發票頁面（InvoicesPage）

- 頂部：月份篩選 chips（本月/上月/近三月/全部）
- 該期間發票總額摘要
- 按日期分組的發票列表，每行：
  - 商家名稱
  - 金額（右側）
  - 副標題：購買時間、載具名稱
- 點擊 → bottom sheet 顯示品項明細：
  - 品項名稱 × 數量
  - 單價 → 總價

### 4c. 分析頁新增「帳單」tab

在現有 tabs（總覽、信用卡、貸款）後新增第 4 個「帳單」tab。

- 頂部：銀行篩選 dropdown（全部 / 有帳單的銀行），用 bank_connection 的 display_name
- 帳單列表按 due_date 降序：
  - 銀行名稱 + 帳單類型 tag（信用卡/電信費）
  - 帳單金額
  - 最低應繳金額
  - 繳費截止日
- 頂部摘要：選定銀行/期間的帳單總額

### 4d. Data Layer

**新增 Models：**

- `AppBillSummary`（id, bankConnectionId, billType, amount, minPayment, dueDate）
- `AppInvoice`（id, carrierNumber, carrierName, purchaseTime, merchantName, amount）
- `AppInvoiceItem`（invoiceId, itemName, quantity, unitPrice, totalPrice）

**AppRepository 新增：**

- `importBillSummaries(List<Map> items)`
- `importInvoices(List<Map> items)`
- `loadBillSummaries({String? bankConnectionId})`
- `loadInvoices({DateTime? from, DateTime? to})`
- `loadInvoiceItems(String invoiceId)`

**AppDataStore 新增：**

- `_billSummaries`, `_invoices` lists + getters
- `importMoneybook(String zipPath, String password)` — 完整匯入流程，取代現有 `importMoneybookZip` 函數
- `billSummariesForBank(String? bankConnectionId)` — 篩選
- 發票資料因為量大，不全部載入 store，改為按需從 repository 查詢

## 5. 錯誤處理

### 去重

- 重複匯入同一 ZIP 不會產生重複資料（所有 table 都有 unique constraint + upsert）
- `bank_connection` 用 `bank_code = "import_{bankCode}"` 區分匯入和手動連結的

### 密碼錯誤

- `archive` 解壓失敗 → 顯示「密碼錯誤或檔案損毀」，中止匯入

### 部分失敗

- 某家銀行失敗 → 記錯誤，繼續其他銀行
- 發票/帳單失敗 → 記錯誤，繼續
- 最後彙報成功/失敗數量

### 匯入帳戶的同步限制

- `bank_code` 以 `import_` 開頭的 bank_connection，手動觸發同步時跳過並提示「此為匯入帳戶，無法同步」

### Timeout

- 交易按銀行分組，每個 sync result 在 15 秒 timeout 內完成
- 發票分批 500 筆，import endpoints timeout 30 秒
