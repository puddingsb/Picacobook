# Taishin Bank Scraper POC Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Python scraping library that logs into Taishin Bank's online banking via Playwright, solves the CAPTCHA with OCR, handles the virtual keyboard, and extracts bank transactions + credit card bills to JSON.

**Architecture:** Modular library with 5 focused modules — models (data), captcha (OCR), keyboard (virtual keyboard clicks), parser (HTML table extraction), scraper (orchestrator). CLI entry via `python -m taishin`. Headless Chromium with stealth plugin for anti-detection.

**Tech Stack:** Python 3.14, Playwright, playwright-stealth, ddddocr, pydantic

**Spec:** `docs/superpowers/specs/2026-04-08-taishin-scraper-poc-design.md`

---

## File Map

| File | Responsibility |
|------|---------------|
| `pyproject.toml` | Project metadata, dependencies |
| `src/taishin/__init__.py` | Package init, export `scrape` |
| `src/taishin/models.py` | Pydantic models: Transaction, CreditCardBill, ScrapeResult |
| `src/taishin/captcha.py` | CAPTCHA image extraction + ddddocr OCR |
| `src/taishin/keyboard.py` | Virtual keyboard detection + character clicking |
| `src/taishin/parser.py` | Parse transaction/credit card tables from page HTML |
| `src/taishin/scraper.py` | Main orchestrator: login → fetch → parse → output |
| `src/taishin/__main__.py` | CLI entry point (argparse + env vars) |
| `tests/test_models.py` | Model validation tests |
| `tests/test_parser.py` | Parser tests with mock HTML |

---

### Task 1: Project Setup

**Files:**
- Create: `pyproject.toml`
- Create: `src/taishin/__init__.py`

- [ ] **Step 1: Create pyproject.toml**

```toml
[project]
name = "taishin-scraper"
version = "0.1.0"
description = "Taishin Bank online banking scraper POC"
requires-python = ">=3.12"
dependencies = [
    "playwright>=1.52",
    "playwright-stealth>=1.0",
    "ddddocr>=1.5",
    "pydantic>=2.0",
]

[project.optional-dependencies]
dev = [
    "pytest>=8.0",
    "pytest-asyncio>=0.26",
]

[build-system]
requires = ["setuptools>=75.0"]
build-backend = "setuptools.backends._legacy:_Backend"

[tool.setuptools.packages.find]
where = ["src"]

[tool.pytest.ini_options]
testpaths = ["tests"]
asyncio_mode = "auto"
```

- [ ] **Step 2: Create package init**

```python
# src/taishin/__init__.py
from taishin.scraper import scrape

__all__ = ["scrape"]
```

- [ ] **Step 3: Create directory structure**

Run:
```bash
mkdir -p src/taishin tests output
touch src/taishin/__init__.py
```

- [ ] **Step 4: Install dependencies**

Run:
```bash
pip install -e ".[dev]"
playwright install chromium
```

Expected: All packages install successfully, Chromium browser downloaded.

- [ ] **Step 5: Verify setup**

Run:
```bash
python -c "import playwright; print('playwright OK')"
python -c "import pydantic; print('pydantic OK')"
python -c "import ddddocr; print('ddddocr OK')"
```

Expected: All print OK.

- [ ] **Step 6: Commit**

```bash
git add pyproject.toml src/taishin/__init__.py
git commit -m "chore: init project with dependencies"
```

---

### Task 2: Data Models

**Files:**
- Create: `src/taishin/models.py`
- Create: `tests/test_models.py`

- [ ] **Step 1: Write the failing test**

