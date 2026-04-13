# Bill Management Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add bill summary scraping, backend storage with paid/unpaid tracking, and a redesigned bill UI with detail page.

**Architecture:** Scraper expands CreditCardSummary to include bill fields → backend upserts into bill_summaries with paid_at tracking → Flutter gets bill data via overview API → analytics tab shows summary cards → bill detail page shows pending/history tabs.

**Tech Stack:** Python (Playwright scraper), Go (backend API), Flutter (frontend), PostgreSQL

---

### Task 1: Scraper — Expand CreditCardSummary model

**Files:**
- Modify: `scraper/src/bank_scraper/models.py`

- [ ] **Step 1: Add new optional fields to CreditCardSummary**

In `scraper/src/bank_scraper/models.py`, replace the `CreditCardSummary` class:

```python
class CreditCardSummary(BaseModel):
    credit_limit: float
    available_credit: float
    total_amount_due: float | None = None
    min_payment: float | None = None
    payment_due_date: str | None = None
    statement_date: str | None = None
    amount_paid: float | None = None
    unbilled_amount: float | None = None
    currency: str = "TWD"
    raw_text: str = ""
```

- [ ] **Step 2: Verify tests pass**

Run: `cd scraper && python -m pytest tests/ -v`

- [ ] **Step 3: Commit**

```bash
git add scraper/src/bank_scraper/models.py
git commit -m "feat: expand CreditCardSummary model with bill summary fields"
```

---

### Task 2: Scraper — Taishin adapter bill summary parsing

**Files:**
- Modify: `scraper/src/bank_scraper/adapters/taishin.py:42-67` (parse_credit_card_summary_text)

- [ ] **Step 1: Expand parse_credit_card_summary_text to extract bill fields**

The taishin credit card summary page has `_info_item` elements with these labels and values:
- `本期帳單應繳金額` → `$30` (in `.js-money` span)
- `已繳總金額` → `$60`
- `結帳日` → `02`
- `信用額度` → `$100,000`
- `可用餘額` → `$100,030`

The existing `parse_credit_card_summary_text` parses body inner text line by line. Extend it to also extract bill fields. In `scraper/src/bank_scraper/adapters/taishin.py`, replace `parse_credit_card_summary_text`:

```python
def parse_credit_card_summary_text(text: str) -> dict | None:
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    credit_limit = None
    available_credit = None
    total_amount_due = None
    amount_paid = None
    statement_date = None

    for index, line in enumerate(lines):
        if credit_limit is None and "信用額度" in line:
            credit_limit = _extract_number(line)
            if credit_limit is None and index + 1 < len(lines):
                credit_limit = _extract_number(lines[index + 1])

        if available_credit is None and (
            "可用餘額" in line or "可用額度" in line
        ):
            available_credit = _extract_number(line)
            if available_credit is None and index + 1 < len(lines):
                available_credit = _extract_number(lines[index + 1])

        if total_amount_due is None and "本期帳單應繳金額" in line:
            total_amount_due = _extract_number(line)
            if total_amount_due is None and index + 1 < len(lines):
                total_amount_due = _extract_number(lines[index + 1])

        if amount_paid is None and "已繳總金額" in line:
            amount_paid = _extract_number(line)
            if amount_paid is None and index + 1 < len(lines):
                amount_paid = _extract_number(lines[index + 1])

        if statement_date is None and "結帳日" in line:
            val = _extract_number(line)
            if val is None and index + 1 < len(lines):
                val = _extract_number(lines[index + 1])
            if val is not None:
                statement_date = str(int(val))

    if credit_limit is None or available_credit is None:
        return None

    result = {
        "credit_limit": credit_limit,
        "available_credit": available_credit,
        "raw_text": " | ".join(lines),
    }
    if total_amount_due is not None:
        result["total_amount_due"] = total_amount_due
    if amount_paid is not None:
        result["amount_paid"] = amount_paid
    if statement_date is not None:
        result["statement_date"] = statement_date
    return result
```

- [ ] **Step 2: Also update the JS fallback evaluator in fetch_credit_card_summary**

In the same file, the `fetch_credit_card_summary` method (around line 620) has a JS `frame.evaluate` fallback. Extend it to also extract bill fields. Add after the `availableCredit` extraction block inside the JS:

```javascript
            let totalAmountDue = null;
            let amountPaid = null;
            let statementDate = null;

            // ... inside the existing for loop over nodes:
            if (totalAmountDue === null && text.includes('本期帳單應繳金額')) {
                totalAmountDue = parseAmount(text);
            }
            if (amountPaid === null && text.includes('已繳總金額')) {
                amountPaid = parseAmount(text);
            }
            if (statementDate === null && text.includes('結帳日')) {
                const m = text.match(/(\d{1,2})/);
                if (m) statementDate = m[1];
            }
```

And extend the return object:

