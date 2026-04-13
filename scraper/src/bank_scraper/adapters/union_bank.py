import asyncio
import random
import re

from playwright.async_api import Page

from bank_scraper.base import BaseBankAdapter
from bank_scraper.captcha import solve_captcha


async def _random_delay(min_s: float = 0.5, max_s: float = 2.0) -> None:
    await asyncio.sleep(random.uniform(min_s, max_s))


_AMOUNT_PATTERN = re.compile(r"-?[\d,]+(?:\.\d+)?")
_DATE_PATTERN = re.compile(r"^\d{4}/\d{1,2}/\d{1,2}$")
_PERIOD_OPTION_PATTERN = re.compile(
    r"(最近一期|本期|當期|未出帳|前一期|上期|\d{4}\s*[/-]\s*\d{1,2}|\d{6})"
)


def _parse_number(text: str) -> float | None:
    match = _AMOUNT_PATTERN.search(text.replace("元", " "))
    if not match:
        return None
    try:
        return float(match.group(0).replace(",", ""))
    except ValueError:
        return None


def _normalize_text(text: str) -> str:
    return re.sub(r"\s+", " ", text or "").strip()


def _normalize_header(text: str) -> str:
    return re.sub(r"\s+", "", text or "")


def _normalize_union_date(text: str) -> str:
    normalized = _normalize_text(text)
    normalized = re.sub(r"\s*/\s*", "/", normalized)
    return normalized


def _is_placeholder_option(text: str, value: str) -> bool:
    normalized_text = _normalize_text(text)
    normalized_value = _normalize_text(value)
    if not normalized_text and not normalized_value:
        return True
    return normalized_text.startswith("請選")


def _looks_like_period_option(text: str) -> bool:
    return bool(_PERIOD_OPTION_PATTERN.search(_normalize_text(text)))


def _dedupe_credit_card_bills(rows: list[dict]) -> list[dict]:
    deduped: list[dict] = []
    seen: set[tuple] = set()
    for row in rows:
        key = (
            row.get("transaction_date"),
            row.get("posting_date"),
            row.get("description"),
            row.get("amount"),
            row.get("card_last_four"),
        )
        if key in seen:
            continue
        seen.add(key)
        deduped.append(row)
    return deduped


def _clean_union_credit_card_description(text: str) -> str:
    description = _normalize_text(text)
    description = re.sub(
        r"[\u3000\t\s]+\d{6,}[\u3000\t\s]+[A-Z]{2}\s*$", "", description
    )
    description = re.sub(
        r"[\u3000\t\s]+\d+\.\d+[\u3000\t\s]+[A-Z]{2,3}\s*$", "", description
    )
    description = re.sub(
        r"[\u3000\t\s]+[A-Z0-9][A-Z0-9.\/:?#&=-]*\.[A-Z0-9.\/:?#&=-]+\s*$",
        "",
        description,
        flags=re.IGNORECASE,
    )
    return description


def _find_union_header_index(headers: list[str], *candidates: str) -> int | None:
    normalized_headers = [_normalize_header(header) for header in headers]
    for candidate in candidates:
        needle = _normalize_header(candidate)
        for index, header in enumerate(normalized_headers):
            if needle and needle in header:
                return index
    return None


