from bank_scraper.adapters.taishin import (
    parse_credit_card_bills_html,
    parse_credit_card_summary_text,
    parse_transactions_html,
)
from bank_scraper.adapters.union_bank import parse_credit_card_summary_text as parse_union_credit_card_summary_text


# Mock HTML matching real Taishin Bank transaction table structure
MOCK_TRANSACTIONS_HTML = """
<table>
  <tr>
    <th>交易日</th><th>帳務日</th><th>摘要</th><th>金額</th><th>餘額</th>
    <th>備註</th><th>金額</th><th>餘額</th><th>備註</th><th></th>
  </tr>
  <tr>
    <td>2026/04/06 12:02:10</td><td>2026/04/07</td><td>繳台新卡費</td>
    <td>-30</td><td>0</td><td>轉入00090108124488746</td>
    <td>-30</td><td>0</td><td>轉入00090108124488746</td><td>消費屬性設定</td>
  </tr>
  <tr>
    <td>2026/04/06 12:01:56</td><td>2026/04/07</td><td>CD轉入</td>
    <td>30</td><td>30</td><td>ATM 824-0000111008471234</td>
    <td>30</td><td>30</td><td>ATM 824-0000111008471234</td><td>消費屬性設定</td>
  </tr>
  <tr>
    <td>2026/04/02 17:35:21</td><td>2026/04/02</td><td>轉帳支取</td>
    <td>-13,614</td><td>0</td><td>轉入貸款帳號0020115302165131</td>
    <td>-13614</td><td>0</td><td>轉入貸款帳號0020115302165131</td><td>消費屬性設定</td>
  </tr>
  <tr>
    <td colspan="10">共  3 筆資料資料日期：2026/04/08 14:54:</td>
  </tr>
  <tr><th>項目</th><th>筆數</th><th>金額</th></tr>
  <tr><td>支出</td><td>1筆</td><td>-13,644</td></tr>
  <tr><td>存入</td><td>2筆</td><td>13,615</td></tr>
</table>
"""

# Mock HTML matching real Taishin Bank credit card bill structure
MOCK_CREDIT_CARD_HTML = """
<table>
  <tr><td>2026/04 信用卡明細</td><td></td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
  <tr><td>姓名</td><td>王小明</td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
  <tr><td>信用卡分類</td><td>一般信用卡</td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
  <tr><td>入帳期間</td><td>2026/3/3 - 2026/4/6</td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
  <tr><td>本期帳單金額</td><td>新臺幣 530</td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
  <tr><td>消費明細</td><td></td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
  <tr><td>Richart卡  (卡號末四碼:0505)</td><td></td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
  <tr><td>消費日期</td><td>入帳起息日</td><td>消費明細(含消費地)</td><td>約定幣別</td><td>消費金額</td><td>外幣折算日</td><td>消費地</td><td>外幣幣別/金額</td></tr>
  <tr><td>2026/03/02</td><td>2026/03/04</td><td>GOOGLE*YOUTUBE</td><td>新臺幣</td><td>180</td><td></td><td>US</td><td></td></tr>
  <tr><td>2026/03/15</td><td>2026/03/17</td><td>全聯福利中心</td><td>新臺幣</td><td>350</td><td></td><td>TW</td><td></td></tr>
  <tr><td>消費筆數：2 / 消費金額：TWD 530</td></tr>
</table>
"""


def test_parse_transactions_count():
    txns = parse_transactions_html(MOCK_TRANSACTIONS_HTML)
    assert len(txns) == 3


def test_parse_transaction_withdrawal():
    txns = parse_transactions_html(MOCK_TRANSACTIONS_HTML)
    t = txns[0]
    assert t["date"] == "2026-04-06"
    assert t["description"] == "繳台新卡費"
    assert t["amount"] == -30.0
    assert t["balance"] == 0.0


def test_parse_transaction_deposit():
    txns = parse_transactions_html(MOCK_TRANSACTIONS_HTML)
    t = txns[1]
    assert t["date"] == "2026-04-06"
    assert t["description"] == "CD轉入"
    assert t["amount"] == 30.0
    assert t["balance"] == 30.0


def test_parse_transaction_large_amount():
    txns = parse_transactions_html(MOCK_TRANSACTIONS_HTML)
    t = txns[2]
    assert t["amount"] == -13614.0
    assert t["description"] == "轉帳支取"


def test_parse_transaction_skips_summary_rows():
    """Summary rows like '共 3 筆' and '支出/存入' should be skipped."""
    txns = parse_transactions_html(MOCK_TRANSACTIONS_HTML)
    assert len(txns) == 3
    descriptions = [t["description"] for t in txns]
    assert "支出" not in descriptions


def test_parse_credit_card_bills_count():
    bills = parse_credit_card_bills_html(MOCK_CREDIT_CARD_HTML)
    assert len(bills) == 2


