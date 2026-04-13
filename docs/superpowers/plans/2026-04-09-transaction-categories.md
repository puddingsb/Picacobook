# Transaction Categories Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a user-manageable category system for transactions and credit card bills, with auto-classification on sync.

**Architecture:** New `categories` table in PostgreSQL. Backend CRUD API + PATCH endpoints for assigning categories. Auto-classification via keyword matching in `CompleteSyncRun`. Flutter gets new `AppCategory` model, category picker in transaction detail sheet, and category management page in settings.

**Tech Stack:** Go (backend API + store), PostgreSQL, Flutter/Dart (frontend)

**Spec:** `docs/superpowers/specs/2026-04-09-transaction-categories-design.md`

---

### Task 1: Database Schema — categories table + alter transactions/bills

**Files:**
- Modify: `backend/db/schema.sql`

- [ ] **Step 1: Add categories table and alter existing tables**

Append to `backend/db/schema.sql` after the loans table:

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

ALTER TABLE transactions ADD COLUMN IF NOT EXISTS category_id UUID REFERENCES categories(id) ON DELETE SET NULL;
ALTER TABLE credit_card_bills ADD COLUMN IF NOT EXISTS category_id UUID REFERENCES categories(id) ON DELETE SET NULL;
```

- [ ] **Step 2: Verify schema applies cleanly**

Run: `psql "postgres://picabobook:picabobook@localhost:5433/picabobook?sslmode=disable" -f backend/db/schema.sql`

Expected: no errors (IF NOT EXISTS makes it idempotent)

- [ ] **Step 3: Commit**

```bash
git add backend/db/schema.sql
git commit -m "feat: add categories table and category_id columns"
```

---

### Task 2: Backend — Category Go types and default seeding

**Files:**
- Modify: `backend/internal/store/store.go`

- [ ] **Step 1: Add Category struct and default category definitions**

Add after the existing type definitions (after `ExpenseLabelTotal` around line 121):

```go
type Category struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Icon      string `json:"icon"`
	Direction string `json:"direction"`
	IsDefault bool   `json:"is_default"`
	SortOrder int    `json:"sort_order"`
}

