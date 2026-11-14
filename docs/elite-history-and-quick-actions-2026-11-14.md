# Message history and private-chat buttons — 2026-11-14

## Implementation

- Archive ordinary cloud-message edits before replay, successful local edits, dialog refresh,
  history-hole fills, explicit message fetches and channel/thread validation overwrite them.
  Incoming and outgoing messages are eligible. Same-second content edits also refresh during validation.
- Store the version timestamp and direction with snapshots. Decode old records without losing them.
  Upgrade unversioned archive settings to enabled once; preserve later explicit opt-outs.
- Retain ordinary deleted messages in their original chat as local tombstones, with their original
  media, grouping, sender, timestamp and thread. Show “Deleted” through the common date/status
  renderer and the service-message formatter. Repeated delete updates are idempotent.
- Keep channel/thread validation from treating retained messages as missing server data. Failed
  validation requests no longer establish deletion. Preserve copies for global-ID deletes,
  channel-ID deletes, minimum-available-ID updates and individual interactive deletion.
- Explicit “Remove local copy” removes the tombstone and its archived versions. Clearing an entire
  chat still clears its local timeline. Edit, reply and reaction entry points reject tombstones.
- Pin media resources referenced by archive snapshots against automatic cache eviction for the
  account's lifetime, recreating leases at startup and releasing them when snapshots are evicted or cleared.
  This covers image/file resources, previews, video thumbnails, alternatives, webpage/game attachments
  and rich-message embedded media. It does not download unavailable files or bypass forced cache removal.
- Edit History is a dedicated read-only list on the native chat wallpaper, using Telegram's native
  bubble renderer and standalone galleries. Each version has a date label; outgoing versions stay
  outgoing, the final deleted/current version is identified, and current dates come from message data.
- Private human-to-human cloud chats get an independent 44 pt header panel appended after the
  existing title/pinned panel. It uses the existing header container's measured layout.
  Calls, pins, translation and other panels retain their own space. Search, selection,
  scheduled/pinned-only views, Saved Messages, secret chats, bots and service accounts omit the toolbar.
- EliteTools has four per-account switches: delete last incoming, delete last outgoing, clear
  for everyone, and block/unblock. Changes update open chats; hiding all four removes the row.
  Buttons have icons and accessibility labels, without visible text. The two delete icons have
  opposite direction arrows. Block/unblock reflects the confirmed peer state.
- The last-message buttons search Telegram by sender rather than using the cached top row.
  Confirmation names the concrete message. Actions use the existing deletion/clear/block engine APIs.
  The clear confirmation explicitly states that both participants lose the history.

## Boundaries

- No ViewOnce, TTL, secret-chat, expired-content or paid-content retention bypass was added.
- History contains only versions the client actually received. Earlier missing versions and
  already deleted unobserved messages cannot be reconstructed.
- Existing archive bounds remain: 2,000 snapshots / 4 MiB of metadata, at most 2 MiB per snapshot.
  Tombstones in the chat are independent of snapshot eviction; their media leases are bounded by
  the retained snapshots. A retained tombstone can still be opened from its menu after snapshot eviction.
- Cache leases preserve existing bytes; a missing download or explicit forced cache clear can leave
  a visible attachment whose bytes are no longer available.
- Individual deletion is queued through Telegram's existing pipeline; a retained marker is a local
  state, not proof that the server has completed the deletion. The toolbar does not show a fake
  server-success toast. Block failures are checked against cached state after the request.

## Verification in this workspace

- Windows host; no macOS/Xcode or XcodeBuildMCP available.
- Portable Python suite: 99 tests passed. Some tests mock macOS/signing commands; their printed
  “signed IPA” fixture output does not mean an IPA was built here.
- Postbox import/access guard passed.
- Tree-sitter syntax comparison of changed Swift files found no new parse errors. One existing
  parse error in AccountStateManagementUtils is also present at HEAD. This is not Swift typechecking.
- Added native Postbox codec tests for migration, opt-out persistence, version date and direction.
  Added account-isolation/live-update tests for button settings and a native tombstone edit/reaction test.
  Those Swift tests have not been executed here.
- No iOS binary, installation, device test, video recording or frame-sheet review was produced.

## Required native verification

Use CLAUDE.md's full Make.py build and its dedicated simulator rules. Run ci/test_elite_swift.py,
and the ChatMessageItemCommon test target before testing on the dedicated simulator.

Before recording, the intended frames are:

1. Open/close Edit History with at least three text versions, a changed caption and a changed
   attachment. The native navigation transition moves the whole screen together and settles
   without custom overshoot. Labels and bubbles stay aligned and upright; no clipped text or
   duplicate current version. Scroll and open each old attachment; its own snapshot opens.
2. Delete downloaded text, photo, video, voice, video note, document, sticker, contact, location,
   poll, album and service messages, incoming and outgoing. No removal animation or gap in the
   ordinary chat: the same item gains “Deleted”. Its media remains usable after reopening and relaunch.
   Explicit local removal is the path that removes it.
3. Record the toolbar with/without a pinned message, call/player/translation panels, keyboard,
   search and selection; portrait/landscape and light/dark. Every visible panel occupies a distinct
   vertical band. Hide/show each switch while the chat is open. Hiding all four removes exactly
   its 44 pt row; no retained blank strip or overlay on the first message. Icons never clip.
4. Cancel and accept confirmations in a disposable test conversation for both last-message actions,
   clear, block and unblock. Confirm the correct sender/message and inspect the other account.
   An incoming message arriving while confirmation is open must not change the selected target.
   Test an empty chat and offline failure. Verify persistence and isolation across two accounts.
5. Repeat a server deletion and a validation refresh, restart the app, and inspect thread reply
   counts. Exercise both global-ID and channel-ID updates and an offline edit within the same second.
   Confirm ViewOnce/TTL expiry still follows the standard lifecycle.

Record via simctl io recordVideo and extract labelled frames using tools/animation_sheet.py,
with ffprobe timestamps. Inspect every flagged frame and cite actual frame indices/times in the
native verification report. No visual/animation claim is considered verified by the checks above.
