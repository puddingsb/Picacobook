# 交易分類系統設計

## 概述

為交易和信用卡帳單新增自訂分類功能。收入和支出各有獨立的分類集合，使用者可自行新增分類。新交易同步時根據描述文字自動猜測分類。

## 資料層

### 新增 `categories` 表

```sql
CREATE TABLE IF NOT EXISTS categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    icon TEXT NOT NULL DEFAULT 'label',
    direction TEXT NOT NULL CHECK (direction IN ('income', 'expense')),
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    sort_order INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_categories_user_direction ON categories(user_id, direction);
```

### 修改現有表

`transactions` 加欄位：
```sql
ALTER TABLE transactions ADD COLUMN category_id UUID REFERENCES categories(id) ON DELETE SET NULL;
```

`credit_card_bills` 加欄位：
```sql
ALTER TABLE credit_card_bills ADD COLUMN category_id UUID REFERENCES categories(id) ON DELETE SET NULL;
```

### 預設分類

使用者首次使用時自動建立（`is_default = true`，不可刪除）：

**收入（12 項）：**

| 名稱 | Icon |
|------|------|
| 薪資 | payments |
| 獎金 | emoji_events |
| 兼職 | work_outline |
| 利息所得 | savings |
| 投資收益 | trending_up |
| 租金收入 | home_work |
| 退款 | replay |
| 政府補助 | account_balance |
| 禮金 | redeem |
| 中獎 | casino |
| 保險理賠 | health_and_safety |
| 其他收入 | add_circle_outline |

**支出（18 項）：**

| 名稱 | Icon |
|------|------|
| 飲食 | restaurant |
| 服飾 | checkroom |
| 住家 | home |
| 交通 | directions_car |
| 娛樂 | sports_esports |
| 醫療 | local_hospital |
| 教育 | school |
| 訂閱 | subscriptions |
| 日用品 | shopping_cart |
| 美容保養 | spa |
| 寵物 | pets |
| 3C 電子 | devices |
| 旅遊 | flight |
| 保險 | shield |
| 稅費 | receipt_long |
| 捐款 | volunteer_activism |
| 人情禮金 | card_giftcard |
| 其他支出 | more_horiz |

## 自動分類

新交易同步時，Go backend 根據 description 關鍵字自動比對分類。規則寫在 Go 程式碼中（不需額外的表）。

比對邏輯：遍歷關鍵字對照表，第一個匹配的分類即為結果，無匹配時 `category_id = NULL`。

### 關鍵字對照表

**收入：**
- 薪資：薪轉、薪資、salary
- 利息所得：利息、interest
- 投資收益：股利、配息、dividend
- 退款：退款、refund
- 獎金：獎金、bonus

**支出：**
- 飲食：食堂、餐、全聯、家樂福、Uber Eats、foodpanda、美食、便當、飲料、咖啡、麥當勞、星巴克、7-ELEVEN、全家
- 交通：加油、停車、高鐵、台鐵、捷運、uber、taxi、計程車
- 訂閱：YOUTUBE、NETFLIX、SPOTIFY、STEAM、GOOGLE、APPLE、訂閱、subscribe
- 娛樂：遊戲、電影、KTV、TWITCH
- 住家：房租、水費、電費、瓦斯、管理費
- 醫療：醫院、診所、藥局、藥房
- 教育：學費、補習、書局
- 日用品：日用、COSTCO、大潤發
- 服飾：UNIQLO、ZARA、H&M、NET、服飾
- 3C 電子：APPLE、Amazon web services、OPENROUTER、AWS
- 保險：保險、保費

## API

### 分類 CRUD

- `GET /categories` — 取得使用者的所有分類
- `POST /categories` — 新增分類 `{ name, icon, direction }`
- `PUT /categories/{id}` — 編輯 `{ name, icon }`
- `DELETE /categories/{id}` — 刪除（`is_default = true` 的不可刪，回 400）

### 更新交易分類

- `PATCH /transactions/{id}/category` — `{ category_id }` （`null` 代表清除）
- `PATCH /credit-card-bills/{id}/category` — 同上

### 回傳格式變更

`GET /overview` 和 `GET /transactions` 回傳的交易物件新增 `category_id` 和 `category_name` 欄位。

## 前端 UI

### 交易詳細 bottom sheet

現有 bottom sheet 新增「分類」欄位：
- 顯示目前分類（icon + 名稱），未分類時顯示「未分類」
- 點擊後展開分類選擇列表，根據交易方向（收入/支出）篩選對應分類
- 選擇後立即 PATCH 到後端，UI 即時更新

### 分類管理（設定頁）

設定頁新增「分類管理」入口：
- 收入/支出兩個分頁
- 顯示所有分類（icon + 名稱），預設分類帶標記
- 新增分類：輸入名稱 + 從內建 icon 列表選擇
- 編輯：修改名稱 / icon
- 刪除：僅限使用者自建分類（`is_default = false`）

### Flutter model 變更

`AppTransaction` 新增：
- `categoryId` (String?)
- `categoryName` (String?)
- `categoryIcon` (String?)

新增 `AppCategory` model：
- `id`, `name`, `icon`, `direction`, `isDefault`

`AppDataStore` 新增：
- `List<AppCategory> categories`
- `loadSnapshot` 時一併載入分類
- 方法：`updateTransactionCategory()`, `updateBillCategory()`

## 不做的事

- 分類排序（拖曳調整順序）
- 分類顏色自訂
- 自動分類規則的使用者自訂（關鍵字寫在 backend 程式碼中）
- 批次分類（一次改多筆交易的分類）
