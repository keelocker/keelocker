# KeeLocker agent instructions

> KeeLocker opens and edits existing password vaults while preserving their data and compatibility with other KeePass clients.

## Critical rules

- Name new work branches `<type>/<short-kebab-case-description>`: use `feat/` for features, `fix/` for bug fixes, and the matching change type for other work. Use task-based names without agent prefixes such as `codex/`; follow [branch and commit naming](CONTRIBUTING.md#branches-and-commits).
- Preserve the existing native macOS design. Change layout, colors, typography or toolbar structure only when the task explicitly calls for it; follow [DESIGN.md](DESIGN.md) for UI work.
- Keep the boundary `SwiftUI → VaultStore → VaultRepository`. Confine Rust DTOs and UniFFI calls to `KeeLocker/Data/Rust`; give views application models and capabilities rather than concrete repository checks.
- Keep app updates in `KeeLocker/Updates` using pinned Sparkle. Require signed HTTPS feeds and archives with the embedded public key; keep private keys in Keychain/CI secrets. Persist Stable/Beta selection, filter through Sparkle channels and retain both lanes in the signed `updates` branch feed. Increase builds across lanes. Route restarts through normal Quit guards. Publish drafts only after asset readback, then publish the channel feed; resume from exact uploaded archives. Preserve inside-out signing and the approved library-validation exception for ad-hoc distribution; follow [updates](docs/updates.md).
- Use the existing `keepass` library for KDBX parsing, encryption and KDFs. Preserve the workspace's vendored patch; read its rationale before changing or replacing it.
- Keep release labels independent of Xcode build numbers and check the local changelog default. Record the distribution and tag commit in the draft before uploading assets. Developer ID distribution requires one identity, secure timestamps, library validation, accepted notarization and a verified stapled DMG before checksums and Sparkle signing. Sign on a separate runner with tools from the reviewed workflow revision. On retries, check for an existing DMG before building and verify those exact bytes. Never fall back to ad-hoc. See [releases](docs/release.md).
- Keep file/crypto work off the main thread. Bind asynchronous results and delayed dialogs to their originating session; cancellation alone does not stop a Rust call. Verify the opened vault descriptor matches the captured canonical path before and after reading. Admit one open per canonical path across adapters, coalesce waiting retries and release admission only after late-session cleanup.
- Use synthetic vaults and temporary copies for tests and manual checks. Keep real passwords, key files, decrypted data and user vaults out of logs, preferences, fixtures and commits. The remembered vault path is the intended preferences exception.
- Retain save validation, conflict checks and encrypted backups. Preserve the pinned original and versioned recovery files before replacing a vault; backup failure must retain the source and dirty edit. Clean Save must preserve file bytes and backups. Adopt a committed save's path/hash even if directory sync fails, retaining the unsaved warning for retry. Recover conflicts through Save Copy or an explicit reload; never silently overwrite another client's changes.
- Apply bounded file/key-file reads and the library's scoped KDF/decompression limits before expensive work. Reject unsupported costs without lowering imported cryptographic settings. Keep failure injection confined to Rust test builds.
- Require the authenticated KDBX4 end-of-stream block on open and reload. Bound attachment imports to 64 MiB using regular-file descriptors and incremental reads before passing bytes to the repository.
- Add Attachment requires explicit Replace for a single canonical match and uses its stored UTF-8 name. Keep Both must use a free name. Reject XML 1.0-invalid names before mutation in the core and in the Keep Both dialog. Cancel or discard stale choices and reads without mutation or autosave when the vault session, inspection, selection or snapshot changes.
- Export attachments only to new files, with private staging and exclusive publication. Reject the active vault path, its `.bak` and owned recovery directories even when the destination is absent. Bind export results and errors to the originating session and inspection.
- New items remain drafts until Save. Existing mutation commands autosave through the repository adapter; report persistence failures without dropping the in-memory edit.
- Honor the imported recycle-bin setting. Move enabled deletions into the bin; use an explicit confirmed command for permanent deletion there. Exclude its descendants from active lists and automatic mutations. Trash/Restore change location without history checkpoints or retention pruning; preserve UUID/history/assets and fall back to the root if the old parent no longer exists.
- Recovery lists only owned encrypted copies and validates the selected copy with its own credentials before publishing a new file. Keep it available after failed unlock; bind dialogs/results to their originating session and retain the current vault, dirty edits and all backups. Never overwrite an existing recovery destination.
- Entry icon choices and image imports remain in the editing draft until Save. Keep standard KDBX IDs and custom UUIDs separate from SF Symbol presentation; preserve unknown IDs on unrelated edits. Read detail/history and their group/icon catalogs atomically in Rust. Persist explicit manual icon identity in encrypted CustomData so automatic downloads preserve even standard key choices across URL edits/reopen. Keep catalogs session-scoped, generation-check import results, normalize images off the main thread and use existing history/ownership tracking.
- Website icon networking requires a manual download or the opt-in automatic preference. Strip stored URL credentials/path/query and use bounded ephemeral HTTPS requests. Persist downloaded icon origin and matching UUID only in encrypted entry CustomData; refresh on origin changes, preserve manual choices and ignore provenance whose UUID no longer matches. Manual results belong to the originating draft; automatic mutations must wait for busy/draft/dirty/history guards, fetch complete current entries, recheck Website/icon eligibility and use the normal save/conflict path. Lock or preference revocation must discard late results and clear download caches.
- Keep `MemoryVaultRepository` functional. Lock must clear decrypted application state and release the persistent session.
- Apply shared Security settings to every window. Default to five minutes of macOS input inactivity, sleep and screen lock. Never disables only idle locking. Always lock on session switch and start locked after relaunch. Revoke UI and browser access immediately, including pending reads and unlocks. Let admitted saves settle behind the lock. Preserve unfinished entry edits and dirty state through authenticated in-memory resume, retaining the accepted path/hash and normal conflict handling. Never publish a pause snapshot or draft key to disk. See [automatic locking](docs/architecture.md#automatic-locking) for failure handling.
- Preserve whitespace in stored text and honor imported history limits on mutation; prune assets only after rebuilding all ownership. Refresh history inspections on snapshot revision, not count or timestamps. Keep tag tokens and unfinished input in the entry draft until Save. Suggest tags only from active entries in the current vault. Monitor installation must request a session-bound refresh with the existing busy/draft guards. Prepare the pasteboard with `currentHostOnly` for KeeLocker copies and owned clears so copied values stay on the current Mac rather than syncing via Universal Clipboard; clear only KeeLocker's owned clipboard value on timeout or confirmed Quit when enabled, and on manual or automatic lock when clear-on-lock is also enabled.
- Clicking a tag in the sidebar or entry card filters active entries across all groups using a case-insensitive whole-tag match. Derive sidebar tag counts from active entries and count each entry once per tag. Clear the filter on vault lock or replacement and keep it out of preferences.
- Show the vault root first in Groups and scope folder selection to direct entries. Keep branch and section disclosure independent of selection. Persist Groups section expansion and keep branch expansion session-scoped. Show Recycle Bin under Vault when enabled or when it contains entries that can still be restored.
- Apply sidebar tag renames and confirmed removals as one tag-only repository mutation across matching active entries. Prevalidate the whole batch, merge duplicate target tags and preserve Favorites and unrelated data. Use normal history and autosave handling.
- Prepare Touch ID automatically after a successful password unlock from disk when supported; skip unavailable hardware and preserve password access on enrollment failure. A paused vault resumes with its original registration if still current, or with its original master credentials without enrolling. Keep it session-only: encrypted normalized key material in RAM, biometric Secure Enclave recovery, and cache clearing on Quit. Bind enrollment/reopen to the opened canonical path; capture an enrollment revision before password load, reserve before key export, and invalidate only the failing session's registration. Match the opened vault's immutable canonical identity and recheck the registration after biometric KDBX open; close mismatched or revoked sessions. Keep native authentication behind the injected Quick Unlock service; cancel, finish and generation-check every request.
- Enforce one protected-field policy across Rust snapshots, search, UI (item list, title sorting, view/edit details, history inspection), automatic website icon downloads and browser integration: omit `Password`, protected custom fields, `otp` and KDBX-protected standard fields (`Title`, `UserName`, `URL`, `Notes`) from list snapshots, exclude them from search, mask them until explicit reveal (or active-window focus in Edit) and reset reveal state on snapshot or entry content updates, disable system text selection on protected fields so copies go through `ClipboardOwner`, show `Protected login` for protected titles, skip protected websites for automatic icon downloads and browser matching, and use a neutral `Website icon` name for protected-website icons without renaming arbitrary custom icons.
- Update this file and the relevant topic document in the same change when boundaries, commands or invariants change. Dependency versions belong in manifests; verification results belong in the change report.

## Task tracking

- Use [Backlog.md](CONTRIBUTING.md#task-tracking) for planned or multi-session work. Small standalone fixes can skip tracking.
- Search for an existing task before creating one. Use the `backlog` MCP server or CLI for task changes. Read the selected task and dependencies before starting.
- Keep status and acceptance criteria current. Record remaining work at handoff. Treat task files as public and follow [SECURITY.md](SECURITY.md) for sensitive reports.

## Commands

Run from the repository root. Build and Swift tests require the macOS/Xcode/Rust setup described in [README.md](README.md#build). These commands write build artifacts, not user vaults. Apply any host-required command wrapper, such as RTK.

```sh
cargo test --locked -p keelocker-core
cargo fmt --all -- --check
cargo clippy --locked -p keelocker-core --all-targets -- -D warnings
bash scripts/check-bindings.sh
python3 scripts/generate-notices.py --check
bash scripts/release.sh preflight
python3 scripts/test-distribution.py
python3 scripts/test-update-feed.py
python3 scripts/test-release-publication.py
python3 scripts/test-update-channels.py
xcodebuild -project KeeLocker.xcodeproj -scheme KeeLocker -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/keelocker-derived build
xcodebuild -project KeeLocker.xcodeproj -scheme KeeLocker -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/keelocker-derived -only-testing:KeeLockerTests test
```

For Intel use the matching Xcode architecture and Rust target; Intel runtime is unverified. For UI or file-format changes, follow the additional checks in the development guide rather than treating these commands as complete coverage.

## Documentation routes

Read the relevant topic before modifying its code; there is no need to load the full library for every task.

| Task | Read |
| --- | --- |
| Find ownership, change state/repositories, reuse or replace the core | [Architecture and invariants](docs/architecture.md) |
| Choose tests, change exported Rust APIs, regenerate bindings, profile saves | [Development and verification](docs/development.md) |
| Check supported behavior and known format/save limitations | [README.md](README.md#supported-behavior), [safe save](README.md#safe-save-and-limitations) |
| Change upstream parsing, serialization or attachment ownership | [Vendored patch rationale](vendor/keepass/KEELOCKER-PATCH.md), Rust regression tests |
| Add or regenerate synthetic vault fixtures | [Fixture provenance](KeeLockerTests/Fixtures/README.md) |
| Change UI deliberately | [DESIGN.md](DESIGN.md), existing views and UI tests |
| Change Touch ID, cached key material or authentication lifetime | [Session Quick Unlock](docs/touch-id.md), [QuickUnlockTests.swift](KeeLockerTests/QuickUnlockTests.swift) |
| Change browser integration or extension | [browser-extension/AGENTS.md](browser-extension/AGENTS.md) |
| Change dependencies, license notices or contribution/security policy | [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), [notice provenance](licenses/README.md), development guide |
| Select a release draft, build a DMG, publish assets or verify installation | [Release procedure](docs/release.md), [release workflow](.github/workflows/release.yml) |
| Change update UI, signing, feed publication or restart | [App updates](docs/updates.md), [AppUpdateTests.swift](KeeLockerTests/AppUpdateTests.swift) |
