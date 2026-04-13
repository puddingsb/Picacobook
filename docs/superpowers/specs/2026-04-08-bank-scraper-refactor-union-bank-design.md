# Bank Scraper Refactor + Union Bank Adapter — Design Spec

## Overview

Refactor the Taishin-only scraper into a multi-bank adapter architecture, then add Union Bank (聯邦銀行) as the second adapter. Two phases: Phase 1 refactors existing code, Phase 2 adds the new bank.

## Phase 1: Refactor to Adapter Architecture

### Project Structure

```
picabobook/
├── pyproject.toml              # name: bank-scraper
├── src/
│   └── bank_scraper/
│       ├── __init__.py
│       ├── __main__.py         # CLI: python -m bank_scraper --bank=taishin
│       ├── models.py           # Shared models (Transaction, CreditCardBill, ScrapeResult)
│       ├── captcha.py          # Shared CAPTCHA solver (ddddocr)
│       ├── base.py             # BaseBankAdapter abstract class
│       ├── registry.py         # Adapter registration/lookup
│       ├── scraper.py          # Shared scraper framework (browser, retry, output)
│       └── adapters/
│           ├── __init__.py
│           ├── taishin.py      # Taishin adapter (extracted from current scraper.py)
│           └── union_bank.py   # Union Bank adapter (new)
├── tests/
│   ├── test_models.py
│   ├── test_taishin_parser.py
│   └── test_union_parser.py
└── output/
```

### Removed Files

- `src/taishin/keyboard.py` — not needed (Taishin doesn't use virtual keyboard, Union Bank doesn't either)

### BaseBankAdapter Interface

```python
from abc import ABC, abstractmethod
from playwright.async_api import Page

class BaseBankAdapter(ABC):
    name: str       # e.g. "taishin", "union_bank"
    login_url: str  # login page URL

    @abstractmethod
    async def login(self, page: Page, id_number: str, username: str, password: str) -> None:
        """Fill login form and submit (including CAPTCHA)."""

    @abstractmethod
    async def check_login_success(self, page: Page) -> str | None:
        """Return None=success, 'captcha_error'=retry, other string=fatal error."""

    @abstractmethod
    async def fetch_transactions(self, page: Page, *, debug: bool = False) -> list[dict]:
        """Fetch bank account transactions. Return list of dicts matching Transaction model fields."""

    @abstractmethod
    async def fetch_credit_card_bills(self, page: Page, *, debug: bool = False) -> list[dict]:
        """Fetch credit card bills. Return list of dicts matching CreditCardBill model fields."""
```

Design decisions:
- Adapters return `list[dict]`, shared scraper converts to pydantic models
- `page` parameter is always `Page`; adapters that need iframes (Taishin) handle `Frame` internally
- Shared scraper manages: browser lifecycle, stealth, CAPTCHA retry loop, JSON output
- Adapters do NOT manage browser lifecycle

### Shared Scraper Framework

The shared `scraper.py` provides `scrape(adapter, id_number, username, password)` which:
1. Launches Chromium with stealth
2. Runs CAPTCHA retry loop (max 3 attempts) calling `adapter.login()` and `adapter.check_login_success()`
3. Calls `adapter.fetch_transactions()` and `adapter.fetch_credit_card_bills()`
4. Wraps results in `ScrapeResult` model
5. Closes browser

### CLI

```bash
python -m bank_scraper --bank=taishin --id=... --username=... --password=...
python -m bank_scraper --bank=union_bank --id=... --username=... --password=...
```

Environment variables: `BANK_ID`, `BANK_USER`, `BANK_PASS` (shared across banks).

### Registry

Simple dict mapping bank name to adapter class:

```python
ADAPTERS = {
    "taishin": TaishinAdapter,
    "union_bank": UnionBankAdapter,
}
```

### Taishin Adapter (extracted)

All Taishin-specific logic moves from `scraper.py` to `adapters/taishin.py`:
- iframe handling (`_get_login_frame`)
- Login form filling (placeholder-based selectors)
- Popup dismissal (password change, abnormal logout)
- JS menu navigation (`_click_menu_item`)
- Transaction HTML parsing (10-column table)
- Credit card JS DOM extraction
- Account selection for transaction queries

The adapter is self-contained — all Taishin-specific selectors, navigation, and parsing live here.

## Phase 2: Union Bank Adapter

### Login Details

- **URL**: `https://www.ubot.com.tw/`
- **Form fields** (with HTML IDs):
  - `#sid` — 身分證字號 (text)
  - `#nickname` — 使用者代號 (password, masked)
  - `#password` — 網路密碼 (password)
  - `#CAPTCHA` — 圖形驗證碼 (tel, numeric)
- **Submit**: `button[type='submit']` with text "登入"
- **No iframe** — form is on the main page
- **No virtual keyboard**
- **No OTP at login** (only for transactions)
- **Vue.js 3 SPA** with hash routing
- **Client-side encryption** via CGJSCrypt (handled by Playwright since it runs page JS)

### Union Bank Adapter

```python
class UnionBankAdapter(BaseBankAdapter):
    name = "union_bank"
    login_url = "https://www.ubot.com.tw/"
```

Key implementation notes:
- Login is simpler than Taishin: direct `#id` selectors, no iframe, no keyboard
- CAPTCHA solver reuses shared `captcha.py` (ddddocr) — CAPTCHA selector TBD during implementation
- `check_login_success`: check if Vue router navigated away from login (URL hash change)
- `fetch_transactions`: navigate to account inquiry page, selectors TBD during debug
- `fetch_credit_card_bills`: may need to navigate to `card.ubot.com.tw` (separate Vue app), selectors TBD during debug

### Adapter Differences Summary

| Feature | Taishin | Union Bank |
|---------|---------|------------|
| Login URL | `my.taishinbank.com.tw` | `www.ubot.com.tw` |
| Iframe | Yes | No |
| Field selectors | placeholder-based | ID-based (`#sid`, `#nickname`, etc.) |
| Virtual keyboard | No (optional on page) | No |
| OTP at login | No | No |
| SPA framework | Vue (unknown ver) | Vue 3.4 |
| Post-login popups | Multiple (password, logout) | TBD |
| Menu navigation | JS click on hidden links | TBD |
| Credit card domain | Same domain | Possibly `card.ubot.com.tw` |

## Testing Strategy

- **Phase 1**: Run existing Taishin tests after refactor to verify no regressions
- **Phase 2**: Add Union Bank parser tests with mock HTML (same pattern as Taishin)
- **Integration**: Manual end-to-end test with real credentials (both banks)
- Parser tests are per-adapter since each bank has unique HTML structure

## Out of Scope

- Shared account/credential management
- Scheduling / cron
- Database storage
- API server
- Additional banks beyond Union Bank
