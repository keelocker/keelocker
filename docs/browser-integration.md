# Browser integration

## Decision and scope

Keep the native macOS app, protocol/native host and browser extension in this
repository with separate build and release artifacts. The MVP targets
[Google Chrome and Chromium on macOS](../README.md#browser-extension). Firefox
remains a development target and shares the same sources. The extension is a
read-only client of the running KeeLocker session. Only the app owns repositories,
vault credentials, KDBX parsing and saves.
There is no cloud service or HTTP/WebSocket listener in the application bridge.

The popup lists saved logins for the current site even when no form is visible.
Selecting a row opens a read-only entry card. Fill is a separate action for the
main document with one visible password field and an optional username field, or
an explicit username-only step. The extension never submits a form. Password
creation/update, passkeys, filling TOTP, cross-origin frames, automatic filling
on navigation, and independent vault unlock inside the browser remain out of scope.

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
| `browser-extension/src` | Autofill popup, dedicated compact connection window, trusted extension message routing, tab/document validation and DOM filling. |
| `browser-extension/build.mjs`, `identity.json` | Browser-specific manifests and unpacked extension identity. The Chrome public key is public identity material, not a signing secret. |
| `browser-extension/src/icons` | PNG exports of [the shared KeeLocker app icon](../assets/branding/keelocker-app-icon.png) with the fingerprint enlarged for the toolbar, extensions manager and popup. |
| `packages/browser-bridge` | Dependency-free Swift package: Codable messages, origin normalization, bounded framing and native host. The app links the library statically; the CLI executable is bundled in `Contents/Helpers`. |
| `KeeLocker/Browser` | Socket listener, native host registration, pairing approval, connection revocation and one-time entry selections. |
| `VaultStore.browserEntry` | Complete current entry read through the existing repository, with eligibility checks before and after suspension. |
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
other's host registration. Other Chromium-based browsers may reuse one of these
registrations or require their own. Verify native pairing and filling separately
before claiming support for another browser.

Each browser installation/profile generates a random 256-bit token in extension
local storage. The native connection dialog displays its eight-character prefix,
the browser family and a vault selector. The user compares the prefix against the
extension's connection page. A rejected, disabled or obsolete confirmation grants
no access. The app retains only a hash of the token and a weak reference to the
chosen store in memory, with at most 16 approved connections. Only unlocked
vaults are offered for new pairings. While another modal dialog is open,
new pairing requests return `busy`. The selected session must remain current
throughout approval, which expires after 60 seconds. Paths in the native
picker disambiguate vaults with the same name and stay out of the protocol.

The popup's Connect button opens a 480 by 600 browser popup window, reusing it
while it remains open. The website stays in its existing tab. The dedicated
`connect.html`/`connect.js` surface starts the pairing request once, displays the
code throughout native approval, and offers Done after success or an explicit
retry after cancellation/failure. It never searches for entries or fills a form.
This window persists when focus moves to the native app; the toolbar popup would
close at that point. Closing the window does not replace native approval or
revoke an already approved connection.

Every window retains its existing `VaultStore`. Pairing binds to the selected
store and its `browserVaultIdentity`; opening another vault or adopting a new
Save As path changes that identity and requires pairing again. Lock retains the
pairing for that store but makes requests return `locked`; it invalidates every
outstanding entry selection through the normal session generation. Quit loses all
pairings. Revocation and disabling also invalidate requests awaiting entry reads.

Automatic locking follows the same pairing rules. The app checks the macOS idle
deadline before processing a request, after the approval dialog and after an
asynchronous entry read. Browser polling never extends the deadline. An admitted
save can finish behind the locked UI. No new browser reads are authorized while
it finishes. After unlocking, a resumed draft or dirty edit still returns `busy`.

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
`token`, and command-specific `origin`, UUID `selection` and `field` ID. The host sets `browser`
from its caller arguments. Browser identity allowlists in the registered manifests
restrict which extensions may launch it; the app still requires the pairing token.

| Command | Result on success |
| --- | --- |
| `pair` | Native confirmation and binding to the chosen vault; no credentials. |
| `status` | Availability of the approved session, without vault paths/names. An open card also supplies its current selection and origin to verify the grant without consuming or extending it. |
| `find` | Up to 50 matching titles/usernames and opaque, one-use selection UUIDs. Display strings are byte-bounded. No passwords, notes, attachments or arbitrary custom fields. |
| `credential` | Username/password for one valid selected entry and origin. The popup receives only the fill outcome. |
| `username` | Complete username for one valid selected entry and origin, in a `username` response field. No password or credential object is returned. Uses the same consuming grant and guarded detail read as `credential`. |
| `details` | One entry's title and fields, with protected values omitted. Returns a rotated selection. |
| `field` | One explicitly requested field value and a rotated selection. A generated verification code also carries its expiration in Unix seconds. |
| `copyField` | Copy one field through the app's `ClipboardOwner` and return only the outcome and rotated selection. The extension never receives the copied value. |
| `disconnect` | Revoke that connection. |

Responses echo the request `id` and protocol version, with a typed `result`:
`ok`, `unpaired`, `denied`, `locked`, `noVault`, `busy`, `stale`,
`unsupportedOrigin`, `unavailable`, `invalidRequest` or `tooLarge`. Unknown versions and
commands fail closed; independent updates must not silently reinterpret messages.
Future incompatible changes require a protocol-version increment and compatible
client handling.

Selections expire after 30 seconds and bind the connection, store generation,
snapshot revision, entry and exact origin. A new search replaces that connection's
selections, including reads still in flight. Entry requests consume their selection before reading details;
reads recheck all guards and obtain the complete entry rather than a redacted list
row. A successful card action rotates the selection without extending its
expiry; Fill consumes it. Oversized values fail as a whole without truncation.
The additive `username`, `details`, `field` and `copyField` commands require the
updated app and native host. Display usernames from `find` may be truncated or
redacted and must never be used as fill values.
`find` advertises `canViewDetails`; when absent, the extension continues to
offer eligible filling but asks the user to update the app before opening a card.

The card can show the login, website, notes, tags, group, dates, custom fields,
the current verification code, attachment names/sizes and history count.
The bridge excludes the KeePassXC `otp` configuration, common OTP secret fields
and custom values starting with `otpauth://`. Arbitrary free text can still
contain secrets. Attachment bytes and historical passwords are not exported.
Protected titles and usernames are omitted from match metadata. Password,
verification code and protected standard and custom fields are requested
individually on Show. Revealed values are removed on Hide, code expiry, leaving
the view, loss of focus, selection expiry or a failed connection status check.
Copy follows KeeLocker's clipboard preference, including cleanup on automatic
lock when KeeLocker still owns the value. No card data is sent
to a web page or written to browser storage.

## Website and document eligibility

Match the exact normalized scheme, hostname and effective port from the stored
Website. Paths/queries/fragments do not affect matching, and credentials in URLs
are rejected. Parent domains, sibling domains, lookalike suffixes and alternate
ports do not inherit access. HTTPS is required, except HTTP on `localhost`,
`127.0.0.1` and `[::1]` for local forms. Entries with a protected Website
are excluded from matching and from subsequent browser reads.

The background derives the origin from the browser tab API, never page-supplied
messages. Listing and cards use the current tab and exact origin even if form
inspection fails. Only this extension's toolbar popup can request entry data;
the connection window can pair or check status. With `activeTab` and `scripting`, a content script is injected in frame 0
after the user opens the extension. It assigns an isolated-world document nonce.
Before and after requesting a credential, the background checks the active tab
and captured URL. The content script synchronously rechecks the nonce, origin
and eligible fields at fill time, rejecting even same-origin document replacement.
Selections also bind the inspected step (`username` or `password`); a changed
step requires a new selection even within the same document.

Eligible fields are visible, enabled and writable. Hidden, inert or accessibility-hidden
inputs are excluded. Google's technical `hiddenPassword` input on the exact Accounts
origin is excluded even if it still has a layout box. Forms with multiple password
fields, `autocomplete=new-password`, or a different form-action origin are
rejected. Check submit controls with `formaction` as well as the form action.
Only consider inputs sharing the same form owner and never treat an explicit
one-time-code input as the username. On a combined form, one selection fills
both fields. Update and notify
one field at a time so a site that renders in response to the username event
cannot reset a password written too early. Before filling the password, inspect
the live form again and recheck its captured URL, origin, document and step.
Use the native input setter and dispatch input/change events only for changed
values. Confirm that the intended values survive the immediate page update
before reporting success. Never click or submit the form. Once filled, the
website can read its input values. Lock/revoke cannot recall credentials already issued or clear another
site's state; there is no promise of zeroing every browser/Swift copy.

When no password field is visible, a username step is eligible only if exactly
one visible writable text/email/tel input has the `username` autocomplete token
(including `username webauthn`). Generic email/search fields
are insufficient. The username form must have a same-origin action and no
`new-password` inputs. A hidden password field, such as Google's initial sign-in
screen, is never written. Only the full username crosses the native bridge on
this step. The user clicks Next on the website and explicitly opens the popup
again to select a login for the password step; no automatic navigation or
cross-step credential cache is used.
An empty required value is reported before writing to the page. A password-only
entry does not clear a username already typed on the site.

Page inspection failures are separate from vault/transport failures. The popup
distinguishes denied script access, missing/obsolete content-script replies, no
supported sign-in field, multiple password fields, new-password forms and
cross-origin form destinations. A page with no form keeps the matching records
available for viewing and copying, with Fill absent. If a form disappears before
filling, refresh the list with the new eligibility. An expired browser
selection, an obsolete vault selection and a changed page have separate outcomes.
Browser error text and field values are never
returned as diagnostics. Unrecognized inspection reasons fail closed. After
updating an unpacked extension, reload both the extension and its target website
to replace content scripts already injected into existing documents.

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
the popup, open the card, click Fill login and verify both values fill without submission.
Then verify Lock, cancelled pairing, revoke, another window/vault, a changed page,
different port and an external vault revision prevent the previous selection.
For a two-step form, verify the first selection fills only the username, leaves
hidden password inputs unchanged and does not submit; after Next, select again
to fill the visible password. For Google, the stored Website must match
`https://accounts.google.com`, rather than `https://google.com`.
Real passwords, accounts and user vaults are unnecessary for these checks.

## Verification and distribution

```sh
node --test browser-extension/tests/background.test.mjs browser-extension/tests/connect.test.mjs
swift test --package-path packages/browser-bridge --scratch-path /tmp/keelocker-browser-bridge-build
node browser-extension/tests/content.browser.mjs
node browser-extension/tests/runtime.browser.mjs
node browser-extension/tests/connection.browser.mjs
```

The DOM check launches an isolated Chromium profile and a local synthetic page,
then removes the profile. Pass a Chromium executable as its first argument on
other hosts. It does not prove installed extension/native-host registration or
Firefox runtime behavior. The runtime check loads a test extension into its own
Chromium profile and exercises selection and filling through real script injection
and content messages, with permission limited to its local synthetic page. Native
responses are synthetic; it does not test the toolbar's `activeTab` grant or native
pairing. Run `BrowserIntegrationTests` through Xcode for pairing,
session/revision and delayed-result guards, real Unix transport and synthetic
KDBX reads without file changes. Native connection-dialog layout/focus and actual
extension loading in each browser require the acceptance flow above.
The connection UI check opens a real compact window in an isolated Chromium,
uses synthetic native responses, and exercises code comparison, cancellation,
retry, success and an unavailable app. It captures light/dark appearances and
checks a narrow viewport without accessing user vaults or native approval.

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
browser packaging; see [app updates](updates.md).

The [release workflow](release.md#github-release-assets) builds the Chromium
ZIP in a clean directory with `browser-extension/package-chrome.py`. It places
`manifest.json` at the archive root and retains the checked-in public key so
an unpacked install has the ID registered by the app. Users install and update
the ZIP manually. Before future store distribution, reconcile assigned store
IDs and keys with the host allowlists and verify a fresh installation. Firefox
distribution also requires signing and AMO review.

Rollback consists of disabling integration and removing the extension. No vault
schema migration or file rewrite is involved. Do not publish browser builds as
supported until their installed native-message and fill flows have been verified.
