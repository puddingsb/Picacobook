# Bill Management Design

## Overview

Enhance the bill management feature: expand scraper to crawl bill summary data (amount due, due date, min payment), store in `bill_summaries` table, redesign the analytics "帳單" tab as a summary view, add a bill detail page with pending/payment history tabs, and wire dashboard "本期帳單" to navigate to the analytics bill tab.

## Scraper — Expand CreditCardSummary

### Model Changes

Expand `CreditCardSummary` in `scraper/src/bank_scraper/models.py`:

```python
class CreditCardSummary(BaseModel):
    credit_limit: float
    available_credit: float
    total_amount_due: float | None = None      # 本期應繳金額
    min_payment: float | None = None            # 最低應繳金額
    payment_due_date: str | None = None         # 繳款截止日 (YYYY/MM/DD)
    statement_date: str | None = None           # 結帳日 (DD or YYYY/MM/DD)
    amount_paid: float | None = None            # 已繳金額
    unbilled_amount: float | None = None        # 未出帳金額
    currency: str = "TWD"
    raw_text: str = ""
```

### Taishin Adapter

The credit card summary page (`信用卡總覽`) uses `_info_item` elements in frame 1. Parse:
- `本期帳單應繳金額` → `total_amount_due` (from `.js-money` span, e.g. `$30`)
- `已繳總金額` → `amount_paid`
- `結帳日` → `statement_date` (e.g. `02`)

No `繳款截止日` available on this page. `min_payment` stays None.

### Union Bank Adapter

The credit card summary page (`/ubot/#/F0101001`) uses `table.Two_column_align`. Parse:
- `本期應繳金額` → `total_amount_due` (e.g. `53,840 元`)
- `本期最低應繳金額` → `min_payment` (e.g. `5,555 元`)
- `繳款截止日` → `payment_due_date` (e.g. `2026 / 04 / 18`)
- `當期繳款累計金額` → `amount_paid`

`unbilled_amount` can be derived from available data but is not directly scraped for now.

### Backend CreditCardSummary Struct

Expand `ScrapeCreditCardSummary` in `store.go` to match the new fields:
```go
type ScrapeCreditCardSummary struct {
    CreditLimit     float64  `json:"credit_limit"`
    AvailableCredit float64  `json:"available_credit"`
    TotalAmountDue  *float64 `json:"total_amount_due"`
    MinPayment      *float64 `json:"min_payment"`
    PaymentDueDate  *string  `json:"payment_due_date"`
    StatementDate   *string  `json:"statement_date"`
    AmountPaid      *float64 `json:"amount_paid"`
    UnbilledAmount  *float64 `json:"unbilled_amount"`
    Currency        string   `json:"currency"`
    RawText         string   `json:"raw_text"`
}
```

## Backend — bill_summaries

### Schema Changes

```sql
ALTER TABLE bill_summaries ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ;
ALTER TABLE bill_summaries ADD COLUMN IF NOT EXISTS statement_date DATE;
ALTER TABLE bill_summaries ADD COLUMN IF NOT EXISTS account_id UUID REFERENCES accounts(id) ON DELETE CASCADE;
```

### CompleteSyncRun Changes

When `CreditCardSummary` has `total_amount_due`, upsert into `bill_summaries`:
- `bank_connection_id` from the sync run
- `account_id` from the credit card account
- `bill_type` = `'credit_card'`
- `amount` = `total_amount_due`
- `min_payment` = `min_payment` (or 0 if null)
- `due_date` = `payment_due_date` (parsed to DATE; if null, use statement_date + 1 month as estimate)
- Upsert key: `(bank_connection_id, bill_type, due_date)` — existing unique constraint
- Preserve `paid_at` on conflict (don't overwrite user's payment mark)

Also continue updating `accounts.credit_limit` and `accounts.available_credit` as before.

### New Store Methods

```go
func (s *Store) ListBillSummaries(ctx context.Context, userEmail string) ([]BillSummary, error)
func (s *Store) MarkBillPaid(ctx context.Context, userEmail string, billID string) error
func (s *Store) MarkBillUnpaid(ctx context.Context, userEmail string, billID string) error
```