var defaultCategories = []struct {
	Name      string
	Icon      string
	Direction string
}{
	// Income (12)
	{"薪資", "payments", "income"},
	{"獎金", "emoji_events", "income"},
	{"兼職", "work_outline", "income"},
	{"利息所得", "savings", "income"},
	{"投資收益", "trending_up", "income"},
	{"租金收入", "home_work", "income"},
	{"退款", "replay", "income"},
	{"政府補助", "account_balance", "income"},
	{"禮金", "redeem", "income"},
	{"中獎", "casino", "income"},
	{"保險理賠", "health_and_safety", "income"},
	{"其他收入", "add_circle_outline", "income"},
	// Expense (18)
	{"飲食", "restaurant", "expense"},
	{"服飾", "checkroom", "expense"},
	{"住家", "home", "expense"},
	{"交通", "directions_car", "expense"},
	{"娛樂", "sports_esports", "expense"},
	{"醫療", "local_hospital", "expense"},
	{"教育", "school", "expense"},
	{"訂閱", "subscriptions", "expense"},
	{"日用品", "shopping_cart", "expense"},
	{"美容保養", "spa", "expense"},
	{"寵物", "pets", "expense"},
	{"3C 電子", "devices", "expense"},
	{"旅遊", "flight", "expense"},
	{"保險", "shield", "expense"},
	{"稅費", "receipt_long", "expense"},
	{"捐款", "volunteer_activism", "expense"},
	{"人情禮金", "card_giftcard", "expense"},
	{"其他支出", "more_horiz", "expense"},
}
```

- [ ] **Step 2: Add ensureDefaultCategories method**

Add to store.go:

```go
func (s *Store) ensureDefaultCategories(ctx context.Context, userID string) error {
	var count int
	if err := s.db.QueryRowContext(ctx, `
		SELECT COUNT(*) FROM categories WHERE user_id = $1 AND is_default = TRUE
	`, userID).Scan(&count); err != nil {
		return fmt.Errorf("count default categories: %w", err)
	}
	if count > 0 {
		return nil
	}

	for i, cat := range defaultCategories {
		if _, err := s.db.ExecContext(ctx, `
			INSERT INTO categories (user_id, name, icon, direction, is_default, sort_order)
			VALUES ($1, $2, $3, $4, TRUE, $5)
		`, userID, cat.Name, cat.Icon, cat.Direction, i); err != nil {
			return fmt.Errorf("seed default category %s: %w", cat.Name, err)
		}
	}
	return nil
}
```

- [ ] **Step 3: Call ensureDefaultCategories in ensureUserID**

In `ensureUserID` (around line 750), after the INSERT/RETURNING, add:

```go
func (s *Store) ensureUserID(ctx context.Context, email string) (string, error) {
	if strings.TrimSpace(email) == "" {
		email = fallbackUserEmail
	}

	var userID string
	if err := s.db.QueryRowContext(ctx, `
		INSERT INTO users (email)
		VALUES ($1)
		ON CONFLICT (email) DO UPDATE SET email = EXCLUDED.email
		RETURNING id::text
	`, email).Scan(&userID); err != nil {
		return "", fmt.Errorf("ensure user: %w", err)
	}

	if err := s.ensureDefaultCategories(ctx, userID); err != nil {
		return "", err
	}

	return userID, nil
}
```

- [ ] **Step 4: Build and verify**

Run: `cd backend && go build ./...`

Expected: no errors

- [ ] **Step 5: Commit**

```bash
git add backend/internal/store/store.go
git commit -m "feat: add Category type, default categories seeding"
```

---

### Task 3: Backend — Category CRUD store methods

**Files:**
- Modify: `backend/internal/store/store.go`

- [ ] **Step 1: Add ListCategories**

```go
func (s *Store) ListCategories(ctx context.Context, userEmail string) ([]Category, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return nil, err
	}

	rows, err := s.db.QueryContext(ctx, `
		SELECT id::text, name, icon, direction, is_default, sort_order
		FROM categories
		WHERE user_id = $1
		ORDER BY direction, sort_order, created_at
	`, userID)
	if err != nil {
		return nil, fmt.Errorf("list categories: %w", err)
	}
	defer rows.Close()

	var items []Category
	for rows.Next() {
		var c Category
		if err := rows.Scan(&c.ID, &c.Name, &c.Icon, &c.Direction, &c.IsDefault, &c.SortOrder); err != nil {
			return nil, fmt.Errorf("scan category: %w", err)
		}
		items = append(items, c)
	}
	return items, rows.Err()
}
```

- [ ] **Step 2: Add CreateCategory**

```go
func (s *Store) CreateCategory(ctx context.Context, userEmail, name, icon, direction string) (Category, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return Category{}, err
	}

	var c Category
	if err := s.db.QueryRowContext(ctx, `
		INSERT INTO categories (user_id, name, icon, direction, sort_order)
		VALUES ($1, $2, $3, $4, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM categories WHERE user_id = $1 AND direction = $4))
		RETURNING id::text, name, icon, direction, is_default, sort_order
	`, userID, name, icon, direction).Scan(&c.ID, &c.Name, &c.Icon, &c.Direction, &c.IsDefault, &c.SortOrder); err != nil {
		return Category{}, fmt.Errorf("create category: %w", err)
	}
	return c, nil
}
```

- [ ] **Step 3: Add UpdateCategory**

```go
func (s *Store) UpdateCategory(ctx context.Context, userEmail, categoryID, name, icon string) (Category, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return Category{}, err
	}

	var c Category
	if err := s.db.QueryRowContext(ctx, `
		UPDATE categories SET name = $3, icon = $4
		WHERE id = $1::uuid AND user_id = $2
		RETURNING id::text, name, icon, direction, is_default, sort_order
	`, categoryID, userID, name, icon).Scan(&c.ID, &c.Name, &c.Icon, &c.Direction, &c.IsDefault, &c.SortOrder); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return Category{}, ErrNotFound
		}
		return Category{}, fmt.Errorf("update category: %w", err)
	}
	return c, nil
}
```

- [ ] **Step 4: Add DeleteCategory**

```go
func (s *Store) DeleteCategory(ctx context.Context, userEmail, categoryID string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	var isDefault bool
	if err := s.db.QueryRowContext(ctx, `
		SELECT is_default FROM categories WHERE id = $1::uuid AND user_id = $2
	`, categoryID, userID).Scan(&isDefault); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return ErrNotFound
		}
		return fmt.Errorf("check category: %w", err)
	}
	if isDefault {
		return fmt.Errorf("cannot delete default category")
	}

	if _, err := s.db.ExecContext(ctx, `
		DELETE FROM categories WHERE id = $1::uuid AND user_id = $2
	`, categoryID, userID); err != nil {
		return fmt.Errorf("delete category: %w", err)
	}
	return nil
}
```

- [ ] **Step 5: Add UpdateTransactionCategory and UpdateBillCategory**

```go
func (s *Store) UpdateTransactionCategory(ctx context.Context, userEmail, txnID string, categoryID *string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	result, err := s.db.ExecContext(ctx, `
		UPDATE transactions SET category_id = $3::uuid
		WHERE id = $1::uuid AND user_id = $2
	`, txnID, userID, categoryID)
	if err != nil {
		return fmt.Errorf("update transaction category: %w", err)
	}
	if rows, _ := result.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) UpdateBillCategory(ctx context.Context, userEmail, billID string, categoryID *string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	result, err := s.db.ExecContext(ctx, `
		UPDATE credit_card_bills SET category_id = $3::uuid
		WHERE id = $1::uuid AND user_id = $2
	`, billID, userID, categoryID)
	if err != nil {
		return fmt.Errorf("update bill category: %w", err)
	}
	if rows, _ := result.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	return nil
}
```

- [ ] **Step 6: Build and verify**

Run: `cd backend && go build ./...`

- [ ] **Step 7: Commit**

```bash
git add backend/internal/store/store.go
git commit -m "feat: category CRUD + transaction/bill category update store methods"
```

---

### Task 4: Backend — Auto-classification in CompleteSyncRun

**Files:**
- Modify: `backend/internal/store/store.go`

- [ ] **Step 1: Add keyword matcher function**

Add before CompleteSyncRun:

```go
var categoryKeywords = []struct {
	Name     string
	Direction string
	Keywords []string
}{
	// Income
	{"薪資", "income", []string{"薪轉", "薪資", "salary"}},
	{"利息所得", "income", []string{"利息", "interest"}},
	{"投資收益", "income", []string{"股利", "配息", "dividend"}},
	{"退款", "income", []string{"退款", "refund"}},
	{"獎金", "income", []string{"獎金", "bonus"}},
	// Expense
	{"飲食", "expense", []string{"食堂", "餐", "全聯", "家樂福", "uber eats", "foodpanda", "美食", "便當", "飲料", "咖啡", "麥當勞", "星巴克", "7-eleven", "全家", "芙芙", "舒芙蕾"}},
	{"交通", "expense", []string{"加油", "停車", "高鐵", "台鐵", "捷運", "uber", "taxi", "計程車"}},
	{"訂閱", "expense", []string{"youtube", "netflix", "spotify", "steam", "google", "apple", "訂閱", "subscribe"}},
	{"娛樂", "expense", []string{"遊戲", "電影", "ktv", "twitch"}},
	{"住家", "expense", []string{"房租", "水費", "電費", "瓦斯", "管理費"}},
	{"醫療", "expense", []string{"醫院", "診所", "藥局", "藥房"}},
	{"教育", "expense", []string{"學費", "補習", "書局"}},
	{"日用品", "expense", []string{"日用", "costco", "大潤發"}},
	{"服飾", "expense", []string{"uniqlo", "zara", "h&m", "net", "服飾"}},
	{"3C 電子", "expense", []string{"amazon web services", "openrouter", "aws"}},
	{"保險", "expense", []string{"保險", "保費"}},
}

