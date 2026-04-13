"""Quick headful test for Sinopac navigation. Run with:
   BANK_ID='...' BANK_USER='...' BANK_PASS='...' PYTHONPATH=src .venv/bin/python test_sinopac.py
"""
import asyncio
import os
import sys

from playwright.async_api import async_playwright
from playwright_stealth import Stealth
from bank_scraper.adapters.sinopac import (
    _clear_last_alert,
    _fill_captcha_field,
    _fill_login_fields,
    _get_last_alert,
    _install_alert_capture,
)
from bank_scraper.captcha import solve_captcha


async def main():
    login_url = "https://mma.sinopac.com/MemberPortal/Member/MMALogin.aspx"
    id_num = os.environ.get("BANK_ID", "")
    user = os.environ.get("BANK_USER", "")
    pwd = os.environ.get("BANK_PASS", "")
    if not all([id_num, user, pwd]):
        print("Usage: BANK_ID=... BANK_USER=... BANK_PASS=... python test_sinopac.py")
        sys.exit(1)

    async with async_playwright() as p:
        browser = await p.chromium.launch(headless=False)
        page = await browser.new_page()
        await Stealth().apply_stealth_async(page)

        await page.goto(
            login_url,
            wait_until="domcontentloaded",
            timeout=60000,
        )
        await asyncio.sleep(3)
        await _install_alert_capture(page)

        # Fill login
        fill_result = await _fill_login_fields(page, id_num, user, pwd)
        if not fill_result.get("ok"):
            print(f"Could not locate login fields: {fill_result}")
            await browser.close()
            return
        print(f"Filled login fields: {fill_result.get('filled', [])}")

        # CAPTCHA loop
        for attempt in range(5):
            await _clear_last_alert(page)
            captcha = await solve_captcha(
                page, "#imgCode", digits_only=True, expected_length=6
            )
            captcha_result = await _fill_captcha_field(page, captcha)
            if not captcha_result.get("ok"):
                print("Could not locate CAPTCHA field")
                await browser.close()
                return
            print(
                f"Attempt {attempt + 1}: OCR captcha={captcha!r}, field={captcha_result.get('field')}"
            )
            await page.evaluate("() => document.getElementById('MMA_Login').click()")
            await page.wait_for_load_state("domcontentloaded", timeout=60000)
            await asyncio.sleep(3)

            alert_text = await _get_last_alert(page)
            if alert_text:
                print(f"Attempt {attempt + 1}: alert={alert_text}")

            if "MMALogin.aspx" not in page.url:
                print(f"Login OK (attempt {attempt + 1}), URL: {page.url}")
                break
            print(f"Attempt {attempt + 1} still on login page, URL: {page.url}")
            await page.goto(login_url, wait_until="domcontentloaded", timeout=60000)
            await asyncio.sleep(2)
            await _install_alert_capture(page)
            # Refill for retry from a clean login page
            refill_result = await _fill_login_fields(page, id_num, user, pwd)
            print(f"Refilled login fields: {refill_result.get('filled', refill_result)}")
        else:
            print("Login failed after 5 attempts")
            await browser.close()
            return

        await asyncio.sleep(2)

        # Test navigation
        print(f"\nBefore nav URL: {page.url}")
        await page.evaluate(
            "() => window.location.href = '/mma/bank/transdetail/mma_transdetail.aspx'"
        )
        await page.wait_for_load_state("domcontentloaded", timeout=60000)
        await asyncio.sleep(3)
        print(f"After nav URL: {page.url}")

        print("\nBrowser stays open 120s — try navigating manually in the browser...")
        print("(Click 交易明細 in the menu and see what happens)")
        await asyncio.sleep(120)
        await browser.close()


asyncio.run(main())
