---
name: adding-bank-adapter
description: Use when adding a new bank to the picabobook scraper - covers login flow, page discovery, data parsing, and Flutter integration. Triggers - "新增銀行", "add bank", "bank adapter", "bank scraper"
---

# Adding a Bank Adapter

Add a new bank to the picabobook scraper system. Follow these phases strictly in order — never skip page discovery (Phase 2) to write parsers blindly.

## Safety Rules (NON-NEGOTIABLE)

Banks lock accounts after 3-5 failed password attempts. Recovery requires phone calls or ATM visits.

1. **NEVER submit login without verifying fields are filled** — use JS to read field values before clicking submit
2. **NEVER re-download CAPTCHA images via HTTP** — this invalidates the server-side CAPTCHA. Use screenshot only.
3. **Stop on password error immediately** — do NOT retry. Report the error and let the user verify credentials.
4. **Treat "系統忙碌" as retryable** — it's server throttling, not a credential error

```python
# MANDATORY safety check before every login submit
filled = await frame.evaluate("""() => {
    return {
        id: document.getElementById('idField')?.value?.length || 0,
        user: document.getElementById('userField')?.value?.length || 0,
        pass: document.getElementById('passField')?.value?.length || 0,
    };
}""")
if filled["user"] == 0 or filled["pass"] == 0:
    raise RuntimeError("SAFETY STOP: fields not filled. NOT submitting.")
```

## Phase 1: Login Flow

### 1.1 Discover page structure

Navigate to the bank's login URL and dump the page:

```python
await page.goto(login_url, wait_until="networkidle")
await _dump(page, "login_page")  # saves screenshot + HTML for all frames
```

Check the dump for:
- **Frameset/iframe** — banks often use `<frameset>` or `<iframe>`. The login form is usually NOT in the main document. Check all frame HTML files.
- **Input field IDs/names** — look for `type="text"`, `type="password"` inputs
- **Hidden fields** — forms often have a visible "mask" field and a hidden submit field (e.g. `custidMask` vs `custid`)
- **CAPTCHA image** — find the `<img>` element, note its `src` pattern
- **Submit button** — find the actual clickable element (may be `<a href="javascript:...">`, not `<button>`)
- **Readonly fields** — password fields often have `readonly` attribute removed on focus

### 1.2 Handle frameset pages

```python
def _get_main_frame(page: Page) -> Frame:
    for frame in page.frames:
        if frame.name == "main" or "main_content" in frame.url:
            return frame
    if len(page.frames) > 1:
        return page.frames[-1]
    return page.main_frame
```

All locators must use the frame, not the page:
```python
frame = _get_main_frame(page)
await frame.locator("#fieldId").fill(value)
```

### 1.3 Fill fields via JavaScript

Use JS for speed (avoid CAPTCHA expiration) and to handle readonly fields:

```python
await frame.evaluate("""(args) => {
    const [idNo, user, pass] = args;
    document.getElementById('idField').value = idNo.toUpperCase();
    document.getElementById('hiddenIdField').value = idNo.toUpperCase();  // hidden submit field!
    const userEl = document.getElementById('userField');
    userEl.removeAttribute('readonly');
    userEl.value = user;
    const passEl = document.getElementById('passField');
    passEl.removeAttribute('readonly');
    passEl.value = pass;
}""", [id_number, username, password])
```

**Key pitfalls:**
- Always set BOTH visible mask AND hidden submit fields
- Remove `readonly` before setting value
- Call `.toUpperCase()` on ID numbers (banks expect uppercase)

### 1.4 CAPTCHA handling

