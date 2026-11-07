# KeeLocker browser extension

> Fill explicitly selected logins from the connected KeeLocker session.

- Keep the common runtime under `src`; generate Chrome/Firefox manifests with `build.mjs`.
- Treat browser-provided tab/document identity as authoritative. Page messages must not reach native commands.
- Keep credentials in the fill path only; popup responses and browser storage must not contain passwords, vault keys or entry inventories.
- Preserve the exact-origin, top-frame and single-visible-password-field checks. Follow [the browser contract](../docs/browser-integration.md) before changing eligibility or permissions.
- Run from the repository root: `node browser-extension/build.mjs` and `node --test browser-extension/tests/background.test.mjs`.
- For DOM changes also run `node browser-extension/tests/content.browser.mjs` with an isolated Chromium executable; report native browser coverage separately from mocked API tests.
