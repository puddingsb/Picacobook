from bank_scraper.adapters.union_bank import (
    _build_union_period_assignments,
    _clean_union_credit_card_description,
    _dedupe_credit_card_bills,
    _looks_like_period_option,
    _normalize_union_date,
    _parse_union_credit_card_tables,
)


def test_looks_like_period_option_matches_union_credit_card_period_labels():
    assert _looks_like_period_option("最近一期")
    assert _looks_like_period_option("本期未出帳")
    assert _looks_like_period_option("2026/04")
    assert not _looks_like_period_option("4726********4301")


def test_build_union_period_assignments_skips_placeholder_and_current_option():
    selects = [
        {
            "index": 0,
            "selected_index": 1,
            "options": [
                {"index": 0, "text": "請選擇", "value": "", "selected": False},
                {"index": 1, "text": "2026/04", "value": "202604", "selected": True},
                {"index": 2, "text": "2026/03", "value": "202603", "selected": False},
            ],
        }
    ]

    assert _build_union_period_assignments(selects) == [(0, 2)]


def test_dedupe_credit_card_bills_keeps_unique_rows():
    rows = [
        {
            "transaction_date": "2026-04-01",
            "posting_date": "2026-04-02",
            "description": "PAYPAL *XSOLLA TWITCH",
            "amount": 81.0,
            "card_last_four": "4301",
        },
        {
            "transaction_date": "2026-04-01",
            "posting_date": "2026-04-02",
            "description": "PAYPAL *XSOLLA TWITCH",
            "amount": 81.0,
            "card_last_four": "4301",
        },
        {
            "transaction_date": "2026-04-01",
            "posting_date": "2026-04-02",
            "description": "國外交易手續費",
            "amount": 1.0,
            "card_last_four": "4301",
        },
    ]

    deduped = _dedupe_credit_card_bills(rows)

    assert len(deduped) == 2
    assert deduped[0]["description"] == "PAYPAL *XSOLLA TWITCH"
    assert deduped[1]["description"] == "國外交易手續費"


def test_clean_union_credit_card_description_strips_trailing_metadata():
    assert (
        _clean_union_credit_card_description(
            "PAYPAL *XSOLLA TWITCH    4029357733   US"
        )
        == "PAYPAL *XSOLLA TWITCH"
    )
    assert (
        _clean_union_credit_card_description(
            "OPENROUTER, INC          OPENROUTER.AIUS"
        )
        == "OPENROUTER, INC"
    )


def test_normalize_union_date_removes_spaces_around_slashes():
    assert _normalize_union_date("2026 / 04 / 07") == "2026/04/07"


def test_parse_union_credit_card_tables_handles_unbilled_layout():
    tables = [
        {
            "rows": [
                ["信用卡卡號", "消費日", "入帳日", "交易金額", "幣別", "外幣金額", "消費明細"],
                ["4726********4301", "2026/04/05", "2026/04/08", "81", "TWD", "81.00", "PAYPAL *XSOLLA TWITCH 4029357733 US"],
                ["4726********4301", "2026/04/05", "2026/04/08", "1", "", "0.00", "國外交易手續費 81.00 TWD"],
            ]
        }
    ]

    rows = _parse_union_credit_card_tables(tables)

    assert len(rows) == 2
    assert rows[0]["transaction_date"] == "2026-04-05"
    assert rows[0]["posting_date"] == "2026-04-08"
    assert rows[0]["description"] == "PAYPAL *XSOLLA TWITCH"
    assert rows[0]["amount"] == 81.0
    assert rows[0]["card_last_four"] == "4301"
    assert rows[1]["description"] == "國外交易手續費"


def test_parse_union_credit_card_tables_handles_statement_layout():
    tables = [
        {
            "rows": [
                ["信用卡卡號", "入帳日", "消費日", "消費明細", "幣別", "外幣金額", "台幣金額"],
                ["4726********4301", "2026/04/01", "2026/03/29", "OPENROUTER, INC OPENROUTER.AIUS", "USD", "10.80", "346"],
            ]
        }
    ]

    rows = _parse_union_credit_card_tables(tables)

    assert len(rows) == 1
    assert rows[0]["transaction_date"] == "2026-03-29"
    assert rows[0]["posting_date"] == "2026-04-01"
    assert rows[0]["description"] == "OPENROUTER, INC"
    assert rows[0]["amount"] == 346.0
