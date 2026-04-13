import asyncio
import random
from datetime import date, timedelta

from playwright.async_api import Page

from bank_scraper.base import BaseBankAdapter
from bank_scraper.captcha import solve_captcha


async def _random_delay(min_s: float = 0.5, max_s: float = 2.0) -> None:
    await asyncio.sleep(random.uniform(min_s, max_s))


async def _install_alert_capture(page: Page) -> None:
    await page.evaluate("""() => {
        if (window.__sinopac_alert_capture_installed) return;
        window.__sinopac_alert_capture_installed = true;
        window.__sinopac_last_alert = null;
        window.__sinopac_last_validatecaptcha = null;
        window.alert = (msg) => {
            window.__sinopac_last_alert = String(msg ?? '');
        };
    }""")


async def _clear_last_alert(page: Page) -> None:
    await page.evaluate("""() => {
        window.__sinopac_last_alert = null;
        window.__sinopac_last_validatecaptcha = null;
    }""")


async def _get_last_alert(page: Page) -> str | None:
    alert_text = await page.evaluate("() => window.__sinopac_last_alert || null")
    if isinstance(alert_text, str) and alert_text.strip():
        return alert_text.strip()
    return None


async def _set_last_validatecaptcha(page: Page, payload: object) -> None:
    await page.evaluate(
        "(payload) => { window.__sinopac_last_validatecaptcha = payload; }",
        payload,
    )


async def _get_last_validatecaptcha(page: Page) -> object | None:
    return await page.evaluate("() => window.__sinopac_last_validatecaptcha || null")


def _parse_validatecaptcha_result(payload: object) -> tuple[bool | None, str | None]:
    if not isinstance(payload, list) or not payload:
        return None, None

    first = payload[0]
    if not isinstance(first, dict):
        return None, None

    header = str(first.get("Header") or "").strip().upper()
    message = first.get("Message")
    normalized_message = message.strip() if isinstance(message, str) else None

    if header == "SUCCESS":
        return True, normalized_message
    if header == "FAIL":
        return False, normalized_message
    return None, normalized_message


async def _get_login_state(page: Page) -> dict:
    return await page.evaluate(
        """() => {
            const isVisible = (selector) => {
                const el = document.querySelector(selector);
                if (!el) return false;
                const style = window.getComputedStyle(el);
                return style.display !== 'none' &&
                    style.visibility !== 'hidden' &&
                    el.offsetParent !== null;
            };

            const text = (selector) => {
                const el = document.querySelector(selector);
                return (el?.textContent || '').trim();
            };

            return {
                url: window.location.href,
                userLoginVisible: isVisible('#user-login'),
                userLogoutVisible: isVisible('#user-logout'),
                loginFormVisible: isVisible('#not-logged-in-form') || isVisible('a#MMA_Login'),
                loggedInFormVisible: isVisible('#logged-in-form'),
                captchaVisible: isVisible('#imgCode'),
                pageTitle: document.title,
                errorLabel: text('#ctl00_ctl00_ContentPlaceHolder1__errorLabel'),
            };
        }"""
    )


async def _fill_login_fields(
    page: Page, id_number: str, username: str, password: str
) -> dict:
    return await page.evaluate(
        """(a) => {
            const visibleInputs = Array.from(document.querySelectorAll('input'))
                .filter((i) => {
                    const type = (i.type || '').toLowerCase();
                    return i.offsetParent !== null &&
                        !i.disabled &&
                        !i.readOnly &&
                        (type === 'text' || type === 'password');
                });

            const loginInputs = visibleInputs.filter((i) => {
                const marker = [i.placeholder, i.title, i.id, i.name, i.className].join(' ');
                return !/驗證碼|captcha/i.test(marker) && i.maxLength !== 6;
            });

            const setValue = (el, value) => {
                el.focus();
                el.value = value;
                el.dispatchEvent(new Event('input', { bubbles: true }));
                el.dispatchEvent(new Event('change', { bubbles: true }));
                el.dispatchEvent(new Event('blur', { bubbles: true }));
            };

            if (loginInputs.length < 3) {
                return {
                    ok: false,
                    visibleInputs: visibleInputs.map((i) => ({
                        id: i.id,
                        name: i.name,
                        type: i.type,
                        maxLength: i.maxLength,
                        placeholder: i.getAttribute('placeholder'),
                        title: i.getAttribute('title'),
                        className: i.className,
                    })),
                };
            }

            setValue(loginInputs[0], String(a.id || '').toUpperCase());
            setValue(loginInputs[1], String(a.user || ''));
            setValue(loginInputs[2], String(a.pwd || ''));

            return {
                ok: true,
                filled: loginInputs.slice(0, 3).map((i) => ({
                    id: i.id,
                    name: i.name,
                    type: i.type,
                    valueLength: (i.value || '').length,
                    maxLength: i.maxLength,
                })),
            };
        }""",
        {"id": id_number, "user": username, "pwd": password},
    )


