# Taishin Bank Scraper POC — Design Spec

## Overview

A Python scraping library that uses Playwright to simulate login to Taishin Bank's online banking (台新網路銀行), then extracts bank account transaction history and credit card bill details. This is a POC to validate feasibility — no API server, no queue, no DB.

## Tech Stack

- **Python 3.14**
- **Playwright** (Chromium, headless) — browser automation
- **playwright-stealth** — hide headless browser signatures
- **ddddocr** — OCR for custom image CAPTCHA
- **pydantic** — data model validation

## Project Structure

```
picabobook/
├── pyproject.toml
├── src/
│   └── taishin/
│       ├── __init__.py
│       ├── scraper.py        # Main flow: login → fetch transactions → fetch bills
│       ├── captcha.py        # CAPTCHA image download + OCR
│       ├── keyboard.py       # Virtual keyboard detection + click simulation
│       ├── parser.py         # Page parsing, extract transaction data
│       └── models.py         # Data models (Transaction, CreditCardBill)
├── tests/
│   └── test_parser.py        # Parser unit tests with mock HTML
└── output/                   # JSON output directory
```

## Core Flow

```
Launch Playwright (Chromium, headless)
  → Apply stealth plugin
  → Navigate to Taishin online banking login page
  → Fill in ID number + username
  → Screenshot CAPTCHA image → ddddocr OCR → fill in result
  → Detect virtual keyboard → click password characters one by one
  → Submit login
  → Check login result
     ├─ CAPTCHA wrong → retry (max 3 times)
     ├─ Credentials wrong → raise exception, stop
     └─ Login success → continue
  → Navigate to account transaction history page
     → Select date range (default: last 30 days)
     → Wait for data to load
     → Parse transaction list → List[Transaction]
  → Navigate to credit card bill page
     → Wait for data to load
     → Parse bill details → List[CreditCardBill]
  → Logout
  → Output JSON to output/
```

## Data Models

```python
class Transaction(BaseModel):
    """Bank account transaction"""
    date: str              # "2026-04-07"
    description: str       # e.g. "跨行轉帳-XXX"
    amount: float          # positive=deposit, negative=withdrawal
    balance: float         # balance after transaction
    currency: str = "TWD"
    raw_text: str          # original row text for debugging

class CreditCardBill(BaseModel):
    """Credit card transaction"""
    transaction_date: str  # purchase date
    posting_date: str      # posting date
    description: str       # merchant/description
    amount: float
    currency: str = "TWD"
    card_last_four: str    # last 4 digits of card number
    raw_text: str

class ScrapeResult(BaseModel):
    """Single scrape run result"""
    bank: str = "taishin"
    scraped_at: str        # ISO8601 timestamp
    transactions: list[Transaction]
    credit_card_bills: list[CreditCardBill]
    errors: list[str]      # non-fatal errors
```

## Module Responsibilities

### `captcha.py`
- `solve_captcha(page) -> str`: locate CAPTCHA `<img>` → screenshot to bytes → feed to ddddocr → return recognized text
- ddddocr instance initialized once and reused

### `keyboard.py`
- `type_with_virtual_keyboard(page, password: str)`: find keyboard container → for each character, find corresponding button → click
- Random delay 100-300ms between clicks
- Fallback to `page.fill()` if no virtual keyboard detected

### `parser.py`
- `parse_transactions(page) -> list[Transaction]`: parse table from account history page
- `parse_credit_card_bills(page) -> list[CreditCardBill]`: parse table from credit card bill page
- Parsing logic independent of Playwright — accepts HTML string or page locator for unit testability

### `scraper.py`
- Main entry: `scrape(id_number, username, password) -> ScrapeResult`
- Orchestrates all modules
- Manages browser lifecycle (launch/close)
- Handles CAPTCHA retry logic (max 3 attempts)

## CLI Interface

```bash
# Via command line arguments
python -m taishin --id=A123456789 --username=myuser --password=mypass

# Via environment variables
TAISHIN_ID=A123456789 TAISHIN_USER=myuser TAISHIN_PASS=mypass python -m taishin
```

Output: `output/taishin_YYYYMMDD_HHMMSS.json`

## Retry & Error Strategy

- **CAPTCHA OCR failure**: auto-retry up to 3 times, re-screenshot each attempt
- **Page load timeout**: 30 second wait, then raise TimeoutError
- **Credential error**: raise exception immediately, no retry (avoid account lockout)
- **Non-fatal parse errors**: collect in `errors` list, continue with partial results

## Anti-Detection Measures

- `playwright-stealth` to hide headless browser signatures
- Random delay 0.5-2s between each navigation/action (simulate human behavior)
- Realistic User-Agent string
- Single account, low frequency (designed for 1-2 syncs per day)

## Security Notes

- Credentials are passed as arguments or env vars — never stored by this library
- No credential caching or persistence in POC scope
- All communication over HTTPS (bank enforced)

## Out of Scope (POC)

- API server / task queue / database storage
- Multiple bank adapters
- Credential encryption (Vault/KMS)
- OTP/SMS handling
- Proxy rotation
- Production error monitoring
