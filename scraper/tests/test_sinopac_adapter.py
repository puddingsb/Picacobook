from datetime import date

from bank_scraper.adapters.sinopac import (
    _build_transaction_query_ranges,
    _compose_transaction_description,
    _dedupe_transactions,
    _extract_account_digits,
    _finalize_transactions,
    _get_account_query_ranges,
    _order_transaction_accounts,
    _parse_validatecaptcha_result,
    _split_query_range,
)


def test_parse_validatecaptcha_result_success():
    payload = [{"Header": "SUCCESS", "Message": " ", "IsLogin": "N"}]
    assert _parse_validatecaptcha_result(payload) == (True, "")


def test_parse_validatecaptcha_result_failure():
    payload = [{"Header": "FAIL", "Message": "驗證碼輸入錯誤", "IsLogin": None}]
    assert _parse_validatecaptcha_result(payload) == (False, "驗證碼輸入錯誤")


def test_parse_validatecaptcha_result_unknown_shape():
    assert _parse_validatecaptcha_result({"Header": "FAIL"}) == (None, None)


def test_order_transaction_accounts_prefers_twd_deposit_accounts():
    accounts = [
        {
            "text": "168-008-0085324-3【營業部DAWHO外幣組合存款】美金",
            "value": "16800800853243",
            "currency": "USD",
        },
        {
            "text": "168-018-0085324-5【營業部DAWHO活期儲蓄存款】新台幣",
            "value": "16801800853245",
            "currency": "TWD",
        },
    ]

    ordered = _order_transaction_accounts(accounts)

    assert ordered[0]["currency"] == "TWD"
    assert "活期儲蓄存款" in ordered[0]["text"]


def test_extract_account_digits_removes_formatting():
    assert _extract_account_digits("168-008-0085324-3【營業部DAWHO外幣組合存款】美金") == (
        "16800800853243"
    )


def test_dedupe_transactions_keeps_account_scoped_rows():
    transactions = [
        {
            "date": "2026-04-10",
            "description": "轉帳",
            "amount": -100.0,
            "balance": 900.0,
            "currency": "TWD",
            "raw_text": "A帳戶 | 2026/04/10 | 轉帳 | -100 | 900",
        },
        {
            "date": "2026-04-10",
            "description": "轉帳",
            "amount": -100.0,
            "balance": 900.0,
            "currency": "TWD",
            "raw_text": "A帳戶 | 2026/04/10 | 轉帳 | -100 | 900",
        },
        {
            "date": "2026-04-10",
            "description": "轉帳",
            "amount": -100.0,
            "balance": 900.0,
            "currency": "TWD",
            "raw_text": "B帳戶 | 2026/04/10 | 轉帳 | -100 | 900",
        },
    ]

    deduped = _dedupe_transactions(transactions)

    assert len(deduped) == 2


def test_compose_transaction_description_combines_summary_and_memo():
    assert _compose_transaction_description("轉帳支出", "蝦皮購物") == "轉帳支出-蝦皮購物"


def test_compose_transaction_description_ignores_empty_or_duplicate_memo():
    assert _compose_transaction_description("轉帳支出", "") == "轉帳支出"
    assert _compose_transaction_description("轉帳支出", "轉帳支出") == "轉帳支出"


def test_finalize_transactions_rewrites_description_from_memo():
    transactions = [
        {
            "date": "2026-04-10",
            "description": "轉帳支出",
            "memo": "蝦皮購物",
            "amount": -100.0,
            "balance": 900.0,
            "currency": "TWD",
            "raw_text": "A帳戶 | 2026/04/10 | 轉帳支出 | -100 | 900 | 蝦皮購物",
        }
    ]

    finalized = _finalize_transactions(transactions)

    assert finalized[0]["description"] == "轉帳支出-蝦皮購物"
    assert "memo" not in finalized[0]


def test_build_transaction_query_ranges_covers_full_year_in_90_day_chunks():
    ranges = _build_transaction_query_ranges(date(2026, 4, 10))

    assert ranges == [
        ("20250411", "20250709"),
        ("20250710", "20251007"),
        ("20251008", "20260105"),
        ("20260106", "20260405"),
        ("20260406", "20260410"),
    ]


def test_get_account_query_ranges_prefers_business_date():
    ranges = _get_account_query_ranges(
        {
            "businessDate": "20260410",
            "endDate": "20260408",
        }
    )

    assert ranges[0][0] == "20250411"
    assert ranges[-1][1] == "20260410"


def test_split_query_range_divides_range_without_overlap():
    assert _split_query_range("20260101", "20260110") == [
        ("20260101", "20260105"),
        ("20260106", "20260110"),
    ]