func matchCategoryID(ctx context.Context, db interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}, userID, description string, amount float64) *string {
	direction := "expense"
	if amount > 0 {
		direction = "income"
	}

	descLower := strings.ToLower(description)
	matchedName := ""
	for _, rule := range categoryKeywords {
		if rule.Direction != direction {
			continue
		}
		for _, kw := range rule.Keywords {
			if strings.Contains(descLower, strings.ToLower(kw)) {
				matchedName = rule.Name
				break
			}
		}
		if matchedName != "" {
			break
		}
	}
	if matchedName == "" {
		return nil
	}

	var id string
	if err := db.QueryRowContext(ctx, `
		SELECT id::text FROM categories
		WHERE user_id = $1 AND name = $2 AND direction = $3
		LIMIT 1
	`, userID, matchedName, direction).Scan(&id); err != nil {
		return nil
	}
	return &id
}
```

- [ ] **Step 2: Use matchCategoryID in upsertTransaction**

Modify `upsertTransaction` to accept and use categoryID. Change the function signature:

```go
func (s *Store) upsertTransaction(
	ctx context.Context,
	tx *sql.Tx,
	userID string,
	accountID string,
	syncRunID string,
	item ScrapeTransaction,
	categoryID *string,
) error {
	dateValue, err := parseDate(item.Date)
	if err != nil {
		return fmt.Errorf("parse transaction date: %w", err)
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO transactions (
			user_id, account_id, sync_run_id, external_txn_key,
			txn_date, description, amount, balance, currency, raw_text, category_id
		)
		VALUES ($1, $2::uuid, $3::uuid, $4, $5, $6, $7, $8, $9, $10, $11::uuid)
		ON CONFLICT (account_id, external_txn_key)
		DO UPDATE SET
			sync_run_id = EXCLUDED.sync_run_id,
			txn_date = EXCLUDED.txn_date,
			description = EXCLUDED.description,
			amount = EXCLUDED.amount,
			balance = EXCLUDED.balance,
			currency = EXCLUDED.currency,
			raw_text = EXCLUDED.raw_text,
			category_id = COALESCE(transactions.category_id, EXCLUDED.category_id)
	`, userID, accountID, syncRunID, hashKey(
		item.Date, item.Description, item.Amount, item.Balance, item.RawText,
	), dateValue, item.Description, item.Amount, item.Balance, emptyCurrency(item.Currency), item.RawText, categoryID); err != nil {
		return fmt.Errorf("upsert transaction: %w", err)
	}
	return nil
}
```

Note: `COALESCE(transactions.category_id, EXCLUDED.category_id)` preserves user-assigned categories on re-sync.

- [ ] **Step 3: Do the same for upsertCreditCardBill**

Add `categoryID *string` parameter and update the INSERT:

```go
func (s *Store) upsertCreditCardBill(
	ctx context.Context,
	tx *sql.Tx,
	userID string,
	accountID string,
	syncRunID string,
	item ScrapeCreditCardBill,
	categoryID *string,
) error {
	transactionDate, err := parseDate(item.TransactionDate)
	if err != nil {
		return fmt.Errorf("parse credit card transaction date: %w", err)
	}
	postingDate, err := parseDate(item.PostingDate)
	if err != nil {
		return fmt.Errorf("parse credit card posting date: %w", err)
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO credit_card_bills (
			user_id, account_id, sync_run_id, external_bill_key,
			transaction_date, posting_date, description, amount,
			currency, card_last_four, raw_text, category_id
		)
		VALUES ($1, $2::uuid, $3::uuid, $4, $5, $6, $7, $8, $9, $10, $11, $12::uuid)
		ON CONFLICT (account_id, external_bill_key)
		DO UPDATE SET
			sync_run_id = EXCLUDED.sync_run_id,
			transaction_date = EXCLUDED.transaction_date,
			posting_date = EXCLUDED.posting_date,
			description = EXCLUDED.description,
			amount = EXCLUDED.amount,
			currency = EXCLUDED.currency,
			card_last_four = EXCLUDED.card_last_four,
			raw_text = EXCLUDED.raw_text,
			category_id = COALESCE(credit_card_bills.category_id, EXCLUDED.category_id)
	`, userID, accountID, syncRunID, hashKey(
		item.TransactionDate, item.PostingDate, item.Description, item.Amount, item.CardLastFour, item.RawText,
	), transactionDate, postingDate, item.Description, item.Amount, emptyCurrency(item.Currency), item.CardLastFour, item.RawText, categoryID); err != nil {
		return fmt.Errorf("upsert credit card bill: %w", err)
	}
	return nil
}
```

- [ ] **Step 4: Update CompleteSyncRun to pass categoryID**

In CompleteSyncRun, change the loops that call upsertTransaction and upsertCreditCardBill:

```go
	for _, item := range result.Transactions {
		catID := matchCategoryID(ctx, tx, userID, item.Description, item.Amount)
		if err = s.upsertTransaction(ctx, tx, userID, depositAccountID, syncRunID, item, catID); err != nil {
			return SyncRun{}, err
		}
	}
	for _, item := range result.CreditCardBills {
		catID := matchCategoryID(ctx, tx, userID, item.Description, -item.Amount)
		if err = s.upsertCreditCardBill(ctx, tx, userID, cardAccountID, syncRunID, item, catID); err != nil {
			return SyncRun{}, err
		}
	}
