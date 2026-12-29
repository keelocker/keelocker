---
id: TASK-2
title: Confirm attachment name conflicts before saving
status: In Review
assignee:
  - '@codex'
created_date: '2026-12-29 16:42'
updated_date: '2026-12-29 16:51'
labels:
  - macos
  - ui
  - tests
dependencies: []
priority: high
type: bug
ordinal: 2000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Adding a same-named file can discard the previous attachment when entry history is limited.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A native prompt requires explicit replacement or allows keeping both under a unique name, including after repeated conflicts.
- [x] #2 Cancellation and stale dialogs or reads leave vault data and saves untouched.
- [x] #3 Unique imports retain size checks, history and normal autosave, covered by synthetic regressions and documentation.
<!-- AC:END -->

## Implementation Plan

<!-- SECTION:PLAN:BEGIN -->
Trace Add Attachment through VaultStore and Rust. Resolve names in a native alert before reading. Bind the picker, choice and bounded read to the original session, inspection and snapshot. Verify synthetic KDBX persistence, stale results and UI behavior, then document the rules.
<!-- SECTION:PLAN:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
The sole app import sent the file basename to a replacing Rust command, followed by autosave. Added explicit store admission and native Keep Both and Replace actions. Synthetic file tests verify history, shared names, cancellation and reopen.

Native UI verification caught a modal loop that delayed lock notifications when started in a Task. Presenting from the button action fixed the lock test. All 196 Swift tests, the focused UI test and 12 attachment and history Rust tests including KeePassXC passed. Xcode reported an internal thread priority warning in the UI run without a source location.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Add Attachment now requires explicit replacement or a free name before reading. The store checks the requested operation against the current entry. Cancelled and stale requests never reach autosave. Regression coverage includes the native picker and lock, unchanged vault bytes on cancellation, repeated conflicts, shared attachment data, history and persistence across reopen.
<!-- SECTION:FINAL_SUMMARY:END -->
