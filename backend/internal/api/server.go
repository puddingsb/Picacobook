package api

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/pudi-hsiao/picabobook/backend/internal/runner"
	"github.com/pudi-hsiao/picabobook/backend/internal/store"
)

type Server struct {
	store            *store.Store
	runner           *runner.ScraperRunner
	defaultUserEmail string
}

type createBankConnectionRequest struct {
	BankCode    string         `json:"bank_code"`
	DisplayName string         `json:"display_name"`
	Credentials map[string]any `json:"credentials"`
}

type createSyncRunRequest struct {
	BankConnectionID string `json:"bank_connection_id"`
}

type createCategoryRequest struct {
	Name      string `json:"name"`
	Icon      string `json:"icon"`
	Color     string `json:"color"`
	Direction string `json:"direction"`
}

type updateCategoryRequest struct {
	Name  string `json:"name"`
	Icon  string `json:"icon"`
	Color string `json:"color"`
}

type updateCategoryAssignmentRequest struct {
	CategoryID       *string `json:"category_id"`
	FutureMatchScope string  `json:"future_match_scope"`
}

type submitSyncResultRequest struct {
	Bank              string                         `json:"bank"`
	ScrapedAt         string                         `json:"scraped_at"`
	Transactions      []store.ScrapeTransaction      `json:"transactions"`
	CreditCardBills   []store.ScrapeCreditCardBill   `json:"credit_card_bills"`
	CreditCardSummary *store.ScrapeCreditCardSummary `json:"credit_card_summary"`
	Loans             []store.ScrapeLoan             `json:"loans"`
	Errors            []string                       `json:"errors"`
	DepositAccountNo  string                         `json:"deposit_account_no"`
	LoanAccountNo     string                         `json:"loan_account_no"`
	CreditCardNo      string                         `json:"credit_card_no"`
	DepositBalance    *float64                       `json:"deposit_balance"`
}

func NewServer(dataStore *store.Store, scraperRunner *runner.ScraperRunner, defaultUserEmail string) http.Handler {
	server := &Server{
		store:            dataStore,
		runner:           scraperRunner,
		defaultUserEmail: defaultUserEmail,
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", server.handleHealth)
	mux.HandleFunc("GET /bank-connections", server.handleListBankConnections)
	mux.HandleFunc("POST /bank-connections", server.handleCreateBankConnection)
	mux.HandleFunc("PUT /bank-connections/{id}", server.handleUpdateBankConnection)
	mux.HandleFunc("DELETE /bank-connections/{id}", server.handleDeleteBankConnection)
	mux.HandleFunc("PUT /bank-connections/reorder", server.handleReorderBankConnections)
	mux.HandleFunc("POST /sync-runs", server.handleCreateSyncRun)
	mux.HandleFunc("GET /sync-runs/{id}", server.handleGetSyncRun)
	mux.HandleFunc("POST /sync-runs/{id}/result", server.handleSubmitSyncResult)
	mux.HandleFunc("GET /overview", server.handleOverview)
	mux.HandleFunc("GET /transactions", server.handleTransactions)
	mux.HandleFunc("GET /analytics/summary", server.handleAnalyticsSummary)
	mux.HandleFunc("GET /categories", server.handleListCategories)
	mux.HandleFunc("POST /categories", server.handleCreateCategory)
	mux.HandleFunc("PUT /categories/{id}", server.handleUpdateCategory)
	mux.HandleFunc("DELETE /categories/{id}", server.handleDeleteCategory)
	mux.HandleFunc("PATCH /transactions/{id}/category", server.handleUpdateTransactionCategory)
	mux.HandleFunc("PATCH /credit-card-bills/{id}/category", server.handleUpdateBillCategory)
	mux.HandleFunc("DELETE /transactions/{id}", server.handleDeleteTransaction)
	mux.HandleFunc("DELETE /credit-card-bills/{id}", server.handleDeleteCreditCardBill)
	mux.HandleFunc("POST /accounts", server.handleCreateManualAccount)
	mux.HandleFunc("DELETE /accounts/{id}", server.handleDeleteManualAccount)
	mux.HandleFunc("PUT /accounts/reorder", server.handleReorderAccounts)
	mux.HandleFunc("POST /transactions", server.handleCreateManualTransaction)
	mux.HandleFunc("GET /bill-summaries", server.handleListBillSummaries)
	mux.HandleFunc("PATCH /bill-summaries/{id}/pay", server.handleMarkBillPaid)
	mux.HandleFunc("PATCH /bill-summaries/{id}/unpay", server.handleMarkBillUnpaid)
	return withCORS(mux)
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"status": "ok",
	})
}