async def _fill_captcha_field(page: Page, captcha_text: str) -> dict:
    return await page.evaluate(
        """(captchaText) => {
            const allInputs = Array.from(document.querySelectorAll('input'));
            const isEditable = (i) => {
                const type = (i.type || '').toLowerCase();
                return !i.disabled && !i.readOnly &&
                    (type === 'text' || type === 'password');
            };
            const markerFor = (i) =>
                [i.placeholder, i.title, i.id, i.name, i.className].join(' ');

            const setValue = (input) => {
                input.focus();
                input.value = captchaText;
                input.dispatchEvent(new Event('input', { bubbles: true }));
                input.dispatchEvent(new Event('change', { bubbles: true }));
                input.dispatchEvent(new Event('blur', { bubbles: true }));
            };

            // Sinopac may render a helper input (e.g. sino_keyword3) for UI purposes,
            // but the form submits the canonical *$captcha field.
            const primary = allInputs.find((i) =>
                isEditable(i) &&
                (i.name?.endsWith('$captcha') || i.id?.endsWith('_captcha'))
            );
            if (primary) {
                setValue(primary);
            }

            const mirrors = allInputs.filter((i) => {
                if (!isEditable(i) || i === primary) return false;
                const marker = markerFor(i);
                return i.offsetParent !== null &&
                    (/驗證碼|captcha/i.test(marker) || i.maxLength === 6);
            });
            for (const input of mirrors) {
                setValue(input);
            }

            if (!primary && mirrors.length === 0) {
                return { ok: false, candidates: [] };
            }

            return {
                ok: true,
                field: primary ? {
                    id: primary.id,
                    name: primary.name,
                    valueLength: (primary.value || '').length,
                    maxLength: primary.maxLength,
                } : null,
                mirrors: mirrors.map((input) => ({
                    id: input.id,
                    name: input.name,
                    valueLength: (input.value || '').length,
                    maxLength: input.maxLength,
                })),
            };
        }""",
        captcha_text,
    )


async def _wait_for_page_idle(page: Page, timeout: int = 30000) -> None:
    try:
        await page.wait_for_load_state("domcontentloaded", timeout=timeout)
    except Exception:
        pass
    try:
        await page.wait_for_load_state("networkidle", timeout=min(timeout, 15000))
    except Exception:
        pass


async def _navigate_to_transdetail(page: Page) -> None:
    target = "/mma/bank/transdetail/mma_transdetail.aspx"
    try:
        await page.evaluate(
            """(path) => {
                if (typeof redirectto === 'function') {
                    redirectto(path, '');
                    return;
                }
                window.location.href = path;
            }""",
            target,
        )
    except Exception:
        await page.goto(
            f"https://mma.sinopac.com{target}",
            wait_until="domcontentloaded",
            timeout=60000,
        )
    await _wait_for_page_idle(page, timeout=60000)
    await _random_delay(1.5, 2.5)


async def _select_first_real_account(page: Page) -> dict | None:
    selects = page.locator("select")
    select_count = await selects.count()
    for select_index in range(select_count):
        select = selects.nth(select_index)
        try:
            await select.wait_for(state="visible", timeout=2000)
        except Exception:
            continue

        options = select.locator("option")
        option_count = await options.count()
        if option_count <= 1:
            continue

        select_id = ((await select.get_attribute("id")) or "").lower()
        select_name = ((await select.get_attribute("name")) or "").lower()
        looks_like_account_select = any(
            token in f"{select_id} {select_name}"
            for token in ["acct", "account", "acc", "帳"]
        )

        best_index: int | None = None
        best_text = ""
        best_value = ""
        saw_account_like_option = False

        for option_index in range(option_count):
            option = options.nth(option_index)
            value = ((await option.get_attribute("value")) or "").strip()
            text = ((await option.text_content()) or "").strip()
            if not value or not text:
                continue
            if any(token in text for token in ["請選擇", "全部", "所有", "請點選"]):
                continue

            looks_like_account_option = (
                any(marker in text for marker in ["帳", "台幣", "活存", "支存"])
                or sum(ch.isdigit() for ch in text) >= 4
            )
            if looks_like_account_option:
                saw_account_like_option = True
                if best_index is None:
                    best_index = option_index
                    best_text = text
                    best_value = value
                if any(marker in text for marker in ["帳", "台幣", "活存", "支存"]):
                    best_index = option_index
                    best_text = text
                    best_value = value
                    break

        if best_index is None or not (looks_like_account_select or saw_account_like_option):
            continue

        await select.select_option(index=best_index)
        await _random_delay(0.5, 1.0)
        await _wait_for_page_idle(page, timeout=15000)
        return {
            "select_index": select_index,
            "option_index": best_index,
            "value": best_value,
            "text": best_text,
        }

    return None


