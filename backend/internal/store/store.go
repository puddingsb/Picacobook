package store

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/v5/stdlib"

	backenddb "github.com/pudi-hsiao/picabobook/backend/db"
	"github.com/pudi-hsiao/picabobook/backend/internal/secure"
)

const fallbackUserEmail = "demo@picabobook.local"
const (
	categoryMatchScopeNone    = "none"
	categoryMatchScopeExact   = "exact"
	categoryMatchScopeSimilar = "similar"
)

var ErrNotFound = errors.New("not found")

type Store struct {
	db    *sql.DB
	codec *secure.CredentialCodec
}

type CreateBankConnectionParams struct {
	BankCode    string
	DisplayName string
	Credentials map[string]any
}

type UpdateBankConnectionParams struct {
	BankCode    string
	DisplayName string
	Credentials map[string]any
}

type TransactionFilter struct {
	AccountID string
	From      *time.Time
	To        *time.Time
	Limit     int
}

type AnalyticsFilter struct {
	From *time.Time
	To   *time.Time
}

type BankConnection struct {
	ID            string  `json:"id"`
	BankCode      string  `json:"bank_code"`
	DisplayName   string  `json:"display_name"`
	Status        string  `json:"status"`
	LastSyncAt    *string `json:"last_sync_at"`
	CreatedAt     string  `json:"created_at"`
	UpdatedAt     string  `json:"updated_at"`
	CredentialsOK bool    `json:"credentials_ok"`
	SortOrder     int     `json:"sort_order"`
}

type SyncRun struct {
	ID               string  `json:"id"`
	BankConnectionID string  `json:"bank_connection_id"`
	Status           string  `json:"status"`
	StartedAt        *string `json:"started_at"`
	FinishedAt       *string `json:"finished_at"`
	ErrorSummary     *string `json:"error_summary"`
	CreatedAt        string  `json:"created_at"`
}

type Account struct {
	ID               string   `json:"id"`
	BankConnectionID string   `json:"bank_connection_id"`
	BankCode         string   `json:"bank_code"`
	Name             string   `json:"name"`
	Type             string   `json:"type"`
	Currency         string   `json:"currency"`
	Balance          float64  `json:"balance"`
	CreditLimit      *float64 `json:"credit_limit"`
	AvailableCredit  *float64 `json:"available_credit"`
	AccountNumber    string   `json:"account_number"`
	SortOrder        int      `json:"sort_order"`
}

type Transaction struct {
	ID                string  `json:"id"`
	AccountID         string  `json:"account_id"`
	Description       string  `json:"description"`
	Amount            float64 `json:"amount"`
	Balance           float64 `json:"balance"`
	Currency          string  `json:"currency"`
	TxnDate           string  `json:"txn_date"`
	Type              string  `json:"type"`
	RawText           string  `json:"raw_text"`
	CategoryID        *string `json:"category_id"`
	CategoryName      *string `json:"category_name"`
	CategoryIcon      *string `json:"category_icon"`
	CategoryDirection *string `json:"category_direction"`
	CreatedAt         string  `json:"created_at"`
}

type CreditCardBill struct {
	ID                string  `json:"id"`
	AccountID         string  `json:"account_id"`
	Description       string  `json:"description"`
	Amount            float64 `json:"amount"`
	Currency          string  `json:"currency"`
	TransactionDate   string  `json:"transaction_date"`
	PostingDate       string  `json:"posting_date"`
	CardLastFour      string  `json:"card_last_four"`
	RawText           string  `json:"raw_text"`
	CategoryID        *string `json:"category_id"`
	CategoryName      *string `json:"category_name"`
	CategoryIcon      *string `json:"category_icon"`
	CategoryDirection *string `json:"category_direction"`
}

type Loan struct {
	ID           string  `json:"id"`
	AccountID    string  `json:"account_id"`
	Description  string  `json:"description"`
	Amount       float64 `json:"amount"`
	InterestRate float64 `json:"interest_rate"`
	MaturityDate string  `json:"maturity_date"`
	Currency     string  `json:"currency"`
	RawText      string  `json:"raw_text"`
}

type ExpenseLabelTotal struct {
	Label string  `json:"label"`
	Total float64 `json:"total"`
}

type Category struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Icon      string `json:"icon"`
	Color     string `json:"color"`
	Direction string `json:"direction"`
	IsDefault bool   `json:"is_default"`
	SortOrder int    `json:"sort_order"`
}

var defaultCategories = []struct {
	Name      string
	Icon      string
	Color     string
	Direction string
}{
	// Income (12)
	{"薪資", "payments", "FF4CAF50", "income"},
	{"獎金", "emoji_events", "FFFFC107", "income"},
	{"兼職", "work_outline", "FF66BB6A", "income"},
	{"利息所得", "savings", "FF26A69A", "income"},
	{"投資收益", "trending_up", "FF42A5F5", "income"},
	{"租金收入", "home_work", "FF8D6E63", "income"},
	{"退款", "replay", "FF78909C", "income"},
	{"政府補助", "account_balance", "FF5C6BC0", "income"},
	{"禮金", "redeem", "FFEC407A", "income"},
	{"中獎", "casino", "FFFF7043", "income"},
	{"保險理賠", "health_and_safety", "FF29B6F6", "income"},
	{"其他收入", "add_circle_outline", "FF9E9E9E", "income"},
	// Expense (18)
	{"飲食", "restaurant", "FFFF7043", "expense"},
	{"服飾", "checkroom", "FFAB47BC", "expense"},
	{"住家", "home", "FF5C6BC0", "expense"},
	{"交通", "directions_car", "FF42A5F5", "expense"},
	{"娛樂", "sports_esports", "FFEC407A", "expense"},
	{"醫療", "local_hospital", "FFEF5350", "expense"},
	{"教育", "school", "FF26C6DA", "expense"},
	{"訂閱", "subscriptions", "FF7E57C2", "expense"},
	{"日用品", "shopping_cart", "FF66BB6A", "expense"},
	{"美容保養", "spa", "FFF48FB1", "expense"},
	{"寵物", "pets", "FF8D6E63", "expense"},
	{"3C 電子", "devices", "FF78909C", "expense"},
	{"旅遊", "flight", "FF29B6F6", "expense"},
	{"保險", "shield", "FF26A69A", "expense"},
	{"稅費", "receipt_long", "FFFFA726", "expense"},
	{"捐款", "volunteer_activism", "FFEF5350", "expense"},
	{"人情禮金", "card_giftcard", "FFEC407A", "expense"},
	{"其他支出", "more_horiz", "FF9E9E9E", "expense"},
	// Transfer (16)
	{"電子票證加值", "contactless", "FF42A5F5", "transfer"},
	{"繳信用卡費", "credit_card", "FF5C6BC0", "transfer"},
	{"帳戶互轉", "swap_horiz", "FF26A69A", "transfer"},
	{"消費轉分期", "calendar_today", "FFAB47BC", "transfer"},
	{"信用卡刷退", "undo", "FF78909C", "transfer"},
	{"投資買賣", "show_chart", "FF66BB6A", "transfer"},
	{"外幣買賣", "currency_exchange", "FF29B6F6", "transfer"},
	{"轉定存", "lock", "FF8D6E63", "transfer"},
	{"定存到期", "lock_open", "FFFFA726", "transfer"},
	{"貸款繳納", "account_balance_wallet", "FF7E57C2", "transfer"},
	{"借款", "request_quote", "FFEF5350", "transfer"},
	{"算帳", "calculate", "FFEC407A", "transfer"},
	{"循環信貸", "autorenew", "FFFF7043", "transfer"},
	{"家電", "kitchen", "FF26C6DA", "transfer"},
	{"稅款暫存", "inventory", "FFF48FB1", "transfer"},
	{"公務費用", "business_center", "FF4CAF50", "transfer"},
}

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

type AnalyticsSummary struct {
	From             string              `json:"from"`
	To               string              `json:"to"`
	IncomeTotal      float64             `json:"income_total"`
	ExpenseTotal     float64             `json:"expense_total"`
	CreditCardTotal  float64             `json:"credit_card_total"`
	LoanTotal        float64             `json:"loan_total"`
	TopExpenseLabels []ExpenseLabelTotal `json:"top_expense_labels"`
}

