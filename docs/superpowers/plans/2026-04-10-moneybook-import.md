# Moneybook ZIP Import Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Import all 5 Moneybook CSV types (accounts, transactions, bills, invoices, invoice items) from a password-protected ZIP into the backend, with new UI for invoices and bill summaries.

**Architecture:** Flutter parses the ZIP and CSVs client-side, then calls backend APIs to persist data. Transaction data flows through the existing sync-run pipeline (bank_connection → sync_run → CompleteSyncRun). Bill summaries and invoices use new dedicated import endpoints. Each bank gets its own `import_*` bank_connection.

**Tech Stack:** Flutter (archive, file_picker, http), Go backend (net/http, database/sql, pgx), PostgreSQL

**Spec:** `docs/superpowers/specs/2026-04-10-moneybook-import-design.md`

---

### Task 1: Backend — New DB tables (bill_summaries, invoices, invoice_items)

**Files:**
- Modify: `backend/db/schema.sql` (append new tables)

- [ ] **Step 1: Add bill_summaries table to schema.sql**

Append to `backend/db/schema.sql`:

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

- [ ] **Step 2: Add invoices table to schema.sql**

Append to `backend/db/schema.sql`:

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

- [ ] **Step 3: Add invoice_items table to schema.sql**

Append to `backend/db/schema.sql`:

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

- [ ] **Step 4: Verify migration runs**

Run: `cd backend && go run ./cmd/server`
Expected: Server starts without migration errors. Check logs for "run schema migration" success.

- [ ] **Step 5: Commit**

```bash
git add backend/db/schema.sql
git commit -m "feat: add bill_summaries, invoices, invoice_items tables"
```

---

### Task 2: Backend — Store methods for bill summaries

**Files:**
- Modify: `backend/internal/store/store.go` (add types + store methods)

- [ ] **Step 1: Add BillSummary type and import method**

Add to `backend/internal/store/store.go` after the existing type definitions (around line 237):

```go
type BillSummary struct {
	ID               string  `json:"id"`
	BankConnectionID string  `json:"bank_connection_id"`
	BillType         string  `json:"bill_type"`
	Amount           float64 `json:"amount"`
	MinPayment       float64 `json:"min_payment"`
	DueDate          string  `json:"due_date"`
	BankDisplayName  string  `json:"bank_display_name,omitempty"`
}

type ImportBillSummaryItem struct {
	BankConnectionID string  `json:"bank_connection_id"`
	BillType         string  `json:"bill_type"`
	Amount           float64 `json:"amount"`
	MinPayment       float64 `json:"min_payment"`
	DueDate          string  `json:"due_date"`
}
```

- [ ] **Step 2: Add ImportBillSummaries store method**

```go
func (s *Store) ImportBillSummaries(ctx context.Context, userEmail string, items []ImportBillSummaryItem) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("begin tx: %w", err)
	}
	defer func() {
		if err != nil {
			_ = tx.Rollback()
		}
	}()

	for _, item := range items {
		dueDate, parseErr := time.Parse("2006-01-02", item.DueDate)
		if parseErr != nil {
			return fmt.Errorf("parse due_date %q: %w", item.DueDate, parseErr)
		}
		if _, err = tx.ExecContext(ctx, `
			INSERT INTO bill_summaries (user_id, bank_connection_id, bill_type, amount, min_payment, due_date)
			VALUES ($1, $2::uuid, $3, $4, $5, $6)
			ON CONFLICT (bank_connection_id, bill_type, due_date) DO UPDATE SET
				amount = EXCLUDED.amount,
				min_payment = EXCLUDED.min_payment
		`, userID, item.BankConnectionID, item.BillType, item.Amount, item.MinPayment, dueDate); err != nil {
			return fmt.Errorf("upsert bill summary: %w", err)
		}
	}

	err = tx.Commit()
	return err
}
```

- [ ] **Step 3: Add ListBillSummaries store method**

```go
func (s *Store) ListBillSummaries(ctx context.Context, userEmail string, bankConnectionID string) ([]BillSummary, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return nil, err
	}

	query := `
		SELECT bs.id::text, bs.bank_connection_id::text, bs.bill_type, bs.amount, bs.min_payment,
		       bs.due_date::text, bc.display_name
		FROM bill_summaries bs
		JOIN bank_connections bc ON bc.id = bs.bank_connection_id
		WHERE bs.user_id = $1
	`
	args := []any{userID}
	if bankConnectionID != "" {
		query += " AND bs.bank_connection_id = $2::uuid"
		args = append(args, bankConnectionID)
	}
	query += " ORDER BY bs.due_date DESC"

	rows, err := s.db.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, fmt.Errorf("list bill summaries: %w", err)
	}
	defer rows.Close()

	var items []BillSummary
	for rows.Next() {
		var item BillSummary
		var dueDate time.Time
		if err := rows.Scan(&item.ID, &item.BankConnectionID, &item.BillType, &item.Amount, &item.MinPayment, &dueDate, &item.BankDisplayName); err != nil {
			return nil, fmt.Errorf("scan bill summary: %w", err)
		}
		item.DueDate = dueDate.Format("2006/01/02")
		items = append(items, item)
	}
	return items, rows.Err()
}
```

- [ ] **Step 4: Commit**

```bash
git add backend/internal/store/store.go
git commit -m "feat: add bill summary store methods (import + list)"
```

---

### Task 3: Backend — Store methods for invoices

**Files:**
- Modify: `backend/internal/store/store.go`

- [ ] **Step 1: Add Invoice types**

```go
type Invoice struct {
	ID            string  `json:"id"`
	CarrierNumber string  `json:"carrier_number"`
	CarrierName   string  `json:"carrier_name"`
	PurchaseTime  string  `json:"purchase_time"`
	MerchantName  string  `json:"merchant_name"`
	Amount        float64 `json:"amount"`
}

type InvoiceItem struct {
	ID         string  `json:"id"`
	InvoiceID  string  `json:"invoice_id"`
	ItemName   string  `json:"item_name"`
	Quantity   float64 `json:"quantity"`
	UnitPrice  float64 `json:"unit_price"`
	TotalPrice float64 `json:"total_price"`
}

type ImportInvoiceItem struct {
	CarrierNumber string               `json:"carrier_number"`
	CarrierName   string               `json:"carrier_name"`
	PurchaseTime  string               `json:"purchase_time"`
	MerchantName  string               `json:"merchant_name"`
	Amount        float64              `json:"amount"`
	Items         []ImportInvoiceLineItem `json:"items"`
}

type ImportInvoiceLineItem struct {
	ItemName   string  `json:"item_name"`
	Quantity   float64 `json:"quantity"`
	UnitPrice  float64 `json:"unit_price"`
	TotalPrice float64 `json:"total_price"`
}
```