```python
# tests/test_models.py
from taishin.models import Transaction, CreditCardBill, ScrapeResult


def test_transaction_basic():
    t = Transaction(
        date="2026-04-07",
        description="跨行轉帳-XXX",
        amount=-1000.0,
        balance=50000.0,
        raw_text="2026/04/07 跨行轉帳-XXX -1,000 50,000",
    )
    assert t.date == "2026-04-07"
    assert t.amount == -1000.0
    assert t.currency == "TWD"


def test_transaction_deposit():
    t = Transaction(
        date="2026-04-06",
        description="薪資轉帳",
        amount=45000.0,
        balance=51000.0,
        raw_text="2026/04/06 薪資轉帳 45,000 51,000",
    )
    assert t.amount == 45000.0


def test_credit_card_bill_basic():
    b = CreditCardBill(
        transaction_date="2026-04-05",
        posting_date="2026-04-07",
        description="全聯福利中心",
        amount=350.0,
        card_last_four="1234",
        raw_text="2026/04/05 2026/04/07 全聯福利中心 350 1234",
    )
    assert b.card_last_four == "1234"
    assert b.currency == "TWD"


def test_scrape_result_serialization():
    result = ScrapeResult(
        scraped_at="2026-04-08T02:00:00+08:00",
        transactions=[
            Transaction(
                date="2026-04-07",
                description="ATM提款",
                amount=-3000.0,
                balance=47000.0,
                raw_text="2026/04/07 ATM提款 -3,000 47,000",
            )
        ],
        credit_card_bills=[],
        errors=[],
    )
    data = result.model_dump()
    assert data["bank"] == "taishin"
    assert len(data["transactions"]) == 1
    assert data["transactions"][0]["description"] == "ATM提款"


def test_scrape_result_to_json():
    result = ScrapeResult(
        scraped_at="2026-04-08T02:00:00+08:00",
        transactions=[],
        credit_card_bills=[],
        errors=["某頁解析失敗"],
    )
    json_str = result.model_dump_json(ensure_ascii=False)
    assert "某頁解析失敗" in json_str
    assert "taishin" in json_str
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pytest tests/test_models.py -v`

Expected: FAIL with `ModuleNotFoundError: No module named 'taishin.models'`

- [ ] **Step 3: Write the implementation**

```python
# src/taishin/models.py
from pydantic import BaseModel


class Transaction(BaseModel):
    """Bank account transaction."""

    date: str
    description: str
    amount: float
    balance: float
    currency: str = "TWD"
    raw_text: str


class CreditCardBill(BaseModel):
    """Credit card transaction."""

    transaction_date: str
    posting_date: str
    description: str
    amount: float
    currency: str = "TWD"
    card_last_four: str
    raw_text: str


class ScrapeResult(BaseModel):
    """Single scrape run result."""

    bank: str = "taishin"
    scraped_at: str
    transactions: list[Transaction]
    credit_card_bills: list[CreditCardBill]
    errors: list[str]
```

- [ ] **Step 4: Run test to verify it passes**

Run: `pytest tests/test_models.py -v`

Expected: All 5 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add src/taishin/models.py tests/test_models.py
git commit -m "feat: add pydantic data models for transactions and bills"
```

---

### Task 3: CAPTCHA Solver

**Files:**
- Create: `src/taishin/captcha.py`

- [ ] **Step 1: Write the implementation**

Note: This module interacts directly with Playwright pages and ddddocr, which cannot be meaningfully unit tested without a real browser session. We test it end-to-end in Task 7.

```python
# src/taishin/captcha.py
import ddddocr
from playwright.async_api import Page

_ocr: ddddocr.DdddOcr | None = None


def _get_ocr() -> ddddocr.DdddOcr:
    global _ocr
    if _ocr is None:
        _ocr = ddddocr.DdddOcr(show_ad=False)
    return _ocr


async def solve_captcha(page: Page) -> str:
    """Locate the CAPTCHA image on the login page, screenshot it, and OCR."""
    captcha_img = page.locator("img#captcha, img[alt*='驗證碼'], img[src*='captcha']")
    await captcha_img.wait_for(state="visible", timeout=10000)

    img_bytes = await captcha_img.screenshot()
    ocr = _get_ocr()
    result = ocr.classification(img_bytes)
    return result.strip()
```

- [ ] **Step 2: Verify module imports**

Run: `python -c "from taishin.captcha import solve_captcha; print('OK')"`

Expected: `OK`

- [ ] **Step 3: Commit**

```bash
git add src/taishin/captcha.py
git commit -m "feat: add CAPTCHA solver with ddddocr OCR"
```

---

### Task 4: Virtual Keyboard Handler

**Files:**
- Create: `src/taishin/keyboard.py`

- [ ] **Step 1: Write the implementation**

Note: Like captcha.py, this requires a real browser page to test. End-to-end test in Task 7.

```python
# src/taishin/keyboard.py
import asyncio
import random

from playwright.async_api import Page