type ScrapeTransaction struct {
	Date        string  `json:"date"`
	Description string  `json:"description"`
	Amount      float64 `json:"amount"`
	Balance     float64 `json:"balance"`
	Currency    string  `json:"currency"`
	RawText     string  `json:"raw_text"`
	AccountKey  string  `json:"account_key"`
}

type ScrapeCreditCardBill struct {
	TransactionDate string  `json:"transaction_date"`
	PostingDate     string  `json:"posting_date"`
	Description     string  `json:"description"`
	Amount          float64 `json:"amount"`
	Currency        string  `json:"currency"`
	CardLastFour    string  `json:"card_last_four"`
	RawText         string  `json:"raw_text"`
	AccountKey      string  `json:"account_key"`
}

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

type ScrapeLoan struct {
	Description  string  `json:"description"`
	Amount       float64 `json:"amount"`
	InterestRate float64 `json:"interest_rate"`
	MaturityDate string  `json:"maturity_date"`
	Currency     string  `json:"currency"`
	RawText      string  `json:"raw_text"`
	AccountKey   string  `json:"account_key"`
}

type ScrapeResult struct {
	Bank              string                   `json:"bank"`
	ScrapedAt         string                   `json:"scraped_at"`
	Transactions      []ScrapeTransaction      `json:"transactions"`
	CreditCardBills   []ScrapeCreditCardBill   `json:"credit_card_bills"`
	CreditCardSummary *ScrapeCreditCardSummary `json:"credit_card_summary"`
	Loans             []ScrapeLoan             `json:"loans"`
	Errors            []string                 `json:"errors"`
	DepositAccountNo  string                   `json:"deposit_account_no"`
	LoanAccountNo     string                   `json:"loan_account_no"`
	CreditCardNo      string                   `json:"credit_card_no"`
	DepositBalance    *float64                 `json:"deposit_balance"`
}

type SyncRunExecutionInput struct {
	SyncRunID   string
	UserEmail   string
	BankCode    string
	DisplayName string
	IDNumber    string
	Username    string
	Password    string
}

func Open(ctx context.Context, databaseURL, credentialKey string) (*Store, error) {
	db, err := sql.Open("pgx", databaseURL)
	if err != nil {
		return nil, fmt.Errorf("open postgres: %w", err)
	}

	db.SetConnMaxLifetime(30 * time.Minute)
	db.SetMaxIdleConns(5)
	db.SetMaxOpenConns(10)

	store := &Store{
		db:    db,
		codec: secure.NewCredentialCodec(credentialKey),
	}

	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("ping postgres: %w", err)
	}

	if err := store.migrate(ctx); err != nil {
		_ = db.Close()
		return nil, err
	}

	return store, nil
}

func (s *Store) Close() error {
	return s.db.Close()
}

func (s *Store) CreateBankConnection(ctx context.Context, userEmail string, params CreateBankConnectionParams) (BankConnection, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return BankConnection{}, err
	}

	encrypted, err := s.codec.EncryptJSON(params.Credentials)
	if err != nil {
		return BankConnection{}, err
	}

	row := s.db.QueryRowContext(ctx, `
		INSERT INTO bank_connections (
			user_id,
			bank_code,
			display_name,
			credential_encrypted,
			status
		)
		VALUES ($1, $2, $3, $4, 'active')
		RETURNING id::text, bank_code, display_name, status, last_sync_at, created_at, updated_at
	`, userID, params.BankCode, params.DisplayName, encrypted)

	return scanBankConnection(row, true)
}

func (s *Store) ListBankConnections(ctx context.Context, userEmail string) ([]BankConnection, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return nil, err
	}

	rows, err := s.db.QueryContext(ctx, `
		SELECT id::text, bank_code, display_name, status, last_sync_at, created_at, updated_at, sort_order
		FROM bank_connections
		WHERE user_id = $1
		ORDER BY sort_order ASC, created_at ASC
	`, userID)
	if err != nil {
		return nil, fmt.Errorf("list bank connections: %w", err)
	}
	defer rows.Close()

	items := make([]BankConnection, 0)
	for rows.Next() {
		item, err := scanBankConnectionWithSort(rows, true)
		if err != nil {
			return nil, err
		}
		items = append(items, item)
	}

	return items, rows.Err()
}

func (s *Store) UpdateBankConnection(ctx context.Context, userEmail, bankConnectionID string, params UpdateBankConnectionParams) (BankConnection, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return BankConnection{}, err
	}

	encrypted, err := s.codec.EncryptJSON(params.Credentials)
	if err != nil {
		return BankConnection{}, err
	}

	row := s.db.QueryRowContext(ctx, `
		UPDATE bank_connections
		SET
			bank_code = $3,
			display_name = $4,
			credential_encrypted = $5,
			status = 'active',
			updated_at = NOW()
		WHERE id = $1::uuid AND user_id = $2
		RETURNING id::text, bank_code, display_name, status, last_sync_at, created_at, updated_at
	`, bankConnectionID, userID, params.BankCode, params.DisplayName, encrypted)

	item, err := scanBankConnection(row, true)
	if errors.Is(err, sql.ErrNoRows) {
		return BankConnection{}, ErrNotFound
	}
	return item, err
}

func (s *Store) DeleteBankConnection(ctx context.Context, userEmail, bankConnectionID string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	result, err := s.db.ExecContext(ctx, `
		DELETE FROM bank_connections
		WHERE id = $1::uuid AND user_id = $2
	`, bankConnectionID, userID)
	if err != nil {
		return fmt.Errorf("delete bank connection: %w", err)
	}

	rows, _ := result.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) ReorderBankConnections(ctx context.Context, userEmail string, orderedIDs []string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}
	for i, id := range orderedIDs {
		if _, err := s.db.ExecContext(ctx, `
			UPDATE bank_connections SET sort_order = $1, updated_at = NOW()
			WHERE id = $2::uuid AND user_id = $3
		`, i, id, userID); err != nil {
			return fmt.Errorf("reorder bank connection: %w", err)
		}
	}
	return nil
}

func (s *Store) ReorderAccounts(ctx context.Context, userEmail string, orderedIDs []string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}
	for i, id := range orderedIDs {
		if _, err := s.db.ExecContext(ctx, `
			UPDATE accounts SET sort_order = $1, updated_at = NOW()
			WHERE id = $2::uuid AND user_id = $3
		`, i, id, userID); err != nil {
			return fmt.Errorf("reorder account: %w", err)
		}
	}
	return nil
}

func (s *Store) GetBankCode(ctx context.Context, bankConnectionID string) string {
	var bankCode string
	_ = s.db.QueryRowContext(ctx, `SELECT bank_code FROM bank_connections WHERE id = $1::uuid`, bankConnectionID).Scan(&bankCode)
	return bankCode
}

func (s *Store) CreateSyncRun(ctx context.Context, userEmail, bankConnectionID string) (SyncRun, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return SyncRun{}, err
	}

	row := s.db.QueryRowContext(ctx, `
		INSERT INTO sync_runs (user_id, bank_connection_id, status)
		SELECT $1, id, 'queued'
		FROM bank_connections
		WHERE id = $2::uuid AND user_id = $1
		RETURNING id::text, bank_connection_id::text, status, started_at, finished_at, error_summary, created_at
	`, userID, bankConnectionID)

	run, err := scanSyncRun(row)
	if errors.Is(err, sql.ErrNoRows) {
		return SyncRun{}, ErrNotFound
	}
	return run, err
}

func (s *Store) GetSyncRun(ctx context.Context, userEmail, syncRunID string) (SyncRun, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return SyncRun{}, err
	}

	row := s.db.QueryRowContext(ctx, `
		SELECT id::text, bank_connection_id::text, status, started_at, finished_at, error_summary, created_at
		FROM sync_runs
		WHERE id = $1::uuid AND user_id = $2
	`, syncRunID, userID)

	run, err := scanSyncRun(row)
	if errors.Is(err, sql.ErrNoRows) {
		return SyncRun{}, ErrNotFound
	}
	return run, err
}

