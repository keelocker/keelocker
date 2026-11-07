# Browser integration

## Decision and scope

Keep the native macOS app, protocol/native host and browser extension in this
repository with separate build and release artifacts. Chrome and Firefox share
extension sources. The extension is a read-only client of the running KeeLocker
session; only the app owns repositories, vault credentials, KDBX parsing and saves.
There is no cloud service or HTTP/WebSocket listener in the application bridge.

The initial implementation fills a login selected by the user in the extension
popup. It supports the main document, one visible password field and an optional
username field. It never submits a form. Password creation/update, passkeys,
TOTP, cross-origin frames, automatic filling on navigation, and independent vault
unlock inside the browser are outside this implementation.

## Components and source ownership

```text
Website fields
    ↕ isolated content script: inspect / fill
browser-extension/src/background.js ← popup / connection page
    ↕ Native Messaging, bounded length-prefixed JSON
packages/browser-bridge/Sources/KeeLockerBrowserHost
    ↕ private same-user Unix-domain socket
KeeLocker/Browser/BrowserIntegration → chosen VaultStore
    ↕ existing VaultRepository → Rust adapter → CoreVault → KDBX
```

| Location | Owns |
| --- | --- |
| `browser-extension/src` | Popup, persistent connection page, trusted extension message routing, tab/document validation and DOM filling. |
| `browser-extension/build.mjs`, `identity.json` | Browser-specific manifests and development extension identity. The Chrome public key is public identity material, not a signing secret. |
| `packages/browser-bridge` | Dependency-free Swift package: Codable messages, origin normalization, bounded framing and native host. The app links the library statically; the CLI executable is bundled in `Contents/Helpers`. |
| `KeeLocker/Browser` | Socket listener, native host registration, pairing approval, connection revocation and one-time entry selections. |
| `VaultStore.browserCredential` | Complete current entry read through the existing repository, with eligibility checks before and after suspension. |
| `scripts/build-browser-host.sh`, `scripts/release.sh` | Per-architecture helper build, bundle inclusion, independent Mach-O checks and inside-out signing. |

Do not import SwiftUI, AppKit, UniFFI or the KDBX core into the shared protocol or
native host. DOM code never sees a master password or vault key. Application-side
Rust calls remain confined to the existing repository adapter.

## Session and authorization contract

Integration starts disabled on each app launch. Enabling it in Settings starts
the listener and registers the bundled host for Chrome, Chromium and Firefox. Registration
writes only host manifests under the current user's browser support directories.
The bundled host path is absolute; enable again after moving the application.
Disabling stops the listener and revokes connections; the non-secret registration
files remain so a later connection reports that the app is unavailable.

Each browser has its own native-host directory under `Library/Application Support`:
`Google/Chrome/NativeMessagingHosts`, `Chromium/NativeMessagingHosts` and
`Mozilla/NativeMessagingHosts`. Chrome and Chromium use identical allowlisted
extension origins and the same extension build, but neither browser reads the
other's host registration. Other Chromium-based products need their own explicit
registration; shared extension APIs alone do not establish native-host support.

Each browser installation/profile generates a random 256-bit token in extension
local storage. The native connection dialog displays its eight-character prefix,
the browser family and a vault selector. The user compares the prefix against the
extension's connection page. A rejected, disabled or obsolete confirmation grants
no access. The app retains only a hash of the token and a weak reference to the
chosen store in memory, with at most 16 approved connections.

Every window retains its existing `VaultStore`. Pairing binds to the selected
store and its `browserVaultIdentity`; opening another vault or adopting a new
Save As path changes that identity and requires pairing again. Lock retains the
pairing for that store but makes requests return `locked`; it invalidates every
outstanding entry selection through the normal session generation. Quit loses all
pairings. Revocation and disabling also invalidate requests awaiting entry reads.

Requests return `busy` while a store is saving/loading, dirty, editing a draft,
reporting an operation failure, or inspecting entry history/attachments or backups.
The extension cannot bypass native password/Touch ID unlock or mutate entries.

## Protocol version 1

The executable host uses stdin/stdout exclusively for native messages. No request,
token, website, username, password or exception is logged. Each message has a
native-endian UInt32 length followed by UTF-8 JSON. Both directions and the local
socket are capped at 65,536 bytes before allocating a body. Truncated/invalid
frames terminate the connection. The host handles one request per process;
`runtime.connectNative` keeps the extension background alive until its response.

Requests contain `version`, UUID `id`, `command`, a lowercase 64-hex-character
`token`, and command-specific `origin`/UUID `selection`. The host sets `browser`
from its caller arguments. Browser identity allowlists in the registered manifests
restrict which extensions may launch it; the app still requires the pairing token.

| Command | Result on success |
| --- | --- |
| `pair` | Native confirmation and binding to the chosen vault; no credentials. |
| `status` | Availability of the approved session, without vault paths/names. |
| `find` | Up to 50 matching titles/usernames and opaque, one-use selection UUIDs. Display strings are byte-bounded. No passwords, notes, attachments or arbitrary custom fields. |
| `credential` | Username/password for one valid selected entry and origin. The popup receives only the fill outcome. |
| `disconnect` | Revoke that connection. |

Responses echo the request `id` and protocol version, with a typed `result`:
`ok`, `unpaired`, `denied`, `locked`, `noVault`, `busy`, `stale`,
`unsupportedOrigin`, `unavailable` or `invalidRequest`. Unknown versions and
commands fail closed; independent updates must not silently reinterpret messages.
Future incompatible changes require a protocol-version increment and compatible
client handling.

