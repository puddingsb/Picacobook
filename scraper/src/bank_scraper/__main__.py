import argparse
import json
import os
import sys
import urllib.error
import urllib.request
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
    browser_mode = parser.add_mutually_exclusive_group()
    browser_mode.add_argument(
        "--headless",
        dest="headless",
        action="store_true",
        help="Run browser in headless mode",
    )
    browser_mode.add_argument(
        "--headful",
        dest="headless",
        action="store_false",
        help="Run browser with a visible browser window",
    )
    parser.set_defaults(headless=None)
    parser.add_argument("--backend-url", default=os.environ.get("PICA_BACKEND_URL"), help="Backend base URL, e.g. http://localhost:8080")
    parser.add_argument("--sync-run-id", default=os.environ.get("PICA_SYNC_RUN_ID"), help="Sync run ID to submit result to backend")
    parser.add_argument("--user-email", default=os.environ.get("PICA_USER_EMAIL"), help="Optional user email header for backend requests")
    args = parser.parse_args()

    if not all([args.id, args.username, args.password]):
        print("Error: --id, --username, --password are required (or set BANK_ID, BANK_USER, BANK_PASS)")
        sys.exit(1)

    adapter = get_adapter(args.bank)
    print(f"Starting {adapter.name} scrape...")
    result = scrape(
        adapter,
        args.id,
        args.username,
        args.password,
        debug=args.debug,
        headless=args.headless,
    )

    output_dir = Path("output")
    output_dir.mkdir(exist_ok=True)
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    output_path = output_dir / f"{adapter.name}_{timestamp}.json"
    output_path.write_text(result.model_dump_json(indent=2, ensure_ascii=False), encoding="utf-8")

    if args.backend_url and args.sync_run_id:
        submit_result(
            backend_url=args.backend_url,
            sync_run_id=args.sync_run_id,
            result_json=result.model_dump_json(ensure_ascii=False),
            user_email=args.user_email,
        )
        output_path.unlink(missing_ok=True)

    print(f"Done. {len(result.transactions)} transactions, {len(result.credit_card_bills)} credit card bills, {len(result.loans)} loans.")
    if result.errors:
        print(f"Warnings: {result.errors}")

    # Clean up debug artifacts (png, html)
    for pattern in ("debug_*.png", "debug_*.html"):
        for f in output_dir.glob(pattern):
            f.unlink(missing_ok=True)


def submit_result(
    *,
    backend_url: str,
    sync_run_id: str,
    result_json: str,
    user_email: str | None,
) -> None:
    url = f"{backend_url.rstrip('/')}/sync-runs/{sync_run_id}/result"
    request = urllib.request.Request(
        url,
        data=result_json.encode("utf-8"),
        method="POST",
        headers={
            "Content-Type": "application/json",
            **({"X-User-Email": user_email} if user_email else {}),
        },
    )

    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            body = response.read().decode("utf-8")
    except urllib.error.HTTPError as exc:
        message = exc.read().decode("utf-8", errors="replace")
        print(f"Backend submit failed ({exc.code}): {message}", file=sys.stderr)
        sys.exit(1)
    except urllib.error.URLError as exc:
        print(f"Backend submit failed: {exc}", file=sys.stderr)
        sys.exit(1)

    try:
        payload = json.loads(body)
    except json.JSONDecodeError:
        print(f"Submitted result to backend sync run {sync_run_id}")
        return

    print(
        "Submitted result to backend:",
        payload.get("id", sync_run_id),
        payload.get("status", "unknown"),
    )


if __name__ == "__main__":
    main()