func (s *Store) LoadSyncRunExecutionInput(ctx context.Context, userEmail, syncRunID string) (SyncRunExecutionInput, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return SyncRunExecutionInput{}, err
	}

	var (
		input     SyncRunExecutionInput
		blob      []byte
		createdBy string
	)
	row := s.db.QueryRowContext(ctx, `
		SELECT
			sr.id::text,
			u.email,
			bc.bank_code,
			bc.display_name,
			bc.credential_encrypted
		FROM sync_runs sr
		JOIN bank_connections bc ON bc.id = sr.bank_connection_id
		JOIN users u ON u.id = sr.user_id
		WHERE sr.id = $1::uuid AND sr.user_id = $2
	`, syncRunID, userID)
	if err := row.Scan(
		&input.SyncRunID,
		&createdBy,
		&input.BankCode,
		&input.DisplayName,
		&blob,
	); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return SyncRunExecutionInput{}, ErrNotFound
		}
		return SyncRunExecutionInput{}, fmt.Errorf("load sync run execution input: %w", err)
	}

	credentials := map[string]any{}
	if err := s.codec.DecryptJSON(blob, &credentials); err != nil {
		return SyncRunExecutionInput{}, err
	}

	input.UserEmail = createdBy
	input.IDNumber = normalizeIDNumber(stringifyCredential(credentials["id_number"]))
	input.Username = stringifyCredential(credentials["username"])
	input.Password = stringifyCredential(credentials["password"])
	return input, nil
}

func (s *Store) MarkSyncRunRunning(ctx context.Context, userEmail, syncRunID string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	result, err := s.db.ExecContext(ctx, `
		UPDATE sync_runs
		SET
			status = 'running',
			started_at = COALESCE(started_at, NOW())
		WHERE id = $1::uuid AND user_id = $2
	`, syncRunID, userID)
	if err != nil {
		return fmt.Errorf("mark sync run running: %w", err)
	}

	if rows, _ := result.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) MarkSyncRunFailed(ctx context.Context, userEmail, syncRunID, summary string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	result, err := s.db.ExecContext(ctx, `
		UPDATE sync_runs
		SET
			status = 'failed',
			started_at = COALESCE(started_at, NOW()),
			finished_at = NOW(),
			error_summary = $3
		WHERE id = $1::uuid AND user_id = $2
	`, syncRunID, userID, summary)
	if err != nil {
		return fmt.Errorf("mark sync run failed: %w", err)
	}

	if rows, _ := result.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) GetOverview(ctx context.Context, userEmail string) (Overview, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return Overview{}, err
	}

	accounts, err := s.listAccounts(ctx, userID)
	if err != nil {
		return Overview{}, err
	}

	transactions, err := s.ListTransactionsByUserID(ctx, userID, TransactionFilter{Limit: 500})
	if err != nil {
		return Overview{}, err
	}

	bills, err := s.listCreditCardBills(ctx, userID, 200)
	if err != nil {
		return Overview{}, err
	}

	loans, err := s.listLoans(ctx, userID)
	if err != nil {
		return Overview{}, err
	}

	billSummaries, err := s.ListBillSummaries(ctx, userEmail)
	if err != nil {
		return Overview{}, err
	}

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
				FROM transactions t
				JOIN accounts a ON a.id = t.account_id
				LEFT JOIN categories c ON c.id = t.category_id
				WHERE t.user_id = $1 AND t.txn_date >= date_trunc('month', CURRENT_DATE)::date AND t.excluded_at IS NULL
				  AND (c.direction IS NULL OR c.direction <> 'transfer')
				  AND a.type <> 'loan'
			), 0),
			COALESCE((
				SELECT ABS(SUM(CASE WHEN amount < 0 THEN amount ELSE 0 END))
				FROM transactions t
				JOIN accounts a ON a.id = t.account_id
				LEFT JOIN categories c ON c.id = t.category_id
				WHERE t.user_id = $1 AND t.txn_date >= date_trunc('month', CURRENT_DATE)::date AND t.excluded_at IS NULL
				  AND (c.direction IS NULL OR c.direction <> 'transfer')
				  AND a.type <> 'loan'
			), 0)
			+ COALESCE((
				SELECT SUM(b.amount)
				FROM credit_card_bills b
				LEFT JOIN categories c ON c.id = b.category_id
				WHERE b.user_id = $1 AND b.transaction_date >= date_trunc('month', CURRENT_DATE)::date AND b.excluded_at IS NULL
				  AND (c.direction IS NULL OR c.direction <> 'transfer')
			), 0),
			COALESCE((SELECT SUM(amount) FROM credit_card_bills WHERE user_id = $1 AND excluded_at IS NULL), 0),
			COALESCE((SELECT SUM(ABS(amount)) FROM loans WHERE user_id = $1), 0),
			COALESCE((SELECT SUM(balance) FROM latest_balances), 0)
			- COALESCE((SELECT SUM(ABS(amount)) FROM loans WHERE user_id = $1), 0)
	`, userID)

	var overview Overview
	overview.Accounts = accounts
	overview.Transactions = transactions
	overview.CreditCardBills = bills
	overview.Loans = loans
	overview.BillSummaries = billSummaries
	if err := row.Scan(
		&overview.MonthlyIncome,
		&overview.MonthlyExpense,
		&overview.CreditCardTotal,
		&overview.LoanTotal,
		&overview.NetWorthEstimate,
	); err != nil {
		return Overview{}, fmt.Errorf("load overview aggregates: %w", err)
	}

	return overview, nil
}

var categoryKeywords = []struct {
	Name      string
	Direction string
	Keywords  []string
}{
	{"薪資", "income", []string{"薪轉", "薪資", "salary"}},
	{"利息所得", "income", []string{"利息", "interest"}},
	{"投資收益", "income", []string{"股利", "配息", "dividend"}},
	{"退款", "income", []string{"退款", "refund"}},
	{"獎金", "income", []string{"獎金", "bonus"}},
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

func normalizeCategoryMatchText(text string) string {
	text = strings.ReplaceAll(text, "\u3000", " ")
	return strings.ToLower(strings.Join(strings.Fields(strings.TrimSpace(text)), " "))
}

func categoryDirectionForAmount(amount float64) string {
	if amount > 0 {
		return "income"
	}
	return "expense"
}

func matchCategoryID(ctx context.Context, db interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}, userID, description string, amount float64) *string {
	direction := categoryDirectionForAmount(amount)
	normalizedDescription := normalizeCategoryMatchText(description)
	if normalizedDescription != "" {
		var id string
		if err := db.QueryRowContext(ctx, `
			SELECT category_id::text
			FROM category_match_rules
			WHERE user_id = $1 AND direction = $2 AND match_type = 'exact' AND pattern = $3
			LIMIT 1
		`, userID, direction, normalizedDescription).Scan(&id); err == nil {
			return &id
		}
		if err := db.QueryRowContext(ctx, `
			SELECT category_id::text
			FROM category_match_rules
			WHERE user_id = $1 AND direction = $2 AND match_type = 'similar'
			  AND $3 LIKE '%' || pattern || '%'
			ORDER BY length(pattern) DESC, created_at DESC
			LIMIT 1
		`, userID, direction, normalizedDescription).Scan(&id); err == nil {
			return &id
		}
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
		WHERE user_id = $1 AND name = $2 AND direction = $3 LIMIT 1
	`, userID, matchedName, direction).Scan(&id); err != nil {
		return nil
	}
	return &id
}

func persistCategoryMatchRule(ctx context.Context, execer interface {
	ExecContext(ctx context.Context, query string, args ...any) (sql.Result, error)
}, userID string, categoryID *string, description string, amount float64, scope string) error {
	if categoryID == nil || strings.TrimSpace(*categoryID) == "" {
		return nil
	}

	matchType := strings.TrimSpace(strings.ToLower(scope))
	if matchType == "" || matchType == categoryMatchScopeNone {
		return nil
	}
	if matchType != categoryMatchScopeExact && matchType != categoryMatchScopeSimilar {
		return fmt.Errorf("invalid category match scope: %s", scope)
	}

	pattern := normalizeCategoryMatchText(description)
	if pattern == "" {
		return nil
	}

	if _, err := execer.ExecContext(ctx, `
		INSERT INTO category_match_rules (
			user_id,
			category_id,
			direction,
			match_type,
			pattern
		)
		VALUES ($1, $2::uuid, $3, $4, $5)
		ON CONFLICT (user_id, direction, match_type, pattern)
		DO UPDATE SET
			category_id = EXCLUDED.category_id
	`, userID, *categoryID, categoryDirectionForAmount(amount), matchType, pattern); err != nil {
		return fmt.Errorf("upsert category match rule: %w", err)
	}

	return nil
}

