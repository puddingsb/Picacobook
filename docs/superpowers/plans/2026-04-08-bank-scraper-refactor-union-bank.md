# Bank Scraper Refactor + Union Bank Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Refactor the Taishin-only scraper into a multi-bank adapter architecture (`src/bank_scraper/`), then add Union Bank (聯邦銀行) as the second adapter.

**Architecture:** Abstract `BaseBankAdapter` defines the interface (login, check_login_success, fetch_transactions, fetch_credit_card_bills). Shared `scraper.py` handles browser lifecycle, stealth, CAPTCHA retry. Each bank implements its own adapter with bank-specific selectors, navigation, and parsing.

**Tech Stack:** Python 3.14, Playwright, playwright-stealth, ddddocr, pydantic

**Spec:** `docs/superpowers/specs/2026-04-08-bank-scraper-refactor-union-bank-design.md`

---

## File Map

| File | Responsibility |
|------|---------------|
| `src/bank_scraper/__init__.py` | Package init, export `scrape` |
| `src/bank_scraper/models.py` | Shared pydantic models (from taishin/models.py, `bank` field no default) |
| `src/bank_scraper/base.py` | `BaseBankAdapter` abstract class |
| `src/bank_scraper/captcha.py` | Shared CAPTCHA solver (generalized selector param) |
| `src/bank_scraper/scraper.py` | Shared scraper framework (browser, retry, output) |
| `src/bank_scraper/registry.py` | Adapter registration/lookup |
| `src/bank_scraper/__main__.py` | CLI with `--bank` argument |
| `src/bank_scraper/adapters/__init__.py` | Adapters package |
| `src/bank_scraper/adapters/taishin.py` | Taishin adapter (login, navigation, parsing) |
| `src/bank_scraper/adapters/union_bank.py` | Union Bank adapter |
| `tests/test_models.py` | Model tests (updated imports) |
| `tests/test_taishin_parser.py` | Taishin parser tests (renamed, updated imports) |
| `tests/test_union_parser.py` | Union Bank parser tests |

**Deleted:**
| `src/taishin/` | Entire old package |

---

## Phase 1: Refactor

### Task 1: Create Package Foundation

**Files:**
- Create: `src/bank_scraper/__init__.py`
- Create: `src/bank_scraper/models.py`
- Create: `src/bank_scraper/base.py`
- Create: `src/bank_scraper/captcha.py`
- Create: `src/bank_scraper/adapters/__init__.py`

- [ ] **Step 1: Create directory structure**

Run:
```bash
mkdir -p src/bank_scraper/adapters
```

- [ ] **Step 2: Create models.py**

```python
# src/bank_scraper/models.py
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

    bank: str
    scraped_at: str
    transactions: list[Transaction]
    credit_card_bills: list[CreditCardBill]
    errors: list[str]
```

Note: `bank` field no longer has a default value — it's set by the adapter.

- [ ] **Step 3: Create base.py**

```python
# src/bank_scraper/base.py
from abc import ABC, abstractmethod

from playwright.async_api import Page


class BaseBankAdapter(ABC):
    """Abstract base for bank adapters."""

    name: str
    login_url: str

    @abstractmethod
    async def login(
        self, page: Page, id_number: str, username: str, password: str
    ) -> None:
        """Fill login form and submit (including CAPTCHA)."""

    @abstractmethod
    async def check_login_success(self, page: Page) -> str | None:
        """Return None=success, 'captcha_error'=retry, other=fatal."""

    @abstractmethod
    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch bank transactions. Return list of dicts with keys:
        date, description, amount, balance, raw_text
        """

    @abstractmethod
    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch credit card bills. Return list of dicts with keys:
        transaction_date, posting_date, description, amount, card_last_four, raw_text
        """
```

- [ ] **Step 4: Create captcha.py (generalized)**

```python
# src/bank_scraper/captcha.py
import ddddocr
from playwright.async_api import Page, Frame

_ocr: ddddocr.DdddOcr | None = None


def _get_ocr() -> ddddocr.DdddOcr:
    global _ocr
    if _ocr is None:
        _ocr = ddddocr.DdddOcr(show_ad=False)
    return _ocr


async def solve_captcha(page_or_frame: Page | Frame, selector: str) -> str:
    """Locate CAPTCHA image by CSS selector, screenshot it, and OCR.

    Args:
        page_or_frame: Playwright Page or Frame to search in
        selector: CSS selector for the CAPTCHA image element
    """
    captcha_img = page_or_frame.locator(selector)
    await captcha_img.wait_for(state="visible", timeout=10000)

    img_bytes = await captcha_img.screenshot()
    ocr = _get_ocr()
    result = ocr.classification(img_bytes)
    return result.strip()
```

