# Import adapters to trigger registration
import bank_scraper.adapters  # noqa: F401

from bank_scraper.scraper import scrape

__all__ = ["scrape"]
