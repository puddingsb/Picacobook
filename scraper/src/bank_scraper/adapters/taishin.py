import asyncio
import re
import random
from html.parser import HTMLParser

from playwright.async_api import Page, Frame

from bank_scraper.base import BaseBankAdapter
from bank_scraper.captcha import solve_captcha

# Regex to extract account number from option text
# Supports: 2888-10-0185399-9, 21522000043176, 2011-53-0216513-1
_re_account_no = re.compile(r"\d[\d-]{7,}\d")

# ---------- Parser helpers ----------

_DATE_PATTERN = re.compile(r"^\d{4}/\d{1,2}/\d{1,2}")
_AMOUNT_PATTERN = re.compile(r"-?[\d,]+(?:\.\d+)?")


def _parse_number(text: str) -> float:
    cleaned = text.replace(",", "").strip()
    if not cleaned:
        return 0.0
    try:
        return float(cleaned)
    except ValueError:
        return 0.0


def _extract_number(text: str) -> float | None:
    match = _AMOUNT_PATTERN.search(text)
    if not match:
        return None
    try:
        return float(match.group(0).replace(",", ""))
    except ValueError:
        return None


def _normalize_date(date_str: str) -> str:
    date_part = date_str.strip().split(" ")[0]
    return date_part.replace("/", "-")


def parse_credit_card_summary_text(text: str) -> dict | None:
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    credit_limit = None
    available_credit = None
    total_amount_due = None
    amount_paid = None
    statement_date = None

    for index, line in enumerate(lines):
        if credit_limit is None and "信用額度" in line:
            credit_limit = _extract_number(line)
            if credit_limit is None and index + 1 < len(lines):
                credit_limit = _extract_number(lines[index + 1])

        if available_credit is None and (
            "可用餘額" in line or "可用額度" in line
        ):
            available_credit = _extract_number(line)
            if available_credit is None and index + 1 < len(lines):
                available_credit = _extract_number(lines[index + 1])

        if total_amount_due is None and "本期帳單應繳金額" in line:
            total_amount_due = _extract_number(line)
            if total_amount_due is None and index + 1 < len(lines):
                total_amount_due = _extract_number(lines[index + 1])

        if amount_paid is None and "已繳總金額" in line:
            amount_paid = _extract_number(line)
            if amount_paid is None and index + 1 < len(lines):
                amount_paid = _extract_number(lines[index + 1])

        if statement_date is None and "結帳日" in line:
            # The statement date is usually on the next line as a day number
            if index + 1 < len(lines):
                day = lines[index + 1].strip()
                if day.isdigit():
                    statement_date = day

    if credit_limit is None or available_credit is None:
        return None

    result = {
        "credit_limit": credit_limit,
        "available_credit": available_credit,
        "raw_text": " | ".join(lines),
    }
    if total_amount_due is not None:
        result["total_amount_due"] = total_amount_due
    if amount_paid is not None:
        result["amount_paid"] = amount_paid
    if statement_date is not None:
        result["statement_date"] = statement_date

    return result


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


def _summarize_error_text(text: str) -> str:
    cleaned = " ".join(text.split())
    if len(cleaned) <= 120:
        return cleaned
    return f"{cleaned[:117]}..."


async def _extract_login_error(frame: Frame) -> str | None:
    payload = await frame.evaluate("""() => {
        const visibleText = (el) => {
            if (!el) return '';
            const style = window.getComputedStyle(el);
            if (style.display === 'none' || style.visibility === 'hidden') return '';
            return (el.textContent || '').trim();
        };

        const popupTexts = Array.from(document.querySelectorAll('._popup.active, .popup.active, [role="alert"]'))
            .map(visibleText)
            .filter(Boolean);

        const candidateTexts = Array.from(document.querySelectorAll(
            '.error, .error-msg, .error-message, .warning, .alert, .msg, .message'
        ))
            .map(visibleText)
            .filter(Boolean);

        const bodyText = (document.body?.innerText || '')
            .split('\\n')
            .map((line) => line.trim())
            .filter(Boolean);

        return {
            popupTexts,
            candidateTexts,
            bodyLines: bodyText.slice(0, 80),
        };
    }""")

    # Generic button labels — not real errors
    ignore_texts = {"確定", "關閉", "取消", "確認", ""}

    for text in payload["popupTexts"]:
        if text and text not in ignore_texts:
            return _summarize_error_text(text)

    keywords = [
        "驗證碼",
        "密碼錯誤",
        "密碼有誤",
        "身分證",
        "使用者代號",
        "登入失敗",
        "鎖定",
        "重新登入",
    ]

    for text in payload["candidateTexts"]:
        if any(keyword in text for keyword in keywords):
            return _summarize_error_text(text)

    for line in payload["bodyLines"]:
        if any(keyword in line for keyword in keywords):
            return _summarize_error_text(line)

    return None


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


