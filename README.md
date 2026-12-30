# KeeLocker

KeeLocker is a native SwiftUI password manager for macOS with a Rust KDBX core.
It opens and edits existing KeePass vaults while preserving data used by other
KeePass clients.

**Early development:** the KDBX writer and compatibility checks are still being
tested. Use a copy of your vault and keep an independent backup before trying it.
There is no stable release or guarantee that every third-party vault is supported.

macOS is the current platform. There are no iOS, Android or Windows app targets.

![KeeLocker on macOS in dark appearance, showing vault groups, the login list and Figma entry details with a concealed password.](docs/images/keelocker-macos.png)

*The built-in demo vault is shown; all account details are synthetic.*

## Install

Download the `.dmg` from [GitHub Releases](https://github.com/keelocker/keelocker/releases),
open it, and drag **KeeLocker** to **Applications**. Eject the disk image and
open KeeLocker from Applications.

Check the release notes for the signing mode. For a notarized Developer ID
release, stop if macOS cannot verify the developer or reports a security problem.
Report the warning with the release tag.

Earlier betas through `0.1.0-beta.8` use ad-hoc signatures without Apple
notarization. For a trusted ad-hoc build, verify the download against
`SHA256SUMS.txt` first. If macOS cannot verify the developer, **System Settings
→ Privacy & Security → Open Anyway** creates an exception for this app. Never
override a damaged-app or malware warning. See [Apple's guidance](https://support.apple.com/en-us/102445).

The download includes Apple Silicon and Intel builds in one app and requires
macOS 14 or newer. Check the release notes for the systems actually tested.

For browser autofill, [install the Chromium extension](#browser-extension).

Use **KeeLocker → Check for Updates…** to download and install a signed update
from GitHub Releases. The native window shows release notes and download
progress, then replaces this app and relaunches when you choose to install.
Settings → Updates controls automatic checks and the Stable/Beta channel.
Beta includes stable releases; returning to Stable waits for a newer stable build.
Install the first build containing
the updater manually; no paid Apple account is required. See
[updates](docs/updates.md) for signing and first-release availability.

## Use

Open a `.kdbx` with **File → Open** (⌘O), then enter its password and optional key
file. Existing entry, group and attachment changes save automatically. A new
entry stays a draft until **Save**; **Cancel** leaves the file untouched.
**File → Save** (⌘S) retries a failed write, and **Save As** (⇧⌘S) creates a copy.

KeeLocker remembers the last selected vault's path, but never saves the master
password in preferences. An editable in-memory demo is also available.

By default, KeeLocker locks all vaults after **five minutes without input on
your Mac**, on sleep and on screen lock. Input in any app resets the timer.
Browser requests do not. A connected browser loses access until you unlock again.

In **Settings → Security**, choose an idle timeout from one minute to three
hours or **Never**. Never disables only the idle timer. Sleep and screen lock
have separate switches. Switching users always locks every vault. After
restarting KeeLocker or your Mac, unlock again with your vault credentials.

KeeLocker keeps copied values on the current Mac (not shared via Universal
Clipboard) and clears its last copied value after 30 seconds by default, on lock
and on quit, provided the clipboard hasn't changed. Security settings let
you change the delay, skip clearing on lock or disable cleanup entirely.

Unlock with the original vault credentials or session Touch ID to resume an
unfinished entry or retry a failed save. Auto-lock keeps this work in memory
without saving it to the vault. Finish or discard it before closing the window,
switching vaults or quitting. Force Quit or a crash loses pending work.
See [automatic locking](docs/architecture.md#automatic-locking) for memory limits.

On a Mac with Touch ID and Secure Enclave, a successful password unlock prepares
Touch ID automatically. Cancelling enrollment leaves the vault open. After
**Lock**, choose **Unlock with Touch ID**. Quit or restart clears the encrypted
memory cache, so the next launch needs the password and key file again.
See [Session Quick Unlock](docs/touch-id.md) for the protection model and limits.

## Supported behavior

- Read KDBX 3.1, 4.0 and 4.1; save as **4.1**, retaining cipher and KDF settings.
  The interoperability tests cover AES-256/ChaCha20, AES-KDF/Argon2d/Argon2id,
  protected values and key files.
- Edit entries, nested groups, tags and protected custom fields. Add, replace,
  delete and export attachments; inspect entry history. If the name is taken,
  choose **Keep Both…** to name the new attachment, **Replace** to overwrite
  the old one, or **Cancel** to leave the vault unchanged.
- Delete empty groups. Entry deletion honors the vault's recycle-bin setting. Enabled
  deletion moves the entry to Recycle Bin, where Restore returns it to its old
  group or the root. Delete Permanently requires a separate confirmation and
  records a tombstone. A vault with its recycle bin disabled requires an explicit
  permanent-deletion confirmation.
- Display and choose entry icons: all 69 standard KeePass icons appear as native
  SF Symbols, and custom images embedded in the vault are displayed as images.
  In Edit, click the entry icon to choose one or import an image. Selection and
  import remain drafts until Save; Cancel does not modify the vault. Imported
  images are resized to at most 128 pixels and stored as PNG inside the KDBX.
- Download website icons from the entry icon picker, with a preview in the draft
  before Save. Settings → Website icons offers automatic downloads, off by
  default. Enabling it fills default key icons in the unlocked vault and does
  the same on later opens and saved logins. Downloaded icons follow Website domain
  changes after Save, including after reopening the vault; manually chosen icons
  are kept, including a deliberately selected standard key. Changing only the
  path/query does not refresh an icon. Existing custom icons stay fixed until
  you use Download from website to associate them with the Website.
  Downloads contact the website origin and its advertised icon hosts over HTTPS,
  without stored URL credentials, paths, queries, cookies or third-party icon
  services. HTTP entry URLs are tried over HTTPS. No icon request occurs without
  the manual action or enabled preference. Network failures leave the prior icon;
  automatic saves retain normal backup and conflict handling.
- Display live TOTP from recognized `otp` otpauth URIs. Extra URLs remain custom
  fields; HOTP and unknown OTP kinds remain raw fields without TOTP display.
  Favorites use the standard tag `KeeLocker:Favorite`.
- Preserve metadata, UUIDs, timestamps, history, historical attachments, icons,
  auto-type settings and standard CustomData even when the UI cannot edit them.
  Entry mutations honor the database's history retention limits.
- Reload external changes while unlocked, including atomic saves by KeePassXC.
  Reload waits during editing or attachment/history inspection and preserves
  valid selection and group scope. Conflicts offer **Save Copy** or an explicit
  **Reload Latest**; failed reads retain local changes.
- Clear decrypted application state on Lock. File and cryptographic work runs
  outside the main thread.

Database creation, master-key changes, automatic merge, history restoration,
field-reference expansion, auto-type execution, group icon editing,
persistent Keychain unlock, cloud sync and hardware keys are not implemented.
Twofish is outside the tested interoperability matrix.

## Browser extension

The MVP targets **Google Chrome and Chromium on macOS**. Other Chromium-based
browsers may work if they can find KeeLocker's native messaging host. Install
the extension manually from GitHub Releases.

1. Open [KeeLocker releases](https://github.com/keelocker/keelocker/releases)
   and find a release with both the app and the extension. Install the `.dmg`
   and download `KeeLocker-Chromium-<version>.zip` from the same release.
2. Unzip the extension and move the folder somewhere permanent. The browser loads
   the files from that folder, so keep it in place.
3. Open `chrome://extensions/`, turn on **Developer mode**, click
   **Load unpacked** and select the folder containing `manifest.json`.
4. Open KeeLocker, unlock your vault and turn on **Settings → Enable browser integration**.
5. In your browser, open **Extensions → KeeLocker → Connect to KeeLocker**. Compare
   the two codes. Only if they match, select your vault in KeeLocker and click **Connect**.

On an HTTPS site, open the extension to see logins whose **Website** matches
the site's scheme, host and port. Select a login to view or copy fields, even
without a form. Choose **Fill** on a supported sign-in form to fill it without
submitting. Keep KeeLocker running and the vault unlocked. After quitting
KeeLocker, repeat steps 4 and 5.

**Extension updates are manual.** When you update KeeLocker, download the matching ZIP,
replace the contents of the same extension folder and click **Reload** on the
KeeLocker card at `chrome://extensions/`. Refresh any open sign-in pages.

## Safe save and limitations

Before writing, KeeLocker serializes encrypted KDBX, reopens it and compares the
complete model, including protected values, metadata, history and attachment
bytes. It writes a private temporary file beside the destination, syncs it,
creates an encrypted `.bak` of the previous source, checks for external changes
and atomically replaces the source. Vault saving writes no plaintext. Attachment
export deliberately writes the selected attachment as plaintext to a new file.
It never replaces an existing destination, even after a native Replace prompt;
choose a new filename. The current vault path, its `.bak` and KeeLocker's
recovery directories cannot be export destinations, including when files are
missing.

Before the first replacement, KeeLocker also preserves the original encrypted
file and keeps versioned recovery copies in
`~/Library/Application Support/KeeLocker/Backups`. Each vault's canonical path
has its own directory. The pinned `original.kdbx` is never rotated; history keeps
the latest 20 versions and one version per day for the last 30 days. Copies
contain the original encrypted KDBX bytes, with private file permissions. A
required backup failure stops replacement and retains the edit in memory.
Save without changes leaves the vault and its recovery copies untouched.

Use **File → Recovery Copies…** to browse these versions, including after a
failed unlock or when the source file is damaged or missing. Select a version,
enter the password and optional key file that belonged to it, and choose
**Restore Copy…**. KeeLocker validates the copy and writes its exact encrypted
bytes to a new `.kdbx` file, leaving the current vault and unsaved edits intact.
An existing destination is never replaced. Open the recovered file explicitly
when ready. Keep an independent backup on another device: local recovery copies
cannot protect against loss of the Mac or its disk.

A failed write keeps the edit in memory and marks the vault unsaved. Save retries
the write; Save As preserves a separate copy. Open, Lock and exit guard unsaved
changes. Save As refuses an existing different destination.

- Saving an older supported file upgrades it to KDBX 4.1. Compatibility guards
  reject unknown structures the writer cannot preserve, including some valid
  third-party extensions. KDBX 3.1 requires its embedded HeaderHash.
- Hash checks reduce conflicts but do not synchronize multiple writers. A small
  check/rename race remains with other clients. A directory-sync failure can be
  reported after replacement has committed. KeeLocker retains the written path
  and hash, keeps the session dirty with a durability warning, and allows Save to
  retry. If Save As committed, the session adopts its destination despite that
  warning. The encrypted backup remains a recovery option.
- Existing ACLs and extended attributes are not copied. Keep independent backups
  and verify permissions when using shared or managed files.
- Input reads, decompression and key derivation have fixed safety limits; a
  database outside them is rejected without changing its encryption settings.
  The supported bounds are 256 MiB for the encrypted file and expanded payload,
  16 MiB for a key file, 256 MiB/100 iterations/16 lanes for Argon2, and
  100 million AES-KDF rounds. These are admission limits, not a guarantee of
  constant memory usage or instant cancellation.
  Attachment imports are limited to 64 MiB per file; larger files are rejected
  before mutation.
  Some authentication damage is indistinguishable from wrong credentials.
  Swift strings and copied buffers are not guaranteed to be zeroed; plaintext
  exists while unlocked.

The [architecture document](docs/architecture.md) specifies save validation,
session lifetime and conflict recovery. KDBX parsing, encryption and KDFs use the
vendored `keepass` library with a [preservation patch](vendor/keepass/KEELOCKER-PATCH.md).

## Build

Use macOS 14 or newer, Xcode 26 or newer, and Rust installed through rustup.
The Rust minimum version and dependencies are declared in
[Cargo.toml](crates/keelocker-core/Cargo.toml); `Cargo.lock` pins dependency resolution.
Run from the repository root on Apple Silicon:

```sh
rustup target add aarch64-apple-darwin
xcodebuild -project KeeLocker.xcodeproj -scheme KeeLocker -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/keelocker-derived build
```

The Xcode phase builds and links Rust. Universal builds also require
`x86_64-apple-darwin`; Intel runtime remains unverified. Local builds do not
require an Apple Developer Team. Generated UniFFI Swift, header and module-map
files are committed; exported API changes require regeneration.

## Development

```sh
cargo test --locked -p keelocker-core
cargo fmt --all -- --check
cargo clippy --locked -p keelocker-core --all-targets -- -D warnings
bash scripts/check-bindings.sh
xcodebuild -project KeeLocker.xcodeproj -scheme KeeLocker -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/keelocker-derived -only-testing:KeeLockerTests test
```

Use the host's command wrapper where required. Independent KeePassXC tests,
native UI checks and performance diagnostics have additional requirements in
[Development and verification](docs/development.md). Fixtures and credentials
are synthetic; see their [provenance](KeeLockerTests/Fixtures/README.md).

The [CI workflow](.github/workflows/ci.yml) defines Rust MSRV/stable checks,
KeePassXC interoperability, binding comparison and macOS build/Swift tests.
Native UI automation and fingerprint success require host support and manual
verification; they are not covered by the hosted workflow.

DMG builds, installation checks, independent recovery and the limited beta are
described in [Release procedure](docs/release.md).

Contributions: [CONTRIBUTING.md](CONTRIBUTING.md).
Security reporting and reporting-channel status: [SECURITY.md](SECURITY.md).

## License

KeeLocker's own code is [MIT licensed](LICENSE). Dependencies retain their own
licenses; see [third-party notices](THIRD_PARTY_NOTICES.md) and the vendored
library's license.