func (s *Store) CompleteSyncRun(ctx context.Context, userEmail, syncRunID string, result ScrapeResult) (SyncRun, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return SyncRun{}, err
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return SyncRun{}, fmt.Errorf("begin tx: %w", err)
	}
	defer func() {
		if err != nil {
			_ = tx.Rollback()
		}
	}()

	var (
		bankConnectionID string
		displayName      string
		bankCode         string
	)
	if err = tx.QueryRowContext(ctx, `
		SELECT id::text, display_name, bank_code
		FROM bank_connections
		WHERE id = (
			SELECT bank_connection_id
			FROM sync_runs
			WHERE id = $1::uuid AND user_id = $2
		)
	`, syncRunID, userID).Scan(&bankConnectionID, &displayName, &bankCode); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return SyncRun{}, ErrNotFound
		}
		return SyncRun{}, fmt.Errorf("load sync run connection: %w", err)
	}

	payload, err := json.Marshal(result)
	if err != nil {
		return SyncRun{}, fmt.Errorf("marshal scrape result: %w", err)
	}

	status := "success"
	if len(result.Errors) > 0 {
		status = "partial_success"
	}
	errorSummary := strings.Join(result.Errors, " | ")
	var errorSummaryValue any
	if strings.TrimSpace(errorSummary) == "" {
		errorSummaryValue = nil
	} else {
		errorSummaryValue = errorSummary
	}

	scrapedAt := parseTimestampOrNow(result.ScrapedAt)

	resolveAccountID := func(
		accountType string,
		cache map[string]string,
		keys ...string,
	) (string, error) {
		cacheKey := preferredScrapeAccountKey(keys...)
		if cacheKey == "" {
			cacheKey = "synthetic:" + accountType
		}
		if accountID, ok := cache[cacheKey]; ok {
			return accountID, nil
		}

		accountID, resolveErr := s.ensureSyntheticAccount(
			ctx,
			tx,
			userID,
			bankConnectionID,
			displayName,
			bankCode,
			accountType,
			cacheKey,
		)
		if resolveErr != nil {
			return "", resolveErr
		}
		cache[cacheKey] = accountID
		return accountID, nil
	}
	depositAccountIDs := make(map[string]string)
	if strings.TrimSpace(result.DepositAccountNo) != "" {
		depositAccountID, resolveErr := resolveAccountID(
			"deposit",
			depositAccountIDs,
			result.DepositAccountNo,
		)
		if resolveErr != nil {
			return SyncRun{}, resolveErr
		}
		if result.DepositBalance != nil {
			if _, err = tx.ExecContext(ctx, `
				UPDATE accounts SET balance = $1, updated_at = NOW() WHERE id = $2::uuid
			`, *result.DepositBalance, depositAccountID); err != nil {
				return SyncRun{}, fmt.Errorf("update deposit balance: %w", err)
			}
		}
	}
	cardAccountIDs := make(map[string]string)
	defaultCardAccountID := ""
	if strings.TrimSpace(result.CreditCardNo) != "" {
		defaultCardAccountID, err = resolveAccountID(
			"credit_card",
			cardAccountIDs,
			result.CreditCardNo,
		)
		if err != nil {
			return SyncRun{}, err
		}
	}
	loanAccountIDs := make(map[string]string)

	for _, item := range result.Transactions {
		depositAccountID, resolveErr := resolveAccountID(
			"deposit",
			depositAccountIDs,
			item.AccountKey,
			result.DepositAccountNo,
		)
		if resolveErr != nil {
			return SyncRun{}, resolveErr
		}
		catID := matchCategoryID(ctx, tx, userID, item.Description, item.Amount)
		if err = s.upsertTransaction(ctx, tx, userID, depositAccountID, syncRunID, item, catID); err != nil {
			return SyncRun{}, err
		}
	}
	for _, item := range result.CreditCardBills {
		cardAccountID, resolveErr := resolveAccountID(
			"credit_card",
			cardAccountIDs,
			item.AccountKey,
			item.CardLastFour,
			result.CreditCardNo,
		)
		if resolveErr != nil {
			return SyncRun{}, resolveErr
		}
		catID := matchCategoryID(ctx, tx, userID, item.Description, -item.Amount)
		if err = s.upsertCreditCardBill(ctx, tx, userID, cardAccountID, syncRunID, item, catID); err != nil {
			return SyncRun{}, err
		}
	}
	if result.CreditCardSummary != nil {
		if defaultCardAccountID == "" {
			for _, accountID := range cardAccountIDs {
				defaultCardAccountID = accountID
				break
			}
		}
		if defaultCardAccountID == "" {
			defaultCardAccountID, err = resolveAccountID(
				"credit_card",
				cardAccountIDs,
				result.CreditCardNo,
			)
			if err != nil {
				return SyncRun{}, err
			}
		}
		if _, err = tx.ExecContext(ctx, `
			UPDATE accounts
			SET
				credit_limit = $2,
				available_credit = $3,
				updated_at = NOW()
			WHERE id = $1::uuid
		`, defaultCardAccountID, result.CreditCardSummary.CreditLimit, result.CreditCardSummary.AvailableCredit); err != nil {
			return SyncRun{}, fmt.Errorf("update credit card summary: %w", err)
		}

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
			`, userID, bankConnectionID, defaultCardAccountID,
				*result.CreditCardSummary.TotalAmountDue, minPay, dueDateValue, stmtDate); err != nil {
				return SyncRun{}, fmt.Errorf("upsert bill summary: %w", err)
			}
		}
	}
	if len(result.Loans) > 0 {
		for _, item := range result.Loans {
			if _, err = resolveAccountID(
				"loan",
				loanAccountIDs,
				item.AccountKey,
				result.LoanAccountNo,
			); err != nil {
				return SyncRun{}, err
			}
		}
		for _, accountID := range loanAccountIDs {
			// Clear old loans per account before re-inserting.
			if _, err = tx.ExecContext(ctx, `
				DELETE FROM loans WHERE account_id = $1::uuid
			`, accountID); err != nil {
				return SyncRun{}, fmt.Errorf("clear old loans: %w", err)
			}
		}
	}
	for _, item := range result.Loans {
		loanAccountID, resolveErr := resolveAccountID(
			"loan",
			loanAccountIDs,
			item.AccountKey,
			result.LoanAccountNo,
		)
		if resolveErr != nil {
			return SyncRun{}, resolveErr
		}
		if err = s.upsertLoan(ctx, tx, userID, loanAccountID, syncRunID, item); err != nil {
			return SyncRun{}, err
		}
	}

	if _, err = tx.ExecContext(ctx, `
		UPDATE sync_runs
		SET
			status = $3,
			started_at = COALESCE(started_at, $4),
			finished_at = $4,
			error_summary = $5,
			raw_result_json = $6
		WHERE id = $1::uuid AND user_id = $2
	`, syncRunID, userID, status, scrapedAt, errorSummaryValue, payload); err != nil {
		return SyncRun{}, fmt.Errorf("update sync run: %w", err)
	}

	if _, err = tx.ExecContext(ctx, `
		UPDATE bank_connections
		SET
			last_sync_at = $3,
			updated_at = NOW()
		WHERE id = $1::uuid AND user_id = $2
	`, bankConnectionID, userID, scrapedAt); err != nil {
		return SyncRun{}, fmt.Errorf("update bank connection last_sync_at: %w", err)
	}

	row := tx.QueryRowContext(ctx, `
		SELECT id::text, bank_connection_id::text, status, started_at, finished_at, error_summary, created_at
		FROM sync_runs
		WHERE id = $1::uuid AND user_id = $2
	`, syncRunID, userID)
	run, err := scanSyncRun(row)
	if err != nil {
		return SyncRun{}, fmt.Errorf("reload sync run: %w", err)
	}

	if err = tx.Commit(); err != nil {
		return SyncRun{}, fmt.Errorf("commit sync run: %w", err)
	}

	return run, nil
}

func (s *Store) ListTransactions(ctx context.Context, userEmail string, filter TransactionFilter) ([]Transaction, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return nil, err
	}

	return s.ListTransactionsByUserID(ctx, userID, filter)
}

func (s *Store) GetAnalyticsSummary(ctx context.Context, userEmail string, filter AnalyticsFilter) (AnalyticsSummary, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return AnalyticsSummary{}, err
	}

	args := []any{userID}
	argIndex := 2

	transactionWhere, args, argIndex := buildDateRangeWhere("txn_date", filter.From, filter.To, args, argIndex)
	billWhere, args, argIndex := buildDateRangeWhere("transaction_date", filter.From, filter.To, args, argIndex)

	transferExclude := "AND NOT EXISTS (SELECT 1 FROM categories c WHERE c.id = category_id AND c.direction = 'transfer')"
	loanExclude := "AND NOT EXISTS (SELECT 1 FROM accounts a WHERE a.id = account_id AND a.type = 'loan')"
	row := s.db.QueryRowContext(ctx, fmt.Sprintf(`
		SELECT
			COALESCE((SELECT SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END) FROM transactions WHERE %s %s %s), 0),
			COALESCE((SELECT ABS(SUM(CASE WHEN amount < 0 THEN amount ELSE 0 END)) FROM transactions WHERE %s %s %s), 0),
			COALESCE((SELECT SUM(amount) FROM credit_card_bills WHERE %s %s), 0),
			COALESCE((SELECT SUM(ABS(amount)) FROM loans WHERE user_id = $1), 0)
	`, transactionWhere, transferExclude, loanExclude, transactionWhere, transferExclude, loanExclude, billWhere, transferExclude), args...)

	summary := AnalyticsSummary{
		From: formatDate(filter.From),
		To:   formatDate(filter.To),
	}
	if err := row.Scan(
		&summary.IncomeTotal,
		&summary.ExpenseTotal,
		&summary.CreditCardTotal,
		&summary.LoanTotal,
	); err != nil {
		return AnalyticsSummary{}, fmt.Errorf("analytics summary totals: %w", err)
	}

	topArgs := []any{userID}
	topTransactionWhere, topArgs, nextArgIndex := buildDateRangeWhere("txn_date", filter.From, filter.To, topArgs, 2)
	topBillWhere, topArgs, _ := buildDateRangeWhere("transaction_date", filter.From, filter.To, topArgs, nextArgIndex)

	rows, err := s.db.QueryContext(ctx, fmt.Sprintf(`
		WITH expense_lines AS (
			SELECT description, ABS(amount) AS total
			FROM transactions
			WHERE %s AND amount < 0
			  AND NOT EXISTS (SELECT 1 FROM categories c WHERE c.id = category_id AND c.direction = 'transfer')
			  AND NOT EXISTS (SELECT 1 FROM accounts a WHERE a.id = account_id AND a.type = 'loan')
			UNION ALL
			SELECT description, amount AS total
			FROM credit_card_bills
			WHERE %s
			  AND NOT EXISTS (SELECT 1 FROM categories c WHERE c.id = category_id AND c.direction = 'transfer')
		)
		SELECT description, SUM(total) AS total
		FROM expense_lines
		GROUP BY description
		ORDER BY total DESC, description ASC
		LIMIT 5
	`, topTransactionWhere, topBillWhere), topArgs...)
	if err != nil {
		return AnalyticsSummary{}, fmt.Errorf("analytics top labels: %w", err)
	}
	defer rows.Close()

	for rows.Next() {
		var item ExpenseLabelTotal
		if err := rows.Scan(&item.Label, &item.Total); err != nil {
			return AnalyticsSummary{}, fmt.Errorf("scan expense label: %w", err)
		}
		summary.TopExpenseLabels = append(summary.TopExpenseLabels, item)
	}

	return summary, rows.Err()
}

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

func (s *Store) migrate(ctx context.Context) error {
	if _, err := s.db.ExecContext(ctx, backenddb.Schema); err != nil {
		return fmt.Errorf("run schema migration: %w", err)
	}
	return nil
}

func (s *Store) ensureDefaultCategories(ctx context.Context, userID string) error {
	var count int
	if err := s.db.QueryRowContext(ctx, `
		SELECT COUNT(*) FROM categories WHERE user_id = $1 AND is_default = TRUE
	`, userID).Scan(&count); err != nil {
		return fmt.Errorf("count default categories: %w", err)
	}

	if count >= len(defaultCategories) {
		// All defaults exist. Update colors/icons in case they changed.
		for i, cat := range defaultCategories {
			if _, err := s.db.ExecContext(ctx, `
				UPDATE categories SET icon = $4, color = $5, sort_order = $6
				WHERE user_id = $1 AND name = $2 AND direction = $3 AND is_default = TRUE
			`, userID, cat.Name, cat.Direction, cat.Icon, cat.Color, i); err != nil {
				return fmt.Errorf("update default category %s: %w", cat.Name, err)
			}
		}
		return nil
	}

	// Insert missing defaults — ON CONFLICT prevents race condition duplicates
	for i, cat := range defaultCategories {
		if _, err := s.db.ExecContext(ctx, `
			INSERT INTO categories (user_id, name, icon, color, direction, is_default, sort_order)
			VALUES ($1, $2, $3, $4, $5, TRUE, $6)
			ON CONFLICT (user_id, name, direction) DO NOTHING
		`, userID, cat.Name, cat.Icon, cat.Color, cat.Direction, i); err != nil {
			return fmt.Errorf("seed default category %s: %w", cat.Name, err)
		}
	}
	return nil
}

func (s *Store) ListCategories(ctx context.Context, userEmail string) ([]Category, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return nil, err
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT id::text, name, icon, color, direction, is_default, sort_order
		FROM categories WHERE user_id = $1
		ORDER BY direction, sort_order, created_at
	`, userID)
	if err != nil {
		return nil, fmt.Errorf("list categories: %w", err)
	}
	defer rows.Close()
	var items []Category
	for rows.Next() {
		var c Category
		if err := rows.Scan(&c.ID, &c.Name, &c.Icon, &c.Color, &c.Direction, &c.IsDefault, &c.SortOrder); err != nil {
			return nil, fmt.Errorf("scan category: %w", err)
		}
		items = append(items, c)
	}
	return items, rows.Err()
}

