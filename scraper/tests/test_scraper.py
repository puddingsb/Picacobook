import pytest

from bank_scraper.base import BaseBankAdapter
from bank_scraper.scraper import _parse_headless_env, resolve_headless


class DummyAdapter(BaseBankAdapter):
    name = "dummy"
    login_url = "https://example.com"
    headless = False

    async def login(self, page, id_number: str, username: str, password: str) -> None:
        raise NotImplementedError

    async def check_login_success(self, page) -> str | None:
        raise NotImplementedError

    async def fetch_transactions(self, page, *, debug: bool = False) -> list[dict]:
        raise NotImplementedError

    async def fetch_credit_card_bills(
        self, page, *, debug: bool = False
    ) -> list[dict]:
        raise NotImplementedError


@pytest.mark.parametrize(
    ("value", "expected"),
    [
        ("1", True),
        ("true", True),
        ("YES", True),
        ("on", True),
        ("0", False),
        ("false", False),
        ("No", False),
        ("off", False),
    ],
)
def test_parse_headless_env(value: str, expected: bool):
    assert _parse_headless_env(value) is expected


def test_parse_headless_env_rejects_invalid_value():
    with pytest.raises(ValueError):
        _parse_headless_env("maybe")


def test_resolve_headless_uses_adapter_default_when_unset(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.delenv("BANK_SCRAPER_HEADLESS", raising=False)
    assert resolve_headless(DummyAdapter()) is False


def test_resolve_headless_prefers_explicit_override(
    monkeypatch: pytest.MonkeyPatch,
):
    monkeypatch.setenv("BANK_SCRAPER_HEADLESS", "false")
    assert resolve_headless(DummyAdapter(), override=True) is True


def test_resolve_headless_uses_env_override(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("BANK_SCRAPER_HEADLESS", "true")
    assert resolve_headless(DummyAdapter()) is True