- [ ] **Step 2: Add ImportInvoices store method**

```go
func (s *Store) ImportInvoices(ctx context.Context, userEmail string, items []ImportInvoiceItem) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("begin tx: %w", err)
	}
	defer func() {
		if err != nil {
			_ = tx.Rollback()
		}
	}()

	for _, inv := range items {
		purchaseTime, parseErr := time.Parse("2006-01-02T15:04:05", inv.PurchaseTime)
		if parseErr != nil {
			purchaseTime, parseErr = time.Parse("2006-01-02 15:04:05", inv.PurchaseTime)
			if parseErr != nil {
				return fmt.Errorf("parse purchase_time %q: %w", inv.PurchaseTime, parseErr)
			}
		}

		var invoiceID string
		if err = tx.QueryRowContext(ctx, `
			INSERT INTO invoices (user_id, carrier_number, carrier_name, purchase_time, merchant_name, amount)
			VALUES ($1, $2, $3, $4, $5, $6)
			ON CONFLICT (user_id, carrier_number, purchase_time, merchant_name) DO UPDATE SET
				amount = EXCLUDED.amount
			RETURNING id::text
		`, userID, inv.CarrierNumber, inv.CarrierName, purchaseTime, inv.MerchantName, inv.Amount).Scan(&invoiceID); err != nil {
			return fmt.Errorf("upsert invoice: %w", err)
		}

		// Delete existing items and re-insert
		if _, err = tx.ExecContext(ctx, `DELETE FROM invoice_items WHERE invoice_id = $1::uuid`, invoiceID); err != nil {
			return fmt.Errorf("delete old invoice items: %w", err)
		}

		for _, lineItem := range inv.Items {
			if _, err = tx.ExecContext(ctx, `
				INSERT INTO invoice_items (invoice_id, item_name, quantity, unit_price, total_price)
				VALUES ($1::uuid, $2, $3, $4, $5)
			`, invoiceID, lineItem.ItemName, lineItem.Quantity, lineItem.UnitPrice, lineItem.TotalPrice); err != nil {
				return fmt.Errorf("insert invoice item: %w", err)
			}
		}
	}

	err = tx.Commit()
	return err
}
```

- [ ] **Step 3: Add ListInvoices store method**

```go
func (s *Store) ListInvoices(ctx context.Context, userEmail string, from, to *time.Time) ([]Invoice, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return nil, err
	}

	query := "SELECT id::text, carrier_number, carrier_name, purchase_time, merchant_name, amount FROM invoices WHERE user_id = $1"
	args := []any{userID}
	argIdx := 2

	if from != nil {
		query += fmt.Sprintf(" AND purchase_time >= $%d", argIdx)
		args = append(args, *from)
		argIdx++
	}
	if to != nil {
		query += fmt.Sprintf(" AND purchase_time < $%d", argIdx)
		args = append(args, *to)
		argIdx++
	}
	query += " ORDER BY purchase_time DESC"

	rows, err := s.db.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, fmt.Errorf("list invoices: %w", err)
	}
	defer rows.Close()

	var items []Invoice
	for rows.Next() {
		var item Invoice
		var purchaseTime time.Time
		if err := rows.Scan(&item.ID, &item.CarrierNumber, &item.CarrierName, &purchaseTime, &item.MerchantName, &item.Amount); err != nil {
			return nil, fmt.Errorf("scan invoice: %w", err)
		}
		item.PurchaseTime = purchaseTime.Format("2006/01/02 15:04")
		items = append(items, item)
	}
	return items, rows.Err()
}
```

- [ ] **Step 4: Add ListInvoiceItems store method**

```go
func (s *Store) ListInvoiceItems(ctx context.Context, userEmail, invoiceID string) ([]InvoiceItem, error) {
	_, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return nil, err
	}

	rows, err := s.db.QueryContext(ctx, `
		SELECT ii.id::text, ii.invoice_id::text, ii.item_name, ii.quantity, ii.unit_price, ii.total_price
		FROM invoice_items ii
		JOIN invoices i ON i.id = ii.invoice_id
		WHERE ii.invoice_id = $1::uuid
		ORDER BY ii.id
	`, invoiceID)
	if err != nil {
		return nil, fmt.Errorf("list invoice items: %w", err)
	}
	defer rows.Close()

	var items []InvoiceItem
	for rows.Next() {
		var item InvoiceItem
		if err := rows.Scan(&item.ID, &item.InvoiceID, &item.ItemName, &item.Quantity, &item.UnitPrice, &item.TotalPrice); err != nil {
			return nil, fmt.Errorf("scan invoice item: %w", err)
		}
		items = append(items, item)
	}
	return items, rows.Err()
}
```

- [ ] **Step 5: Commit**

```bash
git add backend/internal/store/store.go
git commit -m "feat: add invoice store methods (import + list + items)"
```

---

### Task 4: Backend — API handlers for bill summaries and invoices

**Files:**
- Modify: `backend/internal/api/server.go` (add request types, handlers, routes)

- [ ] **Step 1: Add request types**

Add after the existing request types (around line 55 in server.go):

```go
type importBillSummariesRequest struct {
	Items []store.ImportBillSummaryItem `json:"items"`
}

type importInvoicesRequest struct {
	Items []store.ImportInvoiceItem `json:"items"`
}
```

- [ ] **Step 2: Add bill summary handlers**

```go
func (s *Server) handleImportBillSummaries(w http.ResponseWriter, r *http.Request) {
	var req importBillSummariesRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()

	if err := s.store.ImportBillSummaries(ctx, s.userEmail(r), req.Items); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"imported": len(req.Items)})
}

func (s *Server) handleListBillSummaries(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	bankConnectionID := strings.TrimSpace(r.URL.Query().Get("bank_connection_id"))
	items, err := s.store.ListBillSummaries(ctx, s.userEmail(r), bankConnectionID)
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}
```

- [ ] **Step 3: Add invoice handlers**

```go
func (s *Server) handleImportInvoices(w http.ResponseWriter, r *http.Request) {
	var req importInvoicesRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()

	if err := s.store.ImportInvoices(ctx, s.userEmail(r), req.Items); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"imported": len(req.Items)})
}

func (s *Server) handleListInvoices(w http.ResponseWriter, r *http.Request) {
	from, err := parseDateQuery(r, "from")
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_from"})
		return
	}
	to, err := parseDateQuery(r, "to")
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_to"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	items, err := s.store.ListInvoices(ctx, s.userEmail(r), from, to)
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) handleListInvoiceItems(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	items, err := s.store.ListInvoiceItems(ctx, s.userEmail(r), r.PathValue("id"))
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}
```

- [ ] **Step 4: Register routes**

Add to the `NewServer` function in `server.go`, after the existing `mux.HandleFunc` lines (around line 81, before `return withCORS(mux)`):