- [ ] **Step 5: Create adapters/__init__.py**

```python
# src/bank_scraper/adapters/__init__.py
```

Empty file.

- [ ] **Step 6: Create __init__.py**

```python
# src/bank_scraper/__init__.py
from bank_scraper.scraper import scrape

__all__ = ["scrape"]
```

Note: This will fail until `scraper.py` is created in Task 3. That's expected.

- [ ] **Step 7: Commit**

```bash
git add src/bank_scraper/
git commit -m "feat: create bank_scraper package foundation (models, base, captcha)"
```

---

### Task 2: Extract Taishin Adapter

**Files:**
- Create: `src/bank_scraper/adapters/taishin.py`

This is the largest task — all Taishin-specific logic from the current `src/taishin/scraper.py` and `src/taishin/parser.py` moves here.

- [ ] **Step 1: Create the Taishin adapter**

```python
# src/bank_scraper/adapters/taishin.py
import asyncio
import re
import random
from html.parser import HTMLParser

from playwright.async_api import Page, Frame

from bank_scraper.base import BaseBankAdapter
from bank_scraper.captcha import solve_captcha

# ---------- Parser helpers ----------

_DATE_PATTERN = re.compile(r"^\d{4}/\d{1,2}/\d{1,2}")


def _parse_number(text: str) -> float:
    cleaned = text.replace(",", "").strip()
    if not cleaned:
        return 0.0
    try:
        return float(cleaned)
    except ValueError:
        return 0.0


def _normalize_date(date_str: str) -> str:
    date_part = date_str.strip().split(" ")[0]
    return date_part.replace("/", "-")


class _TableParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.rows: list[list[str]] = []
        self._current_row: list[str] | None = None
        self._current_cell: list[str] | None = None
        self._in_table = False
        self._in_cell = False

    def handle_starttag(self, tag, attrs):
        if tag == "table":
            self._in_table = True
        elif tag == "tr" and self._in_table:
            self._current_row = []
        elif tag in ("td", "th") and self._current_row is not None:
            self._in_cell = True
            self._current_cell = []

    def handle_endtag(self, tag):
        if tag == "table":
            self._in_table = False
        elif tag == "tr" and self._current_row is not None:
            self.rows.append(self._current_row)
            self._current_row = None
        elif tag in ("td", "th") and self._in_cell:
            self._in_cell = False
            if self._current_row is not None and self._current_cell is not None:
                self._current_row.append("".join(self._current_cell).strip())
            self._current_cell = None

    def handle_data(self, data):
        if self._in_cell and self._current_cell is not None:
            self._current_cell.append(data)


def _extract_rows(html: str) -> list[list[str]]:
    parser = _TableParser()
    parser.feed(html)
    return parser.rows


def parse_transactions_html(html: str) -> list[dict]:
    """Parse Taishin 10-column transaction table into list of dicts."""
    rows = _extract_rows(html)
    results: list[dict] = []

    for row in rows:
        if len(row) < 5:
            continue
        if not _DATE_PATTERN.match(row[0]):
            continue

        results.append({
            "date": _normalize_date(row[0]),
            "description": row[2].strip(),
            "amount": _parse_number(row[3]),
            "balance": _parse_number(row[4]),
            "raw_text": " | ".join(row[:6]),
        })

    return results


def parse_credit_card_bills_html(html: str) -> list[dict]:
    """Parse Taishin 8-column credit card table into list of dicts."""
    rows = _extract_rows(html)
    bills: list[dict] = []
    current_card_last_four = ""

    for row in rows:
        if len(row) >= 1 and "卡號末四碼" in row[0]:
            match = re.search(r"卡號末四碼[：:]?\s*(\d{4})", row[0])
            if match:
                current_card_last_four = match.group(1)
            continue

        if len(row) < 5:
            continue
        if not _DATE_PATTERN.match(row[0]):
            continue

        bills.append({
            "transaction_date": _normalize_date(row[0]),
            "posting_date": _normalize_date(row[1]),
            "description": row[2].strip(),
            "amount": _parse_number(row[4]),
            "card_last_four": current_card_last_four,
            "raw_text": " | ".join(row),
        })

    return bills


# ---------- Adapter helpers ----------

async def _random_delay(min_s: float = 0.5, max_s: float = 2.0) -> None:
    await asyncio.sleep(random.uniform(min_s, max_s))


def _get_login_frame(page: Page) -> Frame:
    for frame in page.frames:
        if "TIBNetBank/svc/rwd" in frame.url:
            return frame
    raise RuntimeError("Login iframe not found")


async def _dismiss_popup(frame: Frame) -> None:
    close_btn = frame.locator("button.js-popup-close")
    try:
        await close_btn.wait_for(state="visible", timeout=5000)
        await close_btn.click()
        await _random_delay(0.3, 0.8)
    except Exception:
        pass


async def _click_menu_item(frame: Frame, text: str) -> None:
    old_hash = await frame.evaluate("() => location.hash")

    clicked = await frame.evaluate(
        """(targetText) => {
            const links = document.querySelectorAll('a._nav_menu__link');
            for (const link of links) {
                if (link.textContent.trim() === targetText) {
                    link.click();
                    return true;
                }
            }
            return false;
        }""",
        text,
    )
    if not clicked:
        raise RuntimeError(f"Menu item '{text}' not found")

    for _ in range(30):
        await asyncio.sleep(0.5)
        new_hash = await frame.evaluate("() => location.hash")
        if new_hash != old_hash:
            break

    await frame.wait_for_load_state("networkidle", timeout=30000)
    await _random_delay(1.0, 2.0)


# ---------- Adapter ----------

CAPTCHA_SELECTOR = "img._field_item__verify-code"


class TaishinAdapter(BaseBankAdapter):
    name = "taishin"
    login_url = "https://my.taishinbank.com.tw/"

    async def login(
        self, page: Page, id_number: str, username: str, password: str
    ) -> None:
        await page.goto(self.login_url, wait_until="networkidle")
        await _random_delay()

        frame = _get_login_frame(page)
        await _dismiss_popup(frame)

        id_input = frame.locator("input[placeholder='身分證字號']")
        await id_input.wait_for(state="visible", timeout=10000)
        await id_input.fill(id_number)
        await _random_delay(0.3, 0.8)

        user_input = frame.locator("input[placeholder='使用者代號']")
        await user_input.fill(username)
        await _random_delay(0.3, 0.8)

        pwd_input = frame.locator("input[placeholder='使用者密碼']")
        await pwd_input.fill(password)
        await _random_delay(0.3, 0.8)

        captcha_text = await solve_captcha(frame, CAPTCHA_SELECTOR)
        captcha_input = frame.locator("input[placeholder='驗證碼']")
        await captcha_input.fill(captcha_text)
        await _random_delay(0.3, 0.8)

        submit_btn = frame.locator("#loginBtn")
        await submit_btn.click()

        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay()

    async def check_login_success(self, page: Page) -> str | None:
        frame = _get_login_frame(page)

        await _random_delay(1.0, 2.0)

        for _ in range(5):
            popup = frame.locator("._popup.active")
            try:
                await popup.first.wait_for(state="visible", timeout=2000)
            except Exception:
                break

            text = (await popup.first.text_content() or "").strip()

            if "驗證碼" in text:
                try:
                    btn = popup.first.locator("button.js-popup-close, button:text('確定')")
                    await btn.first.click()
                    await _random_delay(0.3, 0.5)
                except Exception:
                    pass
                return "captcha_error"

            dismiss_btn = popup.first.locator(
                "button:text('3個月後提醒'), "
                "button:text('重新登入'), a:text('重新登入'), "
                "button:text('確定'), button:text('關閉'), "
                "button.js-popup-close"
            )
            try:
                await dismiss_btn.first.click()
                await _random_delay(1.0, 2.0)
            except Exception:
                break

        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay(1.0, 2.0)

        frame = _get_login_frame(page)
        url = frame.url

        if "RB0100" in url or "RB" in url:
            return None

        login_btn = frame.locator("#loginBtn")
        try:
            await login_btn.wait_for(state="visible", timeout=2000)
            return "captcha_error"
        except Exception:
            return None

    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        frame = _get_login_frame(page)
        await _click_menu_item(frame, "查詢交易明細")

        await frame.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay()

        select_el = frame.locator("select")
        if await select_el.count() > 0:
            options = select_el.first.locator("option")
            count = await options.count()
            for i in range(count):
                value = await options.nth(i).get_attribute("value")
                if value and value.strip():
                    await select_el.first.select_option(index=i)
                    break
            await _random_delay(0.3, 0.8)

        if debug:
            await page.screenshot(path="output/debug_taishin_transactions.png", full_page=True)

        query_btn = frame.locator("button:text('查詢'), input[value='查詢']")
        if await query_btn.count() > 0:
            await query_btn.first.click()
            await frame.wait_for_load_state("networkidle", timeout=30000)
            await _random_delay(2.0, 3.0)

            popup_close = frame.locator("button:text('關閉'), button.js-popup-close")
            try:
                await popup_close.first.wait_for(state="visible", timeout=3000)
                await popup_close.first.click()
                await _random_delay()
            except Exception:
                pass

        html = await frame.content()
        if debug:
            from pathlib import Path
            Path("output").mkdir(exist_ok=True)
            Path("output/debug_taishin_transactions.html").write_text(html, encoding="utf-8")

        return parse_transactions_html(html)

    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        frame = _get_login_frame(page)
        await _click_menu_item(frame, "查詢信用卡明細")

        await _random_delay(2.0, 3.0)

        if debug:
            await page.screenshot(path="output/debug_taishin_credit_card.png", full_page=True)

        query_btn = frame.locator("button:text('查詢'), input[value='查詢']")
        try:
            await query_btn.first.wait_for(state="visible", timeout=5000)
            await query_btn.first.click()
            await frame.wait_for_load_state("networkidle", timeout=30000)
            await _random_delay(2.0, 3.0)
        except Exception:
            pass

        if debug:
            from pathlib import Path
            Path("output").mkdir(exist_ok=True)
            html = await frame.content()
            Path("output/debug_taishin_credit_card.html").write_text(html, encoding="utf-8")

        data = await frame.evaluate("""() => {
            const results = [];
            const seen = new Set();
            const dateRe = /^\\d{4}\\/\\d{1,2}\\/\\d{1,2}$/;
            const timeRe = /^\\d{1,2}:\\d{2}:\\d{2}$/;

            const allText = document.body.innerText;
            const cardMatch = allText.match(/卡號末四碼[：:]?\\s*(\\d{4})/);
            const cardLastFour = cardMatch ? cardMatch[1] : '';

            const rows = document.querySelectorAll('table tr');
            for (const row of rows) {
                const cells = row.querySelectorAll('td');
                if (cells.length >= 5) {
                    const first = cells[0].textContent.trim();
                    const second = cells[1].textContent.trim();
                    if (dateRe.test(first) && dateRe.test(second)) {
                        const key = first + '|' + cells[2].textContent.trim() + '|' + cells[4].textContent.trim();
                        if (!seen.has(key)) {
                            seen.add(key);
                            results.push({
                                transaction_date: first.replace(/\\//g, '-'),
                                posting_date: second.replace(/\\//g, '-'),
                                description: cells[2].textContent.trim(),
                                amount: parseFloat(cells[4].textContent.trim().replace(/,/g, '')) || 0,
                                card_last_four: cardLastFour,
                                raw_text: Array.from(cells).map(c => c.textContent.trim()).join(' | '),
                            });
                        }
                    }
                }
            }
            if (results.length > 0) return results;

            const lines = allText.split('\\n').map(l => l.trim()).filter(Boolean);
            for (let i = 0; i < lines.length - 4; i++) {
                const line = lines[i];
                if (!dateRe.test(line)) continue;

                const nextLine = lines[i + 1];
                if (timeRe.test(nextLine)) continue;
                if (!dateRe.test(nextLine)) continue;
                if (lines[i - 1] && (lines[i - 1].includes('入帳期間') || lines[i - 1].includes('結帳日'))) continue;

                const txn_date = line;
                const post_date = nextLine;
                const description = lines[i + 2] || '';
                const amount = lines[i + 4] || '0';

                const key = txn_date + '|' + description + '|' + amount;
                if (!seen.has(key)) {
                    seen.add(key);
                    results.push({
                        transaction_date: txn_date.replace(/\\//g, '-'),
                        posting_date: post_date.replace(/\\//g, '-'),
                        description: description,
                        amount: parseFloat(amount.replace(/,/g, '')) || 0,
                        card_last_four: cardLastFour,
                        raw_text: [txn_date, post_date, description, amount].join(' | '),
                    });
                }
            }

            return results;
        }""")

        return data or []
```

