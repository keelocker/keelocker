---
id: TASK-1
title: 'Automatically lock open vaults on inactivity, sleep and macOS session lock'
status: Done
assignee:
  - '@codex'
created_date: '2026-12-26 14:40'
updated_date: '2026-12-27 08:47'
labels: []
dependencies: []
documentation:
  - docs/architecture.md
  - docs/browser-integration.md
  - docs/development.md
priority: high
type: feature
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
An unattended Mac should require fresh authorization before KeeLocker or its connected browser can access vault data again.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Inactivity, system sleep and macOS session lock protect every vault window.
- [x] #2 Browser requests and stale operations cannot expose entries after auto-lock.
- [x] #3 Drafts and failed saves survive without silent writes or loss.
- [x] #4 Regression tests cover triggers, session races and browser access. Documentation describes behavior and limits.
<!-- AC:END -->

## Implementation Plan

<!-- SECTION:PLAN:BEGIN -->
1. Observe macOS idle time, sleep and screen/session lock once for all window stores. Use a five-minute idle threshold, independent of background tasks and browser requests.
2. Route triggers through VaultStore lock and generation guards. Close sensitive dialogs, block browser responses and let already admitted saves settle behind the locked UI.
3. Keep unfinished entry edits in a store-owned draft. Use the existing bounded KDBX writer and credentials for an in-memory snapshot of pending edits, preserve conflict identity and require normal authentication to resume. Keep manual lock, quit and demo guards.
4. Add focused Rust, Swift, browser and native UI regressions and document behavior and constraints. Review the diff and verify the branch before pushing.
<!-- SECTION:PLAN:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Implemented store lock handling, macOS event monitoring, browser read rechecks and in-memory KDBX pause/resume. Verified password and key-file recovery, conflicts and Save Copy, late results and multi-window lock in regression tests. Native UI review identified excessive updates during text input. Isolated observable editor state per session and started a second UI run.

The repeated native UI run passed for auto-lock with an unfinished tag, literal password input, and tag Save. Added a deadline check after delayed browser reads, covered interrupted biometric resume and confirmed that cancelled or failed authentication keeps the pending draft. Documented serialization failure behavior and host-only checks.

Review follow-up: verify automatic lock edge cases and expand regression coverage.

Add global security preferences for inactivity, sleep, screen lock and clipboard cleanup. User switching remains mandatory. Never disables only the idle deadline.

PR review follow-up: tie paused Touch ID resume to the registration held at auto-lock and preserve newer registrations after a password resume. Cancel active native file panels on auto-lock, prevent nested alerts, and select the restored draft entry directly. The two-window Swift regression uses vault fixtures with different credentials.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Automatic locking covers every vault window and revokes browser access on idle, sleep, screen lock and user switching. Pending entry edits and failed saves resume after authentication without changing source bytes or bypassing conflict checks. Reviewed request races, in-flight mutations, draft handling, native dialogs and failure paths. Swift, native demo UI, Rust with KeePassXC, browser bridge and extension tests passed. Checked formatting, Clippy and generated bindings. Notifications were simulated, with hardware sleep, physical screen lock, native biometrics and installed-browser testing left to host verification. The architecture guide documents the in-memory fallback for unencodable edits.

Follow-up review complete. Added regression coverage for native dialog dismissal, clipboard ownership, deferred refresh, group edits, cancellation, authenticated resume, pairing approval and backup continuity. Kept recovery on the existing KDBX writer and documented its memory limits. Physical sleep, lock, biometrics and installed browser checks remain host-only.

Settings → Security now stores shared idle, sleep, screen lock and clipboard choices. Switching users always locks vaults. Unit tests cover live deadlines including Never, browser access and clipboard ownership. Native settings menu checks passed. The isolated UI runner did not present the main demo window for the draft scenario, which still needs verification on a normal launch.
<!-- SECTION:FINAL_SUMMARY:END -->