```go
	mux.HandleFunc("POST /bill-summaries/import", server.handleImportBillSummaries)
	mux.HandleFunc("GET /bill-summaries", server.handleListBillSummaries)
	mux.HandleFunc("POST /invoices/import", server.handleImportInvoices)
	mux.HandleFunc("GET /invoices", server.handleListInvoices)
	mux.HandleFunc("GET /invoices/{id}/items", server.handleListInvoiceItems)
```

- [ ] **Step 5: Verify backend compiles**

Run: `cd backend && go build ./...`
Expected: No errors.

- [ ] **Step 6: Commit**

```bash
git add backend/internal/api/server.go
git commit -m "feat: add API handlers for bill summaries and invoices"
```

---

### Task 5: Flutter — New models (AppBillSummary, AppInvoice, AppInvoiceItem)

**Files:**
- Modify: `app/lib/data/app_models.dart`

- [ ] **Step 1: Add AppBillSummary model**

Add to end of `app/lib/data/app_models.dart` (before the closing of the file):

```dart
class AppBillSummary {
  final String id;
  final String bankConnectionId;
  final String billType;
  final double amount;
  final double minPayment;
  final String dueDate;
  final String bankDisplayName;

  const AppBillSummary({
    required this.id,
    required this.bankConnectionId,
    required this.billType,
    required this.amount,
    required this.minPayment,
    required this.dueDate,
    required this.bankDisplayName,
  });
}
```

- [ ] **Step 2: Add AppInvoice model**

```dart
class AppInvoice {
  final String id;
  final String carrierNumber;
  final String carrierName;
  final String purchaseTime;
  final String merchantName;
  final double amount;

  const AppInvoice({
    required this.id,
    required this.carrierNumber,
    required this.carrierName,
    required this.purchaseTime,
    required this.merchantName,
    required this.amount,
  });
}
```

- [ ] **Step 3: Add AppInvoiceItem model**

```dart
class AppInvoiceItem {
  final String id;
  final String invoiceId;
  final String itemName;
  final double quantity;
  final double unitPrice;
  final double totalPrice;

  const AppInvoiceItem({
    required this.id,
    required this.invoiceId,
    required this.itemName,
    required this.quantity,
    required this.unitPrice,
    required this.totalPrice,
  });
}
```

- [ ] **Step 4: Commit**

```bash
git add app/lib/data/app_models.dart
git commit -m "feat: add AppBillSummary, AppInvoice, AppInvoiceItem models"
```

---

### Task 6: Flutter — Backend API client methods

**Files:**
- Modify: `app/lib/services/backend_api.dart`

- [ ] **Step 1: Add bill summary API methods**

Add to `BackendApiClient` class:

```dart
  Future<Map<String, dynamic>> importBillSummaries({
    required List<Map<String, dynamic>> items,
  }) async {
    return _postJson('/bill-summaries/import', body: {'items': items});
  }

  Future<List<Map<String, dynamic>>> fetchBillSummaries({
    String? bankConnectionId,
  }) async {
    final response = await _getJson(
      '/bill-summaries',
      queryParameters: {
        if (bankConnectionId != null && bankConnectionId.isNotEmpty)
          'bank_connection_id': bankConnectionId,
      },
    );
    return _readMapList(response['items']);
  }
```

- [ ] **Step 2: Add invoice API methods**

```dart
  Future<Map<String, dynamic>> importInvoices({
    required List<Map<String, dynamic>> items,
  }) async {
    return _postJson('/invoices/import', body: {'items': items});
  }

  Future<List<Map<String, dynamic>>> fetchInvoices({
    DateTime? from,
    DateTime? to,
  }) async {
    final response = await _getJson(
      '/invoices',
      queryParameters: {
        if (from != null) 'from': _dateOnly(from),
        if (to != null) 'to': _dateOnly(to),
      },
    );
    return _readMapList(response['items']);
  }

  Future<List<Map<String, dynamic>>> fetchInvoiceItems(String invoiceId) async {
    final response = await _getJson('/invoices/$invoiceId/items');
    return _readMapList(response['items']);
  }
```

- [ ] **Step 3: Add submitSyncResult API method** (needed for import flow)

```dart
  Future<Map<String, dynamic>> submitSyncResult({
    required String syncRunId,
    required Map<String, dynamic> result,
  }) async {
    return _postJson('/sync-runs/$syncRunId/result', body: result);
  }
```

- [ ] **Step 4: Commit**

```bash
git add app/lib/services/backend_api.dart
git commit -m "feat: add API client methods for bills, invoices, and sync result"
```

---

### Task 7: Flutter — Repository methods

**Files:**
- Modify: `app/lib/data/app_repository.dart`

- [ ] **Step 1: Add abstract methods to AppRepository**

Add to the `AppRepository` abstract class:

```dart
  Future<void> importBillSummaries(List<Map<String, dynamic>> items);
  Future<List<AppBillSummary>> loadBillSummaries({String? bankConnectionId});
  Future<void> importInvoices(List<Map<String, dynamic>> items);
  Future<List<AppInvoice>> loadInvoices({DateTime? from, DateTime? to});
  Future<List<AppInvoiceItem>> loadInvoiceItems(String invoiceId);
  Future<void> submitSyncResult({required String syncRunId, required Map<String, dynamic> result});
```

- [ ] **Step 2: Implement in BackendAppRepository**

Add to `BackendAppRepository`:

```dart
  @override
  Future<void> importBillSummaries(List<Map<String, dynamic>> items) async {
    await apiClient.importBillSummaries(items: items);
  }

  @override
  Future<List<AppBillSummary>> loadBillSummaries({String? bankConnectionId}) async {
    final raw = await apiClient.fetchBillSummaries(bankConnectionId: bankConnectionId);
    return raw.map((json) => AppBillSummary(
      id: json['id']?.toString() ?? '',
      bankConnectionId: json['bank_connection_id']?.toString() ?? '',
      billType: json['bill_type']?.toString() ?? '',
      amount: _readDouble(json['amount']),
      minPayment: _readDouble(json['min_payment']),
      dueDate: json['due_date']?.toString() ?? '',
      bankDisplayName: json['bank_display_name']?.toString() ?? '',
    )).toList();
  }

  @override
  Future<void> importInvoices(List<Map<String, dynamic>> items) async {
    await apiClient.importInvoices(items: items);
  }

  @override
  Future<List<AppInvoice>> loadInvoices({DateTime? from, DateTime? to}) async {
    final raw = await apiClient.fetchInvoices(from: from, to: to);
    return raw.map((json) => AppInvoice(
      id: json['id']?.toString() ?? '',
      carrierNumber: json['carrier_number']?.toString() ?? '',
      carrierName: json['carrier_name']?.toString() ?? '',
      purchaseTime: json['purchase_time']?.toString() ?? '',
      merchantName: json['merchant_name']?.toString() ?? '',
      amount: _readDouble(json['amount']),
    )).toList();
  }

  @override
  Future<List<AppInvoiceItem>> loadInvoiceItems(String invoiceId) async {
    final raw = await apiClient.fetchInvoiceItems(invoiceId);
    return raw.map((json) => AppInvoiceItem(
      id: json['id']?.toString() ?? '',
      invoiceId: json['invoice_id']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? '',
      quantity: _readDouble(json['quantity']),
      unitPrice: _readDouble(json['unit_price']),
      totalPrice: _readDouble(json['total_price']),
    )).toList();
  }

  @override
  Future<void> submitSyncResult({required String syncRunId, required Map<String, dynamic> result}) async {
    await apiClient.submitSyncResult(syncRunId: syncRunId, result: result);
  }
```