func (s *Store) CreateCategory(ctx context.Context, userEmail, name, icon, color, direction string) (Category, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return Category{}, err
	}
	var c Category
	if err := s.db.QueryRowContext(ctx, `
		INSERT INTO categories (user_id, name, icon, color, direction, sort_order)
		VALUES ($1, $2, $3, $4, $5, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM categories WHERE user_id = $1 AND direction = $5))
		ON CONFLICT (user_id, name, direction) DO UPDATE SET color = EXCLUDED.color
		RETURNING id::text, name, icon, color, direction, is_default, sort_order
	`, userID, name, icon, color, direction).Scan(&c.ID, &c.Name, &c.Icon, &c.Color, &c.Direction, &c.IsDefault, &c.SortOrder); err != nil {
		return Category{}, fmt.Errorf("create category: %w", err)
	}
	return c, nil
}

func (s *Store) UpdateCategory(ctx context.Context, userEmail, categoryID, name, icon, color string) (Category, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return Category{}, err
	}
	var c Category
	if err := s.db.QueryRowContext(ctx, `
		UPDATE categories SET name = $3, icon = $4, color = $5
		WHERE id = $1::uuid AND user_id = $2
		RETURNING id::text, name, icon, color, direction, is_default, sort_order
	`, categoryID, userID, name, icon, color).Scan(&c.ID, &c.Name, &c.Icon, &c.Color, &c.Direction, &c.IsDefault, &c.SortOrder); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return Category{}, ErrNotFound
		}
		return Category{}, fmt.Errorf("update category: %w", err)
	}
	return c, nil
}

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