```

Note: Credit card bills are always expenses, pass negative amount to matchCategoryID.

- [ ] **Step 5: Build and verify**

Run: `cd backend && go build ./...`

- [ ] **Step 6: Commit**

```bash
git add backend/internal/store/store.go
git commit -m "feat: auto-classify transactions by keyword on sync"
```

---

### Task 5: Backend — Category API endpoints

**Files:**
- Modify: `backend/internal/api/server.go`

- [ ] **Step 1: Add route registrations**

In `NewServer`, add these routes after the existing ones:

```go
	mux.HandleFunc("GET /categories", server.handleListCategories)
	mux.HandleFunc("POST /categories", server.handleCreateCategory)
	mux.HandleFunc("PUT /categories/{id}", server.handleUpdateCategory)
	mux.HandleFunc("DELETE /categories/{id}", server.handleDeleteCategory)
	mux.HandleFunc("PATCH /transactions/{id}/category", server.handleUpdateTransactionCategory)
	mux.HandleFunc("PATCH /credit-card-bills/{id}/category", server.handleUpdateBillCategory)
```

- [ ] **Step 2: Add request types**

```go
type createCategoryRequest struct {
	Name      string `json:"name"`
	Icon      string `json:"icon"`
	Direction string `json:"direction"`
}

type updateCategoryRequest struct {
	Name string `json:"name"`
	Icon string `json:"icon"`
}

type updateCategoryAssignmentRequest struct {
	CategoryID *string `json:"category_id"`
}
```

- [ ] **Step 3: Add handler implementations**

```go
func (s *Server) handleListCategories(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	items, err := s.store.ListCategories(ctx, s.userEmail(r))
	if err != nil {
		writeStoreError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) handleCreateCategory(w http.ResponseWriter, r *http.Request) {
	var req createCategoryRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	if strings.TrimSpace(req.Name) == "" || (req.Direction != "income" && req.Direction != "expense") {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "missing_required_fields"})
		return
	}
	if strings.TrimSpace(req.Icon) == "" {
		req.Icon = "label"
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	cat, err := s.store.CreateCategory(ctx, s.userEmail(r), req.Name, req.Icon, req.Direction)
	if err != nil {
		writeStoreError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, cat)
}

func (s *Server) handleUpdateCategory(w http.ResponseWriter, r *http.Request) {
	var req updateCategoryRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	if strings.TrimSpace(req.Name) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "missing_required_fields"})
		return
	}
	if strings.TrimSpace(req.Icon) == "" {
		req.Icon = "label"
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	cat, err := s.store.UpdateCategory(ctx, s.userEmail(r), r.PathValue("id"), req.Name, req.Icon)
	if err != nil {
		writeStoreError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, cat)
}

func (s *Server) handleDeleteCategory(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.DeleteCategory(ctx, s.userEmail(r), r.PathValue("id")); err != nil {
		if err.Error() == "cannot delete default category" {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "cannot_delete_default"})
			return
		}
		writeStoreError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"deleted": true})
}

func (s *Server) handleUpdateTransactionCategory(w http.ResponseWriter, r *http.Request) {
	var req updateCategoryAssignmentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.UpdateTransactionCategory(ctx, s.userEmail(r), r.PathValue("id"), req.CategoryID); err != nil {
		writeStoreError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"updated": true})
}

