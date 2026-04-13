import asyncio
import random
import re

from playwright.async_api import Page

from bank_scraper.base import BaseBankAdapter


async def _random_delay(min_s: float = 0.5, max_s: float = 2.0) -> None:
    await asyncio.sleep(random.uniform(min_s, max_s))


def _normalize_date(date_str: str) -> str:
    """Convert date formats like 2026/04/09 or 2026-04-09 to 2026-04-09."""
    return date_str.strip().split(" ")[0].replace("/", "-")


def _parse_number(text: str) -> float:
    cleaned = text.replace(",", "").replace(" ", "").strip()
    if not cleaned:
        return 0.0
    try:
        return float(cleaned)
    except ValueError:
        return 0.0


class LineBankAdapter(BaseBankAdapter):
    name = "line_bank"
    login_url = "https://accessibility.linebank.com.tw/login"

    async def login(
        self, page: Page, id_number: str, username: str, password: str
    ) -> None:
        await page.goto(self.login_url, wait_until="networkidle")
        await _random_delay()

        # The accessible site has simple textboxes — no iframe, no CAPTCHA
        inputs = page.locator("main input[type='text'], main input[type='password'], main input:not([type])")
        count = await inputs.count()

        # Fill the three fields in order: 身分證字號, 使用者代號, 密碼
        if count >= 3:
            await inputs.nth(0).fill(id_number)
            await _random_delay(0.3, 0.8)
            await inputs.nth(1).fill(username)
            await _random_delay(0.3, 0.8)
            await inputs.nth(2).fill(password)
            await _random_delay(0.3, 0.8)
        else:
            # Fallback: use placeholder-based selectors
            id_input = page.locator("input[placeholder*='身分證']")
            await id_input.fill(id_number)
            await _random_delay(0.3, 0.8)

            user_input = page.locator("input[placeholder*='使用者代號']")
            await user_input.fill(username)
            await _random_delay(0.3, 0.8)

            pwd_input = page.locator("input[placeholder*='密碼']")
            await pwd_input.fill(password)
            await _random_delay(0.3, 0.8)

        # Click login button
        login_btn = page.locator("button:has-text('登入友善網路銀行'), button:has-text('登入')")
        await login_btn.first.click()

        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay()

    async def check_login_success(self, page: Page) -> str | None:
        await _random_delay(1.0, 2.0)

        url = page.url

        # Success: navigated away from login page
        if "/login" not in url:
            # Dismiss any post-login popups
            for _ in range(3):
                close_btn = page.locator(
                    "button:has-text('確定'), button:has-text('關閉'), "
                    "button:has-text('我知道了'), button:has-text('下次再提醒')"
                )
                try:
                    await close_btn.first.wait_for(state="visible", timeout=2000)
                    await close_btn.first.click()
                    await _random_delay(0.5, 1.0)
                except Exception:
                    break
            return None

        # Still on login page — check for error messages
        body_text = await page.evaluate(
            "() => document.body.innerText.substring(0, 1000)"
        )

        error_keywords = ["錯誤", "失敗", "鎖定", "身分證", "密碼", "代號"]
        for keyword in error_keywords:
            if keyword in body_text:
                # Extract the error message
                lines = body_text.split("\n")
                for line in lines:
                    line = line.strip()
                    if keyword in line and len(line) < 120:
                        return line
                return f"login_error: contains '{keyword}'"

        return "login_error: still on login page after submit"

    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch LINE Bank transactions from the accessible portal."""
        from pathlib import Path

        async def open_transaction_page() -> None:
            await page.goto(
                "https://accessibility.linebank.com.tw/transaction",
                wait_until="networkidle",
            )
            await _random_delay(2.0, 3.0)

        await open_transaction_page()

        if debug:
            Path("output").mkdir(exist_ok=True)
            await page.screenshot(
                path="output/debug_line_bank_transactions_0_initial.png",
                full_page=True,
            )
            # Dump page structure for debugging
            page_info = await page.evaluate("""() => {
                const selects = Array.from(document.querySelectorAll('select')).map(s => ({
                    id: s.id, name: s.name,
                    options: Array.from(s.options).map(o => ({ value: o.value, text: o.textContent.trim() })),
                }));
                const buttons = Array.from(document.querySelectorAll('button'))
                    .map(b => ({ text: b.textContent.trim().substring(0, 40), type: b.type }))
                    .filter(b => b.text);
                const inputs = Array.from(document.querySelectorAll('input:not([type=hidden])'))
                    .map(i => ({ id: i.id, name: i.name, type: i.type, placeholder: i.placeholder }));
                return { selects, buttons: buttons.slice(0, 15), inputs };
            }""")
            print(f"[DEBUG] Page selects: {page_info['selects']}")
            print(f"[DEBUG] Page buttons: {page_info['buttons']}")
            print(f"[DEBUG] Page inputs: {page_info['inputs']}")

        account_options: list[dict] = []
        select_el = page.locator("select")
        if await select_el.count() > 0:
            options = select_el.first.locator("option")
            count = await options.count()
            for i in range(count):
                value = await options.nth(i).get_attribute("value")
                text = (await options.nth(i).text_content() or "").strip()
                if value and value.strip() and "請選擇" not in text:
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
                await _random_delay(1.0, 2.0)
                await page.wait_for_load_state("networkidle", timeout=15000)
                await _random_delay(1.0, 2.0)

            if not self.deposit_account_no and option["account_key"]:
                self.deposit_account_no = option["account_key"]

            if debug:
                print(
                    f"[DEBUG] Selected account: {option['text']} ({option['account_key']})"
                )

            query_btn = page.locator(
                "button:has-text('查詢'), button:has-text('送出'), "
                "input[type='submit'], input[value='查詢']"
            )
            if await query_btn.count() > 0:
                await query_btn.first.click()
                await page.wait_for_load_state("networkidle", timeout=30000)
                await _random_delay(2.0, 3.0)

            if debug:
                html = await page.content()
                suffix = option["account_key"] or str(option_idx)
                Path(f"output/debug_line_bank_transactions_{suffix}.html").write_text(
                    html, encoding="utf-8"
                )
                await page.screenshot(
                    path=f"output/debug_line_bank_transactions_{suffix}.png",
                    full_page=True,
                )

            data = await page.evaluate("""() => {
                const results = [];
                const allText = document.body.innerText;
                const lines = allText.split('\\n').map(l => l.trim()).filter(Boolean);

                let balance = 0;
                for (const line of lines) {
                    if (line.includes('餘額')) {
                        const m = line.match(/NT\\$([\\d,]+)/);
                        if (m) {
                            const val = parseFloat(m[1].replace(/,/g, ''));
                            if (val > 0) { balance = val; break; }
                        }
                    }
                }

                const txnRe = /^(\\d{4})年(\\d{1,2})月(\\d{1,2})日\\s+\\d{1,2}:\\d{2}\\s+(.+?)\\s+(提出|存入)\\s*NT\\$([\\d,]+)/;

                for (const line of lines) {
                    const m = line.match(txnRe);
                    if (!m) continue;

                    const year = m[1];
                    const month = m[2].padStart(2, '0');
                    const day = m[3].padStart(2, '0');
                    const description = m[4].trim();
                    const direction = m[5];
                    const val = parseFloat(m[6].replace(/,/g, ''));
                    const amount = direction === '提出' ? -val : val;

                    results.push({
                        date: year + '-' + month + '-' + day,
                        description: description,
                        amount: amount,
                        balance: balance,
                        raw_text: line,
                    });
                }

                return { balance, transactions: results };
            }""")

            if self.deposit_balance is None and data.get("transactions"):
                self.deposit_balance = data.get("balance", 0)

            for item in data.get("transactions", []):
                item["account_key"] = option["account_key"]
            all_transactions.extend(data.get("transactions", []))

        if debug:
            print(f"[DEBUG] Balance: {self.deposit_balance or 0}")
            print(f"[DEBUG] Transactions: {len(all_transactions)}")
            for t in all_transactions[:3]:
                print(f"  {t['date']} | {t['description']} | {t['amount']}")

        return all_transactions

    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """LINE Bank is a digital bank — no traditional credit card bills."""
        # LINE Bank primarily offers debit cards, not credit cards.
        # Return empty list.
        return []

    async def fetch_loans(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch LINE Bank loan info if available on the accessible portal."""
        # Try navigating to a loan page — the accessible site may have one
        # For now, the transaction page might show loan-related entries
        # TODO: Explore post-login navigation for loan info
        return []


# Register adapter
from bank_scraper.registry import register  # noqa: E402

register(LineBankAdapter)
