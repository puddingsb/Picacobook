"""Yuanta Bank (元大銀行) adapter — deposits + loans only."""

import asyncio
import re
from datetime import datetime, timedelta
from pathlib import Path

from playwright.async_api import Page, Frame

from bank_scraper.base import BaseBankAdapter
from bank_scraper.captcha import solve_captcha

import ddddocr
from PIL import Image
import io
import numpy as np

_ocr_instance: ddddocr.DdddOcr | None = None


def _get_ocr() -> ddddocr.DdddOcr:
    global _ocr_instance
    if _ocr_instance is None:
        _ocr_instance = ddddocr.DdddOcr(show_ad=False)
    return _ocr_instance


def _preprocess_captcha(image_bytes: bytes, threshold: int = 100) -> bytes:
    """Remove grid background from Yuanta CAPTCHA for better OCR."""
    img = Image.open(io.BytesIO(image_bytes)).convert("L")  # grayscale
    data = np.array(img)
    data = np.where(data < threshold, 0, 255).astype(np.uint8)
    result = Image.fromarray(data)
    buf = io.BytesIO()
    result.save(buf, format="PNG")
    return buf.getvalue()


def _normalize_captcha(text: str) -> str:
    """Extract exactly 6 digits from OCR result."""
    digits = re.sub(r"[^0-9]", "", text.strip())
    if len(digits) >= 6:
        return digits[:6]
    return digits.ljust(6, "0")


async def _random_delay(lo: float = 1.0, hi: float = 2.0) -> None:
    import random

    await asyncio.sleep(random.uniform(lo, hi))


async def _dump(page: Page, label: str) -> None:
    """Save screenshot + HTML for debugging."""
    Path("output").mkdir(exist_ok=True)
    ts = datetime.now().strftime("%Y%m%d_%H%M%S")
    prefix = f"output/debug_yuanta_{label}_{ts}"
    try:
        await page.screenshot(path=f"{prefix}.png", full_page=True)
    except Exception:
        pass
    for i, frame in enumerate(page.frames):
        try:
            fhtml = await frame.content()
            Path(f"{prefix}_frame_{i}.html").write_text(
                f"<!-- url: {frame.url} -->\n{fhtml}", encoding="utf-8"
            )
        except Exception:
            pass


def _get_main_frame(page: Page) -> Frame:
    """Get the 'main' frame inside the frameset."""
    for frame in page.frames:
        if frame.name == "main" or "ibanc_b" in frame.url:
            return frame
    if len(page.frames) > 1:
        return page.frames[-1]
    return page.main_frame


def _parse_number(text: str) -> float | None:
    """Extract a number from text like '913,493' or '2.990%'."""
    m = re.search(r"-?[\d,]+(?:\.\d+)?", text.replace(" ", ""))
    if m:
        return float(m.group().replace(",", ""))
    return None


# ---------- Adapter ----------