func (s *Server) handleUpdateBillCategory(w http.ResponseWriter, r *http.Request) {
	var req updateCategoryAssignmentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.UpdateBillCategory(ctx, s.userEmail(r), r.PathValue("id"), req.CategoryID); err != nil {
		writeStoreError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"updated": true})
}
```

- [ ] **Step 4: Update CORS allowed methods to include PATCH**

In `withCORS` function, change the Allow-Methods line:

```go
w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
```

- [ ] **Step 5: Build and verify**

Run: `cd backend && go build ./...`

- [ ] **Step 6: Commit**

```bash
git add backend/internal/api/server.go
git commit -m "feat: category CRUD + transaction/bill category PATCH API endpoints"
```

---

### Task 6: Backend — Include category info in transaction/bill queries

**Files:**
- Modify: `backend/internal/store/store.go`

- [ ] **Step 1: Add CategoryID/CategoryName to Transaction and CreditCardBill structs**

Update the Transaction struct:

```go
type Transaction struct {
	ID           string  `json:"id"`
	AccountID    string  `json:"account_id"`
	Description  string  `json:"description"`
	Amount       float64 `json:"amount"`
	Balance      float64 `json:"balance"`
	Currency     string  `json:"currency"`
	TxnDate      string  `json:"txn_date"`
	Type         string  `json:"type"`
	RawText      string  `json:"raw_text"`
	CategoryID   *string `json:"category_id"`
	CategoryName *string `json:"category_name"`
	CategoryIcon *string `json:"category_icon"`
}
```

Update the CreditCardBill struct:

```go
type CreditCardBill struct {
	ID              string  `json:"id"`
	AccountID       string  `json:"account_id"`
	Description     string  `json:"description"`
	Amount          float64 `json:"amount"`
	Currency        string  `json:"currency"`
	TransactionDate string  `json:"transaction_date"`
	PostingDate     string  `json:"posting_date"`
	CardLastFour    string  `json:"card_last_four"`
	RawText         string  `json:"raw_text"`
	CategoryID      *string `json:"category_id"`
	CategoryName    *string `json:"category_name"`
	CategoryIcon    *string `json:"category_icon"`
}
```

- [ ] **Step 2: Update ListTransactionsByUserID query to LEFT JOIN categories**

Change the SELECT in `ListTransactionsByUserID`:

```go
	builder.WriteString(`
		SELECT
			t.id::text,
			t.account_id::text,
			t.description,
			t.amount,
			COALESCE(t.balance, 0),
			t.currency,
			t.txn_date,
			t.raw_text,
			t.category_id::text,
			c.name,
			c.icon
		FROM transactions t
		LEFT JOIN categories c ON c.id = t.category_id
		WHERE t.user_id = $1
	`)
```

And update the Scan to include the new fields:

```go
	var item Transaction
	var catID, catName, catIcon sql.NullString
	if err := rows.Scan(
		&item.ID, &item.AccountID, &item.Description,
		&item.Amount, &item.Balance, &item.Currency,
		&item.TxnDate, &item.RawText,
		&catID, &catName, &catIcon,
	); err != nil {
		return nil, fmt.Errorf("scan transaction: %w", err)
	}
	if catID.Valid {
		item.CategoryID = &catID.String
		item.CategoryName = &catName.String
		item.CategoryIcon = &catIcon.String
	}
```

- [ ] **Step 3: Update listCreditCardBills query similarly**

Add LEFT JOIN categories and scan CategoryID/CategoryName/CategoryIcon.

- [ ] **Step 4: Build and verify**

Run: `cd backend && go build ./...`

- [ ] **Step 5: Commit**

```bash
git add backend/internal/store/store.go
git commit -m "feat: include category info in transaction and bill queries"
```

---

### Task 7: Flutter — AppCategory model + API client methods

**Files:**
- Modify: `app/lib/data/app_models.dart`
- Modify: `app/lib/services/backend_api.dart`

- [ ] **Step 1: Add AppCategory model**

Add to `app_models.dart`:

```dart
class AppCategory {
  final String id;
  final String name;
  final String icon;
  final String direction; // 'income' or 'expense'
  final bool isDefault;

  const AppCategory({
    required this.id,
    required this.name,
    required this.icon,
    required this.direction,
    required this.isDefault,
  });
}
```

- [ ] **Step 2: Add categoryId/categoryName/categoryIcon to AppTransaction**

```dart
class AppTransaction {
  final String id;
  final String accountId;
  final String description;
  final double amount;
  final String date;
  final String type;
  final String? categoryId;
  final String? categoryName;
  final String? categoryIcon;

  const AppTransaction({
    required this.id,
    required this.accountId,
    required this.description,
    required this.amount,
    required this.date,
    required this.type,
    this.categoryId,
    this.categoryName,
    this.categoryIcon,
  });
}
```

- [ ] **Step 3: Add categoryId/categoryName/categoryIcon to AppCreditCardBill**

```dart
class AppCreditCardBill {
  final String id;
  final String accountId;
  final String description;
  final double amount;
  final String transactionDate;
  final String postingDate;
  final String cardLastFour;
  final String? categoryId;
  final String? categoryName;
  final String? categoryIcon;