def _parse_union_credit_card_tables(tables: list[dict]) -> list[dict]:
    results: list[dict] = []

    for table in tables:
        rows = table.get("rows") or []
        if len(rows) < 2:
            continue

        header_index = next(
            (
                index
                for index, row in enumerate(rows)
                if _find_union_header_index(row, "消費日", "入帳日", "交易金額", "台幣金額")
                is not None
            ),
            None,
        )
        if header_index is None:
            continue

        headers = rows[header_index]
        card_idx = _find_union_header_index(headers, "信用卡卡號", "卡號")
        txn_idx = _find_union_header_index(headers, "消費日", "交易日")
        post_idx = _find_union_header_index(headers, "入帳日", "入帳起息日")
        amount_idx = _find_union_header_index(headers, "交易金額", "台幣金額", "金額")
        desc_idx = _find_union_header_index(headers, "消費明細")

        if None in (txn_idx, post_idx, amount_idx, desc_idx):
            continue

        required_indexes = [txn_idx, post_idx, amount_idx, desc_idx]
        if card_idx is not None:
            required_indexes.append(card_idx)
        max_index = max(required_indexes)

        for row in rows[header_index + 1 :]:
            if len(row) <= max_index:
                continue

            txn_date = _normalize_union_date(row[txn_idx])
            posting_date = _normalize_union_date(row[post_idx])
            if not _DATE_PATTERN.match(txn_date) or not _DATE_PATTERN.match(posting_date):
                continue

            amount = _parse_number(row[amount_idx])
            if amount is None:
                continue

            card_raw = row[card_idx] if card_idx is not None and card_idx < len(row) else ""
            card_digits = re.sub(r"\D", "", card_raw)

            results.append(
                {
                    "transaction_date": txn_date.replace("/", "-"),
                    "posting_date": posting_date.replace("/", "-"),
                    "description": _clean_union_credit_card_description(row[desc_idx]),
                    "amount": amount,
                    "card_last_four": card_digits[-4:] if card_digits else "",
                    "account_key": card_digits[-4:] if card_digits else "",
                    "raw_text": " | ".join(_normalize_text(cell) for cell in row if _normalize_text(cell)),
                }
            )

    return results


def parse_credit_card_summary_text(text: str) -> dict | None:
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    credit_limit = None
    available_credit = None
    total_amount_due = None
    min_payment = None
    payment_due_date = None
    amount_paid = None

    labels = {
        "credit_limit": ("信用額度",),
        "available_credit": ("可用額度", "可用餘額"),
    }

    _payment_due_date_pattern = re.compile(r"(\d{4})\s*/\s*(\d{2})\s*/\s*(\d{2})")

    for index, line in enumerate(lines):
        if credit_limit is None and any(label in line for label in labels["credit_limit"]):
            credit_limit = _parse_number(line)
            if credit_limit is None and index + 1 < len(lines):
                credit_limit = _parse_number(lines[index + 1])

        if available_credit is None and any(
            label in line for label in labels["available_credit"]
        ):
            available_credit = _parse_number(line)
            if available_credit is None and index + 1 < len(lines):
                available_credit = _parse_number(lines[index + 1])

        if total_amount_due is None and ("本期應繳金額" in line or "本期應繳總金額" in line) and "最低" not in line:
            total_amount_due = _parse_number(line)
            if total_amount_due is None and index + 1 < len(lines):
                total_amount_due = _parse_number(lines[index + 1])

        if min_payment is None and ("本期最低應繳金額" in line or "本期最低應繳" in line):
            min_payment = _parse_number(line)
            if min_payment is None and index + 1 < len(lines):
                min_payment = _parse_number(lines[index + 1])

        if payment_due_date is None and "繳款截止日" in line:
            match = _payment_due_date_pattern.search(line)
            if match:
                payment_due_date = f"{match.group(1)}/{match.group(2)}/{match.group(3)}"
            elif index + 1 < len(lines):
                match = _payment_due_date_pattern.search(lines[index + 1])
                if match:
                    payment_due_date = f"{match.group(1)}/{match.group(2)}/{match.group(3)}"

        if amount_paid is None and "當期繳款累計金額" in line:
            amount_paid = _parse_number(line)
            if amount_paid is None and index + 1 < len(lines):
                amount_paid = _parse_number(lines[index + 1])

    if credit_limit is None or available_credit is None:
        return None

    result = {
        "credit_limit": credit_limit,
        "available_credit": available_credit,
        "raw_text": " | ".join(lines),
    }
    if total_amount_due is not None:
        result["total_amount_due"] = total_amount_due
    if min_payment is not None:
        result["min_payment"] = min_payment
    if payment_due_date is not None:
        result["payment_due_date"] = payment_due_date
    if amount_paid is not None:
        result["amount_paid"] = amount_paid

    return result


async def _read_union_credit_card_tables(page: Page) -> list[dict]:
    return await page.evaluate("""() => {
        return Array.from(document.querySelectorAll('table')).map((table) => {
            const rows = Array.from(table.querySelectorAll('tr'))
                .map((row) =>
                    Array.from(row.querySelectorAll('th, td')).map((cell) =>
                        (cell.textContent || '').trim()
                    )
                )
                .filter((row) => row.some((cell) => cell));
            return { rows };
        }).filter((table) => table.rows.length > 0);
    }""") or []


