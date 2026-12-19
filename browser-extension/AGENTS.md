# KeeLocker browser extension

> View and fill explicitly selected logins from the connected KeeLocker session.

## Scope and compatibility

- Follow the [browser contract](../docs/browser-integration.md) for changes to the extension, native host, app integration or packaging.
- Ship one Chromium ZIP for Chrome and Chromium in the MVP. Share `src` across Chrome, Chromium and Firefox. Generate manifests with `build.mjs`. Preserve Firefox compatibility, check new browser APIs on both engines and isolate differences behind adapters.
- Keep the Swift protocol and native host in `packages/browser-bridge` and app authorization and registration in `KeeLocker/Browser`. Register Chrome, Chromium and Firefox in their own native-host directories.

## Access and filling

- Require confirmed session-only pairing to an unlocked vault. Read through the chosen `VaultStore` with one-use selections bound to its session, revision and exact origin. Keep vault keys out of the native host.
- Preserve standard field protection flags on both Rust projections. Skip protected websites, mask protected metadata and copy through native clipboard ownership.
- Treat browser-provided tab/document identity as authoritative. Page messages must not reach native commands.
- List matching metadata independently of form detection. Return protected values only for one explicitly revealed field; never send card data to content scripts or retain it in browser storage. Keep vault keys out of the extension.
- Preserve exact-origin and top-frame checks. Allow one visible password field or one explicit username step. Bind selections to the step and return only the complete username for a username-only request.
- Return bounded typed reasons for page eligibility and script-access failures; keep credential values and raw browser errors out of diagnostics.
- Poll open cards with their current selection and origin. Clear the card on stale authorization or focus loss, including during the initial read. Check form owners and submit overrides before filling.
- Keep pairing in the dedicated compact connection window so code comparison survives focus moving to the native approval dialog. The window never inspects or fills websites.

## Verification

Run from the repository root. Keep both browser builds in CI. Report Firefox runtime coverage separately from build and Chromium results.

```sh
node browser-extension/build.mjs
node --test browser-extension/tests/background.test.mjs browser-extension/tests/connect.test.mjs
swift test --package-path packages/browser-bridge --scratch-path /tmp/keelocker-browser-bridge-build
```

- For native integration, run [BrowserIntegrationTests](../KeeLockerTests/BrowserIntegrationTests.swift) through Xcode.
- For packaging changes, run `python3 scripts/test-release-publication.py` and follow the [release checks](../docs/release.md#github-release-assets).
- For DOM changes also run `node browser-extension/tests/content.browser.mjs` with an isolated Chromium executable; report native browser coverage separately from mocked API tests.
- For scripting or message-routing changes also run `node browser-extension/tests/runtime.browser.mjs`; it uses a temporary extension/profile and only a local synthetic page.
- For connection UI changes run `node browser-extension/tests/connection.browser.mjs`; native approval is synthetic and screenshots cover light/dark themes.