  const AppCreditCardBill({
    required this.id,
    required this.accountId,
    required this.description,
    required this.amount,
    required this.transactionDate,
    required this.postingDate,
    required this.cardLastFour,
    this.categoryId,
    this.categoryName,
    this.categoryIcon,
  });
}
```

- [ ] **Step 4: Add API client methods**

Add to `backend_api.dart`:

```dart
  Future<List<Map<String, dynamic>>> fetchCategories() async {
    final response = await _getJson('/categories');
    return _readMapList(response['items']);
  }

  Future<Map<String, dynamic>> createCategory({
    required String name,
    required String icon,
    required String direction,
  }) async {
    return _postJson('/categories', body: {
      'name': name,
      'icon': icon,
      'direction': direction,
    });
  }

  Future<Map<String, dynamic>> updateCategory({
    required String categoryId,
    required String name,
    required String icon,
  }) async {
    return _putJson('/categories/$categoryId', body: {
      'name': name,
      'icon': icon,
    });
  }

  Future<void> deleteCategory({required String categoryId}) async {
    final uri = baseUri.resolve('/categories/$categoryId');
    final response = await _httpClient.delete(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Backend request failed with status ${response.statusCode}: ${response.body}');
    }
  }

  Future<void> updateTransactionCategory({
    required String transactionId,
    required String? categoryId,
  }) async {
    await _patchJson('/transactions/$transactionId/category', body: {
      'category_id': categoryId,
    });
  }

  Future<void> updateBillCategory({
    required String billId,
    required String? categoryId,
  }) async {
    await _patchJson('/credit-card-bills/$billId/category', body: {
      'category_id': categoryId,
    });
  }
```

Also add the `_patchJson` helper:

```dart
  Future<Map<String, dynamic>> _patchJson(
    String path, {
    required Map<String, dynamic> body,
  }) async {
    final uri = baseUri.resolve(path);
    final response = await _httpClient.patch(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    return _decodeResponse(response);
  }
```

- [ ] **Step 5: Verify compile**

Run: `cd app && flutter analyze lib/data/app_models.dart lib/services/backend_api.dart`

- [ ] **Step 6: Commit**

```bash
git add app/lib/data/app_models.dart app/lib/services/backend_api.dart
git commit -m "feat: AppCategory model + category API client methods"
```

---

### Task 8: Flutter — Repository + Store integration

**Files:**
- Modify: `app/lib/data/app_repository.dart`
- Modify: `app/lib/data/app_data.dart`

- [ ] **Step 1: Add category parsing and methods to repository**

In `AppSnapshot`, add categories:

```dart
class AppSnapshot {
  final List<AppBankConnection> bankConnections;
  final List<AppAccount> accounts;
  final List<AppTransaction> transactions;
  final List<AppCreditCardBill> creditCardBills;
  final List<AppLoan> loans;
  final List<AppCategory> categories;

  const AppSnapshot({
    required this.bankConnections,
    required this.accounts,
    required this.transactions,
    required this.creditCardBills,
    required this.loans,
    required this.categories,
  });
}
```

Add to `AppRepository` abstract class:

```dart
  Future<List<AppCategory>> loadCategories();
  Future<AppCategory> createCategory({required String name, required String icon, required String direction});
  Future<AppCategory> updateCategory({required String categoryId, required String name, required String icon});
  Future<void> deleteCategory({required String categoryId});
  Future<void> updateTransactionCategory({required String transactionId, required String? categoryId});
  Future<void> updateBillCategory({required String billId, required String? categoryId});
```

Implement in `BackendAppRepository`:

```dart
  @override
  Future<AppSnapshot> loadSnapshot() async {
    final overview = await apiClient.fetchOverview();
    final bankConnections = await apiClient.fetchBankConnections();
    final rawCategories = await apiClient.fetchCategories();

    return AppSnapshot(
      bankConnections: _parseBankConnections(bankConnections),
      accounts: _parseAccounts(overview['accounts']),
      transactions: _parseTransactions(overview['transactions']),
      creditCardBills: _parseBills(overview['credit_card_bills']),
      loans: _parseLoans(overview['loans']),
      categories: _parseCategories(rawCategories),
    );
  }

  @override
  Future<List<AppCategory>> loadCategories() async {
    final raw = await apiClient.fetchCategories();
    return _parseCategories(raw);
  }

  @override
  Future<AppCategory> createCategory({required String name, required String icon, required String direction}) async {
    final json = await apiClient.createCategory(name: name, icon: icon, direction: direction);
    return _parseCategory(json);
  }

  @override
  Future<AppCategory> updateCategory({required String categoryId, required String name, required String icon}) async {
    final json = await apiClient.updateCategory(categoryId: categoryId, name: name, icon: icon);
    return _parseCategory(json);
  }

  @override
  Future<void> deleteCategory({required String categoryId}) async {
    await apiClient.deleteCategory(categoryId: categoryId);
  }

  @override
  Future<void> updateTransactionCategory({required String transactionId, required String? categoryId}) async {
    await apiClient.updateTransactionCategory(transactionId: transactionId, categoryId: categoryId);
  }

  @override
  Future<void> updateBillCategory({required String billId, required String? categoryId}) async {
    await apiClient.updateBillCategory(billId: billId, categoryId: categoryId);
  }
```

Add parsers:

```dart
  List<AppCategory> _parseCategories(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) {
      return _parseCategory(item.map((key, value) => MapEntry(key.toString(), value)));
    }).toList();
  }

  AppCategory _parseCategory(Map<String, dynamic> json) {
    return AppCategory(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      icon: json['icon']?.toString() ?? 'label',
      direction: json['direction']?.toString() ?? 'expense',
      isDefault: json['is_default'] == true,
    );
  }