- [ ] **Step 3: Verify flutter analyze passes**

Run: `cd app && flutter analyze lib/data/app_repository.dart lib/data/app_models.dart`
Expected: No errors.

- [ ] **Step 4: Commit**

```bash
git add app/lib/data/app_repository.dart
git commit -m "feat: add repository methods for bills, invoices, and sync result"
```

---

### Task 8: Flutter — Rewrite moneybook_import.dart

**Files:**
- Rewrite: `app/lib/services/moneybook_import.dart`

This is the core import logic. It replaces the existing local-only import with a backend-persisted flow.

- [ ] **Step 1: Rewrite moneybook_import.dart with CSV parsing and category mapping**

Replace entire contents of `app/lib/services/moneybook_import.dart`:

```dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../data/app_data.dart';
import '../data/app_models.dart';

class MoneybookImportResult {
  final int accountCount;
  final int transactionCount;
  final int billSummaryCount;
  final int invoiceCount;
  final List<String> errors;

  MoneybookImportResult({
    required this.accountCount,
    required this.transactionCount,
    required this.billSummaryCount,
    required this.invoiceCount,
    this.errors = const [],
  });
}

/// Mapping from Moneybook category names to picabobook category names.
const moneybookCategoryMapping = <String, String>{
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

const _skipCategories = {'尚未分類'};

Future<MoneybookImportResult> importMoneybookZip({
  required String zipPath,
  required String password,
  required AppDataStore store,
  required void Function(String message) onProgress,
}) async {
  final repo = store.repository;
  if (repo == null) {
    return MoneybookImportResult(
      accountCount: 0, transactionCount: 0, billSummaryCount: 0, invoiceCount: 0,
      errors: ['Repository not available'],
    );
  }

  final errors = <String>[];

  // --- Decompress ZIP ---
  onProgress('解壓縮中...');
  final zipBytes = await _readFileBytes(zipPath);
  Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(zipBytes, password: password);
  } catch (e) {
    return MoneybookImportResult(
      accountCount: 0, transactionCount: 0, billSummaryCount: 0, invoiceCount: 0,
      errors: ['密碼錯誤或檔案損毀：$e'],
    );
  }

  // --- Find CSVs ---
  Uint8List? accountsCsv, detailsCsv, billsCsv, invoicesCsv, invoiceItemsCsv;
  for (final file in archive) {
    if (!file.isFile || !file.name.endsWith('.csv')) continue;
    final name = file.name;
    if (name.contains('帳戶')) {
      accountsCsv = file.content;
    } else if (name.contains('明細')) {
      detailsCsv = file.content;
    } else if (name.contains('帳單')) {
      billsCsv = file.content;
    } else if (name.contains('發票品項')) {
      invoiceItemsCsv = file.content;
    } else if (name.contains('發票')) {
      invoicesCsv = file.content;
    }
  }

  if (detailsCsv == null) {
    return MoneybookImportResult(
      accountCount: 0, transactionCount: 0, billSummaryCount: 0, invoiceCount: 0,
      errors: ['找不到明細 CSV'],
    );
  }

  // --- Parse accounts CSV, group by bank ---
  onProgress('解析帳戶資料...');
  final bankAccounts = _parseAccountsCsv(accountsCsv);

  // --- Prepare categories ---
  onProgress('處理分類中...');
  final existingCategories = await repo.loadCategories();
  final categoryNameToId = <String, String>{};
  for (final cat in existingCategories) {
    categoryNameToId['${cat.name}_${cat.direction}'] = cat.id;
  }

  // Scan all unique Moneybook categories from details
  final detailLines = _decodeCsvLines(detailsCsv);
  final moneybookCategories = <String>{};
  for (int i = 1; i < detailLines.length; i++) {
    final cols = _parseCsvLine(detailLines[i]);
    if (cols.length >= 8) {
      final cat = cols[4].trim();
      if (cat.isNotEmpty && !_skipCategories.contains(cat)) {
        moneybookCategories.add(cat);
      }
    }
  }

  // Create missing categories
  for (final mbCat in moneybookCategories) {
    final mapped = moneybookCategoryMapping[mbCat] ?? mbCat;
    // Check both directions
    final hasExpense = categoryNameToId.containsKey('${mapped}_expense');
    final hasIncome = categoryNameToId.containsKey('${mapped}_income');
    if (!hasExpense && !hasIncome) {
      // Determine direction from most common usage in the data
      final direction = _guessCategoryDirection(mbCat, detailLines);
      try {
        final newCat = await repo.createCategory(
          name: mapped,
          icon: 'label',
          color: 'FF9E9E9E',
          direction: direction,
        );
        categoryNameToId['${newCat.name}_${newCat.direction}'] = newCat.id;
      } catch (e) {
        errors.add('建立分類「$mapped」失敗：$e');
      }
    }
  }

  // --- Create bank connections + submit sync results ---
  int accountCount = 0;
  int transactionCount = 0;
  final bankConnectionMap = <String, String>{}; // bankName -> bankConnectionId

  final bankNames = bankAccounts.keys.toList()..sort();
  for (int i = 0; i < bankNames.length; i++) {
    final bankName = bankNames[i];
    onProgress('匯入帳戶 (${i + 1}/${bankNames.length}) $bankName...');

    try {
      // Create bank connection
      final bankCode = 'import_${_bankCodeFromName(bankName)}';
      final connection = await repo.createBankConnection(
        bankCode: bankCode,
        displayName: '$bankName（匯入）',
        credentials: {'source': 'moneybook_import'},
      );
      bankConnectionMap[bankName] = connection.id;
      accountCount++;

      // Create sync run
      final syncRun = await repo.startSync(connection.id);

      // Collect transactions for this bank
      final transactions = <Map<String, dynamic>>[];
      final creditCardBills = <Map<String, dynamic>>[];
      final loans = <Map<String, dynamic>>[];

      // Get account info for this bank
      final accounts = bankAccounts[bankName] ?? [];
      final creditCardAccountNames = accounts
          .where((a) => a['accountName'].toString().contains('信用卡'))
          .map((a) => a['accountName'].toString())
          .toSet();
      final loanAccountNames = accounts
          .where((a) =>
              a['accountName'].toString().contains('貸款') ||
              a['accountName'].toString().contains('放款'))
          .toList();

      // Add loans from account balances
      for (final loanAccount in loanAccountNames) {
        final balance = double.tryParse(loanAccount['balance'].toString()) ?? 0;
        if (balance < 0) {
          loans.add({
            'description': loanAccount['accountName'],
            'amount': balance.abs(),
            'interest_rate': 0,
            'maturity_date': '',
            'currency': 'TWD',
            'raw_text': '${loanAccount['accountName']} (Moneybook import)',
          });
        }
      }

      // Parse details for this bank
      for (int j = 1; j < detailLines.length; j++) {
        final cols = _parseCsvLine(detailLines[j]);
        if (cols.length < 10) continue;
        final detailBank = cols[2].trim();
        if (detailBank != bankName) continue;
        final accountName = cols[3].trim();
        final currency = cols[6].trim();
        if (currency != 'TWD') continue;
        final amount = double.tryParse(cols[7].trim()) ?? 0;
        if (amount == 0) continue;
        final txnDate = cols[8].trim();
        final postingDate = cols[9].trim();
        final description = cols[5].trim().isNotEmpty ? cols[5].trim() : cols[4].trim();
        final rawText = '$description (Moneybook import)';
        final key = 'mb_${txnDate}_${amount}_${_shortHash(description)}';

        if (creditCardAccountNames.contains(accountName)) {
          creditCardBills.add({
            'transaction_date': txnDate.replaceAll('/', '-'),
            'posting_date': (postingDate.isNotEmpty ? postingDate : txnDate).replaceAll('/', '-'),
            'description': description,
            'amount': amount.abs(),
            'currency': 'TWD',
            'card_last_four': '',
            'raw_text': rawText,
          });
        } else {
          transactions.add({
            'date': txnDate.replaceAll('/', '-'),
            'description': description,
            'amount': amount,
            'balance': 0,
            'currency': 'TWD',
            'raw_text': rawText,
          });
        }
        transactionCount++;
      }

      onProgress('匯入交易 ($transactionCount)... $bankName');

      // Submit sync result
      await repo.submitSyncResult(
        syncRunId: syncRun.id,
        result: {
          'bank': bankName,
          'scraped_at': DateTime.now().toIso8601String(),
          'transactions': transactions,
          'credit_card_bills': creditCardBills,
          'loans': loans,
          'errors': <String>[],
        },
      );
    } catch (e) {
      errors.add('匯入 $bankName 失敗：$e');
    }
  }

  // --- Import bill summaries ---
  int billSummaryCount = 0;
  if (billsCsv != null) {
    onProgress('匯入帳單摘要...');
    try {
      final billItems = _parseBillSummaryCsv(billsCsv, bankConnectionMap);
      if (billItems.isNotEmpty) {
        await repo.importBillSummaries(billItems);
        billSummaryCount = billItems.length;
      }
    } catch (e) {
      errors.add('匯入帳單失敗：$e');
    }
  }

  // --- Import invoices ---
  int invoiceCount = 0;
  if (invoicesCsv != null) {
    onProgress('匯入發票...');
    try {
      final invoiceItems = _parseInvoicesCsv(invoicesCsv, invoiceItemsCsv);
      // Batch 500
      for (int i = 0; i < invoiceItems.length; i += 500) {
        final batch = invoiceItems.sublist(
          i,
          i + 500 > invoiceItems.length ? invoiceItems.length : i + 500,
        );
        onProgress('匯入發票 (${i + batch.length}/${invoiceItems.length})...');
        await repo.importInvoices(batch);
      }
      invoiceCount = invoiceItems.length;
    } catch (e) {
      errors.add('匯入發票失敗：$e');
    }
  }

  // --- Refresh ---
  onProgress('同步本機資料...');
  await store.refreshFromRepository();

  return MoneybookImportResult(
    accountCount: accountCount,
    transactionCount: transactionCount,
    billSummaryCount: billSummaryCount,
    invoiceCount: invoiceCount,
    errors: errors,
  );
}

// ---------- CSV Parsing Helpers ----------

/// Parse accounts CSV and group by bank name.
/// Returns Map<bankName, List<{accountName, balance, currency, disabled}>>
Map<String, List<Map<String, dynamic>>> _parseAccountsCsv(Uint8List? csv) {
  if (csv == null) return {};
  final lines = _decodeCsvLines(csv);
  final result = <String, List<Map<String, dynamic>>>{};

  for (int i = 1; i < lines.length; i++) {
    final cols = _parseCsvLine(lines[i]);
    if (cols.length < 5) continue;
    final bankName = cols[2].trim();
    final accountName = cols[3].trim();
    final currency = cols[4].trim();
    final balance = cols.length >= 7 ? cols[6].trim() : '0';
    final disabled = cols.length >= 9 && cols[8].trim().isNotEmpty;

    if (currency != 'TWD') continue;
    if (disabled) continue;

    result.putIfAbsent(bankName, () => []).add({
      'accountName': accountName,
      'balance': balance,
      'currency': currency,
    });
  }

  return result;
}

/// Parse bill summary CSV.
List<Map<String, dynamic>> _parseBillSummaryCsv(
  Uint8List csv,
  Map<String, String> bankConnectionMap,
) {
  final lines = _decodeCsvLines(csv);
  final items = <Map<String, dynamic>>[];

  for (int i = 1; i < lines.length; i++) {
    final cols = _parseCsvLine(lines[i]);
    if (cols.length < 5) continue;

    var bankName = cols[0].trim();
    // Normalize: "聯邦銀行-信用卡" → "聯邦銀行"
    if (bankName.contains('-')) {
      bankName = bankName.split('-').first;
    }
    final billType = cols[1].trim();
    final amount = double.tryParse(cols[2].trim()) ?? 0;
    final minPayment = double.tryParse(cols[3].trim()) ?? 0;
    final dueDate = cols[4].trim().replaceAll('/', '-');

    final connectionId = bankConnectionMap[bankName];
    if (connectionId == null) continue;

    items.add({
      'bank_connection_id': connectionId,
      'bill_type': billType == '電信費' ? 'telecom' : 'credit_card',
      'amount': amount,
      'min_payment': minPayment,
      'due_date': dueDate,
    });
  }

  return items;
}

/// Parse invoices CSV and match with invoice items CSV.
List<Map<String, dynamic>> _parseInvoicesCsv(
  Uint8List invoicesCsv,
  Uint8List? itemsCsv,
) {
  // Parse invoice items into a map keyed by (carrier, time, merchant)
  final itemsMap = <String, List<Map<String, dynamic>>>{};
  if (itemsCsv != null) {
    final itemLines = _decodeCsvLines(itemsCsv);
    for (int i = 1; i < itemLines.length; i++) {
      final cols = _parseCsvLine(itemLines[i]);
      if (cols.length < 8) continue;
      final key = '${cols[0].trim()}|${cols[2].trim()}|${cols[3].trim()}';
      itemsMap.putIfAbsent(key, () => []).add({
        'item_name': cols[4].trim(),
        'quantity': double.tryParse(cols[5].trim()) ?? 0,
        'unit_price': double.tryParse(cols[6].trim()) ?? 0,
        'total_price': double.tryParse(cols[7].trim()) ?? 0,
      });
    }
  }

  final invoiceLines = _decodeCsvLines(invoicesCsv);
  final result = <Map<String, dynamic>>[];

  for (int i = 1; i < invoiceLines.length; i++) {
    final cols = _parseCsvLine(invoiceLines[i]);
    if (cols.length < 5) continue;

    final carrier = cols[0].trim();
    final carrierName = cols[1].trim();
    final purchaseTime = cols[2].trim().replaceAll('/', '-');
    final merchant = cols[3].trim();
    final amount = double.tryParse(cols[4].trim()) ?? 0;

    final key = '$carrier|${cols[2].trim()}|$merchant';
    final lineItems = itemsMap[key] ?? [];

    result.add({
      'carrier_number': carrier,
      'carrier_name': carrierName,
      'purchase_time': purchaseTime.contains('T') ? purchaseTime : purchaseTime.replaceFirst(' ', 'T'),
      'merchant_name': merchant,
      'amount': amount,
      'items': lineItems,
    });
  }

  return result;
}

String _guessCategoryDirection(String category, List<String> detailLines) {
  int positive = 0;
  int negative = 0;
  for (int i = 1; i < detailLines.length; i++) {
    final cols = _parseCsvLine(detailLines[i]);
    if (cols.length >= 8 && cols[4].trim() == category) {
      final amount = double.tryParse(cols[7].trim()) ?? 0;
      if (amount > 0) positive++;
      if (amount < 0) negative++;
    }
  }
  return positive > negative ? 'income' : 'expense';
}

String _bankCodeFromName(String bankName) {
  const nameToCode = {
    '台新銀行': 'taishin',
    '聯邦銀行': 'union_bank',
    '玉山銀行': 'esun',
    '國泰世華': 'cathay',
    '星展銀行': 'dbs',
    '永豐銀行': 'sinopac',
    '兆豐銀行': 'mega',
    '元大銀行': 'yuanta',
    '連線銀行': 'line_bank',
    '將來銀行': 'next_bank',
    '王道銀行': 'obank',
    '第一銀行': 'first_bank',
    '悠遊卡': 'easycard',
    '愛金卡': 'icash',
    '手動新增': 'manual',
    '手動台股證券': 'manual_stock',
    '遠傳電信': 'fetnet',
  };
  return nameToCode[bankName] ?? bankName.toLowerCase().replaceAll(' ', '_');
}

String _shortHash(String input) {
  return md5.convert(utf8.encode(input)).toString().substring(0, 8);
}

Future<Uint8List> _readFileBytes(String path) async {
  final file = await _importIo();
  return file.readAsBytes(path);
}

// Avoid direct dart:io import for testability.
// In practice, we just use dart:io.
_FileReader _importIo() => _FileReader();

class _FileReader {
  Future<Uint8List> readAsBytes(String path) async {
    // ignore: avoid_slow_async_io
    final file = _ioFile(path);
    return file.readAsBytes();
  }

  dynamic _ioFile(String path) {
    // Use dart:io File
    return _createFile(path);
  }
}

// Helper to create dart:io File without top-level import issues on web.
dynamic _createFile(String path) {
  // This file is only used on mobile/desktop, never web.
  // ignore: depend_on_referenced_packages
  return __ioFileCreate(path);
}

dynamic __ioFileCreate(String path) {
  // Fallback: direct import handled in the actual file.
  throw UnimplementedError('File I/O not available');
}

List<String> _decodeCsvLines(Uint8List bytes) {
  String content;
  try {
    content = utf8.decode(bytes);
  } catch (_) {
    content = latin1.decode(bytes);
  }
  return content
      .split('\n')
      .map((l) => l.trimRight())
      .where((l) => l.isNotEmpty)
      .toList();
}

List<String> _parseCsvLine(String line) {
  final result = <String>[];
  final buf = StringBuffer();
  bool inQuotes = false;

  for (int i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        buf.write('"');
        i++;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (c == ',' && !inQuotes) {
      result.add(buf.toString());
      buf.clear();
    } else {
      buf.write(c);
    }
  }
  result.add(buf.toString());
  return result;
}
```

