# KeeLocker browser extension

Chrome, Chromium and Firefox share the code in `src`. The extension fills a selected login
from KeeLocker on this Mac. KeeLocker must be running, browser integration enabled,
and the connected vault unlocked. No server account or package install is required.

From the repository root:

```sh
node browser-extension/build.mjs
node --test browser-extension/tests/background.test.mjs
```

Load `dist/chrome` as an unpacked extension in Chrome, or `dist/firefox/manifest.json`
as a temporary add-on in Firefox. Chromium also uses `dist/chrome`, with its own
native-host registration. Enable **Browser integration** in KeeLocker
Settings, then choose **Connect to KeeLocker** in the extension. Compare the code
on the connection page with the native dialog and choose the vault to expose.

The connection page stays open while KeeLocker takes focus. Return to the site's
sign-in tab and click the extension to choose a login. Filling does not submit the
form. Connections and the integration listener reset on app Quit; reconnect after
restarting. Installed browser host manifests contain the app path, not vault data.

See the [architecture, setup and verification contract](../docs/browser-integration.md)
for supported forms, local synthetic checks and publishing requirements.
