# Telegram 13.2 integration — 2026-11-17

## Source and recovery point

- Official tag: `release-13.2`, commit `24638bc69bd083981b178dd1e7f921eebbf7fc46`.
- Previous base: `release-13.1.1`, commit `fb0e62ba8a147f0821da6aa63c09da7d79a10111`.
- Previous Elite head: `1ca2ca1527fc381a34e06981b9f44a84641a47c9`.
- Local recovery branch: `codex/backup-elite-before-13.2-20261117`.
- At verification time the official repository's master and latest release tag both resolve to 13.2.
  App Store 13.2.2 has no published source tag yet. This update is honestly versioned 13.2.

The merge incorporates 901 upstream commits (5,221 changed paths, including vendored widget tests).
78 paths overlap the Elite delta. All 55 implementation files added by Elite under `Telegram/`
and `submodules/` remain byte-identical after line-ending normalization.

## Compatibility decisions

- Preserve the bundle ID, App Group, signing identity, local settings, archive and queued media data.
  No database/cache reset or account reinstall is part of this update.
- Keep Elite's archive/queue preference IDs 52–54. Relocate the new Telegram sync-debug preference
  from conflicting ID 52 to 10052. Keep local sticker/GIF collection IDs 32–35.
- Port history capture, retained deletion handling and reply-queue processing from the removed
  `AccountStateManagementUtils.swift` into the new `ReplayContext`/`SyncResolve` files.
- Apply retention to Telegram 13.2's new stored-message confirmation and account-reset cleanup.
  Retained tombstones must not reopen history holes indefinitely; refreshed versions are captured.
- Keep unlimited local saved stickers while adopting Telegram's new local-apply result used by undo.
- Keep account-specific read suppression and visible-read resynchronization after upstream removes
  the old suspicious-sender read gate. Preserve both Elite visibility lifecycle and new sidebar lifecycle.
- Keep the device-identity reset entry beside Telegram's new reset entries with separate row ordering.
- Accept upstream removal of the obsolete rlottie submodule (12 pinned submodules now), and update
  tgcalls, tlottie and WebRTC to the exact official tag's revisions. Xcode/Bazel pins remain unchanged.

## Validation

The pre-upgrade portable suite ran 129 tests: 127 passed and two optional-dependency checks skipped.
After integration, source audits still cover all 10 receipt methods and 30 reviewed call sites, archive
capture-before-mutation, push retention, expiring-media queues, account-bound behavior and native wiring.
The final portable suite ran 136 tests: 135 passed and the optional installed Codemagic CLI check skipped
(that pinned CLI is installed by release CI). The Make Python suite passed 50 tests. Five new compatibility tests pin persisted IDs, the new sticker
result path, receipt tracking and moved capture hooks. Mutation tests reject lost confirmation retention
and lost tombstone exclusions. A tree-sitter comparison of 156 Elite Swift source files found no new
parse-error count regressions; eight files retain parser limitations already present in either the old
Elite head or official 13.2. This is not Swift typechecking. The Postbox import/access guard and the
merge-adaptation whitespace check passed. The CI run is recorded in the handoff.

The GitHub release workflow runs the full Bazel device build, native Swift regression programs,
Postbox content-override tests, signing verification and optional internal TestFlight upload.
Windows source checks are not an iOS build or a device acceptance test. The upstream state-sync
truth-server suite and simulator recordings cannot run on this Windows host; XcodeBuildMCP is absent.

## Required device/visual acceptance

Before recording, expect the existing Elite toolbar, history bubbles and menus to keep their spacing
and move together with the chat during Telegram's native transitions. Deleted rows remain in place
and gain their marker without an unintended removal gap; preserved media stays available after reopening.
The new sidebar must appear/disappear with the chat while Elite activity stops when the chat leaves.
No doubled rows, clipped controls, stale blank toolbar band or isolated overshoot is expected.

Record real-speed open/close, scroll, keyboard, light/dark, pinned/unpinned and toolbar-enabled/disabled
paths with `simctl io recordVideo`; use `tools/animation_sheet.py` with ffprobe timestamps and inspect
every flagged frame, citing frame indices/times as required by AGENTS.md. These checks remain pending.
Also verify an in-place TestFlight upgrade keeps both accounts and settings, old edit history, retained
messages, queued replies, device metadata and local favorites; test new incoming deletion, ViewOnce,
3/10-second media, offline resync and explicit local removal in a disposable chat.
