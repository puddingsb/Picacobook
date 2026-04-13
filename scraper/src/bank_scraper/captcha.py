import base64
import re
from urllib.parse import unquote_to_bytes, urljoin

import ddddocr
from playwright.async_api import Page, Frame

_ocr: ddddocr.DdddOcr | None = None


def _get_ocr() -> ddddocr.DdddOcr:
    global _ocr
    if _ocr is None:
        _ocr = ddddocr.DdddOcr(show_ad=False)
    return _ocr


def _normalize_ocr_text(
    text: str,
    *,
    digits_only: bool = False,
    expected_length: int | None = None,
    pad: bool = True,
) -> str:
    normalized = text.strip()

    if digits_only:
        normalized = re.sub(r"[^0-9]", "", normalized)

    if expected_length and len(normalized) != expected_length and pad:
        normalized = normalized[:expected_length].ljust(expected_length, "0")

    return normalized


def _decode_data_url(data_url: str) -> bytes | None:
    if not data_url.startswith("data:") or "," not in data_url:
        return None

    metadata, payload = data_url.split(",", 1)
    try:
        if ";base64" in metadata:
            return base64.b64decode(payload)
        return unquote_to_bytes(payload)
    except Exception:
        return None


async def _get_captcha_image_bytes(
    page_or_frame: Page | Frame,
    selector: str,
) -> bytes | None:
    captcha_img = page_or_frame.locator(selector)
    info = await captcha_img.evaluate(
        """(node) => {
            if (!(node instanceof HTMLImageElement)) {
                return null;
            }
            return {
                src: node.currentSrc || node.src || node.getAttribute('src') || '',
            };
        }"""
    )
    if not info or not info.get("src"):
        return None

    src = str(info["src"]).strip()
    if not src:
        return None

    if src.startswith("data:"):
        return _decode_data_url(src)

    if src.startswith(("blob:", "javascript:")):
        return None

    if not src.startswith(("http://", "https://")):
        src = urljoin(page_or_frame.url, src)

    page = page_or_frame if isinstance(page_or_frame, Page) else page_or_frame.page
    try:
        response = await page.context.request.get(src, fail_on_status_code=False)
    except Exception:
        return None
    if not response.ok:
        return None

    return await response.body()


async def solve_captcha(
    page_or_frame: Page | Frame,
    selector: str,
    *,
    digits_only: bool = False,
    expected_length: int | None = None,
) -> str:
    """Locate CAPTCHA image by CSS selector, screenshot it, and OCR.

    Args:
        digits_only: If True, strip non-digit characters from result.
        expected_length: If set, pad/truncate result to this length.
    """
    captcha_img = page_or_frame.locator(selector)
    await captcha_img.wait_for(state="visible", timeout=10000)

    raw_bytes = await _get_captcha_image_bytes(page_or_frame, selector)
    screenshot_bytes = await captcha_img.screenshot()
    ocr = _get_ocr()

    candidates: list[tuple[bool, str]] = []
    for image_bytes in [raw_bytes, screenshot_bytes]:
        if not image_bytes:
            continue
        raw_result = ocr.classification(image_bytes)
        normalized = _normalize_ocr_text(
            raw_result,
            digits_only=digits_only,
            expected_length=expected_length,
            pad=False,
        )
        exact_length = expected_length is None or len(normalized) == expected_length
        candidates.append((exact_length, normalized))

    for exact_length, candidate in candidates:
        if exact_length and candidate:
            return candidate

    if candidates:
        return _normalize_ocr_text(
            candidates[0][1],
            digits_only=digits_only,
            expected_length=expected_length,
            pad=True,
        )

    return _normalize_ocr_text(
        "",
        digits_only=digits_only,
        expected_length=expected_length,
        pad=True,
    )
