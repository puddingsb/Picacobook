from pydantic import BaseModel


class Transaction(BaseModel):
    date: str
    description: str
    amount: float
    balance: float
    currency: str = "TWD"
    raw_text: str
    account_key: str = ""


class CreditCardBill(BaseModel):
    transaction_date: str
    posting_date: str
    description: str
    amount: float
    currency: str = "TWD"
    card_last_four: str
    raw_text: str
    account_key: str = ""


class CreditCardSummary(BaseModel):
    credit_limit: float
    available_credit: float
    total_amount_due: float | None = None
    min_payment: float | None = None
    payment_due_date: str | None = None
    statement_date: str | None = None
    amount_paid: float | None = None
    unbilled_amount: float | None = None
    currency: str = "TWD"
    raw_text: str = ""


class Loan(BaseModel):
    description: str
    amount: float  # outstanding balance, negative value
    interest_rate: float
    maturity_date: str
    currency: str = "TWD"
    raw_text: str
    account_key: str = ""


class ScrapeResult(BaseModel):
    bank: str
    scraped_at: str
    transactions: list[Transaction]
    credit_card_bills: list[CreditCardBill]
    credit_card_summary: CreditCardSummary | None = None
    loans: list[Loan]
    errors: list[str]
    deposit_account_no: str = ""
    loan_account_no: str = ""
    credit_card_no: str = ""
    deposit_balance: float | None = None