- [ ] **Step 2: Verify adapter imports**

Run: `source .venv/bin/activate && python -c "from bank_scraper.adapters.taishin import TaishinAdapter; print('OK')"`

Expected: `OK`

- [ ] **Step 3: Commit**

```bash
git add src/bank_scraper/adapters/taishin.py
git commit -m "feat: extract Taishin adapter with parser and login logic"
```

---

### Task 3: Create Shared Scraper and Registry

**Files:**
- Create: `src/bank_scraper/scraper.py`
- Create: `src/bank_scraper/registry.py`

- [ ] **Step 1: Create scraper.py**

```python
# src/bank_scraper/scraper.py
import asyncio
from datetime import datetime, timezone

from playwright.async_api import async_playwright
from playwright_stealth import Stealth

from bank_scraper.base import BaseBankAdapter
from bank_scraper.models import CreditCardBill, ScrapeResult, Transaction

MAX_CAPTCHA_RETRIES = 3


async def _scrape_async(
    adapter: BaseBankAdapter,
    id_number: str,
    username: str,
    password: str,
    *,
    debug: bool = False,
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
        await Stealth().apply_stealth_async(page)

        # Login with CAPTCHA retry
        for attempt in range(1, MAX_CAPTCHA_RETRIES + 1):
            await adapter.login(page, id_number, username, password)
            login_error = await adapter.check_login_success(page)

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

        if debug:
            from pathlib import Path

            Path("output").mkdir(exist_ok=True)
            await page.screenshot(
                path=f"output/debug_{adapter.name}_post_login.png", full_page=True
            )

        # Fetch transactions
        transactions: list[Transaction] = []
        try:
            txn_data = await adapter.fetch_transactions(page, debug=debug)
            transactions = [Transaction(**d) for d in txn_data]
        except Exception as e:
            errors.append(f"Failed to fetch transactions: {e}")

        # Fetch credit card bills
        credit_card_bills: list[CreditCardBill] = []
        try:
            cc_data = await adapter.fetch_credit_card_bills(page, debug=debug)
            credit_card_bills = [CreditCardBill(**d) for d in cc_data]
        except Exception as e:
            errors.append(f"Failed to fetch credit card bills: {e}")

        await browser.close()

    return ScrapeResult(
        bank=adapter.name,
        scraped_at=datetime.now(timezone.utc).isoformat(),
        transactions=transactions,
        credit_card_bills=credit_card_bills,
        errors=errors,
    )


def scrape(
    adapter: BaseBankAdapter,
    id_number: str,
    username: str,
    password: str,
    *,
    debug: bool = False,
) -> ScrapeResult:
    """Synchronous entry point."""
    return asyncio.run(
        _scrape_async(adapter, id_number, username, password, debug=debug)
    )
```

