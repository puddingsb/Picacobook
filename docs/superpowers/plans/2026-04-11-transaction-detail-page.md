# Transaction Detail Page Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the bottom-sheet transaction detail with a full-page detail view (MoneyBook style), and add soft-delete that prevents re-sync.

**Architecture:** Backend adds `excluded_at` column + DELETE endpoints for soft-delete. Frontend creates a new `TransactionDetailPage` with colored header, info list, and delete button. Sync upsert logic skips excluded records.

**Tech Stack:** Flutter (Dart), Go (net/http + database/sql), PostgreSQL

---

### Task 1: Database — Add `excluded_at` column

**Files:**
- Modify: `backend/db/schema.sql:58-95` (add ALTER statements at end of file)

- [ ] **Step 1: Add ALTER statements to schema.sql**

Append to the end of `backend/db/schema.sql`:

```sql
ALTER TABLE transactions ADD COLUMN IF NOT EXISTS excluded_at TIMESTAMPTZ;
ALTER TABLE credit_card_bills ADD COLUMN IF NOT EXISTS excluded_at TIMESTAMPTZ;
```

- [ ] **Step 2: Verify schema loads**

Run: `cd backend && go build ./...`
Expected: Build succeeds (schema is embedded and applied at startup via `s.migrate()`)

- [ ] **Step 3: Commit**

```bash
git add backend/db/schema.sql
git commit -m "feat: add excluded_at column to transactions and credit_card_bills"
```

---

### Task 2: Backend — Soft-delete endpoints and query filters

**Files:**
- Modify: `backend/internal/store/store.go` (add ExcludeTransaction, ExcludeCreditCardBill methods; update queries)
- Modify: `backend/internal/api/server.go` (add DELETE routes + handlers)

- [ ] **Step 1: Add `ExcludeTransaction` method to store**

Add to `backend/internal/store/store.go` after the `UpdateTransactionCategory` method:

```go
func (s *Store) ExcludeTransaction(ctx context.Context, userEmail string, transactionID string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	result, err := s.db.ExecContext(ctx, `
		UPDATE transactions SET excluded_at = NOW()
		WHERE id = $1::uuid AND user_id = $2 AND excluded_at IS NULL
	`, transactionID, userID)
	if err != nil {
		return fmt.Errorf("exclude transaction: %w", err)
	}
	rows, _ := result.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) ExcludeCreditCardBill(ctx context.Context, userEmail string, billID string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	result, err := s.db.ExecContext(ctx, `
		UPDATE credit_card_bills SET excluded_at = NOW()
		WHERE id = $1::uuid AND user_id = $2 AND excluded_at IS NULL
	`, billID, userID)
	if err != nil {
		return fmt.Errorf("exclude credit card bill: %w", err)
	}
	rows, _ := result.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}
```

- [ ] **Step 2: Add `excluded_at IS NULL` filter to `ListTransactionsByUserID`**

In `backend/internal/store/store.go`, in the `ListTransactionsByUserID` function (around line 1464), change:

```go
		WHERE t.user_id = $1
```

to:

```go
		WHERE t.user_id = $1 AND t.excluded_at IS NULL
```

- [ ] **Step 3: Add `excluded_at IS NULL` filter to `listCreditCardBills`**

In `backend/internal/store/store.go`, in the `listCreditCardBills` function (around line 1544), change:

```go
		WHERE b.user_id = $1
```

to:

```go
		WHERE b.user_id = $1 AND b.excluded_at IS NULL
```

- [ ] **Step 4: Add `excluded_at IS NULL` filter to GetOverview summary queries**

In `backend/internal/store/store.go`, in the `GetOverview` function (around line 604-632), the raw SQL has multiple subqueries referencing `transactions` and `credit_card_bills`. Add `AND excluded_at IS NULL` to each subquery's WHERE clause. Specifically update:

```go
	row := s.db.QueryRowContext(ctx, `
		WITH latest_balances AS (
			SELECT DISTINCT ON (a.id) COALESCE(t.balance, 0) AS balance
			FROM accounts a
			LEFT JOIN transactions t ON t.account_id = a.id AND t.excluded_at IS NULL
			WHERE a.user_id = $1 AND a.type = 'deposit'
			ORDER BY a.id, t.txn_date DESC, t.created_at DESC
		)
		SELECT
			COALESCE((
				SELECT SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END)
				FROM transactions
				WHERE user_id = $1 AND txn_date >= date_trunc('month', CURRENT_DATE)::date AND excluded_at IS NULL
			), 0),
			COALESCE((
				SELECT ABS(SUM(CASE WHEN amount < 0 THEN amount ELSE 0 END))
				FROM transactions
				WHERE user_id = $1 AND txn_date >= date_trunc('month', CURRENT_DATE)::date AND excluded_at IS NULL
			), 0)
			+ COALESCE((
				SELECT SUM(amount)
				FROM credit_card_bills
				WHERE user_id = $1 AND transaction_date >= date_trunc('month', CURRENT_DATE)::date AND excluded_at IS NULL
			), 0),
			COALESCE((SELECT SUM(amount) FROM credit_card_bills WHERE user_id = $1 AND excluded_at IS NULL), 0),
			COALESCE((SELECT SUM(ABS(amount)) FROM loans WHERE user_id = $1), 0),
			COALESCE((SELECT SUM(balance) FROM latest_balances), 0)
			- COALESCE((SELECT SUM(ABS(amount)) FROM loans WHERE user_id = $1), 0)
	`, userID)
```

