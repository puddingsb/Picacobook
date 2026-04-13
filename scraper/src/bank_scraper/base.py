from abc import ABC, abstractmethod

from playwright.async_api import Page


class BaseBankAdapter(ABC):
    name: str
    login_url: str
    headless: bool = True  # Override to False if bank detects headless browsers

    # Adapters can set these during fetch to provide real account numbers
    deposit_account_no: str = ""
    loan_account_no: str = ""
    credit_card_no: str = ""
    deposit_balance: float | None = None

    @abstractmethod
    async def login(
        self, page: Page, id_number: str, username: str, password: str
    ) -> None:
        """Fill login form and submit (including CAPTCHA)."""

    @abstractmethod
    async def check_login_success(self, page: Page) -> str | None:
        """Return None=success, 'captcha_error'=retry, other=fatal."""

    @abstractmethod
    async def fetch_transactions(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch bank transactions. Return list of dicts with keys:
        date, description, amount, balance, raw_text
        """

    @abstractmethod
    async def fetch_credit_card_bills(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch credit card bills. Return list of dicts with keys:
        transaction_date, posting_date, description, amount, card_last_four, raw_text
        """

    async def fetch_credit_card_summary(
        self, page: Page, *, debug: bool = False
    ) -> dict | None:
        """Fetch credit card summary. Return dict with keys:
        credit_limit, available_credit, raw_text
        Default: return None if the bank or account has no credit card summary.
        """
        return None

    async def fetch_loans(
        self, page: Page, *, debug: bool = False
    ) -> list[dict]:
        """Fetch loan info. Return list of dicts with keys:
        description, amount (negative), interest_rate, maturity_date, raw_text
        Default: return empty list (not all banks have loans).
        """
        return []
