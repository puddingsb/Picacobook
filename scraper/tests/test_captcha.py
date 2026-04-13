from bank_scraper.captcha import _decode_data_url, _normalize_ocr_text


def test_normalize_ocr_text_strips_non_digits():
    assert _normalize_ocr_text("A1 2-3B4C", digits_only=True) == "1234"


def test_normalize_ocr_text_preserves_exact_length_without_padding():
    assert (
        _normalize_ocr_text(
            " 012345 ",
            digits_only=True,
            expected_length=6,
            pad=False,
        )
        == "012345"
    )


def test_normalize_ocr_text_pads_or_truncates_when_requested():
    assert (
        _normalize_ocr_text(
            "12A3",
            digits_only=True,
            expected_length=6,
            pad=True,
        )
        == "123000"
    )


def test_decode_data_url_base64_payload():
    assert _decode_data_url("data:image/png;base64,SGVsbG8=") == b"Hello"


def test_decode_data_url_plaintext_payload():
    assert _decode_data_url("data:text/plain,Hello%20World") == b"Hello World"