async def _query_union_credit_card_rows(page: Page) -> list[dict]:
    query_btn = page.locator(
        "button:text('查詢'), button:has-text('查詢'), input[value='查詢']"
    )
    if await query_btn.count() > 0:
        await query_btn.first.click()
        try:
            await page.wait_for_load_state("networkidle", timeout=30000)
        except Exception:
            pass
        await _random_delay(1.5, 2.5)
    else:
        await _random_delay(0.8, 1.4)

    return _parse_union_credit_card_tables(await _read_union_credit_card_tables(page))


async def _get_union_selects(page: Page) -> list[dict]:
    return await page.evaluate("""() => {
        return Array.from(document.querySelectorAll('select')).map((select, index) => ({
            index,
            id: select.id || '',
            name: select.name || '',
            selected_index: select.selectedIndex,
            options: Array.from(select.options).map((option, optionIndex) => ({
                index: optionIndex,
                text: (option.textContent || '').trim(),
                value: (option.value || '').trim(),
                selected: option.selected,
            })),
        }));
    }""")


async def _apply_union_default_filters(page: Page) -> None:
    for select_info in await _get_union_selects(page):
        options = [
            option
            for option in select_info["options"]
            if not _is_placeholder_option(option["text"], option["value"])
        ]
        if len(options) <= 1:
            continue
        if any(_looks_like_period_option(option["text"]) for option in options):
            continue

        selected = next((option for option in options if option["selected"]), None)
        chosen = selected or options[0]
        if chosen["index"] == select_info["selected_index"]:
            continue

        await page.locator("select").nth(select_info["index"]).select_option(
            index=chosen["index"]
        )
        await _random_delay(0.3, 0.8)


def _build_union_period_assignments(selects: list[dict]) -> list[tuple[int, int]]:
    for select_info in selects:
        options = [
            option
            for option in select_info["options"]
            if not _is_placeholder_option(option["text"], option["value"])
        ]
        if len(options) <= 1:
            continue
        if not any(_looks_like_period_option(option["text"]) for option in options):
            continue

        return [
            (select_info["index"], option["index"])
            for option in options
            if option["index"] != select_info["selected_index"]
        ]

    return []


async def _click_union_credit_card_shortcut(page: Page, text: str) -> list[dict]:
    locator = page.locator(f"button:text('{text}'), a:text('{text}')")
    if await locator.count() == 0:
        return []

    await locator.first.click()
    try:
        await page.wait_for_load_state("networkidle", timeout=30000)
    except Exception:
        pass
    await _random_delay(1.5, 2.5)
    return await _query_union_credit_card_rows(page)


async def _dump_union_credit_card_artifacts(page: Page, suffix: str) -> None:
    from pathlib import Path

    Path("output").mkdir(exist_ok=True)
    await page.screenshot(
        path=f"output/debug_union_credit_card_{suffix}.png",
        full_page=True,
    )
    html = await page.content()
    Path(f"output/debug_union_credit_card_{suffix}.html").write_text(
        html,
        encoding="utf-8",
    )


async def _collect_union_credit_card_page_rows(
    page: Page,
    *,
    path: str,
    shortcuts: tuple[str, ...],
    artifact_suffix: str,
    debug: bool = False,
) -> list[dict]:
    await page.goto(path, wait_until="networkidle")
    await _random_delay(2.0, 3.0)

    results: list[dict] = []
    results.extend(_parse_union_credit_card_tables(await _read_union_credit_card_tables(page)))
    results.extend(await _query_union_credit_card_rows(page))

    period_assignments = _build_union_period_assignments(await _get_union_selects(page))
    for select_index, option_index in period_assignments:
        await page.locator("select").nth(select_index).select_option(index=option_index)
        await _random_delay(0.4, 0.8)
        results.extend(await _query_union_credit_card_rows(page))

    for text in shortcuts:
        results.extend(await _click_union_credit_card_shortcut(page, text))

    results = _dedupe_credit_card_bills(results)

    if debug or not results:
        await _dump_union_credit_card_artifacts(page, artifact_suffix)

    return results