```javascript
            return {
                credit_limit: creditLimit,
                available_credit: availableCredit,
                total_amount_due: totalAmountDue,
                amount_paid: amountPaid,
                statement_date: statementDate,
                raw_text: normalize(document.body.innerText),
            };
```

- [ ] **Step 3: Verify tests pass**

Run: `cd scraper && python -m pytest tests/ -v`

- [ ] **Step 4: Commit**

```bash
git add scraper/src/bank_scraper/adapters/taishin.py
git commit -m "feat: parse taishin bill summary fields (amount due, statement date)"
```

---

### Task 3: Scraper — Union Bank adapter bill summary parsing

**Files:**
- Modify: `scraper/src/bank_scraper/adapters/union_bank.py:168-198` (parse_credit_card_summary_text)

- [ ] **Step 1: Expand parse_credit_card_summary_text for Union Bank**

The union bank credit card summary page uses a `table.Two_column_align` with `<th>` labels and `<td>` values:
- `本期應繳金額` → `53,840 元`
- `本期最低應繳金額` → `5,555 元`
- `繳款截止日` → `2026 / 04 / 18`
- `當期繳款累計金額` → `53,840 元`
- `信用額度(註)` → `90,000 元`
- `可用額度` → `85,695 元`

Replace `parse_credit_card_summary_text` in `scraper/src/bank_scraper/adapters/union_bank.py`:

```python
def parse_credit_card_summary_text(text: str) -> dict | None:
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    credit_limit = None
    available_credit = None
    total_amount_due = None
    min_payment = None
    payment_due_date = None
    amount_paid = None

    labels = {
        "credit_limit": ("信用額度",),
        "available_credit": ("可用額度", "可用餘額"),
        "total_amount_due": ("本期應繳金額",),
        "min_payment": ("本期最低應繳金額", "本期最低應繳"),
        "payment_due_date": ("繳款截止日",),
        "amount_paid": ("當期繳款累計金額",),
    }

    for index, line in enumerate(lines):
        if credit_limit is None and any(
            label in line for label in labels["credit_limit"]
        ):
            credit_limit = _parse_number(line)
            if credit_limit is None and index + 1 < len(lines):
                credit_limit = _parse_number(lines[index + 1])

        if available_credit is None and any(
            label in line for label in labels["available_credit"]
        ):
            available_credit = _parse_number(line)
            if available_credit is None and index + 1 < len(lines):
                available_credit = _parse_number(lines[index + 1])

        if total_amount_due is None and any(
            label in line for label in labels["total_amount_due"]
        ) and "最低" not in line:
            total_amount_due = _parse_number(line)
            if total_amount_due is None and index + 1 < len(lines):
                total_amount_due = _parse_number(lines[index + 1])

        if min_payment is None and any(
            label in line for label in labels["min_payment"]
        ):
            min_payment = _parse_number(line)
            if min_payment is None and index + 1 < len(lines):
                min_payment = _parse_number(lines[index + 1])

        if payment_due_date is None and any(
            label in line for label in labels["payment_due_date"]
        ):
            import re
            m = re.search(r"(\d{4})\s*/\s*(\d{2})\s*/\s*(\d{2})", line)
            if m:
                payment_due_date = f"{m.group(1)}/{m.group(2)}/{m.group(3)}"
            elif index + 1 < len(lines):
                m = re.search(
                    r"(\d{4})\s*/\s*(\d{2})\s*/\s*(\d{2})", lines[index + 1]
                )
                if m:
                    payment_due_date = f"{m.group(1)}/{m.group(2)}/{m.group(3)}"

        if amount_paid is None and any(
            label in line for label in labels["amount_paid"]
        ):
            amount_paid = _parse_number(line)
            if amount_paid is None and index + 1 < len(lines):
                amount_paid = _parse_number(lines[index + 1])

    if credit_limit is None or available_credit is None:
        return None

    result = {
        "credit_limit": credit_limit,
        "available_credit": available_credit,
        "raw_text": " | ".join(lines),
    }
    if total_amount_due is not None:
        result["total_amount_due"] = total_amount_due
    if min_payment is not None:
        result["min_payment"] = min_payment
    if payment_due_date is not None:
        result["payment_due_date"] = payment_due_date
    if amount_paid is not None:
        result["amount_paid"] = amount_paid
    return result
```

- [ ] **Step 2: Verify tests pass**

Run: `cd scraper && python -m pytest tests/ -v`

- [ ] **Step 3: Commit**

```bash
git add scraper/src/bank_scraper/adapters/union_bank.py
git commit -m "feat: parse union bank bill summary fields (amount due, min payment, due date)"
```

---

### Task 4: Backend — Schema + struct + upsert bill summary

**Files:**
- Modify: `backend/db/schema.sql`
- Modify: `backend/internal/store/store.go`

- [ ] **Step 1: Add new columns to bill_summaries and expand ScrapeCreditCardSummary**