- [ ] **Step 2: Create registry.py**

```python
# src/bank_scraper/registry.py
from bank_scraper.base import BaseBankAdapter


_ADAPTERS: dict[str, type[BaseBankAdapter]] = {}


def register(adapter_cls: type[BaseBankAdapter]) -> type[BaseBankAdapter]:
    """Register an adapter class by its name."""
    _ADAPTERS[adapter_cls.name] = adapter_cls
    return adapter_cls


def get_adapter(name: str) -> BaseBankAdapter:
    """Look up and instantiate an adapter by name."""
    cls = _ADAPTERS.get(name)
    if cls is None:
        available = ", ".join(sorted(_ADAPTERS.keys()))
        raise ValueError(f"Unknown bank '{name}'. Available: {available}")
    return cls()


def list_banks() -> list[str]:
    """Return list of registered bank names."""
    return sorted(_ADAPTERS.keys())
```

- [ ] **Step 3: Register Taishin adapter**

Add registration to the bottom of `src/bank_scraper/adapters/taishin.py`:

Append to the end of the file:
```python
# Register adapter
from bank_scraper.registry import register
register(TaishinAdapter)
```

And add adapter auto-import in `src/bank_scraper/adapters/__init__.py`:

```python
# src/bank_scraper/adapters/__init__.py
# Import adapters to trigger registration
import bank_scraper.adapters.taishin  # noqa: F401
```