- [ ] **Step 5: Add `excluded_at IS NULL` filter to `GetAnalyticsSummary`**

In `GetAnalyticsSummary` (around line 941-981), add `AND excluded_at IS NULL` to the WHERE clauses built by `buildDateRangeWhere` results. The easiest approach: after each `buildDateRangeWhere` call for transactions, append ` AND excluded_at IS NULL` to the where string:

In the summary query (around line 941-947), change to:
```go
	row := s.db.QueryRowContext(ctx, fmt.Sprintf(`
		SELECT
			COALESCE((SELECT SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END) FROM transactions WHERE %s AND excluded_at IS NULL), 0),
			COALESCE((SELECT ABS(SUM(CASE WHEN amount < 0 THEN amount ELSE 0 END)) FROM transactions WHERE %s AND excluded_at IS NULL), 0),
			COALESCE((SELECT SUM(amount) FROM credit_card_bills WHERE %s AND excluded_at IS NULL), 0),
			COALESCE((SELECT SUM(ABS(amount)) FROM loans WHERE user_id = $1), 0)
	`, transactionWhere, transactionWhere, billWhere), args...)
```

In the top expense labels query (around line 966-981), change to:
```go
	rows, err := s.db.QueryContext(ctx, fmt.Sprintf(`
		WITH expense_lines AS (
			SELECT description, ABS(amount) AS total
			FROM transactions
			WHERE %s AND amount < 0 AND excluded_at IS NULL
			UNION ALL
			SELECT description, amount AS total
			FROM credit_card_bills
			WHERE %s AND excluded_at IS NULL
		)
		SELECT description, SUM(total) AS total
		FROM expense_lines
		GROUP BY description
		ORDER BY total DESC, description ASC
		LIMIT 5
	`, topTransactionWhere, topBillWhere), topArgs...)
```

- [ ] **Step 6: Update upsert to skip excluded records**

In `upsertTransaction` (around line 1807), add a WHERE clause to the ON CONFLICT DO UPDATE:

Change:
```go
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
```

To:
```go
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
		WHERE transactions.excluded_at IS NULL
```

In `upsertCreditCardBill` (around line 1863), similarly add:

Change:
```go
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
```

To:
```go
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
		WHERE credit_card_bills.excluded_at IS NULL
```

- [ ] **Step 7: Add API routes and handlers**

In `backend/internal/api/server.go`, add two new routes in the `NewServer` function (around line 87):

```go
	mux.HandleFunc("DELETE /transactions/{id}", server.handleDeleteTransaction)
	mux.HandleFunc("DELETE /credit-card-bills/{id}", server.handleDeleteCreditCardBill)
```

Add handlers:

```go
func (s *Server) handleDeleteTransaction(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.ExcludeTransaction(ctx, s.userEmail(r), r.PathValue("id")); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"deleted": true})
}

func (s *Server) handleDeleteCreditCardBill(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.ExcludeCreditCardBill(ctx, s.userEmail(r), r.PathValue("id")); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"deleted": true})
}
```

- [ ] **Step 8: Build and verify**

Run: `cd backend && go build ./...`
Expected: Build succeeds

- [ ] **Step 9: Commit**

```bash
git add backend/internal/store/store.go backend/internal/api/server.go
git commit -m "feat: add soft-delete endpoints and exclude filtered records from queries"
```

---

### Task 3: Flutter — API client + repository + store delete methods

**Files:**
- Modify: `app/lib/services/backend_api.dart` (add deleteTransaction, deleteCreditCardBill)
- Modify: `app/lib/data/app_repository.dart` (add abstract + impl methods)
- Modify: `app/lib/data/app_data.dart` (add deleteTransactionPermanently method)

- [ ] **Step 1: Add delete methods to `BackendApiClient`**

In `app/lib/services/backend_api.dart`, add after the `updateBillCategory` method (around line 155):

```dart
  Future<void> deleteTransaction({required String transactionId}) async {
    final uri = baseUri.resolve('/transactions/$transactionId');
    final response = await _httpClient.delete(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<void> deleteCreditCardBill({required String billId}) async {
    final uri = baseUri.resolve('/credit-card-bills/$billId');
    final response = await _httpClient.delete(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Backend request failed with status ${response.statusCode}: ${response.body}',
      );
    }
  }
```