```python
# Screenshot the CAPTCHA element (do NOT re-download via HTTP!)
captcha_el = frame.locator("img[src*='captcha_pattern']")
await captcha_el.wait_for(state="visible", timeout=10000)
screenshot_bytes = await captcha_el.screenshot()

# Optional: preprocess to remove grid/noise
from PIL import Image
import numpy as np, io
img = Image.open(io.BytesIO(screenshot_bytes)).convert("L")
data = np.array(img)
data = np.where(data < 100, 0, 255).astype(np.uint8)  # threshold
processed = Image.fromarray(data)

# OCR both and pick best result
ocr = ddddocr.DdddOcr(show_ad=False)
raw_text = re.sub(r"[^0-9]", "", ocr.classification(screenshot_bytes))
proc_text = re.sub(r"[^0-9]", "", ocr.classification(processed_bytes))
# Pick whichever has the expected length (e.g. 6 digits)
```

### 1.5 Handle alert dialogs

Banks use `alert()` for error messages. Capture them:

```python
self._last_alert = None
page.on("dialog", lambda dialog: self._handle_dialog(dialog))

def _handle_dialog(self, dialog):
    self._last_alert = dialog.message
    async def _safe_accept():
        try:
            await dialog.accept()
        except Exception:
            pass
    asyncio.ensure_future(_safe_accept())
```

### 1.6 Check login success

```python
async def check_login_success(self, page):
    alert = self._last_alert
    if alert:
        self._last_alert = None
        if any(kw in alert for kw in ["密碼", "代號", "鎖定"]):
            return f"login_error: {alert}"  # FATAL — stop retrying
        if "驗證碼" in alert or "系統忙碌" in alert:
            return "captcha_error"  # retryable
        return f"login_error: {alert}"

    # Check if login form is still visible = CAPTCHA was wrong
    try:
        await frame.locator("#loginFormField").wait_for(state="visible", timeout=3000)
        return "captcha_error"
    except Exception:
        pass

    return None  # success
```

## Phase 2: Page Discovery

After login succeeds, discover the pages you need to scrape. **Never guess page structure.**

### 2.1 Use debug dumps

```python
async def fetch_transactions(self, page, *, debug=False):
    frame = await self._navigate_menu(page, "transaction_page_action")
    await _dump(page, "transactions_page")
    return []  # stub — implement after seeing dump
```

Run one sync, then analyze the HTML dumps in `scraper/output/`.

### 2.2 Use Claude in Chrome

If the user is logged in via browser, use Claude in Chrome tools:
- `read_page` — get accessibility tree of the logged-in page
- `javascript_tool` — execute JS to read table data
- `navigate` — go to specific bank URLs directly
- `find` — search for elements by natural language

This is faster than debug dumps for understanding page structure.

### 2.3 Understand navigation patterns

Banks commonly use form submission for navigation:
```python
async def _navigate_menu(self, page, action):
    frame = _get_main_frame(page)
    await frame.evaluate(f"""() => {{
        document.mform.menutype.value = '{action}';
        document.mform.action = '../tx/{action}';
        document.mform.submit();
    }}""")
    await page.wait_for_load_state("networkidle", timeout=30000)
    return _get_main_frame(page)
```

## Phase 3: Data Fetching

### 3.1 Transactions

Common pattern: select account → set date range → submit → parse table.

**Date range chunking** — many banks limit query range (e.g. max 3 months). Split into chunks:
```python
now = datetime.now()
chunks = [
    (now - timedelta(days=180), now - timedelta(days=90)),
    (now - timedelta(days=90), now),
]
for start, end in chunks:
    # Set dates, submit, parse results
```

**Parse result table via JS:**
```python
rows = await frame.evaluate("""() => {
    const table = document.querySelector('table.results');
    return Array.from(table.querySelectorAll('tr')).slice(1).map(r =>
        Array.from(r.querySelectorAll('td')).map(c => c.textContent.trim())
    );
}""")
```

**Map to Transaction model:**
```python
{
    "date": "YYYY/MM/DD",
    "description": "交易說明",
    "amount": 1000.0,       # positive=deposit, negative=withdrawal
    "balance": 50000.0,
    "currency": "TWD",
    "raw_text": "full row text for dedup key",
}
```

### 3.2 Loans

Common pattern: summary page (list) → detail page (per account).

