package runner

import (
	"context"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"time"

	"github.com/pudi-hsiao/picabobook/backend/internal/store"
)

type ScraperRunner struct {
	store      *store.Store
	scraperDir string
	pythonBin  string
	backendURL string
}

func NewScraperRunner(dataStore *store.Store, scraperDir, pythonBin, backendURL string) *ScraperRunner {
	return &ScraperRunner{
		store:      dataStore,
		scraperDir: scraperDir,
		pythonBin:  pythonBin,
		backendURL: backendURL,
	}
}

func (r *ScraperRunner) Start(syncRunID, userEmail string) {
	go r.run(syncRunID, userEmail)
}

func (r *ScraperRunner) run(syncRunID, userEmail string) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
	defer cancel()

	input, err := r.store.LoadSyncRunExecutionInput(ctx, userEmail, syncRunID)
	if err != nil {
		log.Printf("load sync run execution input %s: %v", syncRunID, err)
		_ = r.store.MarkSyncRunFailed(context.Background(), userEmail, syncRunID, err.Error())
		return
	}

	if input.IDNumber == "" || input.Username == "" || input.Password == "" {
		_ = r.store.MarkSyncRunFailed(context.Background(), userEmail, syncRunID, "missing bank credentials")
		return
	}

	if err := r.store.MarkSyncRunRunning(ctx, userEmail, syncRunID); err != nil {
		log.Printf("mark sync run running %s: %v", syncRunID, err)
		return
	}

	cmd := exec.CommandContext(
		ctx,
		r.pythonPath(),
		"-m",
		"bank_scraper",
		"--bank",
		input.BankCode,
		"--id",
		input.IDNumber,
		"--username",
		input.Username,
		"--password",
		input.Password,
		"--backend-url",
		r.backendURL,
		"--sync-run-id",
		syncRunID,
		"--user-email",
		input.UserEmail,
	)
	cmd.Dir = r.scraperDir
	cmd.Env = append(os.Environ(),
		"PYTHONPATH="+filepath.Join(r.scraperDir, "src"),
	)

	output, err := cmd.CombinedOutput()
	if err != nil {
		// Check if the scraper already submitted results before the process failed/timed out.
		run, getErr := r.store.GetSyncRun(context.Background(), userEmail, syncRunID)
		if getErr == nil && run.Status == "completed" {
			log.Printf("scraper sync run %s: process error but results already submitted", syncRunID)
			return
		}
		summary := fmt.Sprintf("scraper failed: %v", err)
		if len(output) > 0 {
			summary = fmt.Sprintf("%s | %s", summary, string(output))
		}
		log.Printf("scraper sync run %s failed: %s", syncRunID, summary)
		_ = r.store.MarkSyncRunFailed(context.Background(), userEmail, syncRunID, truncate(summary, 1000))
		return
	}

	// Scraper exited successfully — verify it actually submitted the result.
	// If the sync run is still 'running', the result POST likely failed.
	run, err := r.store.GetSyncRun(context.Background(), userEmail, syncRunID)
	if err == nil && run.Status == "running" {
		summary := "scraper exited normally but did not submit result"
		if len(output) > 0 {
			summary = fmt.Sprintf("%s | %s", summary, string(output))
		}
		log.Printf("scraper sync run %s: %s", syncRunID, summary)
		_ = r.store.MarkSyncRunFailed(context.Background(), userEmail, syncRunID, truncate(summary, 1000))
		return
	}

	log.Printf("scraper sync run %s completed", syncRunID)
}

func (r *ScraperRunner) pythonPath() string {
	if r.pythonBin != "" {
		if filepath.IsAbs(r.pythonBin) {
			return r.pythonBin
		}
		return filepath.Join(r.scraperDir, r.pythonBin)
	}
	return filepath.Join(r.scraperDir, ".venv", "bin", "python")
}

func truncate(text string, limit int) string {
	if len(text) <= limit {
		return text
	}
	return text[:limit]
}
