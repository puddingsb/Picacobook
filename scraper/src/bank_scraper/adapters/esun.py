"""E.SUN Bank (玉山銀行) adapter — deposits + credit cards."""

import asyncio
import re
from datetime import datetime, timedelta
from pathlib import Path

from playwright.async_api import Page, Frame

from bank_scraper.base import BaseBankAdapter


async def _random_delay(lo: float = 1.0, hi: float = 2.0) -> None:
    import random

    await asyncio.sleep(random.uniform(lo, hi))


async def _dump(page: Page, label: str) -> None:
    Path("output").mkdir(exist_ok=True)
    ts = datetime.now().strftime("%Y%m%d_%H%M%S")
    prefix = f"output/debug_esun_{label}_{ts}"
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


def _get_iframe(page: Page) -> Frame:
    for frame in page.frames:
        if frame.name == "iframe1" or "fco08001" in frame.url:
            return frame
    if len(page.frames) > 1:
        return page.frames[-1]
    return page.main_frame


def _parse_number(text: str) -> float | None:
    m = re.search(r"-?[\d,]+(?:\.\d+)?", text.replace(" ", ""))
    if m:
        return float(m.group().replace(",", ""))
    return None


def _resolve_bill_amount(row: list[str]) -> float:
    billed_amount = _parse_number(row[3]) if len(row) > 3 else 0
    if billed_amount and billed_amount > 0:
        return billed_amount
    return _parse_number(row[2]) if len(row) > 2 else 0


def _roc_to_ad(roc_date: str) -> str:
    """Convert ROC date like '115/03/30' to '2026/03/30'."""
    parts = roc_date.strip().split("/")
    if len(parts) == 3:
        try:
            year = int(parts[0]) + 1911
            return f"{year}/{parts[1]}/{parts[2]}"
        except ValueError:
            pass
    return roc_date


# ---------- Adapter ----------