Append to `backend/db/schema.sql`:

```sql
ALTER TABLE bill_summaries ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ;
ALTER TABLE bill_summaries ADD COLUMN IF NOT EXISTS statement_date DATE;
ALTER TABLE bill_summaries ADD COLUMN IF NOT EXISTS account_id UUID REFERENCES accounts(id) ON DELETE CASCADE;
```

In `backend/internal/store/store.go`, replace `ScrapeCreditCardSummary` (line 228):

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

- [ ] **Step 2: Add BillSummary type**

Add after the existing type definitions (around line 197):

```go
type BillSummary struct {
	ID               string  `json:"id"`
	BankConnectionID string  `json:"bank_connection_id"`
	BankDisplayName  string  `json:"bank_display_name"`
	AccountID        *string `json:"account_id"`
	BillType         string  `json:"bill_type"`
	Amount           float64 `json:"amount"`
	MinPayment       float64 `json:"min_payment"`
	DueDate          string  `json:"due_date"`
	StatementDate    *string `json:"statement_date"`
	PaidAt           *string `json:"paid_at"`
	CreatedAt        string  `json:"created_at"`
}
```

- [ ] **Step 3: Upsert bill summary in CompleteSyncRun**

In `CompleteSyncRun`, after the existing `UPDATE accounts SET credit_limit...` block (around line 873), add:

```go
		// Upsert bill summary if total_amount_due is available
		if result.CreditCardSummary.TotalAmountDue != nil {
			dueDate := result.CreditCardSummary.PaymentDueDate
			var dueDateValue any
			if dueDate != nil && *dueDate != "" {
				parsedDate, parseErr := parseDate(*dueDate)
				if parseErr == nil {
					dueDateValue = parsedDate
				}
			}
			if dueDateValue == nil {
				// Fallback: use current month's last day
				now := time.Now()
				dueDateValue = time.Date(now.Year(), now.Month()+1, 0, 0, 0, 0, 0, time.UTC)
			}

			minPay := 0.0
			if result.CreditCardSummary.MinPayment != nil {
				minPay = *result.CreditCardSummary.MinPayment
			}

			var stmtDate any
			if result.CreditCardSummary.StatementDate != nil {
				parsed, parseErr := parseDate(*result.CreditCardSummary.StatementDate)
				if parseErr == nil {
					stmtDate = parsed
				}
			}

			if _, err = tx.ExecContext(ctx, `
				INSERT INTO bill_summaries (
					user_id, bank_connection_id, account_id, bill_type,
					amount, min_payment, due_date, statement_date
				)
				VALUES ($1, $2::uuid, $3::uuid, 'credit_card', $4, $5, $6, $7)
				ON CONFLICT (bank_connection_id, bill_type, due_date)
				DO UPDATE SET
					amount = EXCLUDED.amount,
					min_payment = EXCLUDED.min_payment,
					account_id = EXCLUDED.account_id,
					statement_date = EXCLUDED.statement_date
				WHERE bill_summaries.paid_at IS NULL
			`, userID, bankConnectionID, cardAccountID,
				*result.CreditCardSummary.TotalAmountDue, minPay, dueDateValue, stmtDate); err != nil {
				return SyncRun{}, fmt.Errorf("upsert bill summary: %w", err)
			}
		}
```

- [ ] **Step 4: Build and verify**

Run: `cd backend && go build ./...`

- [ ] **Step 5: Commit**

```bash
git add backend/db/schema.sql backend/internal/store/store.go
git commit -m "feat: expand ScrapeCreditCardSummary and upsert bill summaries on sync"
```

---

### Task 5: Backend — Bill summary query + API endpoints

**Files:**
- Modify: `backend/internal/store/store.go` (add ListBillSummaries, MarkBillPaid, MarkBillUnpaid)
- Modify: `backend/internal/api/server.go` (add routes + handlers)

- [ ] **Step 1: Add ListBillSummaries store method**

```go
func (s *Store) ListBillSummaries(ctx context.Context, userEmail string) ([]BillSummary, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return nil, err
	}

	rows, err := s.db.QueryContext(ctx, `
		SELECT
			bs.id::text,
			bs.bank_connection_id::text,
			bc.display_name,
			bs.account_id::text,
			bs.bill_type,
			bs.amount,
			bs.min_payment,
			bs.due_date,
			bs.statement_date,
			bs.paid_at,
			bs.created_at
		FROM bill_summaries bs
		JOIN bank_connections bc ON bc.id = bs.bank_connection_id
		WHERE bs.user_id = $1
		ORDER BY bs.due_date DESC
	`, userID)
	if err != nil {
		return nil, fmt.Errorf("list bill summaries: %w", err)
	}
	defer rows.Close()

	result := make([]BillSummary, 0)
	for rows.Next() {
		var (
			item          BillSummary
			dueDate       time.Time
			statementDate sql.NullTime
			paidAt        sql.NullTime
			createdAt     time.Time
			accountID     sql.NullString
		)
		if err := rows.Scan(
			&item.ID,
			&item.BankConnectionID,
			&item.BankDisplayName,
			&accountID,
			&item.BillType,
			&item.Amount,
			&item.MinPayment,
			&dueDate,
			&statementDate,
			&paidAt,
			&createdAt,
		); err != nil {
			return nil, fmt.Errorf("scan bill summary: %w", err)
		}
		item.DueDate = dueDate.Format(time.DateOnly)
		if statementDate.Valid {
			v := statementDate.Time.Format(time.DateOnly)
			item.StatementDate = &v
		}
		if paidAt.Valid {
			v := paidAt.Time.Format(time.RFC3339)
			item.PaidAt = &v
		}
		if accountID.Valid {
			item.AccountID = &accountID.String
		}
		item.CreatedAt = createdAt.Format(time.RFC3339)
		result = append(result, item)
	}
	return result, rows.Err()
}
```