func (s *Store) UpdateTransactionCategory(ctx context.Context, userEmail, txnID string, categoryID *string, futureMatchScope string) error {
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

	var (
		description string
		amount      float64
	)
	if err = tx.QueryRowContext(ctx, `
		UPDATE transactions
		SET category_id = $3::uuid
		WHERE id = $1::uuid AND user_id = $2
		RETURNING description, amount
	`, txnID, userID, categoryID).Scan(&description, &amount); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return ErrNotFound
		}
		return fmt.Errorf("update transaction category: %w", err)
	}

	if err = persistCategoryMatchRule(ctx, tx, userID, categoryID, description, amount, futureMatchScope); err != nil {
		return err
	}

	if err = tx.Commit(); err != nil {
		return fmt.Errorf("commit tx: %w", err)
	}
	return nil
}

func (s *Store) UpdateBillCategory(ctx context.Context, userEmail, billID string, categoryID *string, futureMatchScope string) error {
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

	var (
		description string
		amount      float64
	)
	if err = tx.QueryRowContext(ctx, `
		UPDATE credit_card_bills
		SET category_id = $3::uuid
		WHERE id = $1::uuid AND user_id = $2
		RETURNING description, amount
	`, billID, userID, categoryID).Scan(&description, &amount); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return ErrNotFound
		}
		return fmt.Errorf("update bill category: %w", err)
	}

	if err = persistCategoryMatchRule(ctx, tx, userID, categoryID, description, -amount, futureMatchScope); err != nil {
		return err
	}

	if err = tx.Commit(); err != nil {
		return fmt.Errorf("commit tx: %w", err)
	}
	return nil
}

type CreateManualAccountParams struct {
	Name string `json:"name"`
	Type string `json:"type"`
}

func (s *Store) CreateManualAccount(ctx context.Context, userEmail string, params CreateManualAccountParams) (Account, error) {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return Account{}, err
	}

	accountType := params.Type
	if accountType == "" {
		accountType = "deposit"
	}

	var item Account
	err = s.db.QueryRowContext(ctx, `
		INSERT INTO accounts (user_id, external_account_key, name, type, currency)
		VALUES ($1, 'manual:' || gen_random_uuid()::text, $2, $3, 'TWD')
		RETURNING id::text, name, type, currency
	`, userID, params.Name, accountType).Scan(&item.ID, &item.Name, &item.Type, &item.Currency)
	if err != nil {
		return Account{}, fmt.Errorf("create manual account: %w", err)
	}
	return item, nil
}

func (s *Store) DeleteManualAccount(ctx context.Context, userEmail string, accountID string) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}
	result, err := s.db.ExecContext(ctx, `
		DELETE FROM accounts WHERE id = $1::uuid AND user_id = $2 AND bank_connection_id IS NULL
	`, accountID, userID)
	if err != nil {
		return fmt.Errorf("delete manual account: %w", err)
	}
	rows, _ := result.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}

type CreateManualTransactionParams struct {
	AccountID   string  `json:"account_id"`
	Description string  `json:"description"`
	Amount      float64 `json:"amount"`
	Date        string  `json:"date"`
	CategoryID  *string `json:"category_id"`
}

func (s *Store) CreateManualTransaction(ctx context.Context, userEmail string, params CreateManualTransactionParams) error {
	userID, err := s.ensureUserID(ctx, userEmail)
	if err != nil {
		return err
	}

	dateValue, err := parseDate(params.Date)
	if err != nil {
		return fmt.Errorf("parse transaction date: %w", err)
	}

	_, err = s.db.ExecContext(ctx, `
		INSERT INTO transactions (
			user_id, account_id, external_txn_key,
			txn_date, description, amount, balance, currency, raw_text, category_id
		)
		VALUES ($1, $2::uuid, 'manual:' || gen_random_uuid()::text,
			$3, $4, $5, 0, 'TWD', $4, $6::uuid)
	`, userID, params.AccountID, dateValue, params.Description, params.Amount, params.CategoryID)
	if err != nil {
		return fmt.Errorf("create manual transaction: %w", err)
	}
	return nil
}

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
		return "", fmt.Errorf("ensure default categories: %w", err)
	}

	return userID, nil
}

func (s *Store) listAccounts(ctx context.Context, userID string) ([]Account, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT
			a.id::text,
			COALESCE(a.bank_connection_id::text, ''),
			COALESCE(bc.bank_code, ''),
			a.name,
			a.type,
			a.currency,
			a.credit_limit,
			a.available_credit,
			CASE
				WHEN a.bank_connection_id IS NULL THEN
					COALESCE((SELECT SUM(t.amount) FROM transactions t WHERE t.account_id = a.id AND t.excluded_at IS NULL), 0)
				ELSE
					COALESCE(a.balance, (
						SELECT t.balance FROM transactions t
						WHERE t.account_id = a.id AND t.excluded_at IS NULL
						ORDER BY t.txn_date DESC, t.ctid ASC
						LIMIT 1
					), 0)
			END,
			a.external_account_key,
			a.sort_order
		FROM accounts a
		LEFT JOIN bank_connections bc ON bc.id = a.bank_connection_id
		WHERE a.user_id = $1
		  AND (
		    a.bank_connection_id IS NULL
		    OR a.type = 'deposit' AND EXISTS (SELECT 1 FROM transactions t WHERE t.account_id = a.id)
		    OR a.type = 'credit_card' AND (
		      a.credit_limit IS NOT NULL
		      OR EXISTS (SELECT 1 FROM credit_card_bills b WHERE b.account_id = a.id)
		    )
		    OR a.type = 'loan' AND EXISTS (SELECT 1 FROM loans l WHERE l.account_id = a.id)
		  )
		ORDER BY a.sort_order ASC, a.created_at ASC
	`, userID)
	if err != nil {
		return nil, fmt.Errorf("list accounts: %w", err)
	}
	defer rows.Close()

	accounts := make([]Account, 0)
	for rows.Next() {
		var item Account
		var creditLimit sql.NullFloat64
		var availableCredit sql.NullFloat64
		if err := rows.Scan(
			&item.ID,
			&item.BankConnectionID,
			&item.BankCode,
			&item.Name,
			&item.Type,
			&item.Currency,
			&creditLimit,
			&availableCredit,
			&item.Balance,
			&item.AccountNumber,
			&item.SortOrder,
		); err != nil {
			return nil, fmt.Errorf("scan account: %w", err)
		}
		if creditLimit.Valid {
			value := creditLimit.Float64
			item.CreditLimit = &value
		}
		if availableCredit.Valid {
			value := availableCredit.Float64
			item.AvailableCredit = &value
		}
		if strings.HasPrefix(item.AccountNumber, "synthetic:") {
			item.AccountNumber = ""
		} else {
			item.AccountNumber = strings.ReplaceAll(item.AccountNumber, "-", "")
		}
		accounts = append(accounts, item)
	}

	return accounts, rows.Err()
}

func (s *Store) ListTransactionsByUserID(ctx context.Context, userID string, filter TransactionFilter) ([]Transaction, error) {
	var builder strings.Builder
	args := []any{userID}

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
			c.icon,
			c.direction,
			t.created_at
		FROM transactions t
		LEFT JOIN categories c ON c.id = t.category_id
		WHERE t.user_id = $1 AND t.excluded_at IS NULL
	`)

	if filter.AccountID != "" {
		args = append(args, filter.AccountID)
		builder.WriteString(fmt.Sprintf(" AND t.account_id = $%d::uuid", len(args)))
	}
	if filter.From != nil {
		args = append(args, filter.From.Format(time.DateOnly))
		builder.WriteString(fmt.Sprintf(" AND t.txn_date >= $%d::date", len(args)))
	}
	if filter.To != nil {
		args = append(args, filter.To.Format(time.DateOnly))
		builder.WriteString(fmt.Sprintf(" AND t.txn_date <= $%d::date", len(args)))
	}

	builder.WriteString(" ORDER BY t.txn_date DESC, t.created_at DESC")
	if filter.Limit > 0 {
		args = append(args, filter.Limit)
		builder.WriteString(fmt.Sprintf(" LIMIT $%d", len(args)))
	}

	rows, err := s.db.QueryContext(ctx, builder.String(), args...)
	if err != nil {
		return nil, fmt.Errorf("list transactions: %w", err)
	}
	defer rows.Close()

	transactions := make([]Transaction, 0)
	for rows.Next() {
		var (
			item              Transaction
			date              time.Time
			createdAt         time.Time
			categoryID        sql.NullString
			categoryName      sql.NullString
			categoryIcon      sql.NullString
			categoryDirection sql.NullString
		)
		if err := rows.Scan(
			&item.ID,
			&item.AccountID,
			&item.Description,
			&item.Amount,
			&item.Balance,
			&item.Currency,
			&date,
			&item.RawText,
			&categoryID,
			&categoryName,
			&categoryIcon,
			&categoryDirection,
			&createdAt,
		); err != nil {
			return nil, fmt.Errorf("scan transaction: %w", err)
		}
		item.TxnDate = date.Format(time.DateOnly)
		item.Type = "匯入"
		item.CategoryID = formatNullString(categoryID)
		item.CategoryName = formatNullString(categoryName)
		item.CategoryIcon = formatNullString(categoryIcon)
		item.CategoryDirection = formatNullString(categoryDirection)
		item.CreatedAt = createdAt.UTC().Format(time.RFC3339)
		transactions = append(transactions, item)
	}

	return transactions, rows.Err()
}