class EsunAdapter(BaseBankAdapter):
    name = "esun"
    login_url = "https://ebank.esunbank.com.tw/"

    async def login(
        self, page: Page, id_number: str, username: str, password: str
    ) -> None:
        await page.goto(self.login_url, wait_until="networkidle")
        await _random_delay(2.0, 3.0)

        frame = _get_iframe(page)
        await frame.locator("#loginform\\:custid").wait_for(
            state="visible", timeout=10000
        )

        await frame.evaluate("""(args) => {
            const [idNo, user, pass] = args;
            const form = document.forms['loginform'];
            form['loginform:custid'].value = idNo.toUpperCase();
            form['loginform:name'].value = user;
            form['loginform:pxsswd'].value = pass;
            form['loginform:custid'].dispatchEvent(new Event('change', {bubbles: true}));
            form['loginform:name'].dispatchEvent(new Event('change', {bubbles: true}));
            form['loginform:pxsswd'].dispatchEvent(new Event('change', {bubbles: true}));
        }""", [id_number, username, password])
        await _random_delay(0.5, 1.0)

        filled = await frame.evaluate("""() => {
            const form = document.forms['loginform'];
            return {
                id: form['loginform:custid']?.value?.length || 0,
                user: form['loginform:name']?.value?.length || 0,
                pass: form['loginform:pxsswd']?.value?.length || 0,
            };
        }""")
        print(f"[DEBUG] E.SUN filled: ID={filled['id']}, "
              f"User={filled['user']}, Pass={filled['pass']}")

        if filled["user"] == 0 or filled["pass"] == 0:
            raise RuntimeError(
                f"SAFETY STOP: fields not filled. "
                f"ID={filled['id']}, User={filled['user']}, Pass={filled['pass']}. "
                f"NOT submitting to avoid account lock."
            )

        login_btn = frame.locator("a.login_btn")
        await login_btn.click()

        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay(2.0, 3.0)

    async def check_login_success(self, page: Page) -> str | None:
        await _random_delay(1.0, 2.0)

        frame = _get_iframe(page)

        # Handle duplicate login dialog
        confirm_btn = frame.locator("button:text('確定登入')")
        try:
            await confirm_btn.wait_for(state="visible", timeout=3000)
            await confirm_btn.click()
            await page.wait_for_load_state("networkidle", timeout=30000)
            await _random_delay(2.0, 3.0)
            frame = _get_iframe(page)
        except Exception:
            pass

        await _dump(page, "post_login")

        try:
            await frame.locator("#loginform\\:custid").wait_for(
                state="visible", timeout=3000
            )
            error_div = frame.locator(".verity_fail, .msg_error2")
            try:
                await error_div.first.wait_for(state="visible", timeout=2000)
                error_text = (await error_div.first.text_content() or "").strip()
                if any(kw in error_text for kw in ["密碼", "鎖定", "停用", "錯誤次數"]):
                    return f"login_error: {error_text}"
                return "captcha_error"
            except Exception:
                return "captcha_error"
        except Exception:
            pass

        return None

    async def _navigate_menu(self, page: Page, task_id: str, module: str,
                             menu_code: str) -> Frame:
        frame = _get_iframe(page)
        await frame.evaluate(f"""() => {{
            _leftMenuLoadWidget(null, '{task_id}', '{module}', '{menu_code}');
        }}""")
        await page.wait_for_load_state("networkidle", timeout=30000)
        await _random_delay(3.0, 4.0)
        return _get_iframe(page)

    async def _wait_widget(self, frame: Frame, max_wait: int = 15) -> None:
        """Wait for widget content to load (AJAX)."""
        for _ in range(max_wait):
            ready = await frame.evaluate("""() => {
                // Check if any loader is still visible
                const loaders = document.querySelectorAll('img[src*="loader"]');
                const isLoading = Array.from(loaders).some(img => img.offsetParent !== null);
                if (isLoading) return false;
                // Check if widget content has loaded (has tables or forms)
                const widgets = document.querySelectorAll('.widget-content');
                for (const w of widgets) {
                    const html = w.innerHTML.trim();
                    if (html && !html.includes('loader') && html.length > 50) return true;
                }
                return false;
            }""")
            if ready:
                break
            await _random_delay(1.0, 1.5)

    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch deposit transactions — up to 1 year."""
        # 1. Get balance from 帳號餘額查詢
        frame = await self._navigate_menu(page, "FAO01001", "FCP", "MFCP0202")
        await self._wait_widget(frame)
        await _dump(page, "balance_page")

        balance_accounts = await frame.evaluate("""() => {
            const accounts = [];
            const seen = new Set();
            const tables = document.querySelectorAll('table');
            for (const table of tables) {
                const rows = Array.from(table.querySelectorAll('tr'));
                for (const row of rows) {
                    const cells = Array.from(row.querySelectorAll('td'));
                    if (cells.length >= 2) {
                        const text = cells.map(c => c.textContent.trim()).join(' ');
                        const acctMatch = text.match(/(\\d{10,})/);
                        if (!acctMatch) continue;
                        const act = acctMatch[1];
                        if (seen.has(act)) continue;
                        seen.add(act);
                        const moneyCell = row.querySelector('.td_money, td[align="right"]');
                        let balance = 0;
                        if (moneyCell) {
                            const m = moneyCell.textContent.trim().match(/([\\d,]+)/);
                            if (m) balance = parseFloat(m[0].replace(/,/g, ''));
                        }
                        accounts.push({ act, balance, text });
                    }
                }
            }
            if (accounts.length > 0) return accounts;
            const text = document.body.innerText;
            const m = text.match(/(\\d{10,})/);
            return m ? [{ act: m[1], balance: 0, text }] : [];
        }""")

        if balance_accounts:
            self.deposit_account_no = balance_accounts[0]["act"]
            self.deposit_balance = balance_accounts[0].get("balance", 0)
            print(f"[DEBUG] E.SUN balance: acct={self.deposit_account_no}, "
                  f"balance={self.deposit_balance}")

        # 2. Query transactions
        frame = await self._navigate_menu(page, "FAO01002", "FCP", "MFCP0201")
        await self._wait_widget(frame)

        has_error = await frame.evaluate("""() => {
            return document.body.innerText.includes('404') ||
                   document.body.innerText.includes('系統發生');
        }""")
        if has_error:
            print("[DEBUG] E.SUN: Transaction page failed to load")
            return []

        account_options = await frame.evaluate("""() => {
            const sel = document.getElementById('fao01002:dract');
            if (!sel) return [];
            return Array.from(sel.options).map((opt, index) => ({
                index,
                value: (opt.value || '').trim(),
                text: (opt.textContent || '').trim(),
            })).filter((opt) =>
                opt.value &&
                (opt.text.includes('臺幣') || opt.text.includes('綜存') || opt.text.includes('活存'))
            );
        }""")
        if not account_options:
            account_options = [{"index": 0, "value": "", "text": ""}]

        balance_map = {
            str(item.get("act", "")): float(item.get("balance", 0) or 0)
            for item in balance_accounts or []
        }

        def resolve_account_key(option: dict) -> str:
            match = re.search(r"(\d{10,})", str(option.get("text", "")))
            if match:
                return match.group(1)
            value = str(option.get("value", "")).strip()
            if value.isdigit() and len(value) >= 10:
                return value
            return value

        now = datetime.now()
        all_txns: list[dict] = []
        chunks = [
            (now - timedelta(days=365), now - timedelta(days=270)),
            (now - timedelta(days=270), now - timedelta(days=180)),
            (now - timedelta(days=180), now - timedelta(days=90)),
            (now - timedelta(days=90), now),
        ]

        for option_idx, option in enumerate(account_options):
            account_key = resolve_account_key(option)
            for chunk_idx, (start, end) in enumerate(chunks):
                sdate = f"{start.year}/{start.month:02d}/{start.day:02d}"
                edate = f"{end.year}/{end.month:02d}/{end.day:02d}"
                print(f"[DEBUG] E.SUN txn account {option_idx + 1} chunk {chunk_idx + 1}: {sdate} ~ {edate}")

                if option_idx > 0 or chunk_idx > 0:
                    frame = await self._navigate_menu(page, "FAO01002", "FCP", "MFCP0201")
                    await self._wait_widget(frame)

                await frame.evaluate("""(args) => {
                    const [value, sdate, edate] = args;
                    const sel = document.getElementById('fao01002:dract');
                    if (sel && value) {
                        sel.value = value;
                        sel.dispatchEvent(new Event('change', {bubbles: true}));
                    }
                    const radios = document.querySelectorAll('input[name="fao01002:intervalrdo"]');
                    for (const r of radios) {
                        if (r.value === '4') { r.checked = true; r.click(); }
                    }
                    const s = document.getElementById('fao01002:startDate');
                    const e = document.getElementById('fao01002:endDate');
                    if (s) s.value = sdate;
                    if (e) e.value = edate;
                }""", [option.get("value", ""), sdate, edate])
                await _random_delay(0.5, 1.0)

                query_link = frame.locator("#fao01002\\:linkCommand")
                try:
                    await query_link.click()
                    await page.wait_for_load_state("networkidle", timeout=30000)
                    await _random_delay(2.0, 3.0)
                except Exception as e:
                    print(f"[DEBUG] E.SUN query failed: {e}")
                    continue

                frame = _get_iframe(page)
                await _dump(page, f"txn_result_{option_idx}_{chunk_idx}")

                rows = await frame.evaluate("""() => {
                    const tables = document.querySelectorAll('table');
                    for (const table of tables) {
                        const allRows = Array.from(table.querySelectorAll('tr'));
                        const dataRows = allRows.filter(r => {
                            const cells = Array.from(r.querySelectorAll('td'));
                            return cells.length >= 4 && cells.some(c => {
                                const text = c.textContent.replace(/[*\\s]/g, '').trim();
                                return /\\d{3,4}\\/\\d{2}\\/\\d{2}/.test(text);
                            });
                        });
                        if (dataRows.length > 0) {
                            return dataRows.map(r =>
                                Array.from(r.querySelectorAll('td')).map(c =>
                                    c.textContent.replace(/\\*/g, '').trim()
                                )
                            );
                        }
                    }
                    return [];
                }""")

                for row in rows:
                    if len(row) < 4:
                        continue
                    raw_date = row[0].strip()
                    date_match = re.match(r"(\d{3,4}/\d{2}/\d{2})", raw_date)
                    if not date_match:
                        continue
                    date = date_match.group(1)
                    if len(date.split("/")[0]) == 3:
                        date = _roc_to_ad(date)

                    description = row[1].strip()
                    withdraw = _parse_number(row[2]) if row[2].strip() else None
                    deposit = _parse_number(row[3]) if row[3].strip() else None
                    balance = _parse_number(row[4]) if len(row) > 4 and row[4].strip() else 0

                    if deposit and deposit > 0:
                        amount = deposit
                    elif withdraw and withdraw > 0:
                        amount = -withdraw
                    else:
                        continue

                    all_txns.append({
                        "date": date,
                        "description": description,
                        "amount": amount,
                        "balance": balance or 0,
                        "currency": "TWD",
                        "raw_text": " | ".join(row),
                        "account_key": account_key,
                    })

        # Set deposit balance from latest transaction's balance
        if all_txns:
            # Sort by date descending, take first
            sorted_txns = sorted(all_txns, key=lambda t: t["date"], reverse=True)
            self.deposit_balance = sorted_txns[0].get("balance", 0)
            print(f"[DEBUG] E.SUN balance from txn: {self.deposit_balance}")

        print(f"[DEBUG] E.SUN total transactions: {len(all_txns)}")
        return all_txns

    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch credit card bills — up to 1 year in 3-month chunks."""
        now = datetime.now()
        all_bills: list[dict] = []
        chunks = [
            (now - timedelta(days=365), now - timedelta(days=270)),
            (now - timedelta(days=270), now - timedelta(days=180)),
            (now - timedelta(days=180), now - timedelta(days=90)),
            (now - timedelta(days=90), now),
        ]

        for chunk_idx, (start, end) in enumerate(chunks):
            sdate = f"{start.year}/{start.month:02d}/{start.day:02d}"
            edate = f"{end.year}/{end.month:02d}/{end.day:02d}"
            print(f"[DEBUG] E.SUN cc chunk {chunk_idx + 1}: {sdate} ~ {edate}")

            frame = await self._navigate_menu(page, "FCM01004", "FCM", "MFCM0202")
            await self._wait_widget(frame)

            await frame.evaluate(f"""() => {{
                const radios = document.querySelectorAll('input[name="fcm01004:intervalrdo"]');
                for (const r of radios) {{
                    if (r.value === '4') {{ r.checked = true; r.click(); }}
                }}
                const s = document.getElementById('fcm01004:startDate');
                const e = document.getElementById('fcm01004:endDate');
                if (s) s.value = '{sdate}';
                if (e) e.value = '{edate}';
            }}""")
            await _random_delay(0.5, 1.0)

            query_link = frame.locator("#fcm01004\\:linkCommand")
            try:
                await query_link.click()
                await page.wait_for_load_state("networkidle", timeout=30000)
                await _random_delay(2.0, 3.0)
            except Exception as e:
                print(f"[DEBUG] E.SUN cc query failed: {e}")
                continue

            frame = _get_iframe(page)
            await _dump(page, f"cc_result_{chunk_idx}")

            # Parse: date | description | amount(TWD) | amount(TWD) | card_no | status
            # Amount is in <td class="td_money"><span>TWD</span> 6,300</td>
            rows = await frame.evaluate("""() => {
                const tables = document.querySelectorAll('table');
                for (const table of tables) {
                    const allRows = Array.from(table.querySelectorAll('tr'));
                    const dataRows = allRows.filter(r => {
                        const cells = Array.from(r.querySelectorAll('td'));
                        return cells.length >= 5 && cells.some(c =>
                            /^\\d{4}\\/\\d{2}\\/\\d{2}$/.test(c.textContent.trim()));
                    });
                    if (dataRows.length > 0) {
                        return dataRows.map(r => {
                            const cells = Array.from(r.querySelectorAll('td'));
                            return cells.map(c => {
                                // For money cells, extract just the number
                                const span = c.querySelector('span.td_lt');
                                if (span) {
                                    const text = c.textContent.trim();
                                    const num = text.replace(/TWD|USD|\\s/g, '').trim();
                                    return num;
                                }
                                return c.textContent.trim();
                            });
                        });
                    }
                }
                return [];
            }""")

            for row in rows:
                if len(row) < 5:
                    continue

                txn_date = ""
                description = ""
                amount = 0
                card_last_four = ""

                # First cell = date (YYYY/MM/DD)
                date_match = re.match(r"(\d{4}/\d{2}/\d{2})", row[0])
                if date_match:
                    txn_date = date_match.group(1)

                if not txn_date:
                    continue

                # Second cell = description
                description = row[1].strip()

                # Fourth cell is the billed TWD amount. For foreign currency
                # transactions, the third cell may be the original currency.
                amt = _resolve_bill_amount(row)
                if amt and amt > 0:
                    amount = amt

                # Fifth cell = card number (5242-XXXX-XXXX-9817)
                if len(row) > 4:
                    card_match = re.search(r"(\d{4})$", row[4].replace("-", ""))
                    if not card_match:
                        card_match = re.search(r"-(\d{4})$", row[4])
                    if card_match:
                        card_last_four = card_match.group(1)

                if amount > 0:
                    all_bills.append({
                        "transaction_date": txn_date,
                        "posting_date": txn_date,
                        "description": description,
                        "amount": amount,
                        "currency": "TWD",
                        "card_last_four": card_last_four or "0000",
                        "account_key": card_last_four or "0000",
                        "raw_text": " | ".join(row),
                    })

        print(f"[DEBUG] E.SUN total credit card bills: {len(all_bills)}")
        return all_bills

    async def fetch_credit_card_summary(
        self, page: Page, *, debug: bool = False
    ) -> dict | None:
        """Fetch from 額度查詢 + 帳單資訊."""
        # 1. 信用卡額度查詢 — available_credit
        frame = await self._navigate_menu(page, "FCM01006", "FCM", "MFCM0204")
        await self._wait_widget(frame)
        await _dump(page, "cc_limit_page")

        limit_info = await frame.evaluate("""() => {
            const result = {};
            const tables = document.querySelectorAll('table');
            for (const table of tables) {
                const rows = Array.from(table.querySelectorAll('tr'));
                // Find header row with 可用餘額
                for (let r = 0; r < rows.length - 1; r++) {
                    const headerCells = Array.from(rows[r].querySelectorAll('td, th'));
                    const headers = headerCells.map(c => c.textContent.trim());
                    const availIdx = headers.findIndex(h => h.includes('可用餘額') || h.includes('可用額度'));
                    if (availIdx >= 0) {
                        // Get value from next row at same column index
                        const dataCells = Array.from(rows[r + 1].querySelectorAll('td'));
                        if (dataCells.length > availIdx) {
                            const m = dataCells[availIdx].textContent.trim().match(/([\\d,]+)/);
                            if (m) result.available_credit = parseFloat(m[0].replace(/,/g, ''));
                        }
                        break;
                    }
                }
            }
            return result;
        }""")

        # 2. 信用卡帳單資訊 — credit_limit + due date
        frame = await self._navigate_menu(page, "FCM01003", "FCM", "MFCM0201")
        await self._wait_widget(frame)
        await _dump(page, "cc_bill_page")

        bill_info = await frame.evaluate("""() => {
            const result = {};
            const cells = document.querySelectorAll('td');
            for (let i = 0; i < cells.length - 1; i++) {
                const label = cells[i].textContent.trim();
                const value = cells[i + 1].textContent.trim();
                if (label.includes('信用額度') && label.includes('臺幣')) {
                    const m = value.match(/([\\d,]+)/);
                    if (m) result.credit_limit = parseFloat(m[0].replace(/,/g, ''));
                }
                if (label.includes('繳款截止日')) {
                    result.payment_due_date = value;
                }
            }
            // First bill amount
            const billTable = document.getElementById('fcm01003:grid_DataGridBody');
            if (billTable) {
                const rtCells = billTable.querySelectorAll('td.rt');
                if (rtCells.length > 0) {
                    const m = rtCells[0].textContent.trim().match(/([\\d,]+)/);
                    if (m) result.total_amount_due = parseFloat(m[0].replace(/,/g, ''));
                }
            }
            return result;
        }""")

        credit_limit = bill_info.get("credit_limit", 0)
        available_credit = limit_info.get("available_credit")

        if not credit_limit and not available_credit:
            print("[DEBUG] E.SUN: No credit card summary found")
            return None

        total_due = bill_info.get("total_amount_due", 0)
        due_date = bill_info.get("payment_due_date", "")
        if due_date and len(due_date.split("/")[0]) == 3:
            due_date = _roc_to_ad(due_date)

        result = {
            "credit_limit": credit_limit or (available_credit or 0),
            "raw_text": str({**limit_info, **bill_info}),
        }
        if available_credit is not None:
            result["available_credit"] = available_credit
        if total_due and total_due > 0:
            result["total_amount_due"] = total_due
        if due_date:
            result["payment_due_date"] = due_date

        print(f"[DEBUG] E.SUN cc: limit={credit_limit}, "
              f"available={available_credit}, due={total_due}")
        return result


# Register adapter
from bank_scraper.registry import register  # noqa: E402

register(EsunAdapter)
