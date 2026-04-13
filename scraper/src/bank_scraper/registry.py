from bank_scraper.base import BaseBankAdapter


_ADAPTERS: dict[str, type[BaseBankAdapter]] = {}


def register(adapter_cls: type[BaseBankAdapter]) -> type[BaseBankAdapter]:
    """Register an adapter class by its name."""
    _ADAPTERS[adapter_cls.name] = adapter_cls
    return adapter_cls


def get_adapter(name: str) -> BaseBankAdapter:
    """Look up and instantiate an adapter by name."""
    cls = _ADAPTERS.get(name)
    if cls is None:
        available = ", ".join(sorted(_ADAPTERS.keys()))
        raise ValueError(f"Unknown bank '{name}'. Available: {available}")
    return cls()


def list_banks() -> list[str]:
    """Return list of registered bank names."""
    return sorted(_ADAPTERS.keys())