class YuantaAdapter(BaseBankAdapter):
    name = "yuanta"
    login_url = "https://ebank.yuantabank.com.tw/nib/"

    async def login(
        self, page: Page, id_number: str, username: str, password: str
    ) -> None:
        self._last_alert = None
        page.on("dialog", lambda dialog: self._handle_dialog(dialog))

        await page.goto(self.login_url, wait_until="networkidle")
        await _random_delay(2.0, 3.0)

        frame = _get_main_frame(page)

        # Dismiss "previous session not logged out" modal if present
        try:
            relogin_btn = frame.locator("#reloginBT")
            await relogin_btn.wait_for(state="visible", timeout=3000)
            await relogin_btn.click()
            await _random_delay(1.0, 2.0)
        except Exception:
            pass

        await frame.locator("#custidMask").wait_for(state="visible", timeout=10000)

        # Fill all fields via JS for speed (avoid CAPTCHA expiration)
        await frame.evaluate("""(args) => {
            const [idNo, user, pass] = args;
            const id = idNo.toUpperCase();
            document.getElementById('custidMask').value = id;
            document.getElementById('custid').value = id;
            const custno = document.getElementById('custnoInput');
            custno.removeAttribute('readonly');
            custno.value = user;
            const custcode = document.getElementById('custcode');
            custcode.removeAttribute('readonly');
            custcode.value = pass;
        }""", [id_number, username, password])
        await _random_delay(0.5, 1.0)

        # Solve CAPTCHA — extract raw pixels via canvas (no new HTTP request)
        captcha_el = frame.locator("img[src*='gotp']")
        await captcha_el.wait_for(state="visible", timeout=10000)
        ocr = _get_ocr()

        # Use canvas to get the original image data from the already-loaded <img>
        canvas_data = await captcha_el.evaluate("""(img) => {
            const canvas = document.createElement('canvas');
            canvas.width = img.naturalWidth;
            canvas.height = img.naturalHeight;
            const ctx = canvas.getContext('2d');
            ctx.drawImage(img, 0, 0);
            return canvas.toDataURL('image/png').split(',')[1];
        }""")

        if canvas_data:
            import base64
            img_bytes = base64.b64decode(canvas_data)
            preprocessed = _preprocess_captcha(img_bytes)
            captcha_text = _normalize_captcha(ocr.classification(preprocessed))
            print(f"[DEBUG] Yuanta CAPTCHA: {captcha_text} (canvas)")
        else:
            screenshot_bytes = await captcha_el.screenshot()
            captcha_text = _normalize_captcha(ocr.classification(screenshot_bytes))
            print(f"[DEBUG] Yuanta CAPTCHA: {captcha_text} (screenshot)")
        await frame.locator("#gcode").fill(captcha_text)

        # SAFETY CHECK
        filled = await frame.evaluate("""() => {
            return {
                id: document.getElementById('custidMask')?.value?.length || 0,
                user: document.getElementById('custnoInput')?.value?.length || 0,
                pass: document.getElementById('custcode')?.value?.length || 0,
                captcha: document.getElementById('gcode')?.value || '',
            };
        }""")
        print(f"[DEBUG] Yuanta filled: ID={filled['id']}, "
              f"User={filled['user']}, Pass={filled['pass']}, "
              f"Captcha={filled['captcha']}")

        if filled["user"] == 0 or filled["pass"] == 0:
            raise RuntimeError(
                f"SAFETY STOP: fields not filled. "
                f"ID={filled['id']}, User={filled['user']}, Pass={filled['pass']}. "
                f"NOT submitting to avoid account lock."
            )

        login_btn = frame.locator("a[href*='doPreLogin']")
        await login_btn.click()

        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay(2.0, 3.0)

    def _handle_dialog(self, dialog):
        self._last_alert = dialog.message
        print(f"[DEBUG] Yuanta alert: {dialog.message}")

        async def _safe_accept():
            try:
                await dialog.accept()
            except Exception:
                pass

        asyncio.ensure_future(_safe_accept())

    async def check_login_success(self, page: Page) -> str | None:
        await _random_delay(1.0, 2.0)

        alert = self._last_alert
        if alert:
            self._last_alert = None
            if any(kw in alert for kw in ["密碼", "代號", "鎖定", "停用"]):
                return f"login_error: {alert}"
            if "驗證碼" in alert or "系統忙碌" in alert:
                return "captcha_error"
            return f"login_error: {alert}"

        frame = _get_main_frame(page)
        body_text = await frame.evaluate("() => document.body?.innerText || ''")

        for kw in ["密碼錯誤", "密碼有誤", "代號錯誤", "鎖定", "停用", "錯誤次數"]:
            if kw in body_text:
                return f"login_error: {kw}"

        for kw in ["驗證碼不正確", "驗證碼已過期", "驗證碼錯誤"]:
            if kw in body_text:
                return "captcha_error"

        try:
            await frame.locator("#custidMask").wait_for(state="visible", timeout=3000)
            return "captcha_error"
        except Exception:
            pass

        return None

    async def _navigate_menu(self, page: Page, action: str) -> Frame:
        frame = _get_main_frame(page)
        await frame.evaluate(f"""() => {{
            document.mform.menutype.value = '{action}';
            document.mform.action = '../tx/{action}';
            document.mform.submit();
        }}""")
        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay(2.0, 3.0)
        return _get_main_frame(page)

    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch deposit transactions in 3-month chunks for 6 months total."""
        frame = await self._navigate_menu(page, "transactiondetails")

        account_options = await frame.evaluate("""() => {
            const sel = document.querySelector('select');
            if (!sel) return [];
            return Array.from(sel.options)
                .map((opt, index) => ({
                    index,
                    value: (opt.value || '').trim(),
                    text: (opt.textContent || '').trim(),
                }))
                .filter((opt) => opt.value);
        }""")
        if not account_options:
            account_options = [{"index": 0, "value": "", "text": ""}]

        def resolve_account_key(option: dict) -> str:
            text = option.get("text", "")
            value = option.get("value", "")
            match = re.search(r"\d{8,}", text or "")
            return match.group() if match else str(value or "").strip()

        if account_options:
            first_key = resolve_account_key(account_options[0])
            if first_key:
                self.deposit_account_no = first_key
                print(f"[DEBUG] Yuanta deposit account: {first_key}")

        now = datetime.now()
        all_txns: list[dict] = []

        # Query in 2 chunks: [6 months ago → 3 months ago], [3 months ago → today]
        chunks = [
            (now - timedelta(days=180), now - timedelta(days=90)),
            (now - timedelta(days=90), now),
        ]

        for option_idx, option in enumerate(account_options):
            account_key = resolve_account_key(option)
            for chunk_idx, (start, end) in enumerate(chunks):
                sdate = start.strftime("%Y/%m/%d")
                edate = end.strftime("%Y/%m/%d")
                print(
                    f"[DEBUG] Yuanta txn account {option_idx + 1} chunk {chunk_idx + 1}: {sdate} ~ {edate}"
                )

                if option_idx > 0 or chunk_idx > 0:
                    frame = await self._navigate_menu(page, "transactiondetails")

                await frame.evaluate("""(args) => {
                    const [accountIndex, sdate, edate] = args;
                    const sel = document.querySelector('select');
                    if (sel && accountIndex >= 0) {
                        sel.selectedIndex = accountIndex;
                        sel.dispatchEvent(new Event('change', { bubbles: true }));
                    }
                    document.getElementById('sdate').value = sdate;
                    document.getElementById('edate').value = edate;
                    const timeValue = document.querySelector('input[name="timevalue"]');
                    if (timeValue) timeValue.value = '0';
                    const pageSize = document.querySelector('input[name="pagesize"]');
                    if (pageSize) pageSize.value = '2';
                }""", [option["index"], sdate, edate])

                submit = frame.locator("a:text('確認送出')")
                try:
                    await submit.click()
                except Exception:
                    print(f"[DEBUG] Yuanta submit button not found for chunk {chunk_idx + 1}")
                    continue

                await page.wait_for_load_state("networkidle", timeout=30000)
                await _random_delay(2.0, 3.0)

                frame = _get_main_frame(page)

                rows = await frame.evaluate("""() => {
                    const tables = document.querySelectorAll('table');
                    for (const table of tables) {
                        const headers = Array.from(table.querySelectorAll('tr:first-child td, tr:first-child th'))
                            .map(c => c.textContent.trim());
                        if (headers.includes('帳務日期') || headers.includes('交易日期')) {
                            const dataRows = Array.from(table.querySelectorAll('tr')).slice(1);
                            return dataRows.map(r => {
                                const cells = Array.from(r.querySelectorAll('td'))
                                    .map(c => c.textContent.trim());
                                return cells;
                            }).filter(r => r.length >= 8);
                        }
                    }
                    return [];
                }""")

                for row in rows:
                    if len(row) < 9:
                        continue

                    date = row[2]
                    description = row[5]
                    withdraw = row[6]
                    deposit = row[7]
                    balance_text = row[8]
                    memo = row[10] if len(row) > 10 else ""

                    withdraw_val = _parse_number(withdraw) if withdraw else None
                    deposit_val = _parse_number(deposit) if deposit else None
                    balance_val = _parse_number(balance_text) if balance_text else 0

                    if deposit_val and deposit_val > 0:
                        amount = deposit_val
                    elif withdraw_val and withdraw_val > 0:
                        amount = -withdraw_val
                    else:
                        continue

                    desc = description
                    if memo:
                        desc = f"{description} {memo}".strip()

                    all_txns.append({
                        "date": date,
                        "description": desc,
                        "amount": amount,
                        "balance": balance_val,
                        "currency": "TWD",
                        "raw_text": " | ".join(row),
                        "account_key": account_key,
                    })

        print(f"[DEBUG] Yuanta total transactions: {len(all_txns)}")
        return all_txns

    async def fetch_loans(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch loan info from loan summary + detail pages."""
        frame = await self._navigate_menu(page, "loansummary")

        # Get loan account numbers from summary table
        loan_accounts = await frame.evaluate("""() => {
            const tables = document.querySelectorAll('table');
            const accounts = [];
            for (const table of tables) {
                const rows = Array.from(table.querySelectorAll('tr'));
                for (const row of rows) {
                    const cells = Array.from(row.querySelectorAll('td'))
                        .map(c => c.textContent.trim());
                    // Look for rows with loan account numbers (digits)
                    if (cells.length >= 5) {
                        const acctCell = cells[1] || '';
                        const match = acctCell.match(/(\\d{10,})/);
                        if (match) {
                            accounts.push({
                                acctno: match[1],
                                description: acctCell,
                                balance: cells[3] || cells[2] || '0',
                            });
                        }
                    }
                }
            }
            return accounts;
        }""")

        print(f"[DEBUG] Yuanta loan accounts found: {len(loan_accounts)}")
        if loan_accounts:
            self.loan_account_no = loan_accounts[0]["acctno"]

        loans = []
        for acct in loan_accounts:
            # Navigate to loan detail page
            detail_url = f"../tx/loaninformation?type=page&acctno={acct['acctno']}&src=0&cid=null"
            await frame.evaluate(f"""() => {{
                document.mform.action = '{detail_url}';
                document.mform.submit();
            }}""")
            await page.wait_for_load_state("networkidle", timeout=30000)
            await _random_delay(1.5, 2.5)

            frame = _get_main_frame(page)

            # Parse loan detail table (key-value pairs in 4-column rows)
            detail = await frame.evaluate("""() => {
                const result = {};
                const tables = document.querySelectorAll('table');
                for (const table of tables) {
                    const rows = Array.from(table.querySelectorAll('tr'));
                    for (const row of rows) {
                        const cells = Array.from(row.querySelectorAll('td, th'))
                            .map(c => c.textContent.trim());
                        // Parse pairs: [label1, value1, label2, value2]
                        for (let i = 0; i < cells.length - 1; i += 2) {
                            if (cells[i] && cells[i + 1]) {
                                result[cells[i]] = cells[i + 1];
                            }
                        }
                    }
                }
                return result;
            }""")

            description = detail.get("產品名稱", acct["description"])
            balance = _parse_number(detail.get("目前餘額", acct["balance"]))
            rate = _parse_number(detail.get("利率", "0"))
            maturity = detail.get("到期日", "")

            raw_parts = [f"{k}: {v}" for k, v in detail.items()]
            raw_text = " | ".join(raw_parts)

            if balance is not None:
                loans.append({
                    "description": description,
                    "amount": -abs(balance),
                    "interest_rate": rate or 0,
                    "maturity_date": maturity,
                    "currency": "TWD",
                    "raw_text": raw_text,
                    "account_key": acct["acctno"],
                })

            # Go back to loan summary for next account
            if len(loan_accounts) > 1:
                frame = await self._navigate_menu(page, "loansummary")

        print(f"[DEBUG] Yuanta loans parsed: {len(loans)}")
        return loans

    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        return []

    async def fetch_credit_card_summary(
        self, page: Page, *, debug: bool = False
    ) -> dict | None:
        return None


# Register adapter
from bank_scraper.registry import register  # noqa: E402

register(YuantaAdapter)