func (s *Store) listCreditCardBills(ctx context.Context, userID string, limit int) ([]CreditCardBill, error) {
	query := `
		SELECT
			b.id::text,
			b.account_id::text,
			b.description,
			b.amount,
			b.currency,
			b.transaction_date,
			b.posting_date,
			b.card_last_four,
			b.raw_text,
			b.category_id::text,
			c.name,
			c.icon,
			c.direction
		FROM credit_card_bills b
		LEFT JOIN categories c ON c.id = b.category_id
		WHERE b.user_id = $1 AND b.excluded_at IS NULL
		ORDER BY b.posting_date DESC, b.created_at DESC
	`
	args := []any{userID}
	if limit > 0 {
		query += " LIMIT $2"
		args = append(args, limit)
	}

	rows, err := s.db.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, fmt.Errorf("list credit card bills: %w", err)
	}
	defer rows.Close()

	bills := make([]CreditCardBill, 0)
	for rows.Next() {
		var (
			item              CreditCardBill
			transactionDate   time.Time
			postingDate       time.Time
			categoryID        sql.NullString
			categoryName      sql.NullString
			categoryIcon      sql.NullString
			categoryDirection sql.NullString
		)
		if err := rows.Scan(
			&item.ID,
			&item.AccountID,
			&item.Description,
			&item.Amount,
			&item.Currency,
			&transactionDate,
			&postingDate,
			&item.CardLastFour,
			&item.RawText,
			&categoryID,
			&categoryName,
			&categoryIcon,
			&categoryDirection,
		); err != nil {
			return nil, fmt.Errorf("scan credit card bill: %w", err)
		}
		item.TransactionDate = transactionDate.Format(time.DateOnly)
		item.PostingDate = postingDate.Format(time.DateOnly)
		item.CategoryID = formatNullString(categoryID)
		item.CategoryName = formatNullString(categoryName)
		item.CategoryIcon = formatNullString(categoryIcon)
		item.CategoryDirection = formatNullString(categoryDirection)
		bills = append(bills, item)
	}

	return bills, rows.Err()
}