def test_parse_credit_card_bill_fields():
    bills = parse_credit_card_bills_html(MOCK_CREDIT_CARD_HTML)
    b = bills[0]
    assert b["transaction_date"] == "2026-03-02"
    assert b["posting_date"] == "2026-03-04"
    assert b["description"] == "GOOGLE*YOUTUBE"
    assert b["amount"] == 180.0
    assert b["card_last_four"] == "0505"


def test_parse_credit_card_bill_second():
    bills = parse_credit_card_bills_html(MOCK_CREDIT_CARD_HTML)
    b = bills[1]
    assert b["description"] == "全聯福利中心"
    assert b["amount"] == 350.0
    assert b["card_last_four"] == "0505"


def test_parse_credit_card_skips_metadata():
    """Header rows like 姓名, 信用卡分類 should be skipped."""
    bills = parse_credit_card_bills_html(MOCK_CREDIT_CARD_HTML)
    descriptions = [b["description"] for b in bills]
    assert "一般信用卡" not in descriptions


def test_parse_empty_transactions():
    html = "<table><tr><th>交易日</th></tr></table>"
    txns = parse_transactions_html(html)
    assert txns == []


def test_parse_empty_credit_card():
    html = "<table><tr><td>消費日期</td></tr></table>"
    bills = parse_credit_card_bills_html(html)
    assert bills == []


def test_parse_taishin_credit_card_summary_text():
    text = """
    信用卡總覽
    結帳日
    02
    信用額度
    $100,000
    可用餘額
    $100,030
    """

    summary = parse_credit_card_summary_text(text)

    assert summary == {
        "credit_limit": 100000.0,
        "available_credit": 100030.0,
        "statement_date": "02",
        "raw_text": "信用卡總覽 | 結帳日 | 02 | 信用額度 | $100,000 | 可用餘額 | $100,030",
    }


def test_parse_taishin_credit_card_summary_with_bill_fields():
    text = """
    信用卡總覽
    結帳日
    15
    信用額度
    $200,000
    可用餘額
    $180,500
    本期帳單應繳金額
    $19,500
    已繳總金額
    $5,000
    """

    summary = parse_credit_card_summary_text(text)

    assert summary is not None
    assert summary["credit_limit"] == 200000.0
    assert summary["available_credit"] == 180500.0
    assert summary["total_amount_due"] == 19500.0
    assert summary["amount_paid"] == 5000.0
    assert summary["statement_date"] == "15"


def test_parse_taishin_credit_card_summary_without_optional_fields():
    text = """
    信用額度
    $100,000
    可用餘額
    $95,000
    """

    summary = parse_credit_card_summary_text(text)

    assert summary is not None
    assert summary["credit_limit"] == 100000.0
    assert summary["available_credit"] == 95000.0
    assert "total_amount_due" not in summary
    assert "amount_paid" not in summary
    assert "statement_date" not in summary


def test_parse_union_credit_card_summary_text():
    text = """
    信用卡額度查詢
    信用額度(註)
    90,000 元
    可用額度
    85,695 元
    本期應繳總金額
    53,840 元
    """

    summary = parse_union_credit_card_summary_text(text)

    assert summary is not None
    assert summary["credit_limit"] == 90000.0
    assert summary["available_credit"] == 85695.0
    # "本期應繳總金額" contains "本期應繳金額" and does not contain "最低"
    assert summary["total_amount_due"] == 53840.0


def test_parse_union_credit_card_summary_with_bill_fields():
    text = """
    信用卡額度查詢
    信用額度(註)
    90,000 元
    可用額度
    85,695 元
    本期應繳金額
    4,305 元
    本期最低應繳金額
    430 元
    繳款截止日
    2026 / 04 / 18
    當期繳款累計金額
    0 元
    """

    summary = parse_union_credit_card_summary_text(text)

    assert summary is not None
    assert summary["credit_limit"] == 90000.0
    assert summary["available_credit"] == 85695.0
    assert summary["total_amount_due"] == 4305.0
    assert summary["min_payment"] == 430.0
    assert summary["payment_due_date"] == "2026/04/18"
    assert summary["amount_paid"] == 0.0


def test_parse_union_credit_card_summary_without_optional_fields():
    text = """
    信用額度
    50,000 元
    可用額度
    50,000 元
    """

    summary = parse_union_credit_card_summary_text(text)

    assert summary is not None
    assert summary["credit_limit"] == 50000.0
    assert summary["available_credit"] == 50000.0
    assert "total_amount_due" not in summary
    assert "min_payment" not in summary
    assert "payment_due_date" not in summary
    assert "amount_paid" not in summary


def test_parse_union_credit_card_summary_min_payment_label_variants():
    text = """
    信用額度
    100,000 元
    可用餘額
    80,000 元
    本期最低應繳
    1,500 元
    """

    summary = parse_union_credit_card_summary_text(text)

    assert summary is not None
    assert summary["min_payment"] == 1500.0