async def type_with_virtual_keyboard(page: Page, password: str) -> None:
    """Type password using the on-screen virtual keyboard.

    Falls back to direct input if no virtual keyboard is detected.
    """
    keyboard_container = page.locator(
        "#virtualKeyboard, .keyboard-container, [class*='keyboard'], [id*='keyboard']"
    )

    try:
        await keyboard_container.wait_for(state="visible", timeout=5000)
    except Exception:
        # No virtual keyboard found — fall back to direct input
        password_input = page.locator(
            "input[type='password'], input[name*='password'], input[id*='pwd']"
        )
        await password_input.fill(password)
        return

    for char in password:
        # Find the button for this character on the virtual keyboard
        button = keyboard_container.locator(
            f"button:text-is('{char}'), "
            f"a:text-is('{char}'), "
            f"span:text-is('{char}'), "
            f"div:text-is('{char}'), "
            f"[data-key='{char}']"
        )
        await button.first.click()
        # Random delay between keystrokes to mimic human behavior
        await asyncio.sleep(random.uniform(0.1, 0.3))
```

- [ ] **Step 2: Verify module imports**

Run: `python -c "from taishin.keyboard import type_with_virtual_keyboard; print('OK')"`

Expected: `OK`

- [ ] **Step 3: Commit**

```bash
git add src/taishin/keyboard.py
git commit -m "feat: add virtual keyboard handler with human-like delays"
```

---

### Task 5: Page Parser

**Files:**
- Create: `src/taishin/parser.py`
- Create: `tests/test_parser.py`

- [ ] **Step 1: Write the failing tests**

```python
# tests/test_parser.py
from taishin.parser import parse_transactions_html, parse_credit_card_bills_html


MOCK_TRANSACTIONS_HTML = """
<table class="transaction-table">
  <thead>
    <tr><th>交易日期</th><th>摘要</th><th>支出</th><th>存入</th><th>餘額</th></tr>
  </thead>
  <tbody>
    <tr>
      <td>2026/04/07</td>
      <td>跨行轉帳-XXX</td>
      <td>1,000</td>
      <td></td>
      <td>50,000</td>
    </tr>
    <tr>
      <td>2026/04/06</td>
      <td>薪資轉帳</td>
      <td></td>
      <td>45,000</td>
      <td>51,000</td>
    </tr>
  </tbody>
</table>
"""

MOCK_CREDIT_CARD_HTML = """
<table class="card-table">
  <thead>
    <tr><th>消費日</th><th>入帳日</th><th>說明</th><th>金額</th><th>卡號末四碼</th></tr>
  </thead>
  <tbody>
    <tr>
      <td>2026/04/05</td>
      <td>2026/04/07</td>
      <td>全聯福利中心</td>
      <td>350</td>
      <td>1234</td>
    </tr>
    <tr>
      <td>2026/04/04</td>
      <td>2026/04/06</td>
      <td>台灣大哥大</td>
      <td>499</td>
      <td>1234</td>
    </tr>
  </tbody>
</table>
"""


def test_parse_transactions_count():
    txns = parse_transactions_html(MOCK_TRANSACTIONS_HTML)
    assert len(txns) == 2


def test_parse_transaction_withdrawal():
    txns = parse_transactions_html(MOCK_TRANSACTIONS_HTML)
    t = txns[0]
    assert t.date == "2026-04-07"
    assert t.description == "跨行轉帳-XXX"
    assert t.amount == -1000.0
    assert t.balance == 50000.0


def test_parse_transaction_deposit():
    txns = parse_transactions_html(MOCK_TRANSACTIONS_HTML)
    t = txns[1]
    assert t.date == "2026-04-06"
    assert t.amount == 45000.0
    assert t.balance == 51000.0


def test_parse_credit_card_bills_count():
    bills = parse_credit_card_bills_html(MOCK_CREDIT_CARD_HTML)
    assert len(bills) == 2


def test_parse_credit_card_bill_fields():
    bills = parse_credit_card_bills_html(MOCK_CREDIT_CARD_HTML)
    b = bills[0]
    assert b.transaction_date == "2026-04-05"
    assert b.posting_date == "2026-04-07"
    assert b.description == "全聯福利中心"
    assert b.amount == 350.0
    assert b.card_last_four == "1234"


def test_parse_empty_table():
    html = "<table><thead><tr><th>交易日期</th></tr></thead><tbody></tbody></table>"
    txns = parse_transactions_html(html)
    assert txns == []


