# Transaction Detail Page Design

## Overview

Replace the current bottom sheet transaction detail view with a full-page detail view (similar to MoneyBook), and add soft-delete functionality that prevents deleted transactions from being re-synced.

## Frontend — Transaction Detail Page

### Navigation

- From transaction list, tap a transaction → `Navigator.push` to `TransactionDetailPage`
- Pass `AppTransaction` object + account name to the new page

### Layout (top to bottom)

**AppBar (transparent, overlaid on header)**
- Left: back arrow (white)
- Right: delete icon / trash can (white)

**Colored Header Block**
- Background color: red for expenses (amount < 0), green for income (amount >= 0)
- Category icon in a white circle
- Category name (white text)
- Amount in large white text, formatted as `$ 15,000`
- Tapping the icon opens the existing category picker

**Info List (below header, white background)**

Each row: leading icon + label + value, separated by dividers.

| Icon | Label | Value | Condition |
|------|-------|-------|-----------|
| 🏦 | 帳戶 | Account name | Always |
| 📅 | 日期 | YYYY/MM/DD | Always |
| 📝 | 描述 | Transaction description | Always |
| 💳 | 卡號 | Last four digits | Only for credit card bills |
| 📋 | 備註 | "無" (placeholder) | Always |

### Delete Flow

1. User taps trash icon in AppBar
2. Confirmation dialog: "確定要刪除這筆交易嗎？刪除後不會再同步回來"
3. On confirm: call DELETE API → pop back to list → refresh data
4. On cancel: dismiss dialog

## Backend — Soft Delete

### Database Changes

Add `excluded_at` column to both tables:

```sql
ALTER TABLE transactions ADD COLUMN excluded_at TIMESTAMPTZ;
ALTER TABLE credit_card_bills ADD COLUMN excluded_at TIMESTAMPTZ;
```

NULL = active, non-NULL = soft-deleted.

### New API Endpoints

- `DELETE /transactions/{id}` → sets `excluded_at = NOW()`
- `DELETE /credit-card-bills/{id}` → sets `excluded_at = NOW()`

Both return 204 No Content on success, 404 if not found.

### Query Changes

All queries that return transactions or credit card bills must add:

```sql
WHERE excluded_at IS NULL
```

This applies to:
- `GET /overview` (the main data fetch)
- `GET /transactions` (filtered list)
- Any other queries returning these records

### Sync Logic Changes

In `CompleteSyncRun` → `upsertTransaction` / `upsertCreditCardBill`:

Change the UPSERT to skip excluded records:

```sql
INSERT INTO transactions (...) VALUES (...)
ON CONFLICT (account_id, external_txn_key)
DO UPDATE SET ...
WHERE transactions.excluded_at IS NULL
```

This ensures that if a transaction was soft-deleted, the next sync will not overwrite it back to active state.

## Data Model Changes

### Flutter `AppTransaction`

No changes needed to the model itself. The backend simply stops returning excluded transactions.

### Flutter `BackendApi`

Add two new methods:

```dart
Future<void> deleteTransaction(String id);
Future<void> deleteCreditCardBill(String id);
```

### Flutter `AppDataStore`

Add method to handle deletion:
- Call the appropriate API (transaction vs credit card bill, distinguished by `cc_` prefix on ID)
- Remove from local state
- The item will not return on next sync since backend filters it out

## Out of Scope

- Description editing
- Tags / labels
- Exclude from statistics toggle
- Auto-categorization rules
- Undo / restore deleted transactions (can be added later since data is soft-deleted)