func (s *Server) handleListBankConnections(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	items, err := s.store.ListBankConnections(ctx, s.userEmail(r))
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) handleCreateBankConnection(w http.ResponseWriter, r *http.Request) {
	var req createBankConnectionRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	if strings.TrimSpace(req.BankCode) == "" || strings.TrimSpace(req.DisplayName) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "missing_required_fields"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	item, err := s.store.CreateBankConnection(ctx, s.userEmail(r), store.CreateBankConnectionParams{
		BankCode:    req.BankCode,
		DisplayName: req.DisplayName,
		Credentials: req.Credentials,
	})
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusCreated, item)
}

func (s *Server) handleUpdateBankConnection(w http.ResponseWriter, r *http.Request) {
	var req createBankConnectionRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	if strings.TrimSpace(req.BankCode) == "" || strings.TrimSpace(req.DisplayName) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "missing_required_fields"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	item, err := s.store.UpdateBankConnection(ctx, s.userEmail(r), r.PathValue("id"), store.UpdateBankConnectionParams{
		BankCode:    req.BankCode,
		DisplayName: req.DisplayName,
		Credentials: req.Credentials,
	})
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, item)
}

func (s *Server) handleDeleteBankConnection(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.DeleteBankConnection(ctx, s.userEmail(r), r.PathValue("id")); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"deleted": true})
}

func (s *Server) handleCreateManualAccount(w http.ResponseWriter, r *http.Request) {
	var req store.CreateManualAccountParams
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	if strings.TrimSpace(req.Name) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "missing_name"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	item, err := s.store.CreateManualAccount(ctx, s.userEmail(r), req)
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusCreated, item)
}

func (s *Server) handleDeleteManualAccount(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.DeleteManualAccount(ctx, s.userEmail(r), r.PathValue("id")); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"deleted": true})
}

func (s *Server) handleCreateManualTransaction(w http.ResponseWriter, r *http.Request) {
	var req store.CreateManualTransactionParams
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.CreateManualTransaction(ctx, s.userEmail(r), req); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusCreated, map[string]any{"created": true})
}

func (s *Server) handleReorderBankConnections(w http.ResponseWriter, r *http.Request) {
	var req struct {
		IDs []string `json:"ids"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.ReorderBankConnections(ctx, s.userEmail(r), req.IDs); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"updated": true})
}

func (s *Server) handleReorderAccounts(w http.ResponseWriter, r *http.Request) {
	var req struct {
		IDs []string `json:"ids"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	if err := s.store.ReorderAccounts(ctx, s.userEmail(r), req.IDs); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"updated": true})
}

func (s *Server) handleCreateSyncRun(w http.ResponseWriter, r *http.Request) {
	var req createSyncRunRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	if strings.TrimSpace(req.BankConnectionID) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "missing_bank_connection_id"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	run, err := s.store.CreateSyncRun(ctx, s.userEmail(r), req.BankConnectionID)
	if err != nil {
		writeStoreError(w, err)
		return
	}

	// Skip scraper for import-only bank connections
	if s.runner != nil {
		bankCode := s.store.GetBankCode(ctx, req.BankConnectionID)
		if !strings.HasPrefix(bankCode, "import_") {
			s.runner.Start(run.ID, s.userEmail(r))
		}
	}

	writeJSON(w, http.StatusAccepted, run)
}

func (s *Server) handleGetSyncRun(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	run, err := s.store.GetSyncRun(ctx, s.userEmail(r), r.PathValue("id"))
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, run)
}

func (s *Server) handleSubmitSyncResult(w http.ResponseWriter, r *http.Request) {
	var req submitSyncResultRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()

	run, err := s.store.CompleteSyncRun(ctx, s.userEmail(r), r.PathValue("id"), store.ScrapeResult{
		Bank:              req.Bank,
		ScrapedAt:         req.ScrapedAt,
		Transactions:      req.Transactions,
		CreditCardBills:   req.CreditCardBills,
		CreditCardSummary: req.CreditCardSummary,
		Loans:             req.Loans,
		Errors:            req.Errors,
		DepositAccountNo:  req.DepositAccountNo,
		LoanAccountNo:     req.LoanAccountNo,
		CreditCardNo:      req.CreditCardNo,
		DepositBalance:    req.DepositBalance,
	})
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, run)
}

