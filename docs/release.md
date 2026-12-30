# Releases

KeeLocker ships as a universal DMG. Choose **developer-id** for wider distribution
with [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
The default **adhoc** mode remains available for testing without an Apple Developer
account. State the mode in the release notes. See [installation](../README.md#install).

## Version and build

For example, the published [0.1.0-beta.8](https://github.com/keelocker/keelocker/releases/tag/0.1.0-beta.8)
has marketing version `0.1.0` and [build number](development.md#build-numbers) `8`.
Never derive the prerelease suffix from the build. The Rust crate version is independent.
For a new release, update both Xcode configurations and add a heading in
`CHANGELOG.md` in the form `## X.Y.Z-beta.N, build B` or `## X.Y.Z, build B`.
Use a higher build across both channels. Never reuse an already published build.

Build from the reviewed revision with a clean working tree. Retain the revision,
DMG checksum, build log and macOS/Xcode/Rust versions with the verification
report. Locked dependencies do not guarantee identical bytes across toolchains
and hosts. Test results belong in the report, with only the tested system matrix
and user-facing limitations in release notes.

## Build a DMG

Run from the repository root on macOS with the [build toolchain](../README.md#build)
installed. Apply the host wrapper, such as RTK, when required.

```sh
bash scripts/release.sh preflight
rustup target add aarch64-apple-darwin x86_64-apple-darwin
env KEELOCKER_DISTRIBUTION=adhoc KEELOCKER_RELEASE_OUTPUT=/tmp/keelocker-dmg bash scripts/release.sh build
```

The default is universal (`arm64 x86_64`). Set `KEELOCKER_RELEASE_ARCHS=arm64`
or `x86_64` for a single architecture. Every run requires a new absolute output
directory. Local builds read the first version heading in the changelog unless
`KEELOCKER_RELEASE_LABEL` specifies a tag without its leading `v`. The marketing
version and build come from Xcode. Conflicting versions or builds stop packaging.
`KEELOCKER_BUILD_NUMBER` is an optional check against the project.

The script builds Release, packages `KeeLocker.app` with an Applications link,
and creates `KeeLocker-<label>-universal.dmg` and `SHA256SUMS.txt`. It checks
the app version, architectures, deployment target, system library dependencies
and bundled licenses. Rust is statically linked. Both modes sign Sparkle's
nested helpers inside out and enable Hardened Runtime. Only the ad-hoc app
uses the library-validation exception. Its DMG is unsigned. Build and inspection
reports stay beside the DMG. See [update trust and key setup](updates.md).

To package an existing Release app:

```sh
env KEELOCKER_RELEASE_OUTPUT=/tmp/keelocker-package bash scripts/release.sh package /absolute/path/to/Release/KeeLocker.app
```

Keep its original build log and source revision. Packaging cannot establish
which build configuration produced an arbitrary app. Do not use partial output
from a failed build.

## Developer ID and Apple notarization

Use the full **Developer ID Application** identity including the team suffix
and its private key in Keychain. Prepare a `notarytool` Keychain profile following
[Apple's instructions](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
Set the following in a dedicated shell, substituting the installed names.

```sh
export KEELOCKER_DISTRIBUTION=developer-id
export KEELOCKER_SIGN_IDENTITY='Developer ID Application: Example Company (TEAMID1234)'
export KEELOCKER_NOTARY_PROFILE='keelocker-release'
bash scripts/release.sh preflight
```

Preflight checks the identity, tool availability and profile name without
submitting anything. It cannot establish access to the notary service.
**Both `build` and `package` in this mode send the signed DMG to Apple.**
Run only for an approved candidate. `compile` stops before signing and packaging.

```sh
env KEELOCKER_RELEASE_OUTPUT=/tmp/keelocker-developer-id bash scripts/release.sh build
```

Packaging signs Sparkle, the browser host, KeeLocker and the DMG with the
selected identity and secure timestamps. It checks each executable architecture,
the team and entitlements. It waits for `Accepted`, staples the ticket to the
outer DMG and checks the ticket, signatures and Gatekeeper assessments before
writing checksums. Review `notarization.json` and the Apple log for the submission
ID, including warnings. Missing credentials, rejection or failed verification
stop this mode. Never distribute partial output or retry in a different mode.

For a local readback, replace the paths with the final DMG and mounted app.

```sh
codesign --verify --strict /path/to/KeeLocker.dmg
xcrun stapler validate /path/to/KeeLocker.dmg
spctl --assess --type open --context context:primary-signature --verbose /path/to/KeeLocker.dmg
codesign --verify --deep --strict /path/to/KeeLocker.app
spctl --assess --type execute --verbose /path/to/KeeLocker.app
```

## GitHub release assets

After approval, a maintainer creates a tag and a **draft** release for the reviewed
revision, using the [changelog](../CHANGELOG.md) for notes.
Keep the release unpublished. Open **Actions → Release DMG → Run workflow** on
the reviewed workflow revision. Leave **Tag** blank to publish the only draft.
With no drafts or multiple drafts, automatic selection stops before checkout.
You can always enter the exact tag to select a specific draft. The Git tag must
already exist. To retry an automatic run, start a new run with the original tag.

The workflow builds the universal DMG and Chromium extension from the selected
tag using the same pinned Xcode as CI. Publishing scripts come from the reviewed
workflow revision.
Packaging sets the initial channel to Beta for prerelease tags and Stable for stable tags.
It uploads the `.dmg`, `KeeLocker-Chromium-<version>.zip`, `SHA256SUMS.txt` and
signed `appcast.xml`. The checksum file covers both the DMG and ZIP. The workflow
downloads and verifies every asset before publishing the draft. Only a completed stable
release becomes latest; beta tags require a prerelease draft. The previous update
feed stays available during preparation and failed uploads. After publication,
the workflow commits the merged signed Stable/Beta feed to the `updates` branch
and verifies its bytes. This branch is created on first publication and needs
no separate hosting setup. If that final step fails, rerun with **Only retry
channel feed publication** enabled for the same published tag. See [updates](updates.md).
The feed uses version-tagged URLs and embeds the draft's notes. Both modes
require the existing Actions secret `SPARKLE_PRIVATE_KEY`. See [updates](updates.md).

Select **Distribution** explicitly. The workflow records the mode and the tag's
commit in a hidden comment at the start of the draft notes before any upload.
Keep that comment intact. A retry with another mode or commit stops before
building. Drafts with existing files and no comment require maintainer inspection.
For **developer-id**, review both the tag and workflow revision before dispatch.
Configure the Actions
variable `KEELOCKER_SIGN_IDENTITY` with the full name above. Use trusted secret
entry for these Actions secrets, never repository files or logs.

- `DEVELOPER_ID_P12_BASE64` and `DEVELOPER_ID_P12_PASSWORD` hold a base64-encoded
  password-protected PKCS#12 export of the identity and its password.
- `NOTARY_KEY_BASE64`, `NOTARY_KEY_ID` and `NOTARY_ISSUER_ID` supply the base64
  private `.p8` file, key ID and issuer ID of an App Store Connect team API key.

Compilation, packaging and publishing run in separate jobs. The packaging
runner downloads the immutable build artifact, checks its commit and uses the
reviewed workflow's scripts. It reads the tag's bundle metadata as data. The
Developer ID step imports its credentials into a temporary Keychain, removes
the private files and deletes the Keychain on exit. Ad-hoc builds and
channel-only retries skip Apple credential setup.

For a Developer ID run, check the `notarization-report` workflow artifact and
the signing step log. The report records the status, the ID when Apple returns
one, and the exit code. It is saved after failures as well. Use the submission
ID to retrieve Apple's full log from a Mac with the appropriate Keychain profile.

The app also bundles `Contents/Helpers/keelocker-browser-host` and
`Resources/browser-identity.json`. The protocol library links statically; the
helper has no third-party Swift dependencies. Alongside Sparkle's reviewed binaries,
packaging allows this known executable, checks its architecture, deployment target and system-library
dependencies independently, then signs it before signing the outer app.

The Chromium ZIP is for [manual installation](../README.md#browser-extension).
The publisher checks the manifest, release label and required files. It compares
the public key and native host name with the app in the selected DMG.
Sparkle only updates the app. To reproduce the ZIP
locally, use Node.js and Python 3 from the tagged checkout and substitute the
release label without its leading `v`.

```sh
python3 browser-extension/package-chrome.py --output browser-extension/dist --label "$KEELOCKER_RELEASE_LABEL"
python3 scripts/test-distribution.py
python3 scripts/test-release-publication.py
```

For new tags the workflow checks the release label against the first version
heading in the tagged changelog and the numeric build against Xcode. It uses
the workflow's repository token for the
asset upload and final publication. It does not create release drafts or replace
assets. If a complete DMG is already uploaded, a new run skips app compilation,
signing and notarization. The publisher downloads and verifies the exact DMG
before signing for Sparkle. An existing Chromium ZIP must match its rebuild
byte for byte. Checksum or feed mismatches and changed notes
require inspection. Starting this workflow authorizes publication of that
specific draft. Creating a draft, commit or pull request does not publish anything.

## Verify the downloadable artifact

Run the checks in [AGENTS.md](../AGENTS.md) and [development.md](development.md),
including independent KeePassXC interoperability and native UI checks. Use
synthetic vaults and temporary copies. Repeat affected checks after fixes.

Download the final DMG through a browser on a clean Mac or clean macOS VM without
a checkout or build tools. Compare its SHA-256 with `SHA256SUMS.txt`, mount it,
drag KeeLocker to Applications, eject it and launch from Applications. For
Developer ID, require normal Gatekeeper acceptance without an override. Repeat
offline with a fresh system snapshot to check the stapled ticket. Only for
ad-hoc builds, follow the documented **Open Anyway** flow if needed. Record the
exact OS build, architecture and DMG checksum. A launch on the build machine
or a fresh user account is useful evidence but does not cover a clean system.

Check the Chromium ZIP against the same checksum file. On a fresh Google Chrome
profile, [install the extension](../README.md#browser-extension) and verify
pairing and filling with a [synthetic vault](browser-integration.md#local-setup-and-synthetic-acceptance).

Exercise password/key-file unlock, edit/save, Quit/reopen and independent
KeePassXC reopen. Check conflict Save Copy/Reload Latest, failed writes, Lock,
Quit cancellation, recycle/restore and recovery to a new file. Inspect the
recovery sheet at the actual minimum window size in both appearances, including
keyboard focus, Escape/Return, pickers and errors.

On a physical Touch ID Mac, check enrollment, Lock/unlock, cancellation,
password fallback, late authentication results and password unlock after
Quit/relaunch. Include key-file vaults. Unit tests and VMs do not establish
real biometric behavior.

Record each tested macOS version/build and architecture separately. The build
minimum is macOS 14; compilation does not verify runtime compatibility there.
Universal code also does not establish Intel runtime coverage. Mark unavailable
environments untested and limit support claims accordingly.

## Independent backup and recovery

Local `.bak` and Application Support recovery copies share the Mac's disk.
Verify independent recovery with a synthetic vault on another physical device
or independently recoverable storage. A second directory or APFS volume on the
same disk does not cover disk loss.

1. Close vault writers. Copy the encrypted synthetic KDBX to the independent
   storage and compare checksums. Keep its credentials and required key file
   recoverable separately.
2. Edit/save the working copy, disconnect the backup storage and verify that the
   backup remains unchanged when reconnected.
3. Remove only the temporary working copy and isolated test account's local
   recovery copies. Restore the independent backup to a new path, unlock it
   and verify entries, history, groups and attachments in KeeLocker and KeePassXC.
4. Separately use **Recovery Copies** to restore a local version to a new file.
   Verify exact encrypted bytes, existing-destination refusal and retention of
   the current vault and dirty edits. Open the restored copy explicitly.

Keep the independent backup through verification. Do not edit the same vault
concurrently in multiple clients: there is no automatic merge and a check/rename
race remains. Replacements do not copy ACLs or extended attributes. Verify
permissions for shared or managed files. See [save limitations](../README.md#safe-save-and-limitations).

## Limited beta

Start with a small group for one to two weeks using synthetic vaults, then copies
with an independent backup and a KeePassXC fallback. Collect the app build,
OS/architecture and reproduction steps. Stop expansion for unexplained data
changes, lost edits, failed recovery or authentication defects; fix, rebuild
and repeat the affected checks.

Decide stable readiness from the tested artifact, native checks, independent
recovery, actual OS/architecture coverage and beta results. Record unresolved
defects and coverage gaps explicitly. The maintainer approves the specific
artifact and remaining limitations before stable publication.