func (s *Store) listLoans(ctx context.Context, userID string) ([]Loan, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT
			id::text,
			account_id::text,
			description,
			amount,
			COALESCE(interest_rate, 0),
			maturity_date,
			currency,
			raw_text
		FROM loans
		WHERE user_id = $1
		ORDER BY created_at DESC
	`, userID)
	if err != nil {
		return nil, fmt.Errorf("list loans: %w", err)
	}
	defer rows.Close()

	loans := make([]Loan, 0)
	for rows.Next() {
		var (
			item         Loan
			maturityDate sql.NullTime
		)
		if err := rows.Scan(
			&item.ID,
			&item.AccountID,
			&item.Description,
			&item.Amount,
			&item.InterestRate,
			&maturityDate,
			&item.Currency,
			&item.RawText,
		); err != nil {
			return nil, fmt.Errorf("scan loan: %w", err)
		}
		if maturityDate.Valid {
			item.MaturityDate = maturityDate.Time.Format(time.DateOnly)
		}
		loans = append(loans, item)
	}

	return loans, rows.Err()
}

func scanBankConnection(row interface {
	Scan(dest ...any) error
}, credentialsOK bool) (BankConnection, error) {
	var (
		item      BankConnection
		lastSync  sql.NullTime
		createdAt time.Time
		updatedAt time.Time
	)

	if err := row.Scan(
		&item.ID,
		&item.BankCode,
		&item.DisplayName,
		&item.Status,
		&lastSync,
		&createdAt,
		&updatedAt,
	); err != nil {
		return BankConnection{}, err
	}

	item.CreatedAt = createdAt.UTC().Format(time.RFC3339)
	item.UpdatedAt = updatedAt.UTC().Format(time.RFC3339)
	item.LastSyncAt = formatNullTime(lastSync)
	item.CredentialsOK = credentialsOK
	return item, nil
}

func scanBankConnectionWithSort(row interface {
	Scan(dest ...any) error
}, credentialsOK bool) (BankConnection, error) {
	var (
		item      BankConnection
		lastSync  sql.NullTime
		createdAt time.Time
		updatedAt time.Time
	)

	if err := row.Scan(
		&item.ID,
		&item.BankCode,
		&item.DisplayName,
		&item.Status,
		&lastSync,
		&createdAt,
		&updatedAt,
		&item.SortOrder,
	); err != nil {
		return BankConnection{}, err
	}

	item.CreatedAt = createdAt.UTC().Format(time.RFC3339)
	item.UpdatedAt = updatedAt.UTC().Format(time.RFC3339)
	item.LastSyncAt = formatNullTime(lastSync)
	item.CredentialsOK = credentialsOK
	return item, nil
}

func scanSyncRun(row interface {
	Scan(dest ...any) error
}) (SyncRun, error) {
	var (
		item       SyncRun
		startedAt  sql.NullTime
		finishedAt sql.NullTime
		errorText  sql.NullString
		createdAt  time.Time
	)

	if err := row.Scan(
		&item.ID,
		&item.BankConnectionID,
		&item.Status,
		&startedAt,
		&finishedAt,
		&errorText,
		&createdAt,
	); err != nil {
		return SyncRun{}, err
	}

	item.StartedAt = formatNullTime(startedAt)
	item.FinishedAt = formatNullTime(finishedAt)
	item.ErrorSummary = formatNullString(errorText)
	item.CreatedAt = createdAt.UTC().Format(time.RFC3339)
	return item, nil
}

func buildDateRangeWhere(column string, from, to *time.Time, args []any, argIndex int) (string, []any, int) {
	clauses := []string{"user_id = $1", "excluded_at IS NULL"}
	if from != nil {
		args = append(args, from.Format(time.DateOnly))
		clauses = append(clauses, fmt.Sprintf("%s >= $%d::date", column, argIndex))
		argIndex++
	}
	if to != nil {
		args = append(args, to.Format(time.DateOnly))
		clauses = append(clauses, fmt.Sprintf("%s <= $%d::date", column, argIndex))
		argIndex++
	}
	return strings.Join(clauses, " AND "), args, argIndex
}

func formatNullTime(value sql.NullTime) *string {
	if !value.Valid {
		return nil
	}
	text := value.Time.UTC().Format(time.RFC3339)
	return &text
}

func formatNullString(value sql.NullString) *string {
	if !value.Valid || strings.TrimSpace(value.String) == "" {
		return nil
	}
	text := value.String
	return &text
}

func formatDate(value *time.Time) string {
	if value == nil {
		return ""
	}
	return value.Format(time.DateOnly)
}

func (s *Store) ensureSyntheticAccount(
	ctx context.Context,
	tx *sql.Tx,
	userID string,
	bankConnectionID string,
	displayName string,
	bankCode string,
	accountType string,
	accountNumber string,
) (string, error) {
	syntheticKey := "synthetic:" + accountType
	validAcctNo := accountNumber != "" &&
		!strings.Contains(accountNumber, "object") &&
		!strings.Contains(accountNumber, "{") &&
		!strings.Contains(accountNumber, "[")

	externalKey := syntheticKey
	if validAcctNo {
		externalKey = accountNumber
		_, _ = tx.ExecContext(ctx, `
			UPDATE accounts
			SET external_account_key = $1, updated_at = NOW()
			WHERE bank_connection_id = $2::uuid
			  AND type = $3
			  AND external_account_key = $4
			  AND NOT EXISTS (
				SELECT 1
				FROM accounts existing
				WHERE existing.bank_connection_id = $2::uuid
				  AND existing.external_account_key = $1
			  )
		`, externalKey, bankConnectionID, accountType, syntheticKey)
	} else {
		// If the bank doesn't expose a real account number, keep reusing the
		// existing real account for this type to avoid synthetic duplicates.
		var existingID string
		_ = tx.QueryRowContext(ctx, `
			SELECT id::text FROM accounts
			WHERE bank_connection_id = $1::uuid AND type = $2
			  AND external_account_key != $3
			LIMIT 1
		`, bankConnectionID, accountType, syntheticKey).Scan(&existingID)

		if existingID != "" {
			name := displayName + " " + syntheticAccountSuffix(accountType)
			_, _ = tx.ExecContext(ctx, `
				UPDATE accounts SET name = $1, last_seen_at = NOW(), updated_at = NOW()
				WHERE id = $2::uuid
			`, name, existingID)
			_, _ = tx.ExecContext(ctx, `
				DELETE FROM accounts
				WHERE bank_connection_id = $1::uuid AND type = $2
				  AND external_account_key = $3
			`, bankConnectionID, accountType, syntheticKey)
			return existingID, nil
		}
	}
	name := displayName + " " + syntheticAccountSuffix(accountType)

	var accountID string
	if err := tx.QueryRowContext(ctx, `
		INSERT INTO accounts (
			user_id,
			bank_connection_id,
			external_account_key,
			name,
			type,
			currency,
			last_seen_at
		)
		VALUES ($1, $2::uuid, $3, $4, $5, 'TWD', NOW())
		ON CONFLICT (bank_connection_id, external_account_key)
		DO UPDATE SET
			name = EXCLUDED.name,
			type = EXCLUDED.type,
			last_seen_at = EXCLUDED.last_seen_at,
			updated_at = NOW()
		RETURNING id::text
	`, userID, bankConnectionID, externalKey, name, accountType).Scan(&accountID); err != nil {
		return "", fmt.Errorf("ensure %s account for %s: %w", accountType, bankCode, err)
	}

	return accountID, nil
}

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
			user_id,
			account_id,
			sync_run_id,
			external_txn_key,
			txn_date,
			description,
			amount,
			balance,
			currency,
			raw_text,
			category_id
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
		WHERE transactions.excluded_at IS NULL
	`, userID, accountID, syncRunID, hashKey(
		item.Date,
		item.Description,
		item.Amount,
		item.RawText,
	), dateValue, item.Description, item.Amount, item.Balance, emptyCurrency(item.Currency), item.RawText, categoryID); err != nil {
		return fmt.Errorf("upsert transaction: %w", err)
	}
	if err := updateAccountCurrency(ctx, tx, accountID, item.Currency); err != nil {
		return err
	}
	return nil
}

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
			user_id,
			account_id,
			sync_run_id,
			external_bill_key,
			transaction_date,
			posting_date,
			description,
			amount,
			currency,
			card_last_four,
			raw_text,
			category_id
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
		WHERE credit_card_bills.excluded_at IS NULL
	`, userID, accountID, syncRunID, hashKey(
		item.TransactionDate,
		item.PostingDate,
		item.Description,
		item.Amount,
		item.CardLastFour,
		item.RawText,
	), transactionDate, postingDate, item.Description, item.Amount, emptyCurrency(item.Currency), item.CardLastFour, item.RawText, categoryID); err != nil {
		return fmt.Errorf("upsert credit card bill: %w", err)
	}
	if err := updateAccountCurrency(ctx, tx, accountID, item.Currency); err != nil {
		return err
	}
	return nil
}

func (s *Store) upsertLoan(
	ctx context.Context,
	tx *sql.Tx,
	userID string,
	accountID string,
	syncRunID string,
	item ScrapeLoan,
) error {
	var maturityDate any
	if strings.TrimSpace(item.MaturityDate) != "" {
		dateValue, err := parseDate(item.MaturityDate)
		if err != nil {
			return fmt.Errorf("parse loan maturity date: %w", err)
		}
		maturityDate = dateValue
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO loans (
			user_id,
			account_id,
			sync_run_id,
			external_loan_key,
			description,
			amount,
			interest_rate,
			maturity_date,
			currency,
			raw_text
		)
		VALUES ($1, $2::uuid, $3::uuid, $4, $5, $6, $7, $8, $9, $10)
		ON CONFLICT (account_id, external_loan_key)
		DO UPDATE SET
			sync_run_id = EXCLUDED.sync_run_id,
			description = EXCLUDED.description,
			amount = EXCLUDED.amount,
			interest_rate = EXCLUDED.interest_rate,
			maturity_date = EXCLUDED.maturity_date,
			currency = EXCLUDED.currency,
			raw_text = EXCLUDED.raw_text
	`, userID, accountID, syncRunID, hashKey(
		item.Description,
		item.Amount,
		item.MaturityDate,
	), item.Description, item.Amount, item.InterestRate, maturityDate, emptyCurrency(item.Currency), item.RawText); err != nil {
		return fmt.Errorf("upsert loan: %w", err)
	}
	if err := updateAccountCurrency(ctx, tx, accountID, item.Currency); err != nil {
		return err
	}
	return nil
}

func parseDate(raw string) (time.Time, error) {
	text := strings.TrimSpace(raw)
	for _, layout := range []string{"2006-01-02", "2006/01/02", time.RFC3339} {
		if value, err := time.Parse(layout, text); err == nil {
			return value, nil
		}
	}
	return time.Time{}, fmt.Errorf("unsupported date format: %q", raw)
}

func parseTimestampOrNow(raw string) time.Time {
	text := strings.TrimSpace(raw)
	if text == "" {
		return time.Now().UTC()
	}
	for _, layout := range []string{time.RFC3339, time.RFC3339Nano, "2006-01-02 15:04:05"} {
		if value, err := time.Parse(layout, text); err == nil {
			return value.UTC()
		}
	}
	return time.Now().UTC()
}

func emptyCurrency(raw string) string {
	if strings.TrimSpace(raw) == "" {
		return "TWD"
	}
	return raw
}

func updateAccountCurrency(ctx context.Context, tx *sql.Tx, accountID string, raw string) error {
	currency := emptyCurrency(strings.ToUpper(strings.TrimSpace(raw)))
	if _, err := tx.ExecContext(ctx, `
		UPDATE accounts
		SET currency = $1, updated_at = NOW()
		WHERE id = $2::uuid
		  AND currency IS DISTINCT FROM $1
	`, currency, accountID); err != nil {
		return fmt.Errorf("update account currency: %w", err)
	}
	return nil
}

func syntheticAccountSuffix(accountType string) string {
	switch accountType {
	case "deposit":
		return "存款"
	case "credit_card":
		return "信用卡"
	case "loan":
		return "貸款"
	default:
		return accountType
	}
}

func hashKey(parts ...any) string {
	var builder strings.Builder
	for _, part := range parts {
		builder.WriteString(fmt.Sprintf("%v|", part))
	}
	sum := sha256.Sum256([]byte(builder.String()))
	return hex.EncodeToString(sum[:])
}

func preferredScrapeAccountKey(keys ...string) string {
	for _, key := range keys {
		if text := strings.TrimSpace(key); text != "" {
			return text
		}
	}
	return ""
}

func stringifyCredential(value any) string {
	return strings.TrimSpace(fmt.Sprintf("%v", value))
}

func normalizeIDNumber(value string) string {
	value = strings.ToUpper(strings.TrimSpace(value))
	value = strings.ReplaceAll(value, " ", "")
	return value
}