func (s *Server) handleOverview(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	overview, err := s.store.GetOverview(ctx, s.userEmail(r))
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, overview)
}

func (s *Server) handleTransactions(w http.ResponseWriter, r *http.Request) {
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

	items, err := s.store.ListTransactions(ctx, s.userEmail(r), store.TransactionFilter{
		AccountID: strings.TrimSpace(r.URL.Query().Get("account_id")),
		From:      from,
		To:        to,
		Limit:     200,
	})
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"items":      items,
		"account_id": strings.TrimSpace(r.URL.Query().Get("account_id")),
		"from":       formatDatePointer(from),
		"to":         formatDatePointer(to),
	})
}

func (s *Server) handleAnalyticsSummary(w http.ResponseWriter, r *http.Request) {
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

	summary, err := s.store.GetAnalyticsSummary(ctx, s.userEmail(r), store.AnalyticsFilter{
		From: from,
		To:   to,
	})
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, summary)
}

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
	if strings.TrimSpace(req.Name) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "missing_required_fields"})
		return
	}
	if req.Direction != "income" && req.Direction != "expense" && req.Direction != "transfer" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_direction"})
		return
	}
	if strings.TrimSpace(req.Icon) == "" {
		req.Icon = "label"
	}
	if strings.TrimSpace(req.Color) == "" {
		req.Color = "FF9E9E9E"
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	item, err := s.store.CreateCategory(ctx, s.userEmail(r), req.Name, req.Icon, req.Color, req.Direction)
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusCreated, item)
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
	if strings.TrimSpace(req.Color) == "" {
		req.Color = "FF9E9E9E"
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	item, err := s.store.UpdateCategory(ctx, s.userEmail(r), r.PathValue("id"), req.Name, req.Icon, req.Color)
	if err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, item)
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

	scope := strings.ToLower(strings.TrimSpace(req.FutureMatchScope))
	if scope == "" {
		scope = "none"
	}
	if scope != "none" && scope != "exact" && scope != "similar" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_future_match_scope"})
		return
	}
	if req.CategoryID == nil && scope != "none" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "future_match_requires_category"})
		return
	}

	if err := s.store.UpdateTransactionCategory(ctx, s.userEmail(r), r.PathValue("id"), req.CategoryID, scope); err != nil {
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

	scope := strings.ToLower(strings.TrimSpace(req.FutureMatchScope))
	if scope == "" {
		scope = "none"
	}
	if scope != "none" && scope != "exact" && scope != "similar" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_future_match_scope"})
		return
	}
	if req.CategoryID == nil && scope != "none" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "future_match_requires_category"})
		return
	}

	if err := s.store.UpdateBillCategory(ctx, s.userEmail(r), r.PathValue("id"), req.CategoryID, scope); err != nil {
		writeStoreError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"updated": true})
}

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

func (s *Server) userEmail(r *http.Request) string {
	email := strings.TrimSpace(r.Header.Get("X-User-Email"))
	if email != "" {
		return email
	}
	return s.defaultUserEmail
}

func parseDateQuery(r *http.Request, key string) (*time.Time, error) {
	raw := strings.TrimSpace(r.URL.Query().Get(key))
	if raw == "" {
		return nil, nil
	}
	value, err := time.Parse(time.DateOnly, raw)
	if err != nil {
		return nil, err
	}
	return &value, nil
}

func formatDatePointer(value *time.Time) string {
	if value == nil {
		return ""
	}
	return value.Format(time.DateOnly)
}

func writeStoreError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "not_found"})
	default:
		writeJSON(w, http.StatusInternalServerError, map[string]any{
			"error":   "internal_error",
			"message": err.Error(),
		})
	}
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func withCORS(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		origin := r.Header.Get("Origin")
		if isAllowedOrigin(origin) {
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Set("Vary", "Origin")
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type, X-User-Email")
			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
		}

		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}

		next.ServeHTTP(w, r)
	})
}

func isAllowedOrigin(origin string) bool {
	switch origin {
	case "":
		return false
	case "http://localhost:3000",
		"http://127.0.0.1:3000",
		"http://localhost:5000",
		"http://127.0.0.1:5000",
		"http://localhost:8000",
		"http://127.0.0.1:8000",
		"http://localhost:8081",
		"http://127.0.0.1:8081":
		return true
	default:
		return strings.HasPrefix(origin, "http://localhost:") ||
			strings.HasPrefix(origin, "http://127.0.0.1:")
	}
}