- [ ] **Step 2: Add abstract methods to `AppRepository`**

In `app/lib/data/app_repository.dart`, add to the `AppRepository` abstract class (around line 95):

```dart
  Future<void> deleteTransaction({required String transactionId});
  Future<void> deleteCreditCardBill({required String billId});
```

- [ ] **Step 3: Implement in `BackendAppRepository`**

In `app/lib/data/app_repository.dart`, add to the `BackendAppRepository` class (after `updateBillCategory`, around line 247):

```dart
  @override
  Future<void> deleteTransaction({required String transactionId}) async {
    await apiClient.deleteTransaction(transactionId: transactionId);
  }

  @override
  Future<void> deleteCreditCardBill({required String billId}) async {
    await apiClient.deleteCreditCardBill(billId: billId);
  }
```

- [ ] **Step 4: Add `excludeTransaction` method to `AppDataStore`**

In `app/lib/data/app_data.dart`, add after the existing `removeTransaction` method (around line 535):

```dart
  Future<void> excludeTransaction(String itemId) async {
    if (repository == null) return;
    final isBill = itemId.startsWith('cc_');
    if (isBill) {
      final realId = itemId.replaceFirst('cc_', '');
      await repository!.deleteCreditCardBill(billId: realId);
      _creditCardBills.removeWhere((b) => b.id == realId);
    } else {
      await repository!.deleteTransaction(transactionId: itemId);
      _transactions.removeWhere((t) => t.id == itemId);
    }
    notifyListeners();
  }
```

- [ ] **Step 5: Verify build**

Run: `cd app && flutter analyze`
Expected: No errors

- [ ] **Step 6: Commit**

```bash
git add app/lib/services/backend_api.dart app/lib/data/app_repository.dart app/lib/data/app_data.dart
git commit -m "feat: add Flutter soft-delete API client, repository, and store methods"
```

---

### Task 4: Flutter — Transaction Detail Page

**Files:**
- Create: `app/lib/pages/transaction_detail_page.dart`
- Modify: `app/lib/pages/transactions_page.dart` (change onTap to navigate, import new page)

- [ ] **Step 1: Create `TransactionDetailPage`**