class UnionBankAdapter(BaseBankAdapter):
    name = "union_bank"
    login_url = "https://www.ubot.com.tw/"

    async def login(
        self, page: Page, id_number: str, username: str, password: str
    ) -> None:
        await page.set_viewport_size({"width": 1920, "height": 1080})
        await page.goto(self.login_url, wait_until="networkidle")
        await _random_delay()

        # Click "網銀登入" to open the login modal
        await page.locator("button:text('網銀登入')").click()
        await _random_delay(1.0, 2.0)

        # Wait for modal to be visible
        await page.locator("#sid").wait_for(state="visible", timeout=10000)
        await _random_delay(0.5, 1.0)

        # Fill form
        await page.locator("#sid").fill(id_number)
        await _random_delay(0.3, 0.8)

        await page.locator("#nickname").fill(username)
        await _random_delay(0.3, 0.8)

        await page.locator("#password").fill(password)
        await _random_delay(0.3, 0.8)

        # Solve CAPTCHA
        captcha_text = await solve_captcha(page, "img[alt='CAPTCHA']")
        await page.locator("#CAPTCHA").fill(captcha_text)
        await _random_delay(0.3, 0.8)

        # Submit
        await page.locator("button[type='submit']:has-text('登入')").click()

        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay()

    async def check_login_success(self, page: Page) -> str | None:
        await _random_delay(1.0, 2.0)

        url = page.url

        # Best check: URL changed to the banking app
        if "/ubot/#/" in url:
            # Logged in — dismiss any post-login popups (e.g. password change reminder)
            for _ in range(3):
                close_btn = page.locator(
                    "button:text('確定'), button:text('關閉'), "
                    "button:text('下次再提醒'), button[class*='close']"
                )
                try:
                    await close_btn.first.wait_for(state="visible", timeout=2000)
                    await close_btn.first.click()
                    await _random_delay(0.5, 1.0)
                except Exception:
                    break
            return None

        # Still on homepage — check for error
        # CAPTCHA error shows as inline validation text
        body_text = await page.evaluate(
            "() => document.body.innerText.substring(0, 500)"
        )
        if "驗證碼" in body_text and "錯誤" in body_text:
            return "captcha_error"
        if "請輸入驗證碼" in body_text:
            return "captcha_error"

        # Check if login form is still visible
        login_btn = page.locator("button[type='submit']:has-text('登入')")
        try:
            await login_btn.wait_for(state="visible", timeout=2000)
            return "captcha_error"  # Still on login page
        except Exception:
            return None

    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch Union Bank transactions via SPA hash navigation."""
        async def open_transaction_page() -> None:
            await page.goto(
                "https://www.ubot.com.tw/ubot/#/B0101001", wait_until="networkidle"
            )
            await _random_delay(2.0, 3.0)

        await open_transaction_page()

        # Wait for Vue-rendered form elements
        await _random_delay(1.0, 2.0)

        if debug:
            from pathlib import Path
            Path("output").mkdir(exist_ok=True)
            # Dump rendered form elements
            form_info = await page.evaluate("""() => {
                const selects = document.querySelectorAll('select');
                const inputs = document.querySelectorAll('input:not([type=hidden])');
                const buttons = document.querySelectorAll('button');
                return {
                    selects: Array.from(selects).map(s => ({ id: s.id, name: s.name, options: s.options.length, class: s.className.substring(0, 50) })),
                    inputs: Array.from(inputs).map(i => ({ id: i.id, name: i.name, type: i.type, placeholder: i.placeholder, class: i.className.substring(0, 50) })),
                    buttons: Array.from(buttons).map(b => ({ text: b.textContent.trim().substring(0, 30), type: b.type, class: b.className.substring(0, 50) })),
                };
            }""")
            print(f"[DEBUG] Form selects: {form_info['selects']}")
            print(f"[DEBUG] Form inputs: {form_info['inputs']}")
            print(f"[DEBUG] Form buttons: {form_info['buttons'][:10]}")
            await page.screenshot(
                path="output/debug_union_transactions.png", full_page=True
            )

        account_options: list[dict] = []
        select_el = page.locator("select")
        if await select_el.count() > 0:
            options = select_el.first.locator("option")
            count = await options.count()
            for i in range(count):
                value = await options.nth(i).get_attribute("value")
                text = (await options.nth(i).text_content() or "").strip()
                if value and value.strip():
                    match = re.search(r"\d{8,}", text or "")
                    account_options.append(
                        {
                            "index": i,
                            "account_key": match.group() if match else (value or "").strip(),
                            "text": text,
                        }
                    )
        if not account_options:
            account_options = [{"index": 0, "account_key": "", "text": ""}]

        all_transactions: list[dict] = []
        for option_idx, option in enumerate(account_options):
            if option_idx > 0:
                await open_transaction_page()

            select_el = page.locator("select")
            if await select_el.count() > 0:
                await select_el.first.select_option(index=option["index"])
                await _random_delay(0.5, 1.0)

            if not self.deposit_account_no and option["account_key"]:
                self.deposit_account_no = option["account_key"]

            data = await page.evaluate("""() => {
                const results = [];
                const dateRe = /^\\d{4}\\/\\d{1,2}\\/\\d{1,2}/;

                const rows = document.querySelectorAll('table tr, .table tr');
                for (const row of rows) {
                    const cells = row.querySelectorAll('td');
                    if (cells.length >= 4) {
                        const first = cells[0].textContent.trim();
                        if (dateRe.test(first)) {
                            results.push({
                                date: first.split(' ')[0].replace(/\\//g, '-'),
                                description: cells[1].textContent.trim() || cells[2].textContent.trim(),
                                amount: parseFloat(cells[cells.length - 2].textContent.trim().replace(/,/g, '')) || 0,
                                balance: parseFloat(cells[cells.length - 1].textContent.trim().replace(/,/g, '')) || 0,
                                raw_text: Array.from(cells).map(c => c.textContent.trim()).join(' | '),
                            });
                        }
                    }
                }
                if (results.length > 0) return results;

                const allText = document.body.innerText;
                const lines = allText.split('\\n').map(l => l.trim()).filter(Boolean);
                for (let i = 0; i < lines.length; i++) {
                    if (dateRe.test(lines[i])) {
                        results.push({
                            date: lines[i].split(' ')[0].replace(/\\//g, '-'),
                            description: lines[i + 1] || '',
                            amount: 0,
                            balance: 0,
                            raw_text: lines.slice(i, i + 5).join(' | '),
                        });
                    }
                }
                return results;
            }""")

            for item in data or []:
                item["account_key"] = option["account_key"]
            all_transactions.extend(data or [])
        data = all_transactions

        if debug:
            html = await page.content()
            from pathlib import Path
            Path("output/debug_union_transactions.html").write_text(html, encoding="utf-8")

        return data or []

    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch Union Bank credit card details from billed and unbilled pages."""
        results: list[dict] = []
        results.extend(
            await _collect_union_credit_card_page_rows(
                page,
                path="https://www.ubot.com.tw/ubot/#/F0301001",
                shortcuts=("未出帳", "本期"),
                artifact_suffix="f0301001",
                debug=debug,
            )
        )
        results.extend(
            await _collect_union_credit_card_page_rows(
                page,
                path="https://www.ubot.com.tw/ubot/#/F0201001",
                shortcuts=("最近一期",),
                artifact_suffix="f0201001",
                debug=debug,
            )
        )

        results = _dedupe_credit_card_bills(results)
        return results

    async def fetch_credit_card_summary(
        self, page: Page, *, debug: bool = False
    ) -> dict | None:
        await page.goto(
            "https://www.ubot.com.tw/ubot/#/F0101001", wait_until="networkidle"
        )
        await _random_delay(2.0, 3.0)

        if debug:
            from pathlib import Path

            Path("output").mkdir(exist_ok=True)
            await page.screenshot(
                path="output/debug_union_credit_card_summary.png", full_page=True
            )
            html = await page.content()
            Path("output/debug_union_credit_card_summary.html").write_text(
                html, encoding="utf-8"
            )

        body_text = await page.evaluate("() => document.body.innerText || ''")
        return parse_credit_card_summary_text(body_text)


# Register adapter
from bank_scraper.registry import register  # noqa: E402

register(UnionBankAdapter)
