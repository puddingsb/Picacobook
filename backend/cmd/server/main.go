package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"time"

	"github.com/pudi-hsiao/picabobook/backend/internal/api"
	"github.com/pudi-hsiao/picabobook/backend/internal/runner"
	"github.com/pudi-hsiao/picabobook/backend/internal/store"
)

func main() {
	addr := ":8080"
	databaseURL := getenv("DATABASE_URL", "postgres://picabobook:picabobook@localhost:5433/picabobook?sslmode=disable")
	masterKey := getenv("PICA_MASTER_KEY", "")
	defaultUserEmail := getenv("PICA_DEFAULT_USER_EMAIL", "demo@picabobook.local")
	scraperDir := getenv("PICA_SCRAPER_DIR", filepath.Clean("../scraper"))
	pythonBin := getenv("PICA_SCRAPER_PYTHON", ".venv/bin/python")
	backendURL := getenv("PICA_BACKEND_URL", "http://127.0.0.1:8080")

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	dataStore, err := store.Open(ctx, databaseURL, masterKey)
	if err != nil {
		log.Fatalf("open store: %v", err)
	}
	defer dataStore.Close()

	scraperRunner := runner.NewScraperRunner(
		dataStore,
		scraperDir,
		pythonBin,
		backendURL,
	)
	server := api.NewServer(dataStore, scraperRunner, defaultUserEmail)

	log.Printf("picabobook backend starting on %s", addr)
	log.Fatal(http.ListenAndServe(addr, server))
}

func getenv(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}
