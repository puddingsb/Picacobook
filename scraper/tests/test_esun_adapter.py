from bank_scraper.adapters.esun import _resolve_bill_amount


def test_resolve_bill_amount_prefers_billed_twd_amount():
    row = [
        "2025/11/13",
        "RAKUTENN24",
        "JPY43,738.00",
        "8,860",
        "5589-XXXX-XXXX-2732",
        "已入帳",
    ]

    assert _resolve_bill_amount(row) == 8860


def test_resolve_bill_amount_falls_back_to_primary_amount():
    row = [
        "2025/08/29",
        "地標網通－桃園中正店",
        "32,888",
        "32,888",
        "5242-XXXX-XXXX-9817",
        "已入帳",
    ]

    assert _resolve_bill_amount(row) == 32888
