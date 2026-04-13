import asyncio
import os
from datetime import datetime, timezone
from pathlib import Path

from playwright.async_api import async_playwright
from playwright_stealth import Stealth

from bank_scraper.base import BaseBankAdapter
from bank_scraper.models import (
    CreditCardBill,
    CreditCardSummary,
    Loan,
    ScrapeResult,
    Transaction,
)

MAX_CAPTCHA_RETRIES = 15
TRUTHY_ENV_VALUES = {"1", "true", "yes", "on"}
FALSY_ENV_VALUES = {"0", "false", "no", "off"}


def _artifact_prefix(adapter_name: str, stage: str) -> Path:
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    output_dir = Path("output")
    output_dir.mkdir(exist_ok=True)
    return output_dir / f"debug_{adapter_name}_{stage}_{timestamp}"


async def _dump_debug_artifacts(page, adapter_name: str, stage: str) -> None:
    prefix = _artifact_prefix(adapter_name, stage)
    screenshot_path = prefix.with_suffix(".png")
    html_path = prefix.with_suffix(".html")

    try:
        await page.screenshot(path=str(screenshot_path), full_page=True)
    except Exception as exc:
        print(f"[DEBUG] Failed to save screenshot for {stage}: {exc}")

    try:
        html = await page.content()
        html_path.write_text(html, encoding="utf-8")
    except Exception as exc:
        print(f"[DEBUG] Failed to save HTML for {stage}: {exc}")
    else:
        for index, frame in enumerate(page.frames):
            frame_path = prefix.parent / f"{prefix.name}_frame_{index}.html"
            try:
                frame_html = await frame.content()
                frame_path.write_text(
                    f"<!-- url: {frame.url} -->\n{frame_html}",
                    encoding="utf-8",
                )
            except Exception as exc:
                print(f"[DEBUG] Failed to save frame HTML {index} for {stage}: {exc}")

    print(f"[DEBUG] Saved artifacts for {stage}: {screenshot_path}, {html_path}")


def _parse_headless_env(value: str) -> bool:
    normalized = value.strip().lower()
    if normalized in TRUTHY_ENV_VALUES:
        return True
    if normalized in FALSY_ENV_VALUES:
        return False
    raise ValueError(
        "BANK_SCRAPER_HEADLESS must be one of "
        "1/0/true/false/yes/no/on/off"
    )


def resolve_headless(adapter: BaseBankAdapter, override: bool | None = None) -> bool:
    if override is not None:
        return override

    env_value = os.environ.get("BANK_SCRAPER_HEADLESS")
    if env_value is None:
        return adapter.headless

    return _parse_headless_env(env_value)


async def _scrape_async(
    adapter: BaseBankAdapter,
    id_number: str,
    username: str,
    password: str,
    *,
    debug: bool = False,
    headless: bool | None = None,
) -> ScrapeResult:
    errors: list[str] = []
    resolved_headless = resolve_headless(adapter, headless)

    async with async_playwright() as p:
        browser = await p.chromium.launch(headless=resolved_headless)
        context_opts: dict = {
            "viewport": {"width": 1280, "height": 720},
            "locale": "zh-TW",
        }
        # Only override user-agent in headless mode; headful uses browser default
        if resolved_headless:
            context_opts["user_agent"] = (
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                "AppleWebKit/537.36 (KHTML, like Gecko) "
                "Chrome/131.0.0.0 Safari/537.36"
            )
        context = await browser.new_context(**context_opts)
        page = await context.new_page()
        await Stealth().apply_stealth_async(page)

        # Login with CAPTCHA retry
        for attempt in range(1, MAX_CAPTCHA_RETRIES + 1):
            await adapter.login(page, id_number, username, password)
            login_error = await adapter.check_login_success(page)

            if login_error is None:
                break
            if login_error == "captcha_error":
                await _dump_debug_artifacts(
                    page, adapter.name, f"captcha_attempt_{attempt}"
                )
                if attempt == MAX_CAPTCHA_RETRIES:
                    raise RuntimeError(
                        f"CAPTCHA failed after {MAX_CAPTCHA_RETRIES} attempts"
                    )
                errors.append(f"CAPTCHA attempt {attempt} failed, retrying")
                continue
            else:
                await _dump_debug_artifacts(page, adapter.name, "login_error")
                raise RuntimeError(login_error)

        if debug:
            from pathlib import Path

            Path("output").mkdir(exist_ok=True)
            await page.screenshot(
                path=f"output/debug_{adapter.name}_post_login.png", full_page=True
            )

        try:
            # Fetch transactions
            transactions: list[Transaction] = []
            try:
                txn_data = await adapter.fetch_transactions(page, debug=debug)
                transactions = [Transaction(**d) for d in txn_data]
            except Exception as e:
                await _dump_debug_artifacts(page, adapter.name, "transactions_error")
                errors.append(f"Failed to fetch transactions: {e}")

            # Fetch credit card summary
            credit_card_summary: CreditCardSummary | None = None
            try:
                cc_summary_data = await adapter.fetch_credit_card_summary(
                    page, debug=debug
                )
                if cc_summary_data:
                    credit_card_summary = CreditCardSummary(**cc_summary_data)
            except Exception as e:
                await _dump_debug_artifacts(
                    page, adapter.name, "credit_card_summary_error"
                )
                errors.append(f"Failed to fetch credit card summary: {e}")

            # Fetch credit card bills
            credit_card_bills: list[CreditCardBill] = []
            try:
                cc_data = await adapter.fetch_credit_card_bills(page, debug=debug)
                credit_card_bills = [CreditCardBill(**d) for d in cc_data]
            except Exception as e:
                await _dump_debug_artifacts(page, adapter.name, "credit_card_error")
                errors.append(f"Failed to fetch credit card bills: {e}")

            # Fetch loans
            loans: list[Loan] = []
            try:
                loan_data = await adapter.fetch_loans(page, debug=debug)
                loans = [Loan(**d) for d in loan_data]
            except Exception as e:
                await _dump_debug_artifacts(page, adapter.name, "loan_error")
                errors.append(f"Failed to fetch loans: {e}")
        except Exception:
            await _dump_debug_artifacts(page, adapter.name, "fatal_error")
            raise
        finally:
            await browser.close()

    return ScrapeResult(
        bank=adapter.name,
        scraped_at=datetime.now(timezone.utc).isoformat(),
        transactions=transactions,
        credit_card_bills=credit_card_bills,
        credit_card_summary=credit_card_summary,
        loans=loans,
        errors=errors,
        deposit_account_no=adapter.deposit_account_no,
        loan_account_no=adapter.loan_account_no,
        credit_card_no=adapter.credit_card_no,
        deposit_balance=adapter.deposit_balance,
    )


def scrape(
    adapter: BaseBankAdapter,
    id_number: str,
    username: str,
    password: str,
    *,
    debug: bool = False,
    headless: bool | None = None,
) -> ScrapeResult:
    """Synchronous entry point."""
    return asyncio.run(
        _scrape_async(
            adapter,
            id_number,
            username,
            password,
            debug=debug,
            headless=headless,
        )
    )