Note: The file I/O helper is overly complex above. Simplify it — just keep the original `dart:io` import approach from the existing file:

```dart
import 'dart:io';
```

And replace the `_readFileBytes` / `_FileReader` / `_createFile` / `__ioFileCreate` section with:

```dart
Future<Uint8List> _readFileBytes(String path) async {
  return File(path).readAsBytes();
}
```

- [ ] **Step 2: Add crypto dependency to pubspec.yaml**

Run: `cd app && flutter pub add crypto`

- [ ] **Step 3: Verify flutter analyze passes**

Run: `cd app && flutter analyze lib/services/moneybook_import.dart`
Expected: No errors.

- [ ] **Step 4: Commit**

```bash
git add app/lib/services/moneybook_import.dart app/pubspec.yaml app/pubspec.lock
git commit -m "feat: rewrite moneybook import for backend persistence with all 5 CSV types"
```

---

### Task 9: Flutter — Update AppDataStore import method + sync guard

**Files:**
- Modify: `app/lib/data/app_data.dart`

- [ ] **Step 1: Add importMoneybook method to AppDataStore**

Add to `AppDataStore` class (replacing or alongside the existing `connectBankConnection` area):

```dart
  Future<MoneybookImportResult> importMoneybook({
    required String zipPath,
    required String password,
  }) async {
    _statusMessage = '準備匯入...';
    _showStatusBanner = true;
    notifyListeners();

    final result = await importMoneybookZip(
      zipPath: zipPath,
      password: password,
      store: this,
      onProgress: (message) {
        _statusMessage = message;
        notifyListeners();
      },
    );

    if (result.errors.isEmpty) {
      _statusMessage = '匯入完成：${result.accountCount} 個帳戶、'
          '${result.transactionCount} 筆交易、'
          '${result.billSummaryCount} 筆帳單、'
          '${result.invoiceCount} 張發票';
    } else {
      _statusMessage = '匯入完成（有錯誤）：${result.errors.length} 項失敗';
    }
    _showStatusBanner = true;
    notifyListeners();

    return result;
  }
```