- [ ] **Step 4: Update __init__.py**

```python
# src/bank_scraper/__init__.py
# Import adapters to trigger registration
import bank_scraper.adapters  # noqa: F401

from bank_scraper.scraper import scrape

__all__ = ["scrape"]
```

- [ ] **Step 5: Verify imports**

Run: `source .venv/bin/activate && python -c "from bank_scraper import scrape; from bank_scraper.registry import list_banks; print(list_banks())"`

Expected: `['taishin']`

- [ ] **Step 6: Commit**

```bash
git add src/bank_scraper/scraper.py src/bank_scraper/registry.py src/bank_scraper/adapters/__init__.py src/bank_scraper/__init__.py
git commit -m "feat: add shared scraper framework and adapter registry"
```

---

### Task 4: Create New CLI

**Files:**
- Create: `src/bank_scraper/__main__.py`

- [ ] **Step 1: Create __main__.py**

```python
# src/bank_scraper/__main__.py
import argparse
import os
import sys
from datetime import datetime
from pathlib import Path

from bank_scraper.registry import get_adapter, list_banks
from bank_scraper.scraper import scrape


def main() -> None:
    parser = argparse.ArgumentParser(description="Bank Scraper")
    parser.add_argument(
        "--bank",
        required=True,
        choices=list_banks(),
        help="Bank to scrape",
    )
    parser.add_argument("--id", default=os.environ.get("BANK_ID"), help="身分證字號")
    parser.add_argument("--username", default=os.environ.get("BANK_USER"), help="使用者代號")
    parser.add_argument("--password", default=os.environ.get("BANK_PASS"), help="密碼")
    parser.add_argument("--debug", action="store_true", help="截圖並印出 debug 資訊")
    args = parser.parse_args()

    if not all([args.id, args.username, args.password]):
        print("Error: --id, --username, --password are required (or set BANK_ID, BANK_USER, BANK_PASS)")
        sys.exit(1)

    adapter = get_adapter(args.bank)
    print(f"Starting {adapter.name} scrape...")
    result = scrape(adapter, args.id, args.username, args.password, debug=args.debug)

    output_dir = Path("output")
    output_dir.mkdir(exist_ok=True)
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    output_path = output_dir / f"{adapter.name}_{timestamp}.json"
    output_path.write_text(result.model_dump_json(indent=2, ensure_ascii=False), encoding="utf-8")

    print(f"Done. {len(result.transactions)} transactions, {len(result.credit_card_bills)} credit card bills.")
    if result.errors:
        print(f"Warnings: {result.errors}")
    print(f"Output: {output_path}")


if __name__ == "__main__":
    main()
```