- [ ] **Step 2: Add MarkBillPaid and MarkBillUnpaid store methods**

```go
func (s *Store) MarkBillPaid(ctx context.Context, userEmail string, billID string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}
	result, err := s.db.ExecContext(ctx, `
		UPDATE bill_summaries SET paid_at = NOW()
		WHERE id = $1::uuid AND user_id = $2 AND paid_at IS NULL
	`, billID, userID)
	if err != nil {
		return fmt.Errorf("mark bill paid: %w", err)
	}
	rows, _ := result.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) MarkBillUnpaid(ctx context.Context, userEmail string, billID string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}
	result, err := s.db.ExecContext(ctx, `
		UPDATE bill_summaries SET paid_at = NULL
		WHERE id = $1::uuid AND user_id = $2 AND paid_at IS NOT NULL
	`, billID, userID)
	if err != nil {
		return fmt.Errorf("mark bill unpaid: %w", err)
	}
	rows, _ := result.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}
```

- [ ] **Step 3: Add bill_summaries to Overview**

In `store.go`, add `BillSummaries` field to `Overview` struct:

```go
type Overview struct {
	Accounts         []Account        `json:"accounts"`
	Transactions     []Transaction    `json:"transactions"`
	CreditCardBills  []CreditCardBill `json:"credit_card_bills"`
	Loans            []Loan           `json:"loans"`
	BillSummaries    []BillSummary    `json:"bill_summaries"`
	MonthlyIncome    float64          `json:"monthly_income"`
	MonthlyExpense   float64          `json:"monthly_expense"`
	CreditCardTotal  float64          `json:"credit_card_total"`
	LoanTotal        float64          `json:"loan_total"`
	NetWorthEstimate float64          `json:"net_worth_estimate"`
}
```

In `GetOverview`, after fetching loans (around line 601), add:

```go
	billSummaries, err := s.ListBillSummaries(ctx, userEmail)
	if err != nil {
		return Overview{}, err
	}
```

And set it on the overview object (around line 638):

```go
	overview.BillSummaries = billSummaries
```

- [ ] **Step 4: Add API routes and handlers**

In `server.go`, add routes in `NewServer`:

```go
	mux.HandleFunc("GET /bill-summaries", server.handleListBillSummaries)
	mux.HandleFunc("PATCH /bill-summaries/{id}/pay", server.handleMarkBillPaid)
	mux.HandleFunc("PATCH /bill-summaries/{id}/unpay", server.handleMarkBillUnpaid)
```

Add handlers:

```go
func (s *Server) handleListBillSummaries(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	items, err := s.store.ListBillSummaries(ctx, s.userEmail(r))
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) handleMarkBillPaid(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.MarkBillPaid(ctx, s.userEmail(r), r.PathValue("id")); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"updated": true})
}

func (s *Server) handleMarkBillUnpaid(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.MarkBillUnpaid(ctx, s.userEmail(r), r.PathValue("id")); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"updated": true})
}
```

- [ ] **Step 5: Build and verify**

Run: `cd backend && go build ./...`

- [ ] **Step 6: Commit**

```bash
git add backend/internal/store/store.go backend/internal/api/server.go
git commit -m "feat: add bill summary query, mark paid/unpaid APIs, include in overview"
```

---

### Task 6: Flutter — Data layer (model, API, repository, store)

**Files:**
- Modify: `app/lib/data/app_models.dart`
- Modify: `app/lib/services/backend_api.dart`
- Modify: `app/lib/data/app_repository.dart`
- Modify: `app/lib/data/app_data.dart`

- [ ] **Step 1: Add AppBillSummary model**