def test_parse_credit_card_empty_table():
    html = "<table><thead><tr><th>消費日</th></tr></thead><tbody></tbody></table>"
    bills = parse_credit_card_bills_html(html)
    assert bills == []
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `pytest tests/test_parser.py -v`

Expected: FAIL with `ModuleNotFoundError: No module named 'taishin.parser'`

- [ ] **Step 3: Write the implementation**

```python
# src/taishin/parser.py
import re
from html.parser import HTMLParser

from taishin.models import CreditCardBill, Transaction


def _parse_number(text: str) -> float:
    """Parse a number string like '1,000' or '45,000' to float."""
    cleaned = text.replace(",", "").strip()
    if not cleaned:
        return 0.0
    return float(cleaned)


def _normalize_date(date_str: str) -> str:
    """Convert '2026/04/07' to '2026-04-07'."""
    return date_str.strip().replace("/", "-")


class _TableParser(HTMLParser):
    """Simple HTML table parser that extracts rows of cell text."""

    def __init__(self) -> None:
        super().__init__()
        self.rows: list[list[str]] = []
        self._current_row: list[str] | None = None
        self._current_cell: list[str] | None = None
        self._in_tbody = False
        self._in_td = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag == "tbody":
            self._in_tbody = True
        elif tag == "tr" and self._in_tbody:
            self._current_row = []
        elif tag == "td" and self._current_row is not None:
            self._in_td = True
            self._current_cell = []

    def handle_endtag(self, tag: str) -> None:
        if tag == "tbody":
            self._in_tbody = False
        elif tag == "tr" and self._current_row is not None:
            self.rows.append(self._current_row)
            self._current_row = None
        elif tag == "td" and self._in_td:
            self._in_td = False
            if self._current_row is not None and self._current_cell is not None:
                self._current_row.append("".join(self._current_cell).strip())
            self._current_cell = None

    def handle_data(self, data: str) -> None:
        if self._in_td and self._current_cell is not None:
            self._current_cell.append(data)


def _extract_rows(html: str) -> list[list[str]]:
    parser = _TableParser()
    parser.feed(html)
    return parser.rows


def parse_transactions_html(html: str) -> list[Transaction]:
    """Parse bank transaction table HTML into Transaction objects."""
    rows = _extract_rows(html)
    transactions: list[Transaction] = []

    for row in rows:
        if len(row) < 5:
            continue
        date_str, description, withdrawal, deposit, balance = row[0], row[1], row[2], row[3], row[4]

        withdrawal_amt = _parse_number(withdrawal)
        deposit_amt = _parse_number(deposit)
        amount = deposit_amt - withdrawal_amt if deposit_amt else -withdrawal_amt

        transactions.append(
            Transaction(
                date=_normalize_date(date_str),
                description=description.strip(),
                amount=amount,
                balance=_parse_number(balance),
                raw_text=" ".join(row),
            )
        )

    return transactions


def parse_credit_card_bills_html(html: str) -> list[CreditCardBill]:
    """Parse credit card bill table HTML into CreditCardBill objects."""
    rows = _extract_rows(html)
    bills: list[CreditCardBill] = []

    for row in rows:
        if len(row) < 5:
            continue
        txn_date, post_date, desc, amount, card = row[0], row[1], row[2], row[3], row[4]

        bills.append(
            CreditCardBill(
                transaction_date=_normalize_date(txn_date),
                posting_date=_normalize_date(post_date),
                description=desc.strip(),
                amount=_parse_number(amount),
                card_last_four=card.strip(),
                raw_text=" ".join(row),
            )
        )

    return bills
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `pytest tests/test_parser.py -v`

Expected: All 7 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add src/taishin/parser.py tests/test_parser.py
git commit -m "feat: add HTML table parser for transactions and credit card bills"
```

---

### Task 6: Main Scraper Orchestrator

**Files:**
- Create: `src/taishin/scraper.py`

- [ ] **Step 1: Write the implementation**