- [ ] **Step 2: Verify CLI help**

Run: `source .venv/bin/activate && python -m bank_scraper --help`

Expected: Shows help with `--bank {taishin}`, `--id`, `--username`, `--password`, `--debug`.

- [ ] **Step 3: Verify missing args error**

Run: `source .venv/bin/activate && python -m bank_scraper --bank=taishin`

Expected: Error about required arguments, exit code 1.

- [ ] **Step 4: Commit**

```bash
git add src/bank_scraper/__main__.py
git commit -m "feat: add multi-bank CLI with --bank argument"
```

---

### Task 5: Update Tests and Clean Up

**Files:**
- Modify: `tests/test_models.py`
- Rename: `tests/test_parser.py` → `tests/test_taishin_parser.py`
- Modify: `pyproject.toml`
- Delete: `src/taishin/`

- [ ] **Step 1: Update test_models.py imports**

Replace the import line:
```python
# OLD: from taishin.models import Transaction, CreditCardBill, ScrapeResult
# NEW:
from bank_scraper.models import Transaction, CreditCardBill, ScrapeResult
```

Also update the ScrapeResult test — `bank` field no longer defaults to "taishin":

Replace in `test_scrape_result_serialization`:
```python
    result = ScrapeResult(
        bank="taishin",
        scraped_at="2026-04-08T02:00:00+08:00",
```

Replace in `test_scrape_result_to_json`:
```python
    result = ScrapeResult(
        bank="taishin",
        scraped_at="2026-04-08T02:00:00+08:00",
```

- [ ] **Step 2: Rename and update test_parser.py**

Rename `tests/test_parser.py` to `tests/test_taishin_parser.py`.

Update the import line:
```python
# OLD: from taishin.parser import parse_transactions_html, parse_credit_card_bills_html
# NEW:
from bank_scraper.adapters.taishin import parse_transactions_html, parse_credit_card_bills_html
```

- [ ] **Step 3: Update pyproject.toml**