- [ ] **Step 2: Add sync guard for import bank connections**

Modify `_syncBankConnection` method — add a guard at the top after `if (repository == null) return null;`:

```dart
    // Skip import-only bank connections
    final connection = _bankConnections.where((c) => c.id == bankConnectionId).firstOrNull;
    if (connection != null && connection.bankCode.startsWith('import_')) {
      _statusMessage = '「${connection.displayName}」為匯入帳戶，無法同步';
      _showStatusBanner = true;
      notifyListeners();
      return null;
    }
```

This requires `bankCode` on `AppBankConnection` — it's already there per the model.

- [ ] **Step 3: Verify flutter analyze**

Run: `cd app && flutter analyze lib/data/app_data.dart`
Expected: No errors.

- [ ] **Step 4: Commit**

```bash
git add app/lib/data/app_data.dart
git commit -m "feat: add importMoneybook store method + sync guard for import connections"
```

---

### Task 10: Flutter — Update settings page import UI

**Files:**
- Modify: `app/lib/pages/settings_page.dart`

- [ ] **Step 1: Update _showImportMoneybook to use new import flow**

Replace the import result section in `_showImportMoneybook` (settings_page.dart around line 874-913). Change:

```dart
    // Import
    final importResult = await importMoneybookZip(
      zipPath: zipPath,
      password: password,
      store: store,
    );
```

