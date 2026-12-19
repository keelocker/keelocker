# KeeLocker browser extension

The MVP targets Google Chrome and Chromium on macOS. Follow the
[installation instructions](../README.md#browser-extension) for the release ZIP.

## Development

Chrome, Chromium and Firefox share the code in `src`. The extension fills a selected login
from KeeLocker on this Mac. KeeLocker must be running, browser integration enabled,
and the connected vault unlocked. No server account or package install is required.

From the repository root:

```sh
node browser-extension/build.mjs
node --test browser-extension/tests/background.test.mjs browser-extension/tests/connect.test.mjs
```

Load `dist/chrome` as an unpacked extension in Chrome, or `dist/firefox/manifest.json`
as a temporary add-on in Firefox. Chromium also uses `dist/chrome`, with its own
native-host registration. Enable **Browser integration** in KeeLocker
Settings, unlock a vault and choose **Connect to KeeLocker** in the extension.
Compare the code in the compact window with the native dialog and choose the vault.

The connection window stays open while KeeLocker takes focus. Return to the site
and click the extension. Select a row to inspect or copy fields even without a
sign-in form. **Fill** fills an eligible form without submitting it. To disconnect,
open the connection status menu. Connections and the integration listener reset on app Quit; reconnect after
restarting. Installed browser host manifests contain the app path, not vault data.

See the [architecture, setup and verification contract](../docs/browser-integration.md)
for supported forms, local synthetic checks and publishing requirements.