```toml
[project]
name = "bank-scraper"
version = "0.2.0"
description = "Multi-bank online banking scraper"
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
build-backend = "setuptools.build_meta"

[tool.setuptools.packages.find]
where = ["src"]

[tool.pytest.ini_options]
testpaths = ["tests"]
asyncio_mode = "auto"
```

- [ ] **Step 4: Reinstall package**

Run: `source .venv/bin/activate && pip install -e ".[dev]"`

- [ ] **Step 5: Run all tests**

Run: `source .venv/bin/activate && pytest tests/ -v`

Expected: All 16 tests pass (5 model + 11 parser).

- [ ] **Step 6: Delete old package**

Run: `rm -rf src/taishin/`

- [ ] **Step 7: Verify old package is gone and new package works**

Run:
```bash
source .venv/bin/activate
python -c "from bank_scraper.adapters.taishin import TaishinAdapter; print('OK')"
python -m bank_scraper --help
```

Expected: Both succeed.

- [ ] **Step 8: Commit**

```bash
git add -A
git commit -m "refactor: migrate to bank_scraper package, remove old taishin package"
```

---

## Phase 2: Union Bank Adapter

### Task 6: Create Union Bank Adapter

**Files:**
- Create: `src/bank_scraper/adapters/union_bank.py`
- Modify: `src/bank_scraper/adapters/__init__.py`

- [ ] **Step 1: Create the Union Bank adapter**

```python
# src/bank_scraper/adapters/union_bank.py
import asyncio
import random

from playwright.async_api import Page

from bank_scraper.base import BaseBankAdapter
from bank_scraper.captcha import solve_captcha


async def _random_delay(min_s: float = 0.5, max_s: float = 2.0) -> None:
    await asyncio.sleep(random.uniform(min_s, max_s))


class UnionBankAdapter(BaseBankAdapter):
    name = "union_bank"
    login_url = "https://www.ubot.com.tw/"

    async def login(
        self, page: Page, id_number: str, username: str, password: str
    ) -> None:
        await page.goto(self.login_url, wait_until="networkidle")
        await _random_delay()

        # Fill ID number
        await page.locator("#sid").fill(id_number)
        await _random_delay(0.3, 0.8)

        # Fill username
        await page.locator("#nickname").fill(username)
        await _random_delay(0.3, 0.8)

        # Fill password
        await page.locator("#password").fill(password)
        await _random_delay(0.3, 0.8)

        # Solve CAPTCHA — selector TBD, try common patterns
        captcha_text = await solve_captcha(page, "img[src*='captcha'], img[src*='Captcha'], img[alt*='驗證碼']")
        await page.locator("#CAPTCHA").fill(captcha_text)
        await _random_delay(0.3, 0.8)

        # Submit
        await page.locator("button[type='submit']:has-text('登入'), button:text('登入')").first.click()

        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay()

    async def check_login_success(self, page: Page) -> str | None:
        await _random_delay(1.0, 2.0)

        # Check for error messages / popups
        error_el = page.locator(".error, [class*='error'], [class*='alert']")
        try:
            await error_el.first.wait_for(state="visible", timeout=3000)
            text = (await error_el.first.text_content() or "").strip()
            if "驗證碼" in text:
                return "captcha_error"
            if text:
                return f"login_failed: {text[:200]}"
        except Exception:
            pass

        # Check if we navigated away from login page (Vue hash change)
        url = page.url
        # If URL hash changed to something other than root, likely logged in
        if "#/" in url and url.split("#/")[-1]:
            return None

        # Check if login form is still visible
        login_btn = page.locator("button[type='submit']:has-text('登入')")
        try:
            await login_btn.wait_for(state="visible", timeout=2000)
            return "captcha_error"  # Still on login page
        except Exception:
            return None  # Login button gone

    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch Union Bank transactions.

        NOTE: Selectors need tuning against real site. Run with --debug
        to capture screenshots and HTML for analysis.
        """
        if debug:
            from pathlib import Path
            Path("output").mkdir(exist_ok=True)
            await page.screenshot(path="output/debug_union_post_login.png", full_page=True)
            # Dump page info for debugging
            print(f"[DEBUG] Union Bank URL: {page.url}")
            links = await page.query_selector_all("a")
            print(f"[DEBUG] Links: {len(links)}")
            for link in links[:30]:
                info = await link.evaluate(
                    "el => ({ text: el.textContent.trim().substring(0, 50), "
                    "href: el.href.substring(0, 80), visible: el.offsetParent !== null })"
                )
                print(f"  {info}")

        # TODO: Navigate to transaction page and extract data.
        # This requires seeing the real post-login page structure.
        # Run with --debug first to capture screenshots, then update selectors.
        return []

    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch Union Bank credit card bills.

        NOTE: May need to navigate to card.ubot.com.tw.
        Run with --debug to capture screenshots for analysis.
        """
        # TODO: Navigate to credit card page and extract data.
        # Requires seeing the real page structure first.
        return []


# Register adapter
from bank_scraper.registry import register  # noqa: E402
register(UnionBankAdapter)
```