In `app/lib/data/app_models.dart`, add after `AppCreditCardBill`:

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
  final String? statementDate;
  final String? paidAt;

  const AppBillSummary({
    required this.id,
    required this.bankConnectionId,
    required this.bankDisplayName,
    this.accountId,
    required this.billType,
    required this.amount,
    required this.minPayment,
    required this.dueDate,
    this.statementDate,
    this.paidAt,
  });

  bool get isPaid => paidAt != null;
}
```

- [ ] **Step 2: Add API client methods**

In `app/lib/services/backend_api.dart`, add:

```dart
  Future<void> markBillPaid({required String billId}) async {
    final uri = baseUri.resolve('/bill-summaries/$billId/pay');
    final response = await _httpClient.patch(
      uri,
      headers: {'Content-Type': 'application/json'},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<void> markBillUnpaid({required String billId}) async {
    final uri = baseUri.resolve('/bill-summaries/$billId/unpay');
    final response = await _httpClient.patch(
      uri,
      headers: {'Content-Type': 'application/json'},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }
```

- [ ] **Step 3: Add repository methods**

In `app/lib/data/app_repository.dart`, add to abstract `AppRepository`:

```dart
  Future<void> markBillPaid({required String billId});
  Future<void> markBillUnpaid({required String billId});
```

Add to `BackendAppRepository`:

```dart
  @override
  Future<void> markBillPaid({required String billId}) async {
    await apiClient.markBillPaid(billId: billId);
  }

  @override
  Future<void> markBillUnpaid({required String billId}) async {
    await apiClient.markBillUnpaid(billId: billId);
  }
```

In the `_parseBillSummaries` helper and `loadSnapshot`, parse bill_summaries from overview. Add to `loadSnapshot` where `AppSnapshot` is created:

```dart
      billSummaries: _parseBillSummaries(overview['bill_summaries']),
```

Add the parser method in `BackendAppRepository`:

```dart
  List<AppBillSummary> _parseBillSummaries(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) {
      final json = item.map((key, value) => MapEntry(key.toString(), value));
      return AppBillSummary(
        id: json['id']?.toString() ?? '',
        bankConnectionId: json['bank_connection_id']?.toString() ?? '',
        bankDisplayName: json['bank_display_name']?.toString() ?? '',
        accountId: json['account_id']?.toString(),
        billType: json['bill_type']?.toString() ?? '',
        amount: _readDouble(json['amount']),
        minPayment: _readDouble(json['min_payment']),
        dueDate: _normalizeDate(json['due_date']),
        statementDate: json['statement_date'] != null
            ? _normalizeDate(json['statement_date'])
            : null,
        paidAt: json['paid_at']?.toString(),
      );
    }).toList();
  }
```

Add `billSummaries` to `AppSnapshot`:

```dart
class AppSnapshot {
  final List<AppBankConnection> bankConnections;
  final List<AppAccount> accounts;
  final List<AppTransaction> transactions;
  final List<AppCreditCardBill> creditCardBills;
  final List<AppLoan> loans;
  final List<AppCategory> categories;
  final List<AppBillSummary> billSummaries;

  const AppSnapshot({
    required this.bankConnections,
    required this.accounts,
    required this.transactions,
    required this.creditCardBills,
    required this.loans,
    required this.categories,
    this.billSummaries = const [],
  });
}
```

- [ ] **Step 4: Add to AppDataStore**

In `app/lib/data/app_data.dart`, add `_billSummaries` list:

```dart
  final List<AppBillSummary> _billSummaries = [];
```

Add getter:

```dart
  List<AppBillSummary> get billSummaries => List.unmodifiable(_billSummaries);
```

Add computed getters:

```dart
  double get unpaidBillTotal =>
      _billSummaries.where((b) => !b.isPaid).fold(0.0, (s, b) => s + b.amount);

  List<AppBillSummary> get unpaidBills =>
      _billSummaries.where((b) => !b.isPaid).toList();

  List<AppBillSummary> get paidBills =>
      _billSummaries.where((b) => b.isPaid).toList();
```

Update `replaceAll` to include billSummaries:

```dart
  void replaceAll({
    required List<AppBankConnection> bankConnections,
    required List<AppAccount> accounts,
    required List<AppTransaction> transactions,
    required List<AppCreditCardBill> creditCardBills,
    required List<AppLoan> loans,
    List<AppCategory> categories = const [],
    List<AppBillSummary> billSummaries = const [],
    bool notify = true,
  }) {
    // ... existing clear/addAll ...
    _billSummaries
      ..clear()
      ..addAll(billSummaries);
    // ... rest unchanged
  }
```

Update `_refreshFromRepository` to pass billSummaries:

```dart
      replaceAll(
        bankConnections: snapshot.bankConnections,
        accounts: snapshot.accounts,
        transactions: snapshot.transactions,
        creditCardBills: snapshot.creditCardBills,
        loans: snapshot.loans,
        categories: snapshot.categories,
        billSummaries: snapshot.billSummaries,
        notify: false,
      );
```

Add mark paid/unpaid methods:

```dart
  Future<void> markBillPaid(String billId) async {
    if (repository == null) return;
    await repository!.markBillPaid(billId: billId);
    await _refreshFromRepository(
      announceLoading: false,
      announceSuccess: false,
    );
  }

  Future<void> markBillUnpaid(String billId) async {
    if (repository == null) return;
    await repository!.markBillUnpaid(billId: billId);
    await _refreshFromRepository(
      announceLoading: false,
      announceSuccess: false,
    );
  }
```

- [ ] **Step 5: Verify build**

Run: `cd app && flutter analyze`

- [ ] **Step 6: Commit**

```bash
git add app/lib/data/app_models.dart app/lib/services/backend_api.dart app/lib/data/app_repository.dart app/lib/data/app_data.dart
git commit -m "feat: add bill summary data layer (model, API, repository, store)"
```

---

### Task 7: Flutter — Analytics "帳單" tab redesign

**Files:**
- Modify: `app/lib/pages/analytics_page.dart:387-501` (replace _BillsTab)

- [ ] **Step 1: Replace _BillsTab with summary card view**

Replace the entire `_BillsTab` class in `analytics_page.dart`:

```dart
class _BillsTab extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;

  const _BillsTab({required this.isDark, required this.theme});

  @override
  Widget build(BuildContext context) {
    final store = AppData.of(context);
    final unpaidTotal = store.unpaidBillTotal;
    final creditCardTotal = store.creditCardBills.fold<double>(
      0,
      (sum, b) => sum + b.amount,
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Section header
        Text(
          '帳單',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        // Summary card
        Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            ),
          ),
          child: Column(
            children: [
              _BillSummaryRow(
                label: '尚未繳款帳單',
                amount: unpaidTotal,
                isDark: isDark,
                theme: theme,
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const BillDetailPage(initialTab: 0),
                    ),
                  );
                },
              ),
              Divider(
                height: 1,
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
              _BillSummaryRow(
                label: '信用卡未出帳消費',
                amount: creditCardTotal,
                isDark: isDark,
                theme: theme,
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const BillDetailPage(initialTab: 1),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BillSummaryRow extends StatelessWidget {
  final String label;
  final double amount;
  final bool isDark;
  final ThemeData theme;
  final VoidCallback onTap;

  const _BillSummaryRow({
    required this.label,
    required this.amount,
    required this.isDark,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final formatted = amount
        .abs()
        .toStringAsFixed(0)
        .replaceAllMapped(
          RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
          (m) => '${m[1]},',
        );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: theme.textTheme.bodyMedium),
            Text(
              '\$ $formatted',
              style: GoogleFonts.firaCode(
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
```

Add import at the top of analytics_page.dart:

```dart
import 'bill_detail_page.dart';
```

- [ ] **Step 2: Verify build** (will fail until BillDetailPage exists — that's OK, proceed to Task 8)

- [ ] **Step 3: Commit**

```bash
git add app/lib/pages/analytics_page.dart
git commit -m "feat: redesign analytics bill tab with summary cards"
```

---

### Task 8: Flutter — Bill Detail Page

**Files:**
- Create: `app/lib/pages/bill_detail_page.dart`

- [ ] **Step 1: Create BillDetailPage**

Create `app/lib/pages/bill_detail_page.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/app_data.dart';
import '../theme/colors.dart';

class BillDetailPage extends StatefulWidget {
  final int initialTab;

  const BillDetailPage({super.key, this.initialTab = 0});

  @override
  State<BillDetailPage> createState() => _BillDetailPageState();
}

class _BillDetailPageState extends State<BillDetailPage> {
  late int _tabIndex;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final store = AppData.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('帳單'),
      ),
      body: Column(
        children: [
          // Tab bar
          Container(
            color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
            child: Row(
              children: [
                _TabButton(
                  label: '待繳帳單',
                  active: _tabIndex == 0,
                  onTap: () => setState(() => _tabIndex = 0),
                  isDark: isDark,
                ),
                _TabButton(
                  label: '繳費記錄',
                  active: _tabIndex == 1,
                  onTap: () => setState(() => _tabIndex = 1),
                  isDark: isDark,
                ),
              ],
            ),
          ),
          // Tab content
          Expanded(
            child: _tabIndex == 0
                ? _PendingBillsTab(store: store, isDark: isDark, theme: theme)
                : _PaymentHistoryTab(
                    store: store, isDark: isDark, theme: theme),
          ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  final bool isDark;

  const _TabButton({
    required this.label,
    required this.active,
    required this.onTap,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: active
                    ? const Color(0xFF00A19A)
                    : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: active
                  ? const Color(0xFF00A19A)
                  : (isDark
                      ? AppColors.darkTextMuted
                      : AppColors.lightTextMuted),
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              fontSize: 14,
            ),
          ),
        ),
      ),
    );
  }
}

// ---------- Tab 1: Pending Bills ----------

class _PendingBillsTab extends StatelessWidget {
  final AppDataStore store;
  final bool isDark;
  final ThemeData theme;

  const _PendingBillsTab({
    required this.store,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final unpaid = store.unpaidBills;
    final paid = store.paidBills;
    final unpaidTotal = store.unpaidBillTotal;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Pending header
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('待繳帳單',
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            Text(
              '總計  \$ ${_fmt(unpaidTotal)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (unpaid.isEmpty)
          _EmptyState(isDark: isDark, theme: theme)
        else
          ...unpaid.map((bill) => _BillItem(
                bill: bill,
                isDark: isDark,
                theme: theme,
                trailing: TextButton(
                  onPressed: () => store.markBillPaid(bill.id),
                  child: const Text('標記已繳', style: TextStyle(fontSize: 12)),
                ),
              )),
        const SizedBox(height: 24),
        // History section
        if (paid.isNotEmpty) ...[
          _HistorySection(bills: paid, isDark: isDark, theme: theme, store: store),
        ],
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  final bool isDark;
  final ThemeData theme;

  const _EmptyState({required this.isDark, required this.theme});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Column(
        children: [
          Text(
            '無待繳的帳單',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '目前尚無待繳費的帳單，如需查詢帳單，\n請至繳費記錄查看。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: isDark
                  ? AppColors.darkTextMuted
                  : AppColors.lightTextMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _HistorySection extends StatefulWidget {
  final List<AppBillSummary> bills;
  final bool isDark;
  final ThemeData theme;
  final AppDataStore store;

  const _HistorySection({
    required this.bills,
    required this.isDark,
    required this.theme,
    required this.store,
  });

  @override
  State<_HistorySection> createState() => _HistorySectionState();
}

class _HistorySectionState extends State<_HistorySection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        GestureDetector(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('歷史帳單',
                  style: widget.theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              Icon(
                _expanded ? Icons.expand_less : Icons.expand_more,
                color: widget.isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
              ),
            ],
          ),
        ),
        if (_expanded) ...[
          const SizedBox(height: 12),
          ...widget.bills.map((bill) => _BillItem(
                bill: bill,
                isDark: widget.isDark,
                theme: widget.theme,
              )),
        ],
      ],
    );
  }
}

class _BillItem extends StatelessWidget {
  final AppBillSummary bill;
  final bool isDark;
  final ThemeData theme;
  final Widget? trailing;

  const _BillItem({
    required this.bill,
    required this.isDark,
    required this.theme,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final formatted = _fmt(bill.amount);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.credit_card,
            size: 32,
            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bill.bankDisplayName,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                Text(
                  bill.dueDate,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isDark
                        ? AppColors.darkTextMuted
                        : AppColors.lightTextMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '\$ $formatted',
                style: GoogleFonts.firaCode(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
        ],
      ),
    );
  }
}

// ---------- Tab 2: Payment History ----------

class _PaymentHistoryTab extends StatelessWidget {
  final AppDataStore store;
  final bool isDark;
  final ThemeData theme;

  const _PaymentHistoryTab({
    required this.store,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final paid = store.paidBills;

    if (paid.isEmpty) {
      return Center(
        child: Text('尚無繳費記錄', style: theme.textTheme.bodySmall),
      );
    }

    // Group by month for chart
    final monthlyTotals = <String, double>{};
    for (final bill in paid) {
      final parts = bill.dueDate.split('/');
      if (parts.length >= 2) {
        final key = '${parts[0]}/${parts[1]}';
        monthlyTotals[key] = (monthlyTotals[key] ?? 0) + bill.amount;
      }
    }
    final sortedMonths = monthlyTotals.keys.toList()..sort();
    final recentMonths =
        sortedMonths.length > 8 ? sortedMonths.sublist(sortedMonths.length - 8) : sortedMonths;
    final maxAmount = recentMonths.isEmpty
        ? 1.0
        : recentMonths.map((m) => monthlyTotals[m]!).reduce((a, b) => a > b ? a : b);
    final avgAmount = recentMonths.isEmpty
        ? 0.0
        : recentMonths.map((m) => monthlyTotals[m]!).reduce((a, b) => a + b) /
            recentMonths.length;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Chart
        Text(
          '每月繳費金額統計',
          style: theme.textTheme.titleSmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          recentMonths.isNotEmpty
              ? '${recentMonths.first.replaceAll('/', '年')}月 至 ${recentMonths.last.replaceAll('/', '年')}月'
              : '',
          style: theme.textTheme.bodySmall?.copyWith(
            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 120,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: recentMonths.map((month) {
              final amount = monthlyTotals[month] ?? 0;
              final ratio = maxAmount > 0 ? amount / maxAmount : 0.0;
              final label = month.split('/').last;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Container(
                        height: 80 * ratio,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8A4A4),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text('${label}月',
                          style: const TextStyle(fontSize: 10)),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('平均金額', style: TextStyle(fontSize: 12)),
            Text(
              '\$ ${_fmt(avgAmount)}',
              style: GoogleFonts.firaCode(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        // Payment history list
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('繳費記錄',
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            Text(
              '繳費金額 / 繳費日',
              style: theme.textTheme.bodySmall?.copyWith(
                color: isDark
                    ? AppColors.darkTextMuted
                    : AppColors.lightTextMuted,
                fontSize: 11,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...paid.map((bill) => _BillItem(
              bill: bill,
              isDark: isDark,
              theme: theme,
            )),
      ],
    );
  }
}

String _fmt(double v) => v
    .abs()
    .toStringAsFixed(0)
    .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
```

- [ ] **Step 2: Verify build**

Run: `cd app && flutter analyze`

- [ ] **Step 3: Commit**

```bash
git add app/lib/pages/bill_detail_page.dart
git commit -m "feat: add bill detail page with pending and payment history tabs"
```

---

### Task 9: Flutter — Dashboard navigation to analytics bill tab

**Files:**
- Modify: `app/lib/main.dart`
- Modify: `app/lib/pages/analytics_page.dart`
- Modify: `app/lib/pages/dashboard_page.dart`

- [ ] **Step 1: Add initialTabIndex to AnalyticsPage**

In `app/lib/pages/analytics_page.dart`, change the constructor:

```dart
class AnalyticsPage extends StatefulWidget {
  final int initialTabIndex;

  const AnalyticsPage({super.key, this.initialTabIndex = 0});
```

In `_AnalyticsPageState`, change `_tabIndex` initialization:

```dart
class _AnalyticsPageState extends State<AnalyticsPage> {
  late int _tabIndex;
  int _selectedPeriod = 0;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTabIndex;
  }

  @override
  void didUpdateWidget(covariant AnalyticsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTabIndex != oldWidget.initialTabIndex) {
      setState(() => _tabIndex = widget.initialTabIndex);
    }
  }
```

- [ ] **Step 2: Add navigateToAnalytics to MainScreenState**

In `app/lib/main.dart`, add to `MainScreenState`:

```dart
  int _analyticsTabIndex = 0;

  void navigateToAnalytics({int tabIndex = 0}) {
    setState(() {
      _analyticsTabIndex = tabIndex;
      _currentIndex = 3;
    });
  }
```

Update the `AnalyticsPage` in the `IndexedStack`:

```dart
          AnalyticsPage(initialTabIndex: _analyticsTabIndex),
```

- [ ] **Step 3: Wire up dashboard "本期帳單" tap**

In `app/lib/pages/dashboard_page.dart`, find where `_BillsSummary` is used (around line 128-135) and wrap it with `GestureDetector`:

```dart
            GestureDetector(
              onTap: () {
                final state = context.findAncestorStateOfType<MainScreenState>();
                state?.navigateToAnalytics(tabIndex: 1);
              },
              child: _BillsSummary(
                billsByBank: billsByBank,
                totalAmount: totalAmount,
                isDark: isDark,
                theme: theme,
              ),
            ),
```

- [ ] **Step 4: Verify build**

Run: `cd app && flutter analyze`

- [ ] **Step 5: Commit**

```bash
git add app/lib/main.dart app/lib/pages/analytics_page.dart app/lib/pages/dashboard_page.dart
git commit -m "feat: wire dashboard bill card to analytics bill tab"
```

---

### Task 10: Remove debug dump + end-to-end verification

**Files:**
- Modify: `scraper/src/bank_scraper/scraper.py`

- [ ] **Step 1: Remove the always-on debug dump**

In `scraper/src/bank_scraper/scraper.py`, remove the lines added earlier that always dump credit card summary artifacts. Revert to only dumping on error:

```python
            # Fetch credit card summary
            credit_card_summary: CreditCardSummary | None = None
            try:
                cc_summary_data = await adapter.fetch_credit_card_summary(
                    page, debug=debug
                )
                if cc_summary_data:
                    credit_card_summary = CreditCardSummary(**cc_summary_data)
            except Exception as e:
                await _dump_debug_artifacts(
                    page, adapter.name, "credit_card_summary_error"
                )
                errors.append(f"Failed to fetch credit card summary: {e}")
```

- [ ] **Step 2: Commit**

```bash
git add scraper/src/bank_scraper/scraper.py
git commit -m "chore: remove always-on credit card summary debug dump"
```

- [ ] **Step 3: End-to-end verification**

1. Start backend: `cd backend && go run ./cmd/server`
2. Run Flutter: `cd app && flutter run`
3. Trigger sync for a bank
4. Verify bill_summaries table gets populated: `psql ... -c "SELECT * FROM bill_summaries;"`
5. Go to analytics → 帳單 tab → verify summary cards show
6. Tap a card → verify bill detail page opens
7. Mark a bill as paid → verify it moves to history
8. Tap dashboard "本期帳單" → verify navigates to analytics bill tab