async def _click_text_target(frame: Frame, candidates: list[str]) -> bool:
    old_hash = await frame.evaluate("() => location.hash")
    clicked = await frame.evaluate(
        """(targetTexts) => {
            const normalize = (value) => (value || '').replace(/\\s+/g, ' ').trim();
            const elements = Array.from(document.querySelectorAll(
                'a, button, input[type="button"], input[type="submit"], [role="button"]'
            ));

            for (const candidate of targetTexts) {
                const target = normalize(candidate);
                const element = elements.find((item) => {
                    const text = normalize(item.innerText || item.textContent || item.value);
                    return text === target || text.includes(target);
                });
                if (element) {
                    element.click();
                    return true;
                }
            }
            return false;
        }""",
        candidates,
    )
    if not clicked:
        return False

    for _ in range(30):
        await asyncio.sleep(0.5)
        new_hash = await frame.evaluate("() => location.hash")
        if new_hash != old_hash:
            break

    await frame.wait_for_load_state("networkidle", timeout=30000)
    await _random_delay(1.0, 2.0)
    return True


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

        # Dismiss all popups
        for _ in range(5):
            popup = frame.locator("._popup.active")
            try:
                await popup.first.wait_for(state="visible", timeout=2000)
            except Exception:
                break

            text = (await popup.first.text_content() or "").strip()

            if "驗證碼" in text:
                try:
                    btn = popup.first.locator(
                        "button.js-popup-close, button:text('確定')"
                    )
                    await btn.first.click()
                    await _random_delay(0.3, 0.5)
                except Exception:
                    pass
                return "captcha_error"

            # Informational popups (e.g. password change reminder) — dismiss, not error
            is_reminder = any(kw in text for kw in ("提醒您", "變更", "3個月"))
            if not is_reminder and any(
                keyword in text
                for keyword in ("密碼錯誤", "密碼有誤", "身分證", "使用者代號", "登入失敗", "鎖定")
            ):
                return _summarize_error_text(text)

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
            error_text = await _extract_login_error(frame)
            if error_text:
                if "驗證碼" in error_text:
                    return "captcha_error"
                if any(kw in error_text for kw in ("密碼", "身分證", "代號", "鎖定")):
                    return f"login_error: {error_text}"
            # Still on login page — most likely CAPTCHA was wrong, retry
            return "captcha_error"
        except Exception:
            return None

    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch deposit transactions — select 12個月 period for 1 year."""
        frame = _get_login_frame(page)
        await _click_menu_item(frame, "查詢交易明細")
        await frame.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay()

        account_options: list[dict] = []
        select_el = frame.locator("select")
        if await select_el.count() > 0:
            options = select_el.first.locator("option")
            count = await options.count()
            for i in range(count):
                value = await options.nth(i).get_attribute("value")
                text = (await options.nth(i).text_content() or "").strip()
                if value and value.strip():
                    match = _re_account_no.search(text)
                    account_options.append(
                        {
                            "index": i,
                            "account_key": match.group() if match else value.strip(),
                        }
                    )
        if not account_options:
            account_options = [{"index": 0, "account_key": ""}]

        all_txns: list[dict] = []
        for option_idx, option in enumerate(account_options):
            if option_idx > 0:
                frame = _get_login_frame(page)
                await _click_menu_item(frame, "查詢交易明細")
                await frame.wait_for_load_state("networkidle", timeout=30000)
                await _random_delay()

            select_el = frame.locator("select")
            if await select_el.count() > 0:
                await select_el.first.select_option(index=option["index"])
                await _random_delay(0.3, 0.8)

            account_key = option["account_key"]
            if not self.deposit_account_no and account_key:
                self.deposit_account_no = account_key

            # Select "12個月" period from the second select
            all_selects = frame.locator("select")
            sel_count = await all_selects.count()
            if sel_count >= 2:
                period_sel = all_selects.nth(1)
                period_options = period_sel.locator("option")
                opt_count = await period_options.count()
                for i in range(opt_count):
                    text = (await period_options.nth(i).text_content() or "").strip()
                    if "12" in text:
                        await period_sel.select_option(index=i)
                        break
                await _random_delay(0.3, 0.8)

            query_btn = frame.locator("button:text('查詢'), input[value='查詢']")
            if await query_btn.count() > 0:
                await query_btn.first.click()
                await frame.wait_for_load_state("networkidle", timeout=30000)
                await _random_delay(2.0, 3.0)

                popup_close = frame.locator(
                    "button:text('關閉'), button.js-popup-close"
                )
                try:
                    await popup_close.first.wait_for(state="visible", timeout=3000)
                    await popup_close.first.click()
                    await _random_delay()
                except Exception:
                    pass

            for _ in range(50):  # max 50 pages
                more_btn = frame.locator(
                    "button:text('查更多資料'), a:text('查更多資料'), "
                    "button:text('查看更多'), a:text('查看更多'), "
                    "button:text('載入更多'), a:text('載入更多'), "
                    "button:has-text('更多'), a:has-text('更多')"
                )
                try:
                    await more_btn.first.wait_for(state="visible", timeout=3000)
                    await more_btn.first.click()
                    await frame.wait_for_load_state("networkidle", timeout=15000)
                    await _random_delay(1.0, 2.0)
                except Exception:
                    break

            html = await frame.content()
            account_txns = parse_transactions_html(html)
            for item in account_txns:
                item["account_key"] = account_key
            all_txns.extend(account_txns)

            if self.deposit_balance is None and account_txns:
                self.deposit_balance = account_txns[0].get("balance", 0)

            if debug:
                from pathlib import Path

                Path("output").mkdir(exist_ok=True)
                suffix = account_key or str(option_idx)
                Path(f"output/debug_taishin_transactions_{suffix}.html").write_text(
                    html, encoding="utf-8"
                )

        print(f"[DEBUG] Taishin total transactions: {len(all_txns)}")
        return all_txns

    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        frame = _get_login_frame(page)
        await _click_menu_item(frame, "查詢信用卡明細")

        await _random_delay(2.0, 3.0)

        if debug:
            from pathlib import Path

            Path("output").mkdir(exist_ok=True)
            await page.screenshot(
                path="output/debug_taishin_credit_card.png", full_page=True
            )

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
            Path("output/debug_taishin_credit_card.html").write_text(
                html, encoding="utf-8"
            )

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
                                account_key: cardLastFour,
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
                        account_key: cardLastFour,
                        raw_text: [txn_date, post_date, description, amount].join(' | '),
                    });
                }
            }

            return results;
        }""")

        return data or []

    async def fetch_credit_card_summary(
        self, page: Page, *, debug: bool = False
    ) -> dict | None:
        frame = _get_login_frame(page)

        if not await _click_text_target(frame, ["信用卡總覽", "信用卡"]):
            for menu_name in ("信用卡總覽", "查詢信用卡總覽"):
                try:
                    await _click_menu_item(frame, menu_name)
                    break
                except RuntimeError:
                    continue

        await frame.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay(2.0, 3.0)

        if debug:
            from pathlib import Path

            Path("output").mkdir(exist_ok=True)
            await page.screenshot(
                path="output/debug_taishin_credit_card_summary.png",
                full_page=True,
            )
            html = await frame.content()
            Path("output/debug_taishin_credit_card_summary.html").write_text(
                html, encoding="utf-8"
            )

        summary = parse_credit_card_summary_text(await frame.inner_text("body"))
        if summary:
            return summary

        summary = await frame.evaluate("""() => {
            const normalize = (value) => (value || '').replace(/\\s+/g, ' ').trim();
            const parseAmount = (value) => {
                const match = normalize(value).match(/-?[\\d,]+(?:\\.\\d+)?/);
                if (!match) return null;
                return parseFloat(match[0].replace(/,/g, ''));
            };

            let creditLimit = null;
            let availableCredit = null;
            let totalAmountDue = null;
            let amountPaid = null;
            let statementDate = null;

            const nodes = Array.from(document.querySelectorAll('body *'));
            for (const node of nodes) {
                const text = normalize(node.textContent);
                if (!text || text.length > 120) continue;

                if (creditLimit === null && text.includes('信用額度')) {
                    creditLimit = parseAmount(text);
                }
                if (availableCredit === null && (
                    text.includes('可用餘額') || text.includes('可用額度')
                )) {
                    availableCredit = parseAmount(text);
                }
                if (totalAmountDue === null && text.includes('本期帳單應繳金額')) {
                    totalAmountDue = parseAmount(text);
                }
                if (amountPaid === null && text.includes('已繳總金額')) {
                    amountPaid = parseAmount(text);
                }
                if (statementDate === null && text.includes('結帳日')) {
                    const dayMatch = text.match(/結帳日\\s*(\\d{1,2})/);
                    if (dayMatch) {
                        statementDate = dayMatch[1];
                    }
                }
            }

            if (creditLimit === null || availableCredit === null) {
                return null;
            }

            const result = {
                credit_limit: creditLimit,
                available_credit: availableCredit,
                raw_text: normalize(document.body.innerText),
            };
            if (totalAmountDue !== null) result.total_amount_due = totalAmountDue;
            if (amountPaid !== null) result.amount_paid = amountPaid;
            if (statementDate !== null) result.statement_date = statementDate;

            return result;
        }""")

        return summary

    async def fetch_loans(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        frame = _get_login_frame(page)

        # Try possible menu names for loan inquiry
        loan_menu_names = ["查詢貸款基本資料", "貸款總覽", "查詢應繳本息"]
        navigated = False
        for menu_name in loan_menu_names:
            try:
                await _click_menu_item(frame, menu_name)
                navigated = True
                break
            except RuntimeError:
                continue

        if not navigated:
            # No loan menu found — user may not have loans
            if debug:
                # Dump all menu items for investigation
                menu_items = await frame.evaluate("""() => {
                    return Array.from(document.querySelectorAll('a._nav_menu__link'))
                        .map(a => a.textContent.trim());
                }""")
                print(f"[DEBUG] Available menu items: {menu_items}")
            return []

        await frame.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay(2.0, 3.0)

        # Select each loan account, query, and collect results
        all_loans: list[dict] = []

        select_el = frame.locator("select")
        if await select_el.count() > 0:
            options = select_el.first.locator("option")
            opt_count = await options.count()

            for i in range(opt_count):
                value = await options.nth(i).get_attribute("value")
                text = (await options.nth(i).text_content() or "").strip()
                # Skip placeholder
                if not value or not value.strip() or "請選擇" in text:
                    continue

                await select_el.first.select_option(index=i)
                if not self.loan_account_no:
                    print(f"[DEBUG] Taishin loan option: value={value}, text={text}")
                    # Don't use select value (may be JS object)
                    # Account number will be extracted from parsed loan page if available
                await _random_delay(0.5, 1.0)

                # Click query button
                query_btn = frame.locator(
                    "input[value='確認查詢'], button:text('確認查詢'), "
                    "button:text('查詢'), input[value='查詢']"
                )
                if await query_btn.count() > 0:
                    await query_btn.first.click()
                    await frame.wait_for_load_state("networkidle", timeout=30000)
                    await _random_delay(2.0, 3.0)

                    popup_close = frame.locator(
                        "button:text('關閉'), button.js-popup-close"
                    )
                    try:
                        await popup_close.first.wait_for(state="visible", timeout=3000)
                        await popup_close.first.click()
                        await _random_delay()
                    except Exception:
                        pass

                if debug:
                    from pathlib import Path

                    Path("output").mkdir(exist_ok=True)
                    await page.screenshot(
                        path=f"output/debug_taishin_loans_{i}.png", full_page=True
                    )
                    html = await frame.content()
                    Path(f"output/debug_taishin_loans_{i}.html").write_text(
                        html, encoding="utf-8"
                    )

                # Parse this loan's data
                loan_data = await self._parse_loan_page(frame, text)
                if loan_data:
                    if not self.loan_account_no and loan_data.get("account_no"):
                        self.loan_account_no = loan_data["account_no"]
                    loan_data["account_key"] = loan_data.get("account_no", "")
                    loan_data.pop("account_no", None)
                    all_loans.append(loan_data)

        if debug and not all_loans:
            from pathlib import Path

            Path("output").mkdir(exist_ok=True)
            await page.screenshot(
                path="output/debug_taishin_loans.png", full_page=True
            )
            html = await frame.content()
            Path("output/debug_taishin_loans.html").write_text(
                html, encoding="utf-8"
            )

        return all_loans

    @staticmethod
    async def _parse_loan_page(frame: Frame, account_text: str) -> dict | None:
        """Parse loan detail from the currently displayed page.

        Taishin displays loan info as consecutive lines:
          貸款種類
          信用貸款
          貸款期間
          2025/03/12~2032/03/12
          貸款利率
          3.88%
          核准金額
          1,000,000
          目前本金額度
          862,476
        """
        data = await frame.evaluate("""(accountText) => {
            const allText = document.body.innerText;
            const lines = allText.split('\\n').map(l => l.trim()).filter(Boolean);

            let desc = accountText || '';
            let amt = 0;
            let rt = 0;
            let matDate = '';
            let acctNo = '';
            const rawPairs = [];

            for (let i = 0; i < lines.length - 1; i++) {
                const label = lines[i];
                const value = lines[i + 1];

                // Loan type / description
                if (label === '貸款種類' || label === '借款種類' || label === '產品名稱' || label === '貸款名稱') {
                    desc = value;
                    rawPairs.push(label + ': ' + value);
                }
                // Loan period — extract end date as maturity
                if (label === '貸款期間' || label === '借款期間' || label === '合約期間') {
                    const match = value.match(/~(\\d{4}\\/\\d{1,2}\\/\\d{1,2})/);
                    if (match) matDate = match[1].replace(/\\//g, '-');
                    rawPairs.push(label + ': ' + value);
                }
                // Interest rate
                if (label === '貸款利率' || label === '年利率' || label === '計息利率' || label.includes('利率')) {
                    const match = value.match(/(\\d+\\.?\\d*)\\s*%?/);
                    if (match) rt = parseFloat(match[1]);
                    rawPairs.push(label + ': ' + value);
                }
                // Outstanding balance (primary target)
                if (label === '目前本金額度' || label === '目前本金餘額'
                    || label === '貸款餘額' || label === '本金餘額') {
                    const match = value.match(/([\\d,]+\\.?\\d*)/);
                    if (match) amt = parseFloat(match[1].replace(/,/g, ''));
                    rawPairs.push(label + ': ' + value);
                }
                // Approved amount (fallback if no balance found)
                if (!amt && (label === '核准金額' || label === '借款金額')) {
                    rawPairs.push(label + ': ' + value);
                }
                // Account number
                if (!acctNo && (label === '貸款帳號' || label === '放款帳號' || label === '借款帳號' || label === '帳號')) {
                    const m = value.match(/(\d[\d-]{7,}\d)/);
                    if (m) acctNo = m[1];
                    rawPairs.push(label + ': ' + value);
                }
            }

            if (amt > 0) {
                return {
                    description: desc || '貸款',
                    amount: -amt,
                    interest_rate: rt,
                    maturity_date: matDate,
                    account_no: acctNo,
                    raw_text: rawPairs.join(' | ') || accountText,
                };
            }
            return null;
        }""", account_text)

        return data


# Register adapter
from bank_scraper.registry import register  # noqa: E402

register(TaishinAdapter)