To:

```dart
    // Import
    final importResult = await store.importMoneybook(
      zipPath: zipPath,
      password: password,
    );
```

Also update the result dialog to show all counts:

```dart
    // Show result
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(importResult.errors.isEmpty ? '匯入完成' : '匯入完成（有警告）'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('匯入 ${importResult.accountCount} 個帳戶'),
            Text('匯入 ${importResult.transactionCount} 筆交易'),
            Text('匯入 ${importResult.billSummaryCount} 筆帳單'),
            Text('匯入 ${importResult.invoiceCount} 張發票'),
            if (importResult.errors.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...importResult.errors.map(
                (e) => Text(
                  e,
                  style: const TextStyle(fontSize: 12, color: Colors.red),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('確定'),
          ),
        ],
      ),
    );
```

- [ ] **Step 2: Verify flutter analyze**

Run: `cd app && flutter analyze lib/pages/settings_page.dart`
Expected: No errors (except the pre-existing deprecation warning).

- [ ] **Step 3: Commit**

```bash
git add app/lib/pages/settings_page.dart
git commit -m "feat: update settings page to use new backend-persisted import flow"
```

---

### Task 11: Flutter — Invoices page (new tab)

**Files:**
- Create: `app/lib/pages/invoices_page.dart`
- Modify: `app/lib/main.dart` (add tab)

- [ ] **Step 1: Create invoices_page.dart**

Create `app/lib/pages/invoices_page.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/app_data.dart';
import '../data/app_models.dart';
import '../theme/colors.dart';

class InvoicesPage extends StatefulWidget {
  const InvoicesPage({super.key});

  @override
  State<InvoicesPage> createState() => _InvoicesPageState();
}

class _InvoicesPageState extends State<InvoicesPage> {
  int _selectedPeriod = 0; // 0=本月, 1=上月, 2=近三月, 3=全部
  List<AppInvoice> _invoices = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadInvoices();
  }

  Future<void> _loadInvoices() async {
    final store = AppData.of(context);
    final repo = store.repository;
    if (repo == null) {
      setState(() => _loading = false);
      return;
    }

    final now = DateTime.now();
    final from = switch (_selectedPeriod) {
      0 => DateTime(now.year, now.month, 1),
      1 => DateTime(now.year, now.month - 1, 1),
      2 => DateTime(now.year, now.month - 2, 1),
      _ => null,
    };
    final to = switch (_selectedPeriod) {
      1 => DateTime(now.year, now.month, 1),
      _ => null,
    };

    try {
      final invoices = await repo.loadInvoices(from: from, to: to);
      if (mounted) {
        setState(() {
          _invoices = invoices;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _changePeriod(int period) {
    setState(() {
      _selectedPeriod = period;
      _loading = true;
    });
    _loadInvoices();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final totalAmount = _invoices.fold<double>(0, (s, inv) => s + inv.amount);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '發票',
          style: GoogleFonts.notoSansTc(fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        children: [
          // Period chips
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: List.generate(4, (i) {
                final labels = ['本月', '上月', '近三月', '全部'];
                final selected = _selectedPeriod == i;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(labels[i], style: const TextStyle(fontSize: 12)),
                    selected: selected,
                    onSelected: (_) => _changePeriod(i),
                    selectedColor: isDark ? AppColors.primaryLight : AppColors.primary,
                    labelStyle: TextStyle(
                      color: selected ? Colors.white : null,
                      fontSize: 12,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                );
              }),
            ),
          ),
          // Total
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Text(
                  '發票總額',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                  ),
                ),
                const Spacer(),
                Text(
                  'NT\$ ${_fmt(totalAmount)}',
                  style: GoogleFonts.firaCode(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // List
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _invoices.isEmpty
                    ? Center(
                        child: Text('尚無發票資料', style: theme.textTheme.bodySmall),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _invoices.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final inv = _invoices[index];
                          return _InvoiceTile(
                            invoice: inv,
                            isDark: isDark,
                            theme: theme,
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  String _fmt(double v) => v.toStringAsFixed(0).replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]},',
  );
}

class _InvoiceTile extends StatelessWidget {
  final AppInvoice invoice;
  final bool isDark;
  final ThemeData theme;

  const _InvoiceTile({
    required this.invoice,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _showItems(context),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    invoice.merchantName,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      fontSize: 13,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${invoice.purchaseTime}  ${invoice.carrierName}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              'NT\$ ${invoice.amount.toStringAsFixed(0)}',
              style: GoogleFonts.firaCode(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showItems(BuildContext context) async {
    final store = AppData.of(context);
    final repo = store.repository;
    if (repo == null) return;

    List<AppInvoiceItem> items;
    try {
      items = await repo.loadInvoiceItems(invoice.id);
    } catch (_) {
      return;
    }

    if (!context.mounted) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          margin: const EdgeInsets.all(12),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.6,
          ),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(
                      invoice.merchantName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      invoice.purchaseTime,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
              Flexible(
                child: items.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('無品項明細'),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(16),
                        itemCount: items.length,
                        itemBuilder: (_, i) {
                          final item = items[i];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${item.itemName} × ${item.quantity % 1 == 0 ? item.quantity.toInt() : item.quantity}',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                                Text(
                                  'NT\$ ${item.totalPrice.toStringAsFixed(0)}',
                                  style: GoogleFonts.firaCode(fontSize: 12),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
```

- [ ] **Step 2: Add invoices tab to main.dart**