Selections expire after 30 seconds and bind the connection, store generation,
snapshot revision, entry and exact origin. A new search replaces that connection's
selections. Credential requests consume their selection before reading details;
reads recheck all guards and obtain the complete entry rather than a redacted list
row. Oversized credentials fail as a whole; password text is never truncated.

## Website and document eligibility

Match the exact normalized scheme, hostname and effective port from the stored
Website. Paths/queries/fragments do not affect matching, and credentials in URLs
are rejected. Parent domains, sibling domains, lookalike suffixes and alternate
ports do not inherit access. HTTPS is required, except HTTP on `localhost`,
`127.0.0.1` and `[::1]` for local forms. Protected website values omitted by list
projections are not fetched in bulk to expand matching.

The background derives the origin from the browser tab API, never page-supplied
messages. Only this extension's popup and connection page may invoke native
commands. With `activeTab` and `scripting`, a content script is injected in frame 0
after the user opens the extension. It assigns an isolated-world document nonce.
Before and after requesting a credential, the background checks the active tab
and captured URL. The content script synchronously rechecks the nonce, origin
and eligible fields at fill time, rejecting even same-origin document replacement.

Eligible fields are visible, enabled and writable. Forms with multiple password
fields, `autocomplete=new-password`, or a different form-action origin are
rejected. Values are set with the native input setter, followed by input/change
events; no submit event is generated. Once filled, the website can read its input
values. Lock/revoke cannot recall credentials already issued or clear another
site's state; there is no promise of zeroing every browser/Swift copy.

The local endpoint lives in an owner-checked 0700 directory under `/tmp`, with a
0600 socket. Both peers check the effective user identity. Only four connections
are admitted concurrently, and socket reads/writes have timeouts. A second app
process refuses an active endpoint rather than replacing it. This boundary does
not defend against arbitrary malicious code running as the same macOS user.

## Local setup and synthetic acceptance

Build KeeLocker with the normal Xcode command in `AGENTS.md`. Xcode builds and
bundles the native host; no separate helper installation is needed. Build extensions:

```sh
node browser-extension/build.mjs
```

In Chrome, open `chrome://extensions`, enable Developer mode, choose **Load
unpacked**, and select `browser-extension/dist/chrome`. In Firefox, open
`about:debugging#/runtime/this-firefox`, choose **Load Temporary Add-on**, and
select `browser-extension/dist/firefox/manifest.json`. Firefox's temporary
installation disappears when Firefox restarts.

For Chromium, use the same `dist/chrome` directory and `chrome://extensions`
screen. If upgrading from a build that registered only Google Chrome, disable
and re-enable integration in the updated KeeLocker to create the Chromium host
manifest. Native Messaging identifies both Chromium-family callers as Chrome;
the connection dialog still requires the matching code and explicit vault choice.

Run the synthetic form:

```sh
node browser-extension/dev-server.mjs
```

Open a temporary copy of a synthetic vault in the newly built KeeLocker. Add and
Save a login with Website `http://127.0.0.1:8123` and artificial username/password.
Enable integration in Settings. In each browser, connect the extension, compare
the code in the native dialog and select that vault. Visit the local form, reopen
the popup, select the login and verify the two values fill without submission.
Then verify Lock, cancelled pairing, revoke, another window/vault, a changed page,
different port and an external vault revision prevent the previous selection.
Real passwords, accounts and user vaults are unnecessary for these checks.

## Verification and distribution

```sh
node --test browser-extension/tests/background.test.mjs
swift test --package-path packages/browser-bridge --scratch-path /tmp/keelocker-browser-bridge-build
node browser-extension/tests/content.browser.mjs
```

The DOM check launches an isolated Chromium profile and a local synthetic page,
then removes the profile. Pass a Chromium executable as its first argument on
other hosts. It does not prove installed extension/native-host registration or
Firefox runtime behavior. Run `BrowserIntegrationTests` through Xcode for pairing,
session/revision and delayed-result guards, real Unix transport and synthetic
KDBX reads without file changes. Native connection-dialog layout/focus and actual
extension loading in each browser require the acceptance flow above.

The extension has no third-party JavaScript dependencies. Its runtime requirement
is declared in `browser-extension/package.json`; Swift requirements are in the
package/project manifests. CI builds both browser targets, runs routing tests and
runs protocol/store tests on macOS. DOM/manual browser coverage is reported
separately, never inferred from green unit jobs.

The DMG includes the helper and identity resource alongside the pinned Sparkle
framework. Release checks admit only Sparkle's reviewed binaries and the browser
helper, validate the helper's architectures/deployment/system dependencies,
and sign nested code before signing the application. Preserve Sparkle's existing
feed validation, entitlements and channel publication contract when changing
browser packaging; see [app updates](updates.md). Extension packages release separately.
Public distribution needs Chrome Web Store publication and Firefox signing/AMO
review; the checked-in identity is for local development. Before publishing,
maintainers must reconcile the assigned store IDs/public key with the registered
host allowlists and test a fresh installation of the specific artifacts. No store
accounts or credentials are needed for local development.

Rollback consists of disabling integration and removing the extension. No vault
schema migration or file rewrite is involved. Do not publish browser builds as
supported until their installed native-message and fill flows have been verified.