def _transaction_account_priority(account: dict) -> tuple[int, str, str]:
    text = str(account.get("text") or "").strip()
    currency = str(account.get("currency") or "").strip().upper()
    value = str(account.get("value") or "").strip()

    score = 0
    if currency == "TWD" or "新台幣" in text:
        score += 100
    if any(marker in text for marker in ["活期", "活儲", "儲蓄", "支存"]):
        score += 30
    if "DAWHO" in text.upper():
        score += 10
    if any(marker in text for marker in ["外幣", "美金", "美元"]) or (
        currency and currency != "TWD"
    ):
        score -= 25
    if any(marker in text for marker in ["組合", "綜合"]):
        score -= 5

    # Higher score first; then keep output deterministic.
    return (-score, text, value)


def _order_transaction_accounts(accounts: list[dict]) -> list[dict]:
    return sorted(accounts, key=_transaction_account_priority)


def _extract_account_digits(value: object) -> str:
    return "".join(ch for ch in str(value or "") if ch.isdigit())


def _dedupe_transactions(transactions: list[dict]) -> list[dict]:
    deduped: list[dict] = []
    seen: set[tuple[str, str, float, str]] = set()

    for transaction in transactions:
        currency = str(transaction.get("currency") or "TWD")
        key = (
            str(transaction.get("date") or ""),
            str(transaction.get("description") or ""),
            float(transaction.get("amount") or 0),
            currency,
        )
        if key in seen:
            continue
        seen.add(key)
        deduped.append(transaction)

    return deduped


def _compose_transaction_description(summary: object, memo: object) -> str:
    summary_text = str(summary or "").strip()
    memo_text = str(memo or "").strip()

    if not summary_text:
        return memo_text
    if not memo_text or memo_text == summary_text:
        return summary_text
    return f"{summary_text}-{memo_text}"


def _finalize_transactions(transactions: list[dict]) -> list[dict]:
    finalized: list[dict] = []

    for transaction in transactions:
        item = dict(transaction)
        item["description"] = _compose_transaction_description(
            item.get("description"),
            item.pop("memo", ""),
        )
        finalized.append(item)

    return finalized


def _parse_compact_date(value: object) -> date | None:
    text = str(value or "").strip()
    if len(text) != 8 or not text.isdigit():
        return None
    year = int(text[:4])
    month = int(text[4:6])
    day = int(text[6:8])
    try:
        return date(year, month, day)
    except ValueError:
        return None


def _format_compact_date(value: date) -> str:
    return value.strftime("%Y%m%d")


def _build_transaction_query_ranges(
    end_date: date,
    *,
    lookback_days: int = 365,
    max_span_days: int = 90,
) -> list[tuple[str, str]]:
    start_date = end_date - timedelta(days=max(lookback_days - 1, 0))
    ranges: list[tuple[str, str]] = []
    cursor = start_date

    while cursor <= end_date:
        range_end = min(cursor + timedelta(days=max_span_days - 1), end_date)
        ranges.append((_format_compact_date(cursor), _format_compact_date(range_end)))
        cursor = range_end + timedelta(days=1)

    return ranges


def _get_account_query_ranges(account: dict) -> list[tuple[str, str]]:
    end_date = (
        _parse_compact_date(account.get("businessDate"))
        or _parse_compact_date(account.get("endDate"))
    )
    if end_date is None:
        return []
    return _build_transaction_query_ranges(end_date)


def _is_query_too_large_message(message: object) -> bool:
    text = str(message or "").strip()
    return "交易明細筆數過多" in text or "筆數過多" in text