Create `app/lib/pages/transaction_detail_page.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/app_data.dart';
import '../theme/colors.dart';

class TransactionDetailPage extends StatelessWidget {
  final AppTransaction txn;
  final String accountName;

  const TransactionDetailPage({
    super.key,
    required this.txn,
    required this.accountName,
  });

  @override
  Widget build(BuildContext context) {
    final store = AppData.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isExpense = txn.amount < 0;
    final headerColor = isExpense ? AppColors.expense : AppColors.income;
    final formatted = txn.amount
        .abs()
        .toStringAsFixed(0)
        .replaceAllMapped(
          RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
          (m) => '${m[1]},',
        );

    return Scaffold(
      body: Column(
        children: [
          // Colored header with AppBar
          Container(
            color: headerColor,
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  // AppBar row
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(
                            Icons.arrow_back,
                            color: Colors.white,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          onPressed: () => _confirmDelete(context, store),
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Category icon + name + amount
                  Padding(
                    padding: const EdgeInsets.only(
                      left: 20,
                      right: 20,
                      bottom: 24,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        GestureDetector(
                          onTap: () => _showCategoryPicker(context, store),
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              _iconFromName(txn.categoryIcon ?? 'label'),
                              color: headerColor,
                              size: 24,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                txn.categoryName ?? '未分類',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 14,
                                ),
                              ),
                              Text(
                                '\$ $formatted',
                                style: GoogleFonts.firaCode(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Info rows
          Expanded(
            child: Container(
              color: isDark
                  ? AppColors.darkBackground
                  : AppColors.lightBackground,
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  _InfoRow(
                    icon: Icons.account_balance,
                    label: '帳戶',
                    value: accountName,
                    isDark: isDark,
                    theme: theme,
                  ),
                  _InfoRow(
                    icon: Icons.calendar_today,
                    label: '日期',
                    value: txn.date,
                    isDark: isDark,
                    theme: theme,
                  ),
                  _InfoRow(
                    icon: Icons.notes,
                    label: '描述',
                    value: txn.description,
                    isDark: isDark,
                    theme: theme,
                  ),
                  if (txn.cardLastFour != null &&
                      txn.cardLastFour!.isNotEmpty)
                    _InfoRow(
                      icon: Icons.credit_card,
                      label: '卡號',
                      value: '**** ${txn.cardLastFour}',
                      isDark: isDark,
                      theme: theme,
                    ),
                  _InfoRow(
                    icon: Icons.sticky_note_2_outlined,
                    label: '備註',
                    value: '無',
                    isDark: isDark,
                    theme: theme,
                    muted: true,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmDelete(BuildContext context, AppDataStore store) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刪除交易'),
        content: const Text('確定要刪除這筆交易嗎？刪除後不會再同步回來'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await store.excludeTransaction(txn.id);
              if (context.mounted) {
                Navigator.pop(context, true);
              }
            },
            child: const Text('刪除'),
          ),
        ],
      ),
    );
  }

  void _showCategoryPicker(BuildContext context, AppDataStore store) {
    final direction = txn.amount < 0 ? 'expense' : 'income';
    final cats = store.categoriesForDirection(direction);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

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
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.label_off_outlined, size: 20),
                      title:
                          Text('未分類', style: theme.textTheme.bodyMedium),
                      selected: txn.categoryId == null,
                      onTap: () {
                        Navigator.pop(ctx);
                        if (txn.categoryId == null) return;
                        final isBill = txn.type == '信用卡';
                        if (isBill) {
                          store.updateBillCategory(
                            txn.id.replaceFirst('cc_', ''),
                            null,
                          );
                        } else {
                          store.updateTransactionCategory(txn.id, null);
                        }
                      },
                    ),
                    ...cats.map(
                      (cat) => ListTile(
                        leading: Icon(_iconFromName(cat.icon), size: 20),
                        title: Text(
                          cat.name,
                          style: theme.textTheme.bodyMedium,
                        ),
                        selected: txn.categoryId == cat.id,
                        onTap: () {
                          Navigator.pop(ctx);
                          if (txn.categoryId == cat.id) return;
                          final isBill = txn.type == '信用卡';
                          if (isBill) {
                            store.updateBillCategory(
                              txn.id.replaceFirst('cc_', ''),
                              cat.id,
                            );
                          } else {
                            store.updateTransactionCategory(
                              txn.id,
                              cat.id,
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool isDark;
  final ThemeData theme;
  final bool muted;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.isDark,
    required this.theme,
    this.muted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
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
            icon,
            size: 20,
            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
          ),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  color: isDark
                      ? AppColors.darkTextMuted
                      : AppColors.lightTextMuted,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 14,
                  color: muted
                      ? (isDark
                          ? AppColors.darkTextMuted
                          : AppColors.lightTextMuted)
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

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

- [ ] **Step 2: Update `transactions_page.dart` — change onTap to navigate**

In `app/lib/pages/transactions_page.dart`, add import at the top (after line 1):

```dart
import 'transaction_detail_page.dart';
```

Then in the `_TransactionTile` widget, change the `_showDetail` call in onTap (around line 581) from:

```dart
        onTap: () => _showDetail(context),
```

to:

```dart
        onTap: () async {
          final deleted = await Navigator.push<bool>(
            context,
            MaterialPageRoute(
              builder: (_) => TransactionDetailPage(
                txn: txn,
                accountName: store.accountName(txn.accountId),
              ),
            ),
          );
          if (deleted == true && context.mounted) {
            // Data already updated by excludeTransaction
          }
        },
```

- [ ] **Step 3: Also update Dismissible's onDismissed to use `excludeTransaction`**

In `app/lib/pages/transactions_page.dart`, change line 579 from:

```dart
      onDismissed: (_) => store.removeTransaction(txn.id),
```

to:

```dart
      onDismissed: (_) => store.excludeTransaction(txn.id),
```

- [ ] **Step 4: Verify build**

Run: `cd app && flutter analyze`
Expected: No errors

- [ ] **Step 5: Commit**

```bash
git add app/lib/pages/transaction_detail_page.dart app/lib/pages/transactions_page.dart
git commit -m "feat: add full-page transaction detail with soft-delete"
```

---

### Task 5: End-to-end verification

- [ ] **Step 1: Start backend**

Run: `cd backend && go run ./cmd/server`
Expected: Server starts and applies migration (adds `excluded_at` columns)

- [ ] **Step 2: Run Flutter app**

Run: `cd app && flutter run`
Expected: App launches

- [ ] **Step 3: Manual test — detail page**

1. Tap a transaction in the list
2. Verify full-page detail opens with colored header (red for expense, green for income)
3. Verify category icon, name, amount are displayed
4. Verify info rows: account, date, description, card number (if applicable), memo
5. Tap category icon — verify category picker opens
6. Tap back arrow — verify returns to list

- [ ] **Step 4: Manual test — soft delete**

1. Open a transaction detail
2. Tap trash icon → confirm delete
3. Verify returns to list and transaction is gone
4. Trigger a sync
5. Verify the deleted transaction does NOT reappear

- [ ] **Step 5: Manual test — swipe delete**

1. Swipe a transaction left
2. Confirm delete
3. Verify it calls the backend API (not just local remove)