Update `main.dart` — add the import and the 5th tab:

Add import at top:
```dart
import 'pages/invoices_page.dart';
```

Update `IndexedStack` children (add `InvoicesPage` as 3rd item, pushing Analytics to 4th and Settings to 5th):

```dart
      body: IndexedStack(
        index: _currentIndex,
        children: [
          const DashboardPage(),
          TransactionsPage(
            initialAccountId: _transactionAccountFilter,
            onFilterConsumed: () => _transactionAccountFilter = null,
          ),
          const InvoicesPage(),
          const AnalyticsPage(),
          const SettingsPage(),
        ],
      ),
```

Update `BottomNavigationBarItem` list (insert Invoices as 3rd, use `Icons.receipt_outlined` / `Icons.receipt` since `receipt_long` is already used by transactions):

```dart
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.dashboard_outlined),
            activeIcon: Icon(Icons.dashboard),
            label: '總覽',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.receipt_long_outlined),
            activeIcon: Icon(Icons.receipt_long),
            label: '交易',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.receipt_outlined),
            activeIcon: Icon(Icons.receipt),
            label: '發票',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.bar_chart_outlined),
            activeIcon: Icon(Icons.bar_chart),
            label: '分析',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.settings_outlined),
            activeIcon: Icon(Icons.settings),
            label: '設定',
          ),
        ],
```

Update `navigateToSettings` index from 3 to 4:

```dart
  void navigateToSettings() {
    setState(() {
      _currentIndex = 4;
    });
  }
```

- [ ] **Step 3: Verify flutter analyze**

Run: `cd app && flutter analyze lib/pages/invoices_page.dart lib/main.dart`
Expected: No errors.

- [ ] **Step 4: Commit**

```bash
git add app/lib/pages/invoices_page.dart app/lib/main.dart
git commit -m "feat: add invoices page with bottom nav tab"
```

---

### Task 12: Flutter — Analytics page bill summaries tab

**Files:**
- Modify: `app/lib/pages/analytics_page.dart`

- [ ] **Step 1: Add bill summaries tab**

The analytics page already has a `_BillsTab` (which shows credit card bill transactions). We need to add a third tab for bill summaries.

Update the tab labels in `_AnalyticsPageState.build()`:

```dart
          _UnderlineTabBar(
            labels: const ['收支', '帳單', '月帳單'],
            selected: _tabIndex,
            onChanged: (i) => setState(() => _tabIndex = i),
            isDark: isDark,
            theme: theme,
          ),
```

Update the tab content switching:

```dart
          Expanded(
            child: switch (_tabIndex) {
              0 => _IncomeExpenseTab(
                    selectedPeriod: _selectedPeriod,
                    onPeriodChanged: (i) =>
                        setState(() => _selectedPeriod = i),
                    isDark: isDark,
                    theme: theme,
                  ),
              1 => _BillsTab(isDark: isDark, theme: theme),
              _ => _BillSummariesTab(isDark: isDark, theme: theme),
            },
          ),
```

- [ ] **Step 2: Add _BillSummariesTab widget**

Add new widget class to `analytics_page.dart`:

```dart
class _BillSummariesTab extends StatefulWidget {
  final bool isDark;
  final ThemeData theme;

  const _BillSummariesTab({required this.isDark, required this.theme});

  @override
  State<_BillSummariesTab> createState() => _BillSummariesTabState();
}

class _BillSummariesTabState extends State<_BillSummariesTab> {
  List<AppBillSummary> _summaries = [];
  bool _loading = true;
  String? _selectedBankConnectionId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final store = AppData.of(context);
    final repo = store.repository;
    if (repo == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final items = await repo.loadBillSummaries(
        bankConnectionId: _selectedBankConnectionId,
      );
      if (mounted) setState(() { _summaries = items; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_summaries.isEmpty) {
      return Center(
        child: Text('尚無月帳單資料', style: widget.theme.textTheme.bodySmall),
      );
    }

    // Get unique banks for filter
    final banks = <String, String>{}; // connectionId -> displayName
    for (final s in _summaries) {
      banks.putIfAbsent(s.bankConnectionId, () => s.bankDisplayName);
    }

    final totalAmount = _summaries.fold<double>(0, (s, b) => s + b.amount);

    return Column(
      children: [
        // Bank filter
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String?>(
                  value: _selectedBankConnectionId,
                  decoration: InputDecoration(
                    labelText: '銀行',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('全部')),
                    ...banks.entries.map((e) => DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    )),
                  ],
                  onChanged: (v) {
                    setState(() {
                      _selectedBankConnectionId = v;
                      _loading = true;
                    });
                    _load();
                  },
                ),
              ),
            ],
          ),
        ),
        // Total
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Text('帳單總額', style: widget.theme.textTheme.bodySmall?.copyWith(
                color: widget.isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
              )),
              const Spacer(),
              Text(
                'NT\$ ${_fmt(totalAmount)}',
                style: GoogleFonts.firaCode(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // List
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: _summaries.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, i) {
              final bill = _summaries[i];
              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: widget.isDark ? AppColors.darkSurface : AppColors.lightSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: widget.isDark ? AppColors.darkBorder : AppColors.lightBorder,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                bill.bankDisplayName,
                                style: widget.theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500, fontSize: 13,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: widget.isDark ? AppColors.darkBorder : AppColors.lightBorder,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  bill.billType == 'telecom' ? '電信費' : '信用卡',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: widget.isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '截止日 ${bill.dueDate}  最低應繳 NT\$ ${_fmt(bill.minPayment)}',
                            style: widget.theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              color: widget.isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      'NT\$ ${_fmt(bill.amount)}',
                      style: GoogleFonts.firaCode(
                        fontSize: 13, fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  String _fmt(double v) => v.toStringAsFixed(0).replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]},',
  );
}
```

- [ ] **Step 3: Import AppBillSummary model** (should already be available via `app_data.dart` export)

Verify the import `'../data/app_data.dart'` already includes the new model types.

- [ ] **Step 4: Verify flutter analyze**

Run: `cd app && flutter analyze lib/pages/analytics_page.dart`
Expected: No errors.

- [ ] **Step 5: Commit**

```bash
git add app/lib/pages/analytics_page.dart
git commit -m "feat: add bill summaries tab in analytics page with bank filter"
```

---

### Task 13: Final integration verification

**Files:** None (verification only)

- [ ] **Step 1: Verify backend compiles and starts**

Run: `cd backend && go build ./... && echo "OK"`
Expected: `OK`

- [ ] **Step 2: Verify Flutter analyzes clean**

Run: `cd app && flutter analyze`
Expected: Only the pre-existing `deprecated_member_use` warning on `settings_page.dart:459`.

- [ ] **Step 3: Commit any remaining fixes**

If any issues found, fix and commit.
