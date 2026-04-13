# PicaboBook

Personal banking aggregator — sync all your bank accounts into one dashboard.

個人銀行帳戶聚合器 — 將所有銀行帳戶同步到一個儀表板。

## Why / 為什麼做這個

[Moneybook](https://www.moneybook.com.tw/) 是台灣很好用的銀行帳戶整合 App，但它開始收費了。既然核心需求就是「把所有銀行帳戶看在一起」，就乾脆用 AI 自己做一個。

PicaboBook 是完全 self-hosted 的替代方案 — 你的帳密只存在你自己的伺服器上，不經過任何第三方。

## Architecture / 架構

```
┌─────────────────────────────────────────────────────┐
│                    Caddy (HTTPS)                    │
│                  :80 / :443                         │
├──────────────────────┬──────────────────────────────┤
│  Static files (/)    │  Reverse proxy (/api/*)      │
│  Flutter Web SPA     │          │                   │
└──────────────────────┘          ▼                   │
                          ┌──────────────┐            │
                          │  Go Backend  │            │
                          │    :8080     │            │
                          └──────┬───────┘            │
                   ┌─────────────┼─────────────┐      │
                   ▼             ▼             ▼      │
            ┌──────────┐  ┌──────────┐  ┌──────────┐  │
            │PostgreSQL│  │ Python   │  │  Redis   │  │
            │  :5432   │  │ Scraper  │  │  :6379   │  │
            └──────────┘  │(Playwright)  └──────────┘  │
                          └──────────┘                │
└─────────────────────────────────────────────────────┘
```

| Component | Tech | Purpose |
|-----------|------|---------|
| **Frontend** | Flutter Web | SPA dashboard — accounts, transactions, analytics / SPA 儀表板 |
| **Backend** | Go (stdlib) | REST API, user management, sync orchestration / REST API 及同步管理 |
| **Scraper** | Python + Playwright | Headless browser bank automation + CAPTCHA OCR / 無頭瀏覽器銀行自動化 |
| **Database** | PostgreSQL 18 | Accounts, transactions, categories, credentials / 帳戶與交易資料 |
| **Proxy** | Caddy 2 | Auto HTTPS, static hosting, reverse proxy / 自動 HTTPS 與反向代理 |

## Supported Banks / 支援銀行

目前只支援開發者自己有帳戶的銀行。歡迎 PR 新增其他銀行 — 參考下方「Adding a New Bank」。

Only banks the developer personally uses are implemented. PRs for new banks are welcome — see "Adding a New Bank" below.

| Bank / 銀行 | Code | Deposits | Credit Card | Loans |
|------------|------|----------|-------------|-------|
| 台新銀行 Taishin | `taishin` | ✅ | ✅ | — |
| 玉山銀行 E.SUN | `esun` | ✅ | ✅ | ✅ |
| 永豐銀行 SinoPac | `sinopac` | ✅ | — | — |
| 元大銀行 Yuanta | `yuanta` | ✅ | — | ✅ |
| LINE Bank | `line_bank` | ✅ | — | — |
| 聯邦銀行 Union Bank | `union_bank` | — | ✅ | — |

## Quick Start — Production / 正式部署

### Prerequisites / 前置需求

- Docker & Docker Compose
- A domain name (for auto HTTPS) / 一個域名（用於自動 HTTPS）

### 1. Clone & configure / 複製並設定

```bash
git clone https://gitea.pudi-lab.com/Pudi-Lab/picabobook.git
cd picabobook
cp .env.example .env
```

Edit `.env`:

```bash
SITE_ADDRESS=picabobook.yourdomain.com
DB_PASSWORD=your-strong-password
PICA_MASTER_KEY=$(openssl rand -hex 32)
PICA_DEFAULT_USER_EMAIL=you@example.com
```

### 2. Deploy / 部署

```bash
docker compose -f docker-compose.prod.yml up -d --build
```

That's it. Caddy auto-provisions HTTPS via Let's Encrypt.

就這樣。Caddy 會自動透過 Let's Encrypt 申請 HTTPS 憑證。

### 3. Access / 存取

Open `https://picabobook.yourdomain.com` in your browser.

用瀏覽器打開 `https://picabobook.yourdomain.com`。

## Quick Start — Development / 本機開發

### Prerequisites / 前置需求

- Go 1.25+
- Python 3.12+ with [uv](https://docs.astral.sh/uv/)
- Flutter 3.11+
- Docker (for PostgreSQL)

### 1. Start database / 啟動資料庫

```bash
docker compose up -d postgres
```

### 2. Start backend / 啟動後端

```bash
cd backend
go run ./cmd/server
```

Backend runs on `http://localhost:8080`. Auto-creates tables on first start.

後端在 `http://localhost:8080`，首次啟動自動建立資料表。

### 3. Setup scraper / 設定爬蟲

```bash
cd scraper
uv sync
uv run playwright install chromium
```

The backend launches the scraper automatically during sync. No manual run needed.

同步時後端會自動啟動爬蟲，不需手動執行。

### 4. Start Flutter app / 啟動 Flutter 應用

```bash
cd app
flutter pub get
flutter run -d chrome
```

Or for specific backend URL:

```bash
flutter run -d chrome --dart-define=PICA_BACKEND_URL=http://localhost:8080
```

## Project Structure / 專案結構

```
picabobook/
├── app/                          # Flutter application
│   ├── lib/
│   │   ├── main.dart             # Entry point, backend URL config
│   │   ├── data/
│   │   │   ├── app_data.dart     # State management (ChangeNotifier)
│   │   │   ├── app_models.dart   # Data models
│   │   │   └── app_repository.dart # API client interface
│   │   ├── pages/
│   │   │   ├── dashboard_page.dart    # Home — account overview / 帳戶總覽
│   │   │   ├── transactions_page.dart # Transaction list & filters / 交易明細
│   │   │   ├── analytics_page.dart    # Charts & spending analysis / 圖表分析
│   │   │   └── settings_page.dart     # Bank connections management / 銀行連線管理
│   │   ├── theme/
│   │   │   ├── app_theme.dart    # Material 3 theme (light/dark)
│   │   │   └── colors.dart       # Color palette
│   │   └── services/
│   │       └── backend_api.dart  # HTTP client for Go backend
│   ├── assets/banks/             # Bank logo images
│   └── pubspec.yaml
│
├── backend/                      # Go REST API server
│   ├── cmd/server/main.go        # Entry point, env vars, port :8080
│   ├── internal/
│   │   ├── api/server.go         # Routes, CORS, handlers
│   │   ├── store/store.go        # PostgreSQL data layer
│   │   └── runner/scraper.go     # Scraper process management
│   ├── db/schema.sql             # Database schema (auto-migrated)
│   └── go.mod                    # Go 1.25.3
│
├── scraper/                      # Python bank scraper
│   ├── src/bank_scraper/
│   │   ├── __main__.py           # CLI entry point
│   │   ├── scraper.py            # Playwright orchestrator, CAPTCHA retry
│   │   ├── base.py               # BaseBankAdapter interface
│   │   ├── captcha.py            # OCR utilities (ddddocr)
│   │   └── adapters/             # Per-bank implementations
│   │       ├── taishin.py
│   │       ├── esun.py
│   │       ├── yuanta.py
│   │       ├── sinopac.py
│   │       ├── line_bank.py
│   │       └── union_bank.py
│   └── pyproject.toml            # Python ≥3.12, Playwright, ddddocr
│
├── docker-compose.yml            # Dev: PostgreSQL, Redis, RabbitMQ
├── docker-compose.prod.yml       # Prod: full stack deployment
├── Dockerfile                    # Multi-stage: Flutter + Go + Python
├── Caddyfile                     # Reverse proxy + auto HTTPS
└── .env.example                  # Environment template
```

## Environment Variables / 環境變數

| Variable | Default | Description |
|----------|---------|-------------|
| `DATABASE_URL` | `postgres://picabobook:picabobook@localhost:5433/picabobook?sslmode=disable` | PostgreSQL connection string / 資料庫連線字串 |
| `PICA_MASTER_KEY` | *(empty)* | Encryption key for bank credentials. Generate with `openssl rand -hex 32` / 銀行帳密加密金鑰 |
| `PICA_DEFAULT_USER_EMAIL` | `demo@picabobook.local` | Default user identity / 預設使用者 |
| `PICA_SCRAPER_DIR` | `../scraper` | Path to scraper directory / 爬蟲目錄路徑 |
| `PICA_SCRAPER_PYTHON` | `.venv/bin/python` | Python binary for scraper / 爬蟲 Python 路徑 |
| `PICA_BACKEND_URL` | `http://127.0.0.1:8080` | Backend URL (used by scraper to post results) / 後端 URL |
| `SITE_ADDRESS` | `localhost` | Domain for Caddy HTTPS / Caddy HTTPS 域名 |
| `DB_PASSWORD` | `picabobook` | PostgreSQL password / 資料庫密碼 |

## How Sync Works / 同步運作方式

```
User taps sync → Flutter → POST /api/sync-runs
                               │
                    Backend creates sync_run (status: pending)
                    Backend launches scraper subprocess
                               │
                    Scraper: Playwright → Bank website
                    Scraper: Login (CAPTCHA retry up to 15×)
                    Scraper: Navigate & extract data
                    Scraper: POST results → Backend /sync-runs/:id/result
                               │
                    Backend: Upsert accounts, transactions, bills
                    Backend: Mark sync_run completed
                               │
                    Flutter polls sync_run status
                    Flutter refreshes UI with new data
```

Key behaviors / 關鍵行為：

- **CAPTCHA**: Auto-solved via `ddddocr` OCR, retries up to 15 times / 自動 OCR 辨識，最多重試 15 次
- **Credential errors**: Detected immediately, no retry (prevents account lock) / 帳密錯誤立即停止，不重試
- **Timeout**: Backend allows 10 minutes per sync run / 每次同步最多 10 分鐘
- **Deduplication**: SHA-256 hash of (date, description, amount, raw_text) / 以 SHA-256 hash 去重

## Adding a New Bank / 新增銀行

1. Create `scraper/src/bank_scraper/adapters/your_bank.py`
2. Implement `BaseBankAdapter`: `login()`, `check_login_success()`, `fetch_transactions()`, `fetch_credit_card_bills()`, `fetch_loans()`
3. Register in `scraper/src/bank_scraper/__main__.py`
4. Add bank icon to `app/assets/banks/your_bank.png`
5. Map bank code in `app/lib/data/app_repository.dart`

## License / 授權

MIT License. 自由使用、修改、分發。

See [LICENSE](LICENSE) for details.