```

Update `_parseTransactions` to include category fields:

```dart
      return AppTransaction(
        id: json['id']?.toString() ?? '',
        accountId: json['account_id']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        amount: _readDouble(json['amount']),
        date: _normalizeDate(json['txn_date'] ?? json['date']),
        type: json['type']?.toString() ?? '匯入',
        categoryId: json['category_id']?.toString(),
        categoryName: json['category_name']?.toString(),
        categoryIcon: json['category_icon']?.toString(),
      );
```

Update `_parseBills` similarly to include category fields.

- [ ] **Step 2: Update AppDataStore**

Add to `AppDataStore`:

```dart
  final List<AppCategory> _categories = [];
  List<AppCategory> get categories => List.unmodifiable(_categories);
```

Update `replaceAll` to accept categories:

```dart
  void replaceAll({
    required List<AppBankConnection> bankConnections,
    required List<AppAccount> accounts,
    required List<AppTransaction> transactions,
    required List<AppCreditCardBill> creditCardBills,
    required List<AppLoan> loans,
    required List<AppCategory> categories,
    bool notify = true,
  }) {
    // ... existing clear/addAll ...
    _categories
      ..clear()
      ..addAll(categories);
    // ...
  }
```

Update `_refreshFromRepository` to pass categories from snapshot.

Add store methods:

```dart
  List<AppCategory> categoriesForDirection(String direction) {
    return _categories.where((c) => c.direction == direction).toList();
  }

  Future<void> updateTransactionCategory(String txnId, String? categoryId) async {
    if (repository == null) return;
    await repository!.updateTransactionCategory(transactionId: txnId, categoryId: categoryId);
    await _refreshFromRepository(announceLoading: false, announceSuccess: false);
  }

  Future<void> updateBillCategory(String billId, String? categoryId) async {
    if (repository == null) return;
    await repository!.updateBillCategory(billId: billId, categoryId: categoryId);
    await _refreshFromRepository(announceLoading: false, announceSuccess: false);
  }

  Future<void> createCategory({required String name, required String icon, required String direction}) async {
    if (repository == null) return;
    await repository!.createCategory(name: name, icon: icon, direction: direction);
    final cats = await repository!.loadCategories();
    _categories..clear()..addAll(cats);
    notifyListeners();
  }

  Future<void> updateCategoryInfo({required String categoryId, required String name, required String icon}) async {
    if (repository == null) return;
    await repository!.updateCategory(categoryId: categoryId, name: name, icon: icon);
    final cats = await repository!.loadCategories();
    _categories..clear()..addAll(cats);
    notifyListeners();
  }

  Future<void> deleteCategory(String categoryId) async {
    if (repository == null) return;
    await repository!.deleteCategory(categoryId: categoryId);
    final cats = await repository!.loadCategories();
    _categories..clear()..addAll(cats);
    notifyListeners();
  }
```

- [ ] **Step 3: Verify compile**

Run: `cd app && flutter analyze lib/data/`

- [ ] **Step 4: Commit**

```bash
git add app/lib/data/
git commit -m "feat: category support in repository, store, and snapshot"
```

---

### Task 9: Flutter — Category picker in transaction detail bottom sheet

**Files:**
- Modify: `app/lib/pages/transactions_page.dart`

- [ ] **Step 1: Replace static category row with tappable category picker**

In `_showDetail` method, replace the existing `_DetailRow` for '分類' (around line 636-641) with:

```dart
                  // Category picker
                  GestureDetector(
                    onTap: () {
                      Navigator.pop(ctx);
                      _showCategoryPicker(context);
                    },
                    child: _DetailRow(
                      label: '分類',
                      value: txn.categoryName ?? '未分類',
                      isDark: isDark,
                      theme: theme,
                      trailing: Icon(
                        Icons.chevron_right,
                        size: 16,
                        color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                      ),
                    ),
                  ),