`ListBillSummaries` returns all bill_summaries for the user, ordered by due_date DESC.

### New BillSummary Type

```go
type BillSummary struct {
    ID               string   `json:"id"`
    BankConnectionID string   `json:"bank_connection_id"`
    BankDisplayName  string   `json:"bank_display_name"`
    AccountID        *string  `json:"account_id"`
    BillType         string   `json:"bill_type"`
    Amount           float64  `json:"amount"`
    MinPayment       float64  `json:"min_payment"`
    DueDate          string   `json:"due_date"`
    PaidAt           *string  `json:"paid_at"`
    CreatedAt        string   `json:"created_at"`
}
```

### New API Endpoints

- `GET /bill-summaries` → returns `{"items": [...]}` list of BillSummary
- `PATCH /bill-summaries/{id}/pay` → sets `paid_at = NOW()`
- `PATCH /bill-summaries/{id}/unpay` → sets `paid_at = NULL`

### Overview Changes

Add bill summaries to `GET /overview` response:
```json
{
  "bill_summaries": [...],
  "unpaid_total": 0,
  "unbilled_spending": 3694
}
```

`unbilled_spending` = sum of credit_card_bills in the current billing cycle (posting_date > latest bill_summary due_date for each bank, or current month if no bill_summary exists).

## Flutter — Data Layer

### New Model: AppBillSummary

```dart
class AppBillSummary {
  final String id;
  final String bankConnectionId;
  final String bankDisplayName;
  final String? accountId;
  final String billType;
  final double amount;
  final double minPayment;
  final String dueDate;
  final String? paidAt;

  const AppBillSummary({...});
}
```

### AppDataStore

- Add `_billSummaries` list, getter, and include in `replaceAll`
- Add `markBillPaid(String id)` / `markBillUnpaid(String id)` methods
- Add computed getters:
  - `unpaidBillTotal` → sum of bill_summaries where paidAt == null
  - `unbilledSpending` → from overview response

### API Client + Repository

- `fetchBillSummaries()` (or included in overview)
- `markBillPaid(String id)`
- `markBillUnpaid(String id)`

## Flutter — Analytics "帳單" Tab

Replace the current bills tab content with a summary card view:

**Layout:**
- Section header: "帳單" (bold, left-aligned, no "前往繳費" link)
- Card with two rows:
  - "尚未繳款帳單" → `unpaidBillTotal` (right-aligned amount)
  - "信用卡未出帳消費" → `unbilledSpending` (right-aligned amount)
- Each row is tappable → navigates to BillDetailPage

## Flutter — Bill Detail Page (New)

Full-page with AppBar title "帳單", back arrow.

**Two tabs:** "待繳帳單" / "繳費記錄"

### Tab 1: 待繳帳單

- **待繳帳單** section with header "待繳帳單" + right-aligned "總計 $X"
  - List of unpaid bills: bank icon + bank name + amount + due date
  - Each item has a "標記已繳" action (swipe or button)
  - If no unpaid bills: empty state "無待繳的帳單" with description text
- **歷史帳單** section (collapsible with chevron)
  - List of paid bills: bank icon + bank name + amount + paid date

### Tab 2: 繳費記錄

- Filter dropdown: "全部" (default), or filter by bank
- **每月繳費金額統計** bar chart (last 8 months, pink/salmon bars)
  - X-axis: months
  - Y-axis: amount
  - Below chart: selected month label + 平均金額
- **繳費記錄** list with header "繳費記錄" + right "繳費金額 / 繳費日"
  - Each row: bank icon + bank name + identifier (masked) + amount + date

## Flutter — Dashboard Navigation

When user taps the "本期帳單" card on the dashboard:
1. Switch bottom nav to analytics page (index 3)
2. Set analytics page to show tab index 1 (帳單)

Implementation: add `initialTabIndex` parameter to `AnalyticsPage`, and a `navigateToAnalytics({int tabIndex})` method to `MainScreenState`.

## Out of Scope

- 生活繳費 (水費、電信費、eTag、燃料費)
- LINE Bank / 永豐銀行 bill summary (no data available on their pages)
- Bill notifications / reminders
- Auto-pay tracking