```python
# src/taishin/scraper.py
import asyncio
import random
from datetime import datetime, timezone

from playwright.async_api import async_playwright, Page
from playwright_stealth import stealth_async

from taishin.captcha import solve_captcha
from taishin.keyboard import type_with_virtual_keyboard
from taishin.models import ScrapeResult
from taishin.parser import parse_transactions_html, parse_credit_card_bills_html

LOGIN_URL = "https://mybank.taishinbank.com.tw/"
MAX_CAPTCHA_RETRIES = 3


async def _random_delay(min_s: float = 0.5, max_s: float = 2.0) -> None:
    await asyncio.sleep(random.uniform(min_s, max_s))


async def _login(
    page: Page, id_number: str, username: str, password: str
) -> None:
    """Attempt login with CAPTCHA solving and virtual keyboard."""
    await page.goto(LOGIN_URL, wait_until="networkidle")
    await _random_delay()

    # Fill ID number
    id_input = page.locator("input[name*='id'], input[id*='custId'], input[placeholder*='身分證']")
    await id_input.first.fill(id_number)
    await _random_delay(0.3, 0.8)

    # Fill username
    user_input = page.locator("input[name*='user'], input[id*='userId'], input[placeholder*='代號']")
    await user_input.first.fill(username)
    await _random_delay(0.3, 0.8)

    # Handle password via virtual keyboard
    await type_with_virtual_keyboard(page, password)
    await _random_delay(0.3, 0.8)

    # Solve CAPTCHA
    captcha_text = await solve_captcha(page)
    captcha_input = page.locator("input[name*='captcha'], input[id*='captcha'], input[placeholder*='驗證碼']")
    await captcha_input.first.fill(captcha_text)
    await _random_delay(0.3, 0.8)

    # Submit login
    submit_btn = page.locator("button[type='submit'], input[type='submit'], button:text('登入'), a:text('登入')")
    await submit_btn.first.click()

    # Wait for navigation
    await page.wait_for_load_state("networkidle", timeout=30000)


async def _check_login_success(page: Page) -> str | None:
    """Return None if login succeeded, or an error message."""
    # Check for common error indicators
    error_el = page.locator(".error, .alert-danger, [class*='error'], [class*='fail']")
    if await error_el.count() > 0:
        text = await error_el.first.text_content()
        if text and ("驗證碼" in text or "captcha" in text.lower()):
            return "captcha_error"
        return f"login_failed: {text}"
    return None


async def _fetch_transactions_html(page: Page) -> str:
    """Navigate to transaction history and return the page HTML."""
    # Navigate to account inquiry — selector will need tuning to real site
    acct_link = page.locator("a:text('帳戶明細'), a:text('交易明細'), a[href*='transaction'], a[href*='inquiry']")
    await acct_link.first.click()
    await page.wait_for_load_state("networkidle", timeout=30000)
    await _random_delay()

    # Look for a query button (some pages need you to click "查詢" first)
    query_btn = page.locator("button:text('查詢'), input[value='查詢']")
    if await query_btn.count() > 0:
        await query_btn.first.click()
        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay()

    return await page.content()


async def _fetch_credit_card_html(page: Page) -> str:
    """Navigate to credit card bills and return the page HTML."""
    card_link = page.locator("a:text('信用卡'), a:text('帳單'), a[href*='card'], a[href*='credit']")
    await card_link.first.click()
    await page.wait_for_load_state("networkidle", timeout=30000)
    await _random_delay()

    query_btn = page.locator("button:text('查詢'), input[value='查詢']")
    if await query_btn.count() > 0:
        await query_btn.first.click()
        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay()

    return await page.content()


async def _logout(page: Page) -> None:
    logout_link = page.locator("a:text('登出'), a:text('logout'), button:text('登出')")
    if await logout_link.count() > 0:
        await logout_link.first.click()
        await _random_delay()


async def _scrape_async(
    id_number: str, username: str, password: str
) -> ScrapeResult:
    errors: list[str] = []

    async with async_playwright() as p:
        browser = await p.chromium.launch(headless=True)
        context = await browser.new_context(
            user_agent=(
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                "AppleWebKit/537.36 (KHTML, like Gecko) "
                "Chrome/131.0.0.0 Safari/537.36"
            ),
            viewport={"width": 1280, "height": 720},
            locale="zh-TW",
        )
        page = await context.new_page()
        await stealth_async(page)

        # Login with CAPTCHA retry
        for attempt in range(1, MAX_CAPTCHA_RETRIES + 1):
            await _login(page, id_number, username, password)
            login_error = await _check_login_success(page)

            if login_error is None:
                break
            if login_error == "captcha_error":
                if attempt == MAX_CAPTCHA_RETRIES:
                    raise RuntimeError(
                        f"CAPTCHA failed after {MAX_CAPTCHA_RETRIES} attempts"
                    )
                errors.append(f"CAPTCHA attempt {attempt} failed, retrying")
                continue
            else:
                raise RuntimeError(login_error)

        # Fetch transactions
        transactions = []
        try:
            txn_html = await _fetch_transactions_html(page)
            transactions = parse_transactions_html(txn_html)
        except Exception as e:
            errors.append(f"Failed to fetch transactions: {e}")

        # Fetch credit card bills
        credit_card_bills = []
        try:
            card_html = await _fetch_credit_card_html(page)
            credit_card_bills = parse_credit_card_bills_html(card_html)
        except Exception as e:
            errors.append(f"Failed to fetch credit card bills: {e}")

        await _logout(page)
        await browser.close()

    return ScrapeResult(
        scraped_at=datetime.now(timezone.utc).isoformat(),
        transactions=transactions,
        credit_card_bills=credit_card_bills,
        errors=errors,
    )


def scrape(id_number: str, username: str, password: str) -> ScrapeResult:
    """Synchronous entry point. Runs the async scraper."""
    return asyncio.run(_scrape_async(id_number, username, password))
```

