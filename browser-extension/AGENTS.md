# KeeLocker browser extension

> View and fill explicitly selected logins from the connected KeeLocker session.

- Keep the common runtime under `src`; generate Chrome/Firefox manifests with `build.mjs`.
- Treat browser-provided tab/document identity as authoritative. Page messages must not reach native commands.
- List matching metadata independently of form detection. Return protected values only for one explicitly revealed field; never send card data to content scripts or retain it in browser storage. Keep vault keys out of the extension.
- Preserve exact-origin and top-frame checks. Allow one visible password field or one explicit username step; bind selections to that step and request only the username for it. Follow [the browser contract](../docs/browser-integration.md) before changing eligibility or permissions.
- Return bounded typed reasons for page eligibility and script-access failures; keep credential values and raw browser errors out of diagnostics.
- Poll open cards with their current selection and origin. Clear the card on stale authorization or focus loss, including during the initial read. Check form owners and submit overrides before filling.
- Keep pairing in the dedicated compact connection window so code comparison survives focus moving to the native approval dialog. The window never inspects or fills websites.
- Run from the repository root: `node browser-extension/build.mjs` and `node --test browser-extension/tests/background.test.mjs browser-extension/tests/connect.test.mjs`.
- For DOM changes also run `node browser-extension/tests/content.browser.mjs` with an isolated Chromium executable; report native browser coverage separately from mocked API tests.
- For scripting or message-routing changes also run `node browser-extension/tests/runtime.browser.mjs`; it uses a temporary extension/profile and only a local synthetic page.
- For connection UI changes run `node browser-extension/tests/connection.browser.mjs`; native approval is synthetic and screenshots cover light/dark themes.
