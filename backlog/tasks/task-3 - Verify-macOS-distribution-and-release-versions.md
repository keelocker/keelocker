---
id: TASK-3
title: Verify macOS distribution and release versions
status: In Review
assignee:
  - '@codex'
created_date: '2026-12-29 16:42'
updated_date: '2026-12-29 16:53'
labels: []
dependencies: []
ordinal: 2000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Maintainers need a verifiable Developer ID path for wider distribution and consistent local and published version information.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Developer ID packaging requires successful signing and notarization with no ad-hoc fallback
- [x] #2 Ad-hoc builds and authenticated Sparkle publication and retries remain supported
- [x] #3 Release examples and history agree with verified versions and builds
- [x] #4 Offline regressions and release instructions cover both modes
<!-- AC:END -->

## Implementation Plan

<!-- SECTION:PLAN:BEGIN -->
Compare tagged Xcode settings with public GitHub releases. Use project versions and a checked changelog default locally, retaining explicit tags. Separate compilation from credential setup in Actions. Sign nested code and the DMG, require accepted notarization and verify the exact archive on retries. Exercise both modes with offline tests and document the live Apple checks.
<!-- SECTION:PLAN:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Confirmed beta.6 through beta.8 against public release metadata and tagged projects. Both beta.1 and beta.2 used build 2. Verified universal ad-hoc packaging, SHA-256, temporary-key Sparkle integration, focused Swift tests and offline distribution, publication and channel tests. Apple responses and runner credentials were simulated.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Added opt-in Developer ID signing, notarization and mounted archive checks on retries. Preserved the ad-hoc path and Sparkle key. Local version checks now compare changelog and project values. Before public distribution, verify a live Apple submission, Gatekeeper on a clean Mac and the signing transition with an approved candidate. No releases were published.
<!-- SECTION:FINAL_SUMMARY:END -->