```

- [ ] **Step 2: Add _showCategoryPicker method**

Add to `_TransactionTile`:

```dart
  void _showCategoryPicker(BuildContext context) {
    final direction = txn.amount < 0 ? 'expense' : 'income';
    final cats = store.categoriesForDirection(direction);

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
                child: Text(
                  '選擇分類',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    // "未分類" option
                    ListTile(
                      leading: const Icon(Icons.label_off_outlined, size: 20),
                      title: Text('未分類', style: theme.textTheme.bodyMedium),
                      selected: txn.categoryId == null,
                      onTap: () {
                        Navigator.pop(ctx);
                        final isBill = txn.type == '信用卡';
                        if (isBill) {
                          store.updateBillCategory(txn.id.replaceFirst('cc_', ''), null);
                        } else {
                          store.updateTransactionCategory(txn.id, null);
                        }
                      },
                    ),
                    ...cats.map((cat) => ListTile(
                      leading: Icon(_iconFromName(cat.icon), size: 20),
                      title: Text(cat.name, style: theme.textTheme.bodyMedium),
                      selected: txn.categoryId == cat.id,
                      onTap: () {
                        Navigator.pop(ctx);
                        final isBill = txn.type == '信用卡';
                        if (isBill) {
                          store.updateBillCategory(txn.id.replaceFirst('cc_', ''), cat.id);
                        } else {
                          store.updateTransactionCategory(txn.id, cat.id);
                        }
                      },
                    )),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
```

- [ ] **Step 3: Add _iconFromName helper**

Add as a top-level function in the file:

```dart
IconData _iconFromName(String name) {
  const map = {
    'payments': Icons.payments,
    'emoji_events': Icons.emoji_events,
    'work_outline': Icons.work_outline,
    'savings': Icons.savings,
    'trending_up': Icons.trending_up,
    'home_work': Icons.home_work,
    'replay': Icons.replay,
    'account_balance': Icons.account_balance,
    'redeem': Icons.redeem,
    'casino': Icons.casino,
    'health_and_safety': Icons.health_and_safety,
    'add_circle_outline': Icons.add_circle_outline,
    'restaurant': Icons.restaurant,
    'checkroom': Icons.checkroom,
    'home': Icons.home,
    'directions_car': Icons.directions_car,
    'sports_esports': Icons.sports_esports,
    'local_hospital': Icons.local_hospital,
    'school': Icons.school,
    'subscriptions': Icons.subscriptions,
    'shopping_cart': Icons.shopping_cart,
    'spa': Icons.spa,
    'pets': Icons.pets,
    'devices': Icons.devices,
    'flight': Icons.flight,
    'shield': Icons.shield,
    'receipt_long': Icons.receipt_long,
    'volunteer_activism': Icons.volunteer_activism,
    'card_giftcard': Icons.card_giftcard,
    'more_horiz': Icons.more_horiz,
    'label': Icons.label,
  };
  return map[name] ?? Icons.label;
}
```

- [ ] **Step 4: Update _DetailRow to support trailing widget**

Add an optional `trailing` parameter to `_DetailRow` and render it after the value text.

- [ ] **Step 5: Verify compile**

Run: `cd app && flutter analyze lib/pages/transactions_page.dart`

- [ ] **Step 6: Commit**

```bash
git add app/lib/pages/transactions_page.dart
git commit -m "feat: category picker in transaction detail bottom sheet"
```

---

### Task 10: Flutter — Category management page in settings

**Files:**
- Create: `app/lib/pages/category_management_page.dart`
- Modify: `app/lib/pages/settings_page.dart`

- [ ] **Step 1: Create category management page**

Create `app/lib/pages/category_management_page.dart` with:
- Two tabs: 收入 / 支出 (using the same underline tab style from analytics)
- Each tab lists categories with icon + name
- Default categories show a lock icon, cannot be deleted
- "新增分類" button at bottom
- Swipe to delete (non-default only)
- Tap to edit name/icon

The page should include:
- `_CategoryManagementPage` StatefulWidget with tab state
- `_CategoryList` for each direction
- `_showAddCategoryDialog` — name input + icon grid picker
- `_showEditCategoryDialog` — same as add but pre-filled
- Reuse `_iconFromName` helper (move to a shared location or import)

- [ ] **Step 2: Add "分類管理" entry to settings page**

In `settings_page.dart`, add a new section or a ListTile that navigates to `CategoryManagementPage`:

```dart
ListTile(
  leading: const Icon(Icons.category_outlined),
  title: const Text('分類管理'),
  subtitle: const Text('管理收入和支出分類'),
  trailing: const Icon(Icons.chevron_right, size: 18),
  onTap: () {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CategoryManagementPage()),
    );
  },
),
```

- [ ] **Step 3: Verify compile**

Run: `cd app && flutter analyze lib/pages/category_management_page.dart lib/pages/settings_page.dart`

- [ ] **Step 4: Commit**

```bash
git add app/lib/pages/category_management_page.dart app/lib/pages/settings_page.dart
git commit -m "feat: category management page in settings"
```

---

### Task 11: End-to-end verification

- [ ] **Step 1: Restart backend**

Run: `cd backend && go run ./cmd/server/main.go`

Verify: logs show "picabobook backend starting on :8080"

- [ ] **Step 2: Verify categories API**

Run: `curl -s http://localhost:8080/categories | python3 -m json.tool | head -30`

Expected: 30 default categories (12 income + 18 expense)

- [ ] **Step 3: Clear and re-sync to test auto-classification**

```bash
psql "postgres://picabobook:picabobook@localhost:5433/picabobook?sslmode=disable" -c "DELETE FROM transactions; DELETE FROM credit_card_bills; DELETE FROM loans; DELETE FROM sync_runs;"
```

Trigger sync from the app, then verify transactions have category_id populated:

```bash
curl -s http://localhost:8080/transactions | python3 -m json.tool | grep -A1 category_name | head -20
```

- [ ] **Step 4: Test category assignment from app**

Open the app → 交易明細 → tap a transaction → tap 分類 → select a category → verify it updates

- [ ] **Step 5: Test category management**

Settings → 分類管理 → add a custom category → verify it appears → delete it → verify removed

- [ ] **Step 6: Commit any fixes**

```bash
git add -A
git commit -m "fix: end-to-end verification fixes"
```