Summary gives: account number, balance
Detail gives: interest rate, maturity date, description

```python
{
    "description": "產品名稱",
    "amount": -913493.0,     # always negative
    "interest_rate": 2.99,
    "maturity_date": "YYYY/MM/DD",
    "currency": "TWD",
    "raw_text": "full detail text",
}
```

### 3.3 Credit cards (if applicable)

See existing adapters (taishin.py, union_bank.py) for patterns. Not all banks need this.

## Phase 4: Flutter Integration

### 4.1 Register adapter

```python
# At bottom of adapter file:
from bank_scraper.registry import register
register(YourBankAdapter)
```

```python
# In adapters/__init__.py:
import bank_scraper.adapters.your_bank  # noqa: F401
```

### 4.2 Flutter config (4 files)

**`app/lib/data/app_repository.dart`:**
```dart
// _colorForBank — add bank color
case 'your_bank': return const Color(0xFF005BAC);

// _assetPathForBank — add icon path
case 'your_bank': return 'assets/banks/your_bank.png';
```

**`app/lib/pages/settings_page.dart`:**
```dart
// Dropdown menu item
DropdownMenuItem(value: 'your_bank', child: Text('銀行名稱')),

// _defaultBankName
case 'your_bank': return '銀行名稱';

// _bankIconPath
case 'your_bank': return 'assets/banks/your_bank.png';

// _supportedDataTypes
case 'your_bank': return const ['帳戶', '貸款'];
```

### 4.3 Bank icon

- Crop to just the logo (no text, no extra padding)
- Make circular: white inside circle, transparent outside
- No visible edge artifacts
- Save as `app/assets/banks/your_bank.png`

```python
from PIL import Image, ImageDraw
import numpy as np

img = Image.open('icon.png').convert('RGBA')
# ... crop to logo bounding box ...
# Apply circular mask
mask = Image.new('L', (size, size), 0)
draw = ImageDraw.Draw(mask)
draw.ellipse((cx-r, cy-r, cx+r, cy+r), fill=255)
data = np.array(img)
data[:, :, 3] = np.array(mask)
```

### 4.4 Account numbers

Adapters MUST capture real account numbers during fetch and set them on `self`:

```python
# In fetch_transactions — capture from account select dropdown
select_el = frame.locator("select")
if await select_el.count() > 0:
    options = select_el.first.locator("option")
    for i in range(await options.count()):
        value = await options.nth(i).get_attribute("value")
        if value and value.strip():
            await select_el.first.select_option(index=i)
            if not self.deposit_account_no:
                self.deposit_account_no = value.strip()
            break

# In fetch_loans — capture from loan account list
if loan_accounts:
    self.loan_account_no = loan_accounts[0]["acctno"]
```

`BaseBankAdapter` provides three fields: `deposit_account_no`, `loan_account_no`, `credit_card_no`. The scraper framework passes these to the backend via `ScrapeResult`, and the backend uses them as `external_account_key` (replacing `synthetic:` keys). The Flutter app displays them as the account subtitle.

If a real account number is not available, leave the field empty — the backend will use a synthetic key and the frontend won't show a subtitle.

## Common Pitfalls

| Problem | Cause | Fix |
|---------|-------|-----|
| Fields not filled | `readonly` attribute | Remove via JS before setting value |
| Wrong field submitted | Hidden field vs display field | Set BOTH (e.g. `custidMask` AND `custid`) |
| CAPTCHA always wrong | Re-downloading invalidates it | Use screenshot, not HTTP download |
| CAPTCHA OCR too low | Grid/noise background | Preprocess: threshold to remove grid |
| Account locked | Password field empty | Add safety check before submit |
| Login button not found | It's an `<a>` not `<button>` | Check HTML for `href="javascript:..."` |
| Page content invisible | Content in frameset/iframe | Use `_get_main_frame()` |
| Navigation doesn't work | Bank uses form submission | Use `document.mform.action = ...; mform.submit()` |
