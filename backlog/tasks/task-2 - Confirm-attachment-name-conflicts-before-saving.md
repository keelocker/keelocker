---
id: TASK-2
title: Confirm attachment name conflicts before saving
status: In Review
assignee:
  - '@codex'
created_date: '2026-12-29 16:42'
updated_date: '2026-12-30 05:29'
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
Resolve names before reading and guard the store mutation. Address review by allowing only exact or unique canonical replacements, separating row IDs by UTF-8 and validating filename scalars. Verify ambiguous KDBX names, emoji, slash, native lock and persistence.

Reject XML 1.0-invalid attachment names before the entry changes. Offer Keep Both and Cancel for every ambiguous match and verify unchanged encrypted bytes and reopen on rejection.
<!-- SECTION:PLAN:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
The sole app import sent the file basename to a replacing Rust command, followed by autosave. Added explicit store admission and native Keep Both and Replace actions. Synthetic file tests verify history, shared names, cancellation and reopen.

Native UI verification caught a modal loop that delayed lock notifications when started in a Task. Presenting from the button action fixed the lock test. All 196 Swift tests, the focused UI test and 12 attachment and history Rust tests including KeePassXC passed. Xcode reported an internal thread priority warning in the UI run without a source location.

Review regressions passed after merging main. Exact UTF-8 row IDs distinguish canonical duplicates. With no exact match among multiple candidates only Keep Both and Cancel are available. Scalar validation accepts joined emoji and rejects embedded slashes. All 204 Xcode tests and 12 focused Rust tests passed.

Second review identified XML-invalid names and visually ambiguous replacements. Rust rejects invalid XML 1.0 text before changing attachments, history or dirty state. Keep Both rejects invalid input and multiple canonical matches expose Keep Both and Cancel only. Regression checks unchanged encrypted bytes, no backup creation and successful reopen. All 204 Xcode tests, 123 default Rust tests and 13 targeted attachment and retention tests with KeePassXC passed.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Add Attachment requires explicit replacement for a single matching name or a free name through Keep Both. Multiple canonical matches disable replacement. Rust rejects XML 1.0-invalid names before mutation. Cancelled and stale requests never reach autosave. Regression coverage includes native lock, byte preservation on rejection, Unicode collisions, history and persistence across reopen.
<!-- SECTION:FINAL_SUMMARY:END -->