def _split_query_range(start_date: str, end_date: str) -> list[tuple[str, str]]:
    start = _parse_compact_date(start_date)
    end = _parse_compact_date(end_date)
    if start is None or end is None or start >= end:
        return [(start_date, end_date)]

    midpoint = start + timedelta(days=(end - start).days // 2)
    if midpoint >= end:
        return [(start_date, end_date)]

    left_end = midpoint
    right_start = midpoint + timedelta(days=1)
    return [
        (_format_compact_date(start), _format_compact_date(left_end)),
        (_format_compact_date(right_start), _format_compact_date(end)),
    ]


async def _get_custom_transaction_accounts(page: Page) -> list[dict]:
    try:
        await page.wait_for_function(
            """() =>
                document.querySelectorAll(
                    '#ulMenuDebitAccount li[id^="liDebitAcct"]'
                ).length > 0""",
            timeout=10000,
        )
    except Exception:
        return []

    return await page.evaluate("""() => {
        const normalize = (value) => String(value ?? '')
            .replace(/\\s+/g, ' ')
            .trim();

        return Array.from(
            document.querySelectorAll('#ulMenuDebitAccount li[id^="liDebitAcct"]')
        )
            .map((item, index) => ({
                index,
                id: item.id || '',
                text: normalize(item.textContent),
            }))
            .filter((item) => item.text && !item.text.includes('請選擇'));
    }""")


async def _read_custom_transaction_account_state(page: Page) -> dict:
    return await page.evaluate(
        """() => {
            const normalize = (value) => String(value ?? '')
                .replace(/\\s+/g, ' ')
                .trim();
            return {
                text: normalize(
                    document.querySelector('#Acct')?.value ||
                    document.querySelector('#spanDebitAccount')?.textContent
                ),
                value: normalize(document.querySelector('#AcctValue')?.value),
                currency: normalize(document.querySelector('#Curr')?.value) || 'TWD',
                businessDate: normalize(document.querySelector('#BusinessDate')?.value),
                startDate: normalize(document.querySelector('#StartDate')?.value),
                endDate: normalize(document.querySelector('#EndDate')?.value),
            };
        }"""
    )


async def _activate_custom_transaction_account(page: Page, index: int) -> dict | None:
    clicked = await page.evaluate(
        """(targetIndex) => {
            const normalize = (value) => String(value ?? '')
                .replace(/\\s+/g, ' ')
                .trim();
            const items = Array.from(
                document.querySelectorAll('#ulMenuDebitAccount li[id^="liDebitAcct"]')
            );
            const item = items[targetIndex];
            if (!item) return null;
            const previousValue = normalize(document.querySelector('#AcctValue')?.value);

            item.click();

            const text = normalize(
                document.querySelector('#Acct')?.value ||
                document.querySelector('#spanDebitAccount')?.textContent ||
                item.textContent
            );
            return {
                index: targetIndex,
                id: item.id || '',
                text,
                targetText: normalize(item.textContent),
                previousValue,
            };
        }""",
        index,
    )

    if not clicked:
        return None

    expected_digits = _extract_account_digits(clicked.get("targetText"))
    previous_digits = _extract_account_digits(clicked.get("previousValue"))

    for _ in range(20):
        await _random_delay(0.1, 0.2)
        current = await _read_custom_transaction_account_state(page)
        current_digits = _extract_account_digits(
            current.get("value") or current.get("text")
        )

        if expected_digits:
            if current_digits == expected_digits:
                return {
                    "index": index,
                    "id": clicked.get("id", ""),
                    **current,
                }
        elif current_digits and current_digits != previous_digits:
            return {
                "index": index,
                "id": clicked.get("id", ""),
                **current,
            }

    return {
        "index": index,
        "id": clicked.get("id", ""),
        **(await _read_custom_transaction_account_state(page)),
    }


async def _clear_transaction_query_state(page: Page) -> None:
    await page.evaluate(
        """() => {
            window.JsonResult = null;
            const tbody = document.querySelector('#tbodyDetailList');
            if (tbody) {
                tbody.innerHTML = '';
            }
            const warn = document.querySelector('#warn_nodata');
            if (warn) {
                warn.textContent = '';
            }
        }"""
    )


async def _fetch_transactions_for_account(
    page: Page,
    account: dict,
    *,
    debug: bool = False,
) -> list[dict]:
    transactions: list[dict] = []
    pending_ranges = _get_account_query_ranges(account)

    if not pending_ranges:
        pending_ranges = [
            (str(account.get("startDate") or ""), str(account.get("endDate") or ""))
        ]

    while pending_ranges:
        start_date, end_date = pending_ranges.pop(0)
        query_account = {
            **account,
            "startDate": start_date,
            "endDate": end_date,
        }
        result = await _query_selected_transaction_account(page, query_account)
        account_transactions = result.get("transactions") or []
        if not account_transactions:
            account_transactions = await _extract_transactions_from_dom(page, query_account)

        message = result.get("message") or ""
        if not account_transactions and _is_query_too_large_message(message):
            split_ranges = _split_query_range(start_date, end_date)
            if len(split_ranges) > 1:
                pending_ranges = split_ranges + pending_ranges
                if debug:
                    print(
                        "[DEBUG] Split oversized query range:",
                        {
                            "account": account.get("text"),
                            "range": (start_date, end_date),
                            "split": split_ranges,
                            "message": message,
                        },
                    )
                continue

        if debug:
            print(
                "[DEBUG] Account query:",
                {
                    "account": account.get("text"),
                    "range": (start_date, end_date),
                    "header": result.get("header"),
                    "message": message,
                    "transactions": len(account_transactions),
                },
            )

        transactions.extend(account_transactions)

    return transactions


async def _query_selected_transaction_account(page: Page, account: dict) -> dict:
    await _clear_last_alert(page)
    await _clear_transaction_query_state(page)

    await page.evaluate(
        """(account) => {
            const startDate =
                String(account?.startDate || document.querySelector('#StartDate')?.value || '')
                    .trim();
            const endDate =
                String(account?.endDate || document.querySelector('#EndDate')?.value || '')
                    .trim();
            if (typeof setQueryDate === 'function') {
                setQueryDate(startDate, endDate, 3);
                return;
            }

            const queryButton = document.querySelector('#btnQuery');
            if (queryButton instanceof HTMLElement) {
                queryButton.click();
            }
        }""",
        account,
    )

    try:
        await page.wait_for_function("() => window.JsonResult !== null", timeout=20000)
    except Exception:
        await _wait_for_page_idle(page, timeout=10000)

    await _random_delay(1.0, 1.5)

    return await page.evaluate(
        """(account) => {
            const normalize = (value) => {
                const node = document.createElement('div');
                node.innerHTML = String(value ?? '');
                return (node.textContent || node.innerText || '')
                    .replace(/\\s+/g, ' ')
                    .trim();
            };
            const parseNumber = (value) => {
                const cleaned = normalize(value)
                    .replace(/[$,]/g, '')
                    .replace(/\\s+/g, '');
                if (!cleaned) return 0;
                const parsed = Number(cleaned);
                return Number.isFinite(parsed) ? parsed : 0;
            };
            const toDate = (value) => {
                const match = normalize(value).match(/(\\d{4})[\\/\\-](\\d{1,2})[\\/\\-](\\d{1,2})/);
                if (!match) return '';
                return [
                    match[1],
                    match[2].padStart(2, '0'),
                    match[3].padStart(2, '0'),
                ].join('-');
            };

            const payload = Array.isArray(window.JsonResult) ? window.JsonResult : [];
            const first = payload[0] && typeof payload[0] === 'object' ? payload[0] : {};
            const header = normalize(first.Header).toUpperCase();
            const message = normalize(
                first.Message ||
                document.querySelector('#warn_nodata')?.textContent ||
                window.__sinopac_last_alert ||
                ''
            );
            const currency =
                normalize(account?.currency || document.querySelector('#Curr')?.value) || 'TWD';
            const accountText = normalize(
                account?.text ||
                document.querySelector('#Acct')?.value ||
                document.querySelector('#spanDebitAccount')?.textContent
            );
            const items = Array.isArray(first.SubInfo) ? first.SubInfo : [];
            const transactions = [];

            for (const item of items) {
                const dateText = normalize(item?.DataText1);
                const date = toDate(dateText);
                const description = normalize(item?.DataText3);
                const amountText = normalize(item?.DataText4);
                const balanceText = normalize(item?.DataText5);
                const memoText = normalize(item?.DataText8);
                if (!date || !description || !amountText) continue;

                let amount = parseNumber(amountText.replace(/^[-+]/, ''));
                if (amountText.startsWith('-')) {
                    amount = -Math.abs(amount);
                } else {
                    amount = Math.abs(amount);
                }

                const balance = parseNumber(balanceText);
                transactions.push({
                    date,
                    description,
                    memo: memoText,
                    amount,
                    balance,
                    currency,
                    account_key: String(account?.value || '').trim(),
                    raw_text: [
                        accountText,
                        dateText,
                        description,
                        amountText,
                        memoText,
                    ]
                        .filter(Boolean)
                        .join(' | '),
                });
            }

            return {
                header,
                message,
                currency,
                accountText,
                transactions,
            };
        }""",
        account,
    )


async def _extract_transactions_from_dom(
    page: Page, account: dict | None = None
) -> list[dict]:
    return await page.evaluate(
        """(account) => {
            const normalize = (value) => {
                const node = document.createElement('div');
                node.innerHTML = String(value ?? '');
                return (node.textContent || node.innerText || '')
                    .replace(/\\s+/g, ' ')
                    .trim();
            };
            const toDate = (value) => {
                const match = normalize(value).match(/(\\d{4})[\\/\\-](\\d{1,2})[\\/\\-](\\d{1,2})/);
                if (!match) return null;
                return [
                    match[1],
                    match[2].padStart(2, '0'),
                    match[3].padStart(2, '0'),
                ].join('-');
            };
            const parseNumber = (value) => {
                const cleaned = normalize(value)
                    .replace(/[$,]/g, '')
                    .replace(/\\s+/g, '');
                if (!cleaned) return 0;
                const parsed = Number(cleaned);
                return Number.isFinite(parsed) ? parsed : 0;
            };

            const accountText = normalize(account?.text || document.querySelector('#Acct')?.value);
            const currency = normalize(account?.currency || document.querySelector('#Curr')?.value) || 'TWD';
            const rows = Array.from(
                document.querySelectorAll('#tbodyDetailList tr')
            );
            const results = [];

            for (const row of rows) {
                const cells = Array.from(row.querySelectorAll('td'));
                if (cells.length < 6) continue;

                const dateText = normalize(cells[0]?.textContent);
                const date = toDate(dateText);
                const description = normalize(cells[2]?.textContent);
                if (!date || !description) continue;

                const debitText = normalize(cells[3]?.textContent);
                const creditText = normalize(cells[4]?.textContent);
                const balanceText = normalize(cells[5]?.textContent);
                const memoText = normalize(cells[cells.length - 1]?.textContent);

                const debit = parseNumber(debitText);
                const credit = parseNumber(creditText);
                const amount = credit > 0 ? credit : -Math.abs(debit);
                if (amount === 0) continue;

                results.push({
                    date,
                    description,
                    memo: memoText,
                    amount,
                    balance: parseNumber(balanceText),
                    currency,
                    account_key: String(account?.value || '').trim(),
                    raw_text: [
                        accountText,
                        dateText,
                        description,
                        debitText,
                        creditText,
                        memoText,
                    ]
                        .filter(Boolean)
                        .join(' | '),
                });
            }

            return results;
        }""",
        account,
    )


async def _dump_transactions_debug(page: Page, stage: str) -> None:
    from pathlib import Path

    Path("output").mkdir(exist_ok=True)
    prefix = f"output/debug_sinopac_{stage}"
    await page.screenshot(path=f"{prefix}.png", full_page=True)
    Path(f"{prefix}.html").write_text(await page.content(), encoding="utf-8")
    for index, frame in enumerate(page.frames):
        try:
            frame_html = await frame.content()
        except Exception:
            continue
        Path(f"{prefix}_frame_{index}.html").write_text(frame_html, encoding="utf-8")


def _normalize_date(date_str: str) -> str:
    """Convert date formats like 2026/04/09 or 2026-04-09 to 2026-04-09."""
    return date_str.strip().split(" ")[0].replace("/", "-")


def _parse_number(text: str) -> float:
    cleaned = text.replace(",", "").replace(" ", "").replace("$", "").strip()
    if not cleaned:
        return 0.0
    try:
        return float(cleaned)
    except ValueError:
        return 0.0


class SinopacAdapter(BaseBankAdapter):
    name = "sinopac"
    login_url = "https://mma.sinopac.com/MemberPortal/Member/MMALogin.aspx"
    headless = True

    async def login(
        self, page: Page, id_number: str, username: str, password: str
    ) -> None:
        await page.goto(self.login_url, wait_until="domcontentloaded", timeout=60000)
        await _random_delay(2.0, 3.0)
        await _install_alert_capture(page)
        await _clear_last_alert(page)

        # Wait for CAPTCHA image to be ready (indicates form is loaded)
        await page.wait_for_selector("#imgCode", state="visible", timeout=15000)
        await _random_delay(0.5, 1.0)

        fill_result = await _fill_login_fields(page, id_number, username, password)
        if not fill_result.get("ok"):
            raise RuntimeError(
                f"sinopac_login_fields_not_found: {fill_result.get('visibleInputs', [])}"
            )
        await _random_delay(0.5, 1.0)

        # Solve CAPTCHA and fill
        captcha_text = await solve_captcha(
            page, "#imgCode", digits_only=True, expected_length=6
        )
        captcha_result = await _fill_captcha_field(page, captcha_text)
        if not captcha_result.get("ok"):
            raise RuntimeError("sinopac_captcha_field_not_found")
        await _random_delay(0.3, 0.8)

        # Capture the pre-login validation response so failures are not all
        # misclassified as CAPTCHA errors when the page stays on the login form.
        try:
            async with page.expect_response(
                lambda response: "ws_validatecaptcha.ashx" in response.url,
                timeout=15000,
            ) as response_info:
                await page.evaluate("() => document.getElementById('MMA_Login').click()")
            validation_response = await response_info.value
            try:
                validation_payload: object = await validation_response.json()
            except Exception:
                validation_payload = await validation_response.text()
            await _set_last_validatecaptcha(page, validation_payload)
        except Exception:
            # Fallback to the existing DOM-based checks if the validation XHR
            # is not observable for a particular page variant.
            pass

        await page.wait_for_load_state("domcontentloaded", timeout=60000)
        await asyncio.sleep(3)

        await _random_delay(2.0, 3.0)

    async def check_login_success(self, page: Page) -> str | None:
        # Wait for page to finish loading after login submit
        await asyncio.sleep(5)

        alert_text = await _get_last_alert(page)
        if alert_text:
            if "驗證碼" in alert_text:
                return "captcha_error"
            return f"login_error: {alert_text}"

        validation_success, validation_message = _parse_validatecaptcha_result(
            await _get_last_validatecaptcha(page)
        )
        if validation_success is False:
            if validation_message and "驗證碼" in validation_message:
                return "captcha_error"
            if validation_message:
                return f"login_error: {validation_message}"
            return "login_error: sinopac_validatecaptcha_failed"

        state = await _get_login_state(page)

        # Logged-out state may appear on a different URL after a failed CAPTCHA.
        if (
            state["userLoginVisible"]
            or state["loginFormVisible"]
            or state["captchaVisible"]
        ) and not state["userLogoutVisible"]:
            if state["errorLabel"]:
                if "驗證碼" in state["errorLabel"]:
                    return "captcha_error"
                return f"login_error: {state['errorLabel']}"
            return "captcha_error"

        # Simple success signal: logged-out affordances disappeared and logout is visible.
        if state["userLogoutVisible"] or state["loggedInFormVisible"]:
            for _ in range(15):
                current_state = await _get_login_state(page)
                if "mma_assets_summary" in current_state["url"]:
                    break
                if current_state["userLoginVisible"] or current_state["loginFormVisible"]:
                    return "captcha_error"
                await asyncio.sleep(1)
            return None

        # Fallback: on pages without login form and not clearly logged out, treat as success.
        if "MMALogin.aspx" not in page.url:
            return None

        # Still on login page — CAPTCHA was wrong, retry
        return "captcha_error"

    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch Sinopac MMA deposit transactions."""
        if debug:
            from pathlib import Path

            Path("output").mkdir(exist_ok=True)
            await page.screenshot(
                path="output/debug_sinopac_0_after_login.png", full_page=True
            )
            print(f"[DEBUG] After login URL: {page.url}")

        # Navigate to 交易明細
        await _navigate_to_transdetail(page)

        work_page = page

        if debug:
            from pathlib import Path

            await work_page.screenshot(
                path="output/debug_sinopac_1_transdetail.png", full_page=True
            )
            html = await work_page.content()
            Path("output/debug_sinopac_1_transdetail.html").write_text(
                html, encoding="utf-8"
            )
            form_info = await work_page.evaluate("""() => {
                const selects = Array.from(document.querySelectorAll('select')).map(s => ({
                    id: s.id, name: s.name,
                    options: Array.from(s.options).slice(0, 10).map(o => ({ value: o.value, text: o.textContent.trim().substring(0, 60) })),
                    total: s.options.length,
                }));
                const buttons = Array.from(document.querySelectorAll('button, input[type=submit], input[type=button], a.nbtn'))
                    .filter(b => b.offsetParent !== null)
                    .map(b => ({ tag: b.tagName, id: b.id, text: (b.textContent || b.value || '').trim().substring(0, 40), class: b.className }))
                    .filter(b => b.text);
                // Look for all interactive elements in the content area
                const radios = Array.from(document.querySelectorAll('input[type=radio]'))
                    .map(r => ({ id: r.id, name: r.name, value: r.value, checked: r.checked, label: r.labels?.[0]?.textContent?.trim() || '' }));
                const links = Array.from(document.querySelectorAll('a'))
                    .filter(a => a.offsetParent !== null && a.textContent.trim())
                    .map(a => ({ text: a.textContent.trim().substring(0, 40), id: a.id, href: a.href.substring(0, 80), class: a.className.substring(0, 40) }))
                    .filter(a => a.id || a.class.includes('nbtn') || a.class.includes('tab'));
                return { selects, buttons, radios, links: links.slice(0, 20), url: window.location.href, bodyText: document.body.innerText.substring(0, 500) };
            }""")
            print(f"[DEBUG] Work page URL: {form_info['url']}")
            print(f"[DEBUG] Selects: {form_info['selects']}")
            print(f"[DEBUG] Buttons: {form_info['buttons']}")
            print(f"[DEBUG] Radios: {form_info.get('radios', [])}")
            print(f"[DEBUG] Links: {form_info.get('links', [])}")
            print(f"[DEBUG] Body text: {form_info.get('bodyText', '')[:300]}")

        transactions: list[dict] = []
        custom_accounts = _order_transaction_accounts(
            await _get_custom_transaction_accounts(work_page)
        )

        if debug and custom_accounts:
            print(f"[DEBUG] Custom accounts: {custom_accounts}")

        if custom_accounts:
            for account in custom_accounts:
                active_account = await _activate_custom_transaction_account(
                    work_page, account["index"]
                )
                if not active_account or not active_account.get("value"):
                    continue

                if not self.deposit_account_no:
                    self.deposit_account_no = active_account.get("value", "")

                account_transactions = await _fetch_transactions_for_account(
                    work_page,
                    active_account,
                    debug=debug,
                )

                transactions.extend(account_transactions)
        else:
            selected_account = await _select_first_real_account(work_page)
            if selected_account and not self.deposit_account_no:
                self.deposit_account_no = selected_account.get("value", "")
            if debug and selected_account:
                print(f"[DEBUG] Selected account: {selected_account}")

            # Older Sinopac variants use a native select + query button.
            query_btn = work_page.locator(
                "a.nbtn:has-text('查詢'), input[value='查詢'], "
                "button:has-text('查詢')"
            )
            if await query_btn.count() > 0:
                try:
                    await query_btn.first.click(timeout=10000)
                    await _wait_for_page_idle(work_page, timeout=30000)
                    await _random_delay(2.0, 3.5)
                except Exception:
                    pass

        if debug:
            from pathlib import Path

            await work_page.screenshot(
                path="output/debug_sinopac_2_query_result.png", full_page=True
            )
            html = await work_page.content()
            Path("output/debug_sinopac_2_query_result.html").write_text(
                html, encoding="utf-8"
            )

        if not transactions:
            transactions = await _extract_transactions_from_dom(work_page)

        if not transactions:
            transactions = await work_page.evaluate("""() => {
                const results = [];
                const lines = document.body.innerText
                    .split('\\n')
                    .map((line) => line.trim())
                    .filter(Boolean);
                const seen = new Set();
                const dateRe = /^(\\d{4})[\\/\\-](\\d{1,2})[\\/\\-](\\d{1,2})/;
                const amountRe = /-?\\$?[\\d,]+(?:\\.\\d+)?/g;

                const toNumber = (text) =>
                    parseFloat(text.replace(/[$,\\s]/g, '')) || 0;

                for (const line of lines) {
                    const dateMatch = line.match(dateRe);
                    if (!dateMatch) continue;
                    const amounts = line.match(amountRe) || [];
                    if (amounts.length === 0) continue;

                    const date = [
                        dateMatch[1],
                        dateMatch[2].padStart(2, '0'),
                        dateMatch[3].padStart(2, '0'),
                    ].join('-');
                    const description = line
                        .replace(dateRe, '')
                        .replace(/-?\\$?[\\d,]+(?:\\.\\d+)?/g, ' ')
                        .replace(/\\s+/g, ' ')
                        .trim();
                    const amount = toNumber(amounts[0]);
                    const balance = amounts.length > 1 ? toNumber(amounts[amounts.length - 1]) : 0;
                    const key = `${date}|${description}|${amount}`;
                    if (!description || amount === 0 || seen.has(key)) continue;
                    seen.add(key);
                    results.push({
                        date,
                        description,
                        amount,
                        balance,
                        raw_text: line,
                    });
                }

                return results;
            }""")

        transactions = _dedupe_transactions(_finalize_transactions(transactions))

        if not transactions:
            await _dump_transactions_debug(work_page, "empty_transactions")

        if debug:
            print(f"[DEBUG] Found {len(transactions)} transactions")
            for t in transactions[:5]:
                print(f"  {t['date']} | {t['description']} | {t['amount']} | bal={t['balance']}")

        return transactions

    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Not implemented yet — user has no Sinopac credit card."""
        return []

    async def fetch_loans(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Not implemented yet — user has no Sinopac loans."""
        return []


# Register adapter
from bank_scraper.registry import register  # noqa: E402

register(SinopacAdapter)