- [ ] **Step 2: Verify module imports**

Run: `python -c "from taishin.scraper import scrape; print('OK')"`

Expected: `OK`

- [ ] **Step 3: Commit**

```bash
git add src/taishin/scraper.py
git commit -m "feat: add main scraper orchestrator with login, fetch, and retry logic"
```

---

### Task 7: CLI Entry Point

**Files:**
- Create: `src/taishin/__main__.py`

- [ ] **Step 1: Write the implementation**

```python
# src/taishin/__main__.py
import argparse
import json
import os
import sys
from datetime import datetime
from pathlib import Path

from taishin.scraper import scrape


def main() -> None:
    parser = argparse.ArgumentParser(description="Taishin Bank Scraper POC")
    parser.add_argument("--id", default=os.environ.get("TAISHIN_ID"), help="身分證字號")
    parser.add_argument("--username", default=os.environ.get("TAISHIN_USER"), help="使用者代號")
    parser.add_argument("--password", default=os.environ.get("TAISHIN_PASS"), help="密碼")
    args = parser.parse_args()

    if not all([args.id, args.username, args.password]):
        print("Error: --id, --username, --password are required (or set TAISHIN_ID, TAISHIN_USER, TAISHIN_PASS)")
        sys.exit(1)

    print(f"Starting Taishin Bank scrape...")
    result = scrape(args.id, args.username, args.password)

    # Write output
    output_dir = Path("output")
    output_dir.mkdir(exist_ok=True)
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    output_path = output_dir / f"taishin_{timestamp}.json"
    output_path.write_text(result.model_dump_json(indent=2, ensure_ascii=False), encoding="utf-8")

    print(f"Done. {len(result.transactions)} transactions, {len(result.credit_card_bills)} credit card bills.")
    if result.errors:
        print(f"Warnings: {result.errors}")
    print(f"Output: {output_path}")


if __name__ == "__main__":
    main()
```

- [ ] **Step 2: Verify CLI help works**

Run: `python -m taishin --help`

Expected: Shows help text with `--id`, `--username`, `--password` options.

- [ ] **Step 3: Verify missing args error**

Run: `python -m taishin`

Expected: Prints error about required arguments, exits with code 1.

- [ ] **Step 4: Add .gitignore for output**

```gitignore
# output/
output/*.json
__pycache__/
*.egg-info/
.eggs/
```

Create as `.gitignore` in project root.

- [ ] **Step 5: Commit**

```bash
git add src/taishin/__main__.py .gitignore
git commit -m "feat: add CLI entry point with argparse and env var support"
```

---

### Task 8: Update Package Init and Final Integration

**Files:**
- Modify: `src/taishin/__init__.py`

- [ ] **Step 1: Update __init__.py with proper lazy import**

The initial `__init__.py` imports `scrape` directly, but `scraper.py` pulls in `playwright` which may not be installed yet in some contexts. Keep the import but it's fine for this POC.

Verify the package is importable:

Run: `python -c "from taishin import scrape; print(type(scrape))"`

Expected: `<class 'function'>`

- [ ] **Step 2: Run all tests**

Run: `pytest tests/ -v`

Expected: All tests pass (5 model tests + 7 parser tests = 12 tests).

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "chore: final integration check, all tests passing"
```
