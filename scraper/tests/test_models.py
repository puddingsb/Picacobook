from bank_scraper.models import (
    CreditCardBill,
    CreditCardSummary,
    Loan,
    ScrapeResult,
    Transaction,
)


def test_transaction_basic():
    t = Transaction(
        date="2026-04-07",
        description="跨行轉帳-XXX",
        amount=-1000.0,
        balance=50000.0,
        raw_text="2026/04/07 跨行轉帳-XXX -1,000 50,000",
    )
    assert t.date == "2026-04-07"
    assert t.amount == -1000.0
    assert t.currency == "TWD"


def test_transaction_deposit():
    t = Transaction(
        date="2026-04-06",
        description="薪資轉帳",
        amount=45000.0,
        balance=51000.0,
        raw_text="2026/04/06 薪資轉帳 45,000 51,000",
    )
    assert t.amount == 45000.0


def test_credit_card_bill_basic():
    b = CreditCardBill(
        transaction_date="2026-04-05",
        posting_date="2026-04-07",
        description="全聯福利中心",
        amount=350.0,
        card_last_four="1234",
        raw_text="2026/04/05 2026/04/07 全聯福利中心 350 1234",
    )
    assert b.card_last_four == "1234"
    assert b.currency == "TWD"


def test_loan_basic():
    loan = Loan(
        description="信用貸款",
        amount=-500000.0,
        interest_rate=2.68,
        maturity_date="2031-04-07",
        raw_text="信用貸款 500,000 2.68% 2031/04/07",
    )
    assert loan.amount == -500000.0
    assert loan.interest_rate == 2.68
    assert loan.currency == "TWD"


def test_credit_card_summary_basic():
    summary = CreditCardSummary(
        credit_limit=90000,
        available_credit=85695,
        raw_text="信用額度 90,000 | 可用額度 85,695",
    )
    assert summary.credit_limit == 90000
    assert summary.available_credit == 85695
    assert summary.currency == "TWD"


def test_scrape_result_serialization():
    result = ScrapeResult(
        bank="taishin",
        scraped_at="2026-04-08T02:00:00+08:00",
        transactions=[
            Transaction(
                date="2026-04-07",
                description="ATM提款",
                amount=-3000.0,
                balance=47000.0,
                raw_text="2026/04/07 ATM提款 -3,000 47,000",
            )
        ],
        credit_card_bills=[],
        credit_card_summary=CreditCardSummary(
            credit_limit=100000,
            available_credit=100030,
            raw_text="信用額度 100,000 | 可用餘額 100,030",
        ),
        loans=[],
        errors=[],
    )
    data = result.model_dump()
    assert data["bank"] == "taishin"
    assert len(data["transactions"]) == 1
    assert data["transactions"][0]["description"] == "ATM提款"
    assert data["credit_card_summary"]["available_credit"] == 100030


def test_scrape_result_to_json():
    result = ScrapeResult(
        bank="taishin",
        scraped_at="2026-04-08T02:00:00+08:00",
        transactions=[],
        credit_card_bills=[],
        credit_card_summary=None,
        loans=[],
        errors=["某頁解析失敗"],
    )
    json_str = result.model_dump_json(ensure_ascii=False)
    assert "某頁解析失敗" in json_str
    assert "taishin" in json_str