- [ ] **Step 2: Update adapters/__init__.py**

```python
# src/bank_scraper/adapters/__init__.py
# Import adapters to trigger registration
import bank_scraper.adapters.taishin  # noqa: F401
import bank_scraper.adapters.union_bank  # noqa: F401
```

- [ ] **Step 3: Verify registration**

Run: `source .venv/bin/activate && python -c "from bank_scraper.registry import list_banks; print(list_banks())"`

Expected: `['taishin', 'union_bank']`

- [ ] **Step 4: Verify CLI shows both banks**

Run: `source .venv/bin/activate && python -m bank_scraper --help`

Expected: `--bank {taishin,union_bank}` in help output.

- [ ] **Step 5: Run all tests**

Run: `source .venv/bin/activate && pytest tests/ -v`

Expected: All 16 tests still pass.

- [ ] **Step 6: Commit**

```bash
git add src/bank_scraper/adapters/union_bank.py src/bank_scraper/adapters/__init__.py
git commit -m "feat: add Union Bank adapter with login (fetch functions need real-site tuning)"
```

---

### Task 7: Union Bank Debug Run and Selector Tuning

**Files:**
- Modify: `src/bank_scraper/adapters/union_bank.py`

This task is iterative — run with `--debug`, inspect screenshots, update selectors.

- [ ] **Step 1: Run Union Bank with debug mode**

Run:
```bash
source .venv/bin/activate
python -m bank_scraper --bank=union_bank --id=... --username=... --password=... --debug
```

Inspect the output:
- `output/debug_union_post_login.png` — what does the dashboard look like?
- Terminal output — what links/URLs are available?
- Did login succeed?

- [ ] **Step 2: Fix CAPTCHA selector if needed**

If the CAPTCHA image selector `img[src*='captcha']` doesn't work, update it based on the actual page structure. The CAPTCHA image element ID/class will be visible in the debug screenshot or HTML.

- [ ] **Step 3: Fix login check if needed**

If `check_login_success` incorrectly reports success/failure, adjust based on the actual post-login page behavior (URL changes, popups, etc.).

- [ ] **Step 4: Implement fetch_transactions**

Based on the debug screenshots, update `fetch_transactions` to:
1. Navigate to the correct page (click menu item or change URL)
2. Select account if needed
3. Click query button if needed
4. Extract data from the page (HTML table or JS DOM extraction)

- [ ] **Step 5: Implement fetch_credit_card_bills**

Based on the debug screenshots, update `fetch_credit_card_bills` to navigate to credit card details and extract data.

- [ ] **Step 6: Run and verify**

Run without `--debug`:
```bash
python -m bank_scraper --bank=union_bank --id=... --username=... --password=...
```

Expected: Transactions and/or credit card bills extracted.

- [ ] **Step 7: Commit**

```bash
git add src/bank_scraper/adapters/union_bank.py
git commit -m "feat: Union Bank adapter with working selectors (tuned from real site)"
```

---

### Task 8: Union Bank Parser Tests

**Files:**
- Create: `tests/test_union_parser.py`

Note: This task should be done AFTER Task 7 when the real HTML structure is known.

- [ ] **Step 1: Write parser tests with mock HTML matching real Union Bank structure**

Create `tests/test_union_parser.py` with mock HTML based on the real page structure discovered during debug runs. Follow the same pattern as `tests/test_taishin_parser.py`.

```python
# tests/test_union_parser.py
# Parser functions imported from bank_scraper.adapters.union_bank
# Mock HTML and tests TBD after seeing real page structure
```

- [ ] **Step 2: Run all tests**

Run: `source .venv/bin/activate && pytest tests/ -v`

Expected: All tests pass.

- [ ] **Step 3: Commit**

```bash
git add tests/test_union_parser.py
git commit -m "test: add Union Bank parser tests with real HTML structure"
```
