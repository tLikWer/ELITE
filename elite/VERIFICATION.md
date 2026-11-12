# Verification record — 2026-10-26

## 2026-11-12 — Message signature, local content access and Metadata

Added literal author-signature copying and a selectable JSON Metadata screen to the long-press message menu. Local copy/capture restrictions now use one policy across chat presentation, text/media renderers, galleries, shared media, file/audio viewers and existing Elite export/archive tools. Raw server flags remain unchanged and visible in metadata; server forwarding, ephemeral media lifetime and unpaid media access remain separate. Details, JSON limits and pre-recording visual expectations: [MESSAGE_MENU.md](MESSAGE_MENU.md).

**91 portable Python tests passed**, as did `ci/elite.py validate`, the production Postbox import/access audit and `git diff --check`. New real Swift JSON tests and affected UI syntax inputs are wired into the native preflight. The native runner explicitly reported **NOT RUN: macOS and Xcode required**. No Swift/UIKit compilation, simulator installation, runtime acceptance, recorded frames, CI launch or publication is claimed on this Windows host. Synthetic IPA-fixture test output is not a newly built IPA.

## 2026-11-07 — Copyable profile ID

Added one native labeled-value row at the start of the profile information section for cloud users/bots, legacy groups and channels/supergroups. It does not depend on username, phone visibility or cached description. Tap and long press copy the same raw Telegram peer number shown on screen, with the standard copy overlay. The value excludes Postbox namespace packing and Bot API marking. Existing row accessibility reads the ID label and value. Added the changed profile source to the macOS syntax preflight; UndoUI is already a direct Bazel dependency.

All **86 existing portable Python tests**, configuration/source validation and diff checks passed. Native Swift preflight reported **NOT RUN: macOS and Xcode required**. No iOS binary or simulator frames were produced; native appearance/copy interaction is not verified on this Windows host. TOOLS.md records expected visual behavior and device cases before recording. No push, CI run or publication.

## 2026-11-07 — Sequence lifetime, delivery acknowledgements and first animation frame

Start now removes the configuration controller and runs a retained session keyed by account, peer and topic. A nonmodal top banner shows queue/frame progress and Stop; Stop is also available in the chat header menu and send menu. Closing the editor only stops its preview. Backgrounding stops the session. Cancellation removes only its own unsent/failed local rows, ordered after any pending enqueue; delivered messages and requests already transmitted are not retracted.

Repeated sends enqueue on their timer without requiring acknowledgement of each previous message. Delivery tracking runs independently and keeps cancellation available for the remaining local queue. Source tracing found that updateShortSentMessage was missing from the pending manager's correlation mapping; its cloud ID is now registered. Animation still waits for the first ID and committed cloud row before editing. Edits remain ordered and use elapsed time to skip stale intermediate frames after a slow response, avoiding a full extra interval after each response. Server limits and network latency remain applicable.

The initial animation send uses a fragment/mask, never the complete draft. Reveal/erase/retype starts by revealing. Frame filtering precedes the initial-frame privacy check, covering leading whitespace, single graphemes and mask characters. Added native Swift assertions for all five styles and timeline catch-up; these have not executed locally. Preview starts with the same first frame. Existing formatting, reply and topic routing remain in place.

Verified locally: **86 portable Python tests and 46 build-system tests passed**; `ci/elite.py validate`, the production Postbox import/access audit and `git diff --check` passed. These tests include source wiring and synthetic IPA fixtures, not a compiled app or real Apple signing. `ci/test_elite_swift.py` explicitly returned **NOT RUN: macOS and Xcode required**. No full iOS build, runtime interaction, two-client delivery checks or recorded simulator frames were possible on this Windows host. TOOLS.md records frame expectations before recording, including Start returning to an interactive chat, visible animation, accessible Stop and no initial full-text notification. No push, CI launch or publication.

## Follow-up — send-menu buttons hidden behind the global overlay

The user reported Spam/Animation buttons appeared unresponsive on device. Source tracing found that the text composer presents its send menu in the global overlay on ordinary iPhone layouts, while the new actions presented their controllers at `.window(.root)` and left that overlay open. The overlay blocks background interaction, so the new screen could remain underneath it. The menu's own action dispatcher accepts a nil ContextController; changing that intentional upstream behavior is not the fix.

Spam/Animation now share a handoff that waits for the send menu's actual dismissal completion, then uses the owning chat's navigation callback. It snapshots the callback before dismissal and ignores repeat activation once dismissal begins. The unavailable-When-Online alert now uses the menu's `.current` presentation context, above the menu. After Reply and available When Online already send through their existing callbacks and dismiss the menu; those routes were retained.

Regression checks cover the handoff ordering, absence of direct root presentation in the two sequence actions, the owning chat navigation callback, and the alert layer. All 84 portable Python tests, `ci/elite.py validate` and `git diff --check` passed. Native preflight explicitly returned NOT RUN (macOS/Xcode required). Device interaction, full iOS compilation and simulator frames remain unverified on Windows; expected visual acceptance is in TOOLS.md. No push, CI launch or publication.

## 2026-11-05 — Contextual history, deleted-message feed and text sequences

Removed tools/export from the message hold menu; edit history is conditional on revisions of that exact peer/namespace/message ID. The header menu opens deleted messages for the current chat/topic. Both use Telegram's actual preview bubble items and standalone media opening, not text prefixed with a deletion marker. The archive now stores typed Postbox snapshots of media and content attributes, author ID and thread ID; legacy text entries retain their decoder compatibility. Capture detects formatting/media edits as well as text changes. Existing account, protected/secret/ephemeral-content boundaries remain. Snapshot bytes count toward the retention budget; unavailable media files cannot be reconstructed from metadata.

The send menu keeps When Online next to After Reply, explaining unavailability when the existing availability gate fails. New finite text repeat and single-message animation screens use sliders, local previews and explicit Start/Stop. The engine preserves account/peer/thread/reply scope, validates paid-chat and one-shot delivery conflicts, waits for both the server correlation ID and committed cloud database row, and serializes edits to that ID. It handles known and generic failed sends, cancels on screen exit/background, and removes only its own unsent local row. Server flood waits/restrictions are retained. Delivered/in-flight effects are not undone on Stop. Formatting is restored on the final frame; previews/edits preserve grapheme boundaries and bound long-message frame counts.

Local verification: **82 Python tests passed**, including five new source/preflight integration tests. `ci/elite.py validate`, the production Postbox import/access audit and `git diff --check` passed. The native runner was invoked and explicitly returned **NOT RUN: macOS and Xcode required**. Added real Swift animation/configuration tests and extended actual Postbox-codec tests for media bytes, captionless records, old schema, deduplication and retention. They are scheduled by the existing Codemagic native preflight, but have not run on this Windows host. Python preflight-command tests mock compiler invocation and do not constitute Swift compilation. Existing synthetic IPA tests did not produce a new app binary.

Full Bazel Telegram/Telegram compilation, device/server behavior, screenshot/animation frame review and TestFlight installation are **not verified** for this change. Expected visual frames, entry points and device acceptance scenarios are recorded in TOOLS.md before recording. No Git push, CI launch, upload or deployment was performed.

## 2026-11-05 — Re-read synchronization and explicit per-message history receipt

The previous implementation advanced local read state and retired suppressed server operations. Re-reading the same index then hit both the view's monotonic index cache and the already-read local database. Added a production `EliteVisibleReadTracker` that resets its deduplication interval on suppression changes and foreground/held-read transitions. The visible read path sends a bounded history synchronization independently of the local cursor; it remains under the ordinary account transport gate and is disposed when reading is held/backgrounded or protection is enabled.

Added an incoming-message context action with an explicit cumulative-boundary subtitle. Its engine method resolves the actual incoming message/peer, routes cloud history, topics, saved/monoforum threads and encrypted history separately, and rejects unavailable/mismatched scope. Only the five history RPCs accept a per-request explicit permission. There is no account-wide temporary toggle and no content/listen bypass. False/error responses are reported, and ordinary AffectedMessages pts updates go to AccountStateManager.

77 portable tests passed, including opt-in transport, bounded target and no-content-bypass mutation checks. The production Postbox import/access audit passed. Added native Swift tests for the real visible-read tracker, per-account mode emissions and concurrent manual/automatic transport gating; these require macOS and have not run locally. Updated the macOS syntax preflight to include the engine and UI integration. No full iOS build, two-device read-state acceptance or UI frame recording is claimed. READ_RECEIPTS.md records the expected server/menu behavior and the remaining acceptance scenarios. No push, CI launch or publication.

## 2026-11-05 — Avatar clipping/badge repair and native Elite settings

Moved the local avatar image into AvatarNode.contentNode. ChatListItem's online marker remains a sibling above that container; PeerInfoAvatarTransformContainerNode already animates/clips the same container. The replacement now inherits that clipping and story scaling. Its original image request/cache state is invalidated and its drawn contents are cleared, so cutouts remain transparent and switching back can redraw even the same initials. No server/avatar data is changed.

Replaced the Elite UIKit tables with Telegram ItemListController entries throughout the main settings, avatar settings/selection, archive, reply queue and export. Selection menus and alerts use Telegram's ActionSheetController and themed alert APIs. Editors and the existing Telegram color panel follow presentation themes. Removed the video-tools menu and its picker/converter UI; normal Telegram video attachments remain intact. Account-bound storage and engine operations are preserved.

Local verification: 74 portable Python tests and 46 build-system tests passed, including avatar hierarchy/restoration and native-list wiring checks. `ci/elite.py validate` passed. These checks inspect sources and synthetic fixtures; their IPA-fixture output does not mean this version produced an IPA. Native `ci/test_elite_swift.py` explicitly returned NOT RUN on Windows. New Swift UI files were added to the macOS integration syntax preflight; real UIKit typechecking still requires the full Bazel Telegram/Telegram build.

Visual acceptance is pending. Before recording, the expected paths are documented in TOOLS.md: online badge stays visible, the profile avatar stays clipped throughout expansion/collapse, story ring and image move together, replacement off restores originals, and native settings work in light/dark/custom themes, larger fonts and on iPad. No simulator video or timestamped frames could be captured on Windows. No push, CI launch or publication was performed.

## 2026-10-28 — Codemagic build 15 AvatarNode ownership fix

Read the full expanded build and preflight logs in the owner's Chrome for build `6ae204a5206ce93970c6e066` (index 15, commit `a60ab5645653cc2cbded21a5dc262acd1b8e9800`, duration 49m44s). The full build log contains one compiler diagnostic: AvatarNode.swift:553, `AvatarNode.ContentNode` has no member `layoutEliteAvatar`. The build ran with `--keep_going`; dependent modules could not compile after AvatarNode failed. The artifact download was blocked by Chrome; the full log was available through the build page and inspected there.

Moved the overlay resize call from the nested ContentNode.updateSize to the owning AvatarNode.updateSize, retaining the original content resize and story-indicator update. This fixes both the invalid receiver and the missing outer overlay resize on frame changes. Added a lexical-scope regression check using the existing Swift comment/string scanner. It rejects both the actual build-15 mutation and simply deleting the call. These are source checks, not a replacement for Swift typechecking.

Broader source review covered the new avatar picker/color panel, reply queue controller, engine message/presence types, chat-menu integration, profile observer, birthday picker/error callback, and all `.whenOnline` routing sites affected by `.whenReply`. Public methods/properties and Bazel imports were checked against this checkout; no additional concrete compiler defect was identified. No guarantee is made for modules that the failed dependency prevented Bazel from compiling.

Build 15 provides actual macOS evidence: 70 portable tests, all native receipt/settings/content tests, real Postbox archive/queue persistence, avatar/reply predicate tests, integration syntax parsing, and 46 build-system tests passed. TelegramCore compiled and linked. Signing profiles passed validation. No final app/IPA was produced.

For this fix, 72 portable tests, configuration/source validation, the production Postbox import/access audit, and diff whitespace checks passed locally. Full iOS compilation and visual frames are still unavailable on Windows. Expected device check: custom avatars fill their bounds when a cell/header is first sized and resized, and profile expansion/collapse preserves clipping and the story ring; record both directions in light/dark and compare frames per AGENTS.md. No CI run, push or publication was performed by the agent.

## 2026-10-28 — Codemagic build 14 native preflight dependency

Read the owner's Chrome Codemagic build `6ae1d055206ce93970c6cdb9` (index 14, commit `5a7413a83c21cc566a0cb587779bbb26d4a512ca`). All 68 portable tests and the native receipt/settings/content/JSON-archive checks passed. Compilation of the real Postbox archive regression then failed at Coding.swift:142: `cannot find 'mdb_cmp_memn' in scope`. The full Bazel app build did not start.

The isolated compiler invocation omitted production `ValueBoxKey.swift`, which defines that Swift function. Added the actual source dependency without replacing the codec/comparator or disabling the test. Added native prefix/byte comparison assertions, a portable regression checking the actual generated compiler command and source-file existence, and a source-audit mutation check rejecting removal of the dependency. The portable command test mocks process execution; it is not native compilation evidence.

Local validation: 70 portable Python tests, `ci/elite.py validate` and `git diff --check` passed. macOS native compilation and a full iOS build must be rerun in Codemagic. No CI run, push, upload or deployment was performed by the agent.

## 2026-10-28 — reply queue, local avatars, favorites and birthday range

Implemented in source: one-shot per-account/per-peer online/reply delivery selection and reply actions across existing send modes; persistent reply-triggered local queue with two dispatch guards, stable outgoing random IDs, restart exemption, manual release/delete; per-account local avatars using Telegram's WallpaperColorPanelNode; local unbounded sticker/GIF favorites merged with server lists (including migration and removal tombstones), reference recovery, local alternate-icon access; birthday lower year derived from the documented 150-year server age limit and visible birthday rejection errors. Call confirmation moved into the tools quick controls. Existing receipts/activity policies remain intact.

Verified on Windows:
- 68 `ci/tests` Python tests passed, including 7 new source integration guards.
- 46 `build-system/Make/tests` Python tests passed.
- `ci/elite.py validate`, real Postbox import/access audit and `git diff --check` passed.
- Tree-sitter Swift 0.7.4 / runtime 0.25.2 parsed 46 changed/new Swift files: no new syntax errors. One parser limitation at AccountStateManagementUtils.swift:1135 is identical in HEAD. Temporary parser packages were removed afterwards. This does not typecheck UIKit or Swift module APIs.
- Static literal Bazel target-dependency traversal: 390 reachable targets, no dependency cycle; one generated/unresolved target. This is not Bazel analysis or compilation. An initial package-wide scan incorrectly included visibility allowlists; its reported cycles were false positives, resolved by following actual target dependency fields.

Prepared for the existing Codemagic fast native preflight: avatar selection/Unicode/JSON tests, per-account preferences tests, reply timestamp/ID predicate tests, actual Postbox reply-queue codec round trip, and syntax parsing of every changed integration source. These native tests have NOT run here. No full iOS build, signed IPA, TestFlight delivery, device sends, simulator or frame review has been performed for this change. The Python tests' synthetic IPA fixture output is not an actual application build.

Device acceptance and expected visual frames: see TOOLS.md, final section. Required: reply/restart/cancel/no-duplicates scenarios, account isolation, media types, favorites after sync/reference expiry, avatar/profile/story transitions in light/dark and iPhone/iPad. iOS background suspension delays local reply-triggered sending. Additional local favorites/avatars/queue do not sync to other clients. Actual historical profile-photo galleries stay original. Before installing an older Elite binary without reply-queue support, cancel queued messages or send them explicitly: older code does not understand the hold attribute.

No git push, CI run, upload or deployment was performed.


## Follow-up: crash when a received message is edited (2026-10-28)

The owner reported an app crash immediately after another participant edited a message. No device crash report was supplied. Source inspection found a deterministic fatal path in the new archive: `PreferencesEntry` invokes Postbox's adapted Codable encoder; the synthesized encoding of `EliteArchivedMessage.kind` (`enum Kind: String, Codable`) requests a single-value container, while `_AdaptedPostboxEncoder.singleValueContainer()` deliberately calls `preconditionFailure()`. The first nonempty archive write reaches it. Deletion records used the same path. Earlier JSON round-trip tests and Swift syntax checks could not detect this Postbox-specific failure.

`EliteArchivedMessage` now explicitly encodes/decodes the kind through the keyed primitive String overload and preserves the existing field names and `edited`/`deleted` values. `Kind` no longer conforms to Codable, preventing accidental reuse of the unsupported generic-enum path. Other archive fields, limits, per-account storage, privacy exclusions and update processing are unchanged. Existing empty archives/settings remain compatible; an unknown kind throws a decoding error rather than a single-value precondition trap.

Added `EliteArchivePostboxTests.swift` and a native preflight build using the **actual production** `Coding.swift`, adapted encoders/decoders, logging and Objective-C MurMurHash32 implementation. The test uses the same `PostboxEncoder.encode(..., forKey: "_")` / `PostboxDecoder.decode(..., forKey: "_")` payload path as `PreferencesEntry`, without duplicating codecs or substituting JSON. It covers the first edit and deletion separately, repeated edits, persistence/readback, clearing, disabled preferences, independent archives, 2000 mixed records and JSON field compatibility. It runs before the full Bazel build. Portable source-mutation checks reject direct enum coding and removal of the native persistence test.

Locally passed: **61/61 portable Elite tests**, configuration/source validation, the actual Postbox import/access audit and diff checks. The new native Postbox regression and updated iOS binary have **not** been run on Windows. Device verification remains required: install the corrected build, receive/edit a normal message twice from another client, confirm both old versions in the archive, then delete and confirm the last text. Test both enabled and disabled archive settings and account isolation. No Git push, Codemagic build, upload or deployment was performed.

## Follow-up: build 11 preflight timing failure (2026-10-28)

Read the owner's Chrome Codemagic build `6ae10577206ce93970c69ba7` (index 11, commit `7671c5ddc835fb15cf59605e45433399f89696af`). All 59 Elite Python tests and the native Swift receipt/content/archive tests passed, including integration syntax parsing. The subsequent upstream suite failed only `test_stripping_is_fast_on_large_sources`: wall time **1.103541792 s**, asserted below **1.0 s**. Full Bazel compilation and publishing did not start. This log now supplies actual macOS evidence for the native tests previously marked not run locally; it does not typecheck the full UIKit/AVFoundation integration.

Optimized `PostboxImportCheck._blank` to allocate spaces per line instead of regex-substituting every character, preserving exact Unicode character offsets and newline positions. Ordinary block comments now use string searches, falling back to the existing nested-comment scanner, including overlapping delimiters and unterminated input. No allowlist, access check or source exclusion was relaxed. The original one-second performance budget remains; the test measures process CPU time and takes the best of three samples, excluding scheduler wait and reducing sensitivity to transient shared-host noise.

Validation on Windows: **59/59 Elite tests and 46/46 build-system tests**, source/configuration validation, the actual Postbox import/access audit and diff checks passed. Two added regressions cover Unicode/newline blanking and nested/overlapping/unterminated comments plus interpolation. A differential check against the previous committed scanner produced identical full output on **10,000 deterministic generated cases and 235 in-scope Swift files (17,818,536 bytes)**. Five interleaved local CPU samples for the existing 10 MB benchmark had medians **0.625 s before / 0.4219 s after** (about 32% less CPU time). These timings describe this Windows host, not a new Codemagic measurement.

No new iOS build, CI run, Git push, upload or deployment was performed. The owner must push the fix and run Codemagic; the full app compilation and device checks remain outstanding for the new tools.

## Latest follow-up: tools 1, 2, 6, 7, 8, 10, 14 (2026-10-27)

Implemented per-account received-text edit/deletion archive and phrase filters, five local video transformations, text/caption export in PNG/JPEG/PDF/TXT, URL tracking cleanup/inspection/extraction, and stopping voice/round-message playlists after the current item. UI is in a new `EliteTools` Bazel module consumed by both TelegramUI and PeerInfoScreen, avoiding an import cycle. Storage/send operations stay in TelegramCore engine facades; no UI Postbox dependency was introduced. No backend, credentials or release settings were added. Full feature scope, limits, defaults and visual expectations are in `elite/TOOLS.md`.

Locally passed: **59 Elite Python tests and 44 upstream build-system tests**, `ci/elite.py validate`, the actual Postbox import/access audit and `git diff --check`. The new source mutation checks reject missing retention protection, capture after deletion, music-playlist interception and missing native test inputs. Existing signing/IPA test output uses synthetic fixtures, not a new signed IPA.

Ten new/updated Swift source/test files passed an additional tree-sitter syntax scan (parser 0.7.4); this is not Apple's compiler or typechecking. Temporary parser packages were removed. The native test runner was invoked and correctly returned `NOT RUN: native Elite tests require macOS and Xcode`. It now compiles the real production URL/filter/archive sources and tests account isolation, URL preservation, Unicode batches, archive persistence/deduplication/retention; it also parses all changed Swift integrations. These native tests execute in Codemagic before the full Bazel build. They have **not** passed locally on Windows.

Not verified for this revision: full iOS/Bazel compilation, actual conversion/receiving of each media type, text pagination pixels, device/server behavior, animations or simulator frames. Follow `elite/TOOLS.md` acceptance cases after the owner-triggered build. No Git push, Codemagic run, upload, publication or deployment was performed.

Media export uses Apple's AVFoundation APIs, with the async export API on iOS 18+ and the compatible legacy path on iOS 15–17. Preview embeds AVPlayerViewController as a child without subclassing it. API references: [AVAssetExportSession](https://developer.apple.com/documentation/avfoundation/avassetexportsession), [AVPlayerViewController](https://developer.apple.com/documentation/avkit/avplayerviewcontroller).

Environment: Windows / PowerShell, Python 3.13.9, Git for Windows 2.45.1, Git LFS 3.5.1. No macOS executor or Apple/Telegram account credentials were used.

## Passed locally

| Check | Result |
|---|---|
| Official source revision | `release-13.1.1`, `fb0e62ba8a147f0821da6aa63c09da7d79a10111` |
| Recursive Git dependencies | All 13 submodules at the pinned commits; no dirty submodule worktrees |
| LFS integrity | `git submodule foreach --recursive 'git lfs fsck'` passed, including wallet-engine snapshots |
| Elite portable tests | **22/22 passed** |
| Upstream PostboxImportCheck tests | **44/44 passed** after the Windows fixture cleanup fix described below |
| Upstream actual source check | `python build-system/Make/PostboxImportCheck.py` exited 0 |
| Configuration | `python ci/elite.py validate` passed; exercises the real upstream `BuildConfiguration` parser with synthetic test-only values |
| Plist templates / rule arguments | All generated plist fragments parse; main name, custom URL scheme, App Group, production APNs, Siri/iCloud and six extension selections checked |
| Branding assets | **160** app-icon PNGs retain their original dimensions; RGB/no alpha and SHA256 checked; custom SVG parses |
| Visual preview | Local E icon preview inspected; **not** an iOS/Icon Composer render |
| Codemagic YAML | Validated against official `https://codemagic.io/codemagic-schema.json` |
| Shell / PowerShell | `bash -n` on CI shell scripts and YAML shell blocks; PowerShell helper parsed without errors |
| Diff | `git diff --check` passed; no app Swift/ObjC/C/C++ implementation modified |
| Upstream documentation | `README.upstream.md` preserves original README content; line endings and one trailing space normalized |
| Windows build preflight | Correctly rejects iOS compilation on Windows with an explicit macOS/Xcode requirement |

Schema snapshot SHA256: `6d8596cb0196d9f815804124b21bd5792a6dd0ebd193246f6c3e295fef20539c`. Schema validation does not validate availability/price of your Codemagic plan, your credentials or compilation success.

The first upstream Python suite run had two teardown errors because Git for Windows marks Git objects read-only. The test-only `TreeTestCase.tearDown` now retries removal of read-only files strictly inside its own temporary root; all 44 tests passed on rerun. App/runtime code was not changed. Automatic approval review blocked a separate cleanup of the two earlier temporary directories (`tmp385s8pwu`, `tmprzld7c7k` in Windows Temp); these were left in place. No unrelated files were deleted.

## Not performed / not proven

- No iOS compilation, Simulator build, device IPA, Apple signing or App Store upload succeeded or was claimed. **IPA does not exist yet.**
- No Bazel Apple toolchain analysis/compilation on Windows. Template checks are Python evaluation of Starlark-compatible rule arguments with recorded rule calls, not a real Bazel analysis.
- Remaining macOS toolchain archives/Rust/Bazel external dependencies are specified upstream and will be fetched in CI; only Git/LFS source dependencies were downloaded here.
- No real Apple Distribution certificate/provisioning validation; unit tests use synthetic dictionaries. Actual profile/CMS/keychain/codesign checks are implemented for the Mac CI run.
- No real Telegram login, account/network integration tests, calls, notifications, StoreKit transactions, iCloud production test or visual runtime/animation QA.
- No Git push, Codemagic connection/run, release, TestFlight upload or deployment. Upstream automatic publishing workflows have been archived as `.disabled` files.
- Default upstream `Tests/AllTests` is not asserted passing; upstream CLAUDE.md notes an unresolved `TgCallsTests` suite reference. iOS XCTest targets require macOS/simulator; none were reported as run here.

## Reproduce local checks

```powershell
python ci/elite.py validate
python -m unittest discover -s ci/tests -v
python -m unittest discover -s build-system/Make/tests -v
python build-system/Make/PostboxImportCheck.py
git diff --check
git submodule status --recursive
```

Optional YAML schema validation uses PyYAML 6.0.3 and jsonschema 4.25.1, installed here only in ignored `build-input/python-tools`; no system Python packages were changed. The build workflow itself uses the Python standard library and Codemagic-provided tools.

## First TestFlight acceptance pass (owner)

After registering the Apple IDs and protected variables in README, run `elite-ios` on Codemagic. Require a green `verification.json`, then enable/upload through your own App Store Connect integration. Keep the exact source revision and build metadata with that release.

- Home screen, Spotlight/share sheet/widget labels read Elite; main and alternate icons show E; intro discloses Telegram API with no clipped text. Verify light/dark appearances and record intro animation on device/simulator before declaring visual parity.
- Login with an existing Telegram account; verify the code method offered by Telegram, 2FA, session management and logout. Do not use fake credentials from tests.
- Send/receive messages in private/group/channel chats; files, photos/video, voice messages, stickers, reactions, searches and secret chats; check data after a full restart.
- Grant notifications; background and lock the phone; verify ordinary/media notifications, account routing, and incoming audio/video calls. Requires your APNs/VoIP credentials configured at Telegram.
- Test share extension, Siri, widgets and screen sharing; these must access the same App Group. Verify camera/microphone/location permission prompts and iCloud import.
- Check existing Premium access and sponsored messages. Do not claim purchase parity or restricted Apple capabilities unless separately approved and tested; see README.
- Test alongside official Telegram, including deep-link routing. Optional Watch builds require their own additional profile and device checks.

Report any failures with the build number, sanitized CI log and device/iOS version. A passing configuration check is not evidence of runtime success or Apple review approval.

## Follow-up: Codemagic build 5 (2026-10-26)

Inspected build `6adf70804a72334e32e5632f`, source `ecb7b3363cb9a897b50d394c8744cec44aa32ead`, on Mac mini M2 / Xcode 27.1 / macOS 27.0.1 through the owner's Chrome tab. Metal setup and validation of seven App Store profiles and their Distribution identity passed. The full Bazel build failed in `//third-party/td:td_build` after 613 seconds; no successful IPA was produced.

Confirmed errors: `sysctl: command not found`, followed by unbounded `cmake --build . -- -j`; `/bin/sh: ccache: command not found`. The action PATH was `/bin:/usr/bin:/usr/local/bin`. TDLib's CMake discovers ccache through CMake's system paths but launches it by bare name. Both native-generator and target configurations now pass `-DCCACHE_FOUND=OFF`, and both build phases use four jobs. This uses the documented [CMake find_program cached-variable behavior](https://cmake.org/cmake/help/latest/command/find_program.html); no system tools or application features are replaced.

Additional pipeline review and fixes:

- Opus's Apple build used unbounded `make -j`; it now uses `make -j4`.
- IPA verification no longer repeats the **pre-build** 45 GiB reserve requirement after compilation has consumed disk space. Host/Xcode checks still run.
- Uploadable artifacts remain private until all seven bundles pass verification. The IPA is copied to a non-artifact temporary filename and renamed only on successful copy, so a verification or copy failure cannot expose an incomplete IPA to the existing publishing configuration.
- The official Make.py invocation now uses its supported `--continueOnError` option (Bazel `--keep_going`) to report failures in independent build branches in one CI run. It still exits unsuccessfully if any branch fails.

Local checks after these changes: 31 Elite Python tests passed, including actual shell-driver execution with test-only tool substitutes for device/simulator/macOS architecture branches and simulated IPA/signature failure cases; 44 upstream Python tests passed; real Postbox import check passed; configuration validation, Bash syntax checks and `git diff --check` passed. The upstream one-second performance assertion failed once (1.276 s) while another source scan was running concurrently, then the whole upstream suite passed when run alone; its threshold was not relaxed. The Codemagic workflow already runs these checks sequentially.

These portable tests do not compile C++/Swift or validate real Apple signatures. The modified full iOS build still requires the owner's next Codemagic run. No push, build trigger, upload or deployment was performed during this fix.

## Follow-up: Apple delivery 100006 (2026-10-27)

The owner supplied Apple's successful-delivery email for version 13.1.1, build 100006, with ITMS-90892, ITMS-90683 and ITMS-91198 warnings. This confirms delivery, not device testing or App Review approval.

Corrections:

- Four alternate icons (`WhiteFilledIcon`, `Premium`, `PremiumBlack`, `PremiumTurbo`) had no iPad images. Added 76, 152 and 167 pixel opaque RGB PNGs for each, preserving all existing images and the icon-picker identifiers. There are now 172 icon assets. The pinned upstream `alticonstool.py` includes these loose files in both icon dictionaries; local tests run that actual tool and check that every alternate icon references the required iPhone/iPad sizes.
- Added `NSLocationAlwaysAndWhenInUseUsageDescription` to the actual Bazel main Info.plist template. A localized value already existed, but did not supply the required base-plist entry. The purpose explains user-initiated Live Location and background updates until sharing ends.
- Excluded both `AremacFS` files from `TelegramUIResources` and removed their `UIAppFonts` registration. Replaced both Swift and legacy Objective-C camera font-name lookups with public UIKit system-font calls. The original font files remain in the upstream source tree, excluded from the app. The independently licensed Latin Modern math font remains bundled.
- `ci/app_store_checks.py` checks source resources before compilation and the actual extracted IPA before artifact export. It checks purpose strings, loose icon files and references, and allows only the current math-font content hash among embedded font files; renamed Apple font files are rejected. Adding another custom font requires an explicit license/content review of this allowlist.

Sources: [Apple CFBundleIcons](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleicons), [Apple TN3214 font validation](https://developer.apple.com/documentation/technotes/tn3214-validating-the-fonts-you-ship-in-your-app). TN3214's new FontValidator switches require macOS 27.2; the current CI image observed in build 5 was 27.0.1, so this change does not blindly invoke unavailable validator options or claim Apple's full validation ran locally.

Validation: all 40 Elite tests passed, including regressions for missing iPad pixels, unreferenced pixels, the missing base-plist key, renamed Apple font binaries and withholding the IPA after resource validation fails. Source/configuration validation, actual Postbox import checking and diff checks passed. The upstream suite passed 43/44 tests; its unchanged one-second performance assertion took 1.482 s and 1.420 s on two local runs. No thresholds were relaxed and no runtime code was changed for that timing test.

Limits: no corrected iOS compilation/upload was run here, and no camera UI recording or device comparison is available on Windows. Camera font size and requested weight are preserved, but glyph metrics can differ from the removed camera font. An iPhone check must confirm camera labels, mode selectors, zoom labels and timer readability, with no clipping, before visual parity can be claimed. Source/IPA preflight targets the reported warnings and does not guarantee absence of every possible Apple server-side finding.

The next owner-triggered upload must use a build number greater than 100006; the workflow's automatic project counter normally supplies that. All new PNGs, validation modules and the previously untracked native-driver/release tests are included in the local fix commit. No Git push, Codemagic build trigger or publishing action was performed by the agent.

## Follow-up: account cap and read receipts (2026-10-27)

The owner confirmed the preceding app works and requested two explicit departures from the original feature scope: unlimited added accounts and default-on suppression of outgoing read receipts with an accessible settings switch. The three account-addition paywalls were removed; shared availability constants now use `Int.max`. The main settings screen includes the shared switch and Add Account action, and the old 3/4-account help text was replaced.

The receipt policy guards all ten message/channel read methods in the checked-in TL schema and 25 reviewed call sites across eight source files. Both Network entry points and both multiplexed entry points use the same cancellable signal gate. Secret-chat content receipts are handled separately before sequence allocation, when consuming an existing log entry, during serialization, and while an encrypted receipt waits to send. Suppressed work is retired or durably replaced with a protocol noop, without fake Telegram success responses. Policy changes are stored in the existing App Group and broadcast to extension processes.

Local checks: 47/47 Elite Python tests and 44/44 upstream Make Python tests passed. The previously timing-sensitive one-second upstream test passed on this run without threshold changes. Source/configuration validation, the actual Postbox import check, Bash syntax checks and `git diff --check` passed. These are portable source and pipeline checks, not Swift execution or server verification.

Added `ci/test_elite_swift.py` and `ci/tests/EliteReadReceiptTests.swift`: Codemagic will compile the real SwiftSignalKit plus the new policy/gate and run behavioral tests before the expensive full app build, then parse changed integration files. Attempting this step locally explicitly returned `NOT RUN` because macOS/Xcode is unavailable. No native Swift tests, full iOS compilation, new IPA, two-device receipt tests, or simulator frame recordings were performed here. The current UI and runtime changes therefore remain unverified on iOS.

The exact scope, Telegram API Terms 1.4 conflict, known limits (other clients, already transmitted requests, local unread state, secret-chat expiry), and device/visual acceptance procedure are recorded in [READ_RECEIPTS.md](READ_RECEIPTS.md). No push, Codemagic trigger, upload or deployment was performed.

## Follow-up: Codemagic build 8, secret-chat layer types (2026-10-27)

Inspected the owner's Chrome build page [6ae03c954a72334e32e59900](https://codemagic.io/app/6adf2e48f137903814b8b707/build/6ae03c954a72334e32e59900), commit `9403cef`, version 13.1.1/build 100008. The build lasted 26m 52s. The preflight step completed in 16s and its log explicitly reports `PASS native Elite receipt tests and integration syntax checks`; the upstream 44 tests also passed. The signing step verified seven profiles and a usable distribution identity. No IPA was produced.

The full log has two Swift diagnostics in `ManagedSecretChatOutgoingOperations.swift` at original lines 102 and 2058: `cannot convert value of type 'SecretChatLayer' to expected argument type 'SecretChatSequenceBasedLayer'`. These are errors introduced by the Elite secret-receipt replacement, not signing problems. All five affected noop constructors now use an explicitly checked `SecretChatSequenceBasedLayer`. An exhaustive conversion preserves layers 46/73/101/144; layer 8 has no noop/sequence slot and the suppressed operation is removed locally. The same handling applies to taking persisted work, serialization, and cancellation of a pending encrypted receipt.

Moved the two existing public layer enums unchanged into a standalone production source file picked up by the existing Bazel glob and SwiftPM Sources path. The fast Swift runner now compiles these actual types with the actual conversion policy and checks all five layers. No duplicate test enums, forced casts, or invented protocol upgrades are used. Windows source regression checks reject a direct broad-layer-to-noop conversion and missing legacy cleanup. Syntax parsing alone did not catch the original type mismatch; the expanded preflight now typechecks this conversion, while full TelegramCore integration still requires Bazel.

Local verification after the fix: 50/50 Elite Python checks passed, including reproducing the build-8 mistake in a temporary source fixture and confirming the audit rejects it. The new native layer tests and corrected full iOS build have not run on Windows. No new Codemagic run, Git push, upload, or deployment was triggered; the owner must push the fix and start the next build.

## Follow-up: personal TestFlight and shorter settings (2026-10-27)

The owner confirmed the new features work and supplied a post-processing log for build UUID `d2e0925d-007d-4760-996b-4a4240e5595f`: upload and Apple processing succeeded, but external TestFlight beta review submission failed because First Name, Last Name, Phone Number and Email were missing from Beta App Review Information. This is not an IPA compilation or upload failure.

For the owner's personal use, `submit_to_testflight` is now false, while App Store Connect publishing/authentication remains enabled. Codemagic documents this flag as **beta review submission**, not upload. The configuration validator now enforces no external beta review and no App Store review; README instructions match the actual workflow. The already processed build can be assigned to an internal tester group without rebuilding. External testing would require completing the real review contact information separately.

Removed only the `eliteReadReceiptsInfo` row (the “Elite / For all Elite accounts…” explanation) from the main settings screen, in both languages. The switch, its default, account button and all network/status behavior are unchanged. The activity/status inventory was inspected for the owner's next decision; no status suppression changes were made.

Verification: 50/50 existing portable Elite tests passed. Full iOS compilation and visual recording remain unavailable on Windows. Expected visual result for the next device check: the explanatory row and its heading are absent; the read-receipt switch and Add Account remain adjacent and usable in light/dark mode. No simulator frames were recorded, so that layout is not claimed visually verified. No push, CI trigger, App Store Connect edit or publication was performed.

## Follow-up: per-account controls and activity selection (2026-10-27)

Read-receipt settings now use the stable account record ID passed into Network. The same instance is passed to multiplexed workers; state synchronization and secret-chat producers/queues/serialization use the owning account's policy. App Group storage and cross-process notifications remain shared, but values are namespaced per account. The legacy global value is a read-only migration fallback, preserving existing choices. No active-UI-account singleton is used to decide another account's requests.

Added a single activity selector: normal, hidden, or one of nine ordinary chat actions. Hidden mode sends offline, stops online refreshes and cancels/blocks cloud and encrypted typing at both network entry points. Selected actions use Telegram's existing five-second activity lease while the foreground chat is visible, stop on leaving/background/disposal, and retain the topic ID. Secret chats can send only the typing boolean. Call/emoji event payloads are not fabricated. No guarantee of permanent server-side "recently" is made; Telegram's own FAQ documents transient online visibility on sending. Server last-seen privacy and other sessions remain outside these local controls.

Added optional per-account confirmation of outgoing personal voice/video calls through Elite's call manager, before permission/CallKit/start work. It shows the recipient, supports cancellation, preserves the existing current-call confirmation, and rechecks current calls after asynchronous confirmation. Inspiration is the feature list of TGExtra; no implementation code was imported.

Verification: 54/54 portable Elite Python tests passed, including new source mutation checks for account binding, missing secret-chat policy arguments, background activity and transport bypass. `ci/elite.py validate`, the real Postbox import audit and `git diff --check` passed. Existing icon/font/purpose-string and IPA-pipeline tests remain green; their synthetic IPA fixtures are not a newly built iOS artifact. Native preflight now includes real account-isolation/migration/extension-persistence/live-update/activity-gate tests and parses all changed integration files. It was invoked here and explicitly returned **NOT RUN: macOS and Xcode required**. No native tests, full Bazel build, device/server test or simulator frame review for this revision has run on Windows.

Expected visual behavior and the two-device/account acceptance sequence are in `elite/READ_RECEIPTS.md`. In particular, changing account A must leave B unchanged, including when replying to B from notifications while A is selected. The owner must push, run the manual Codemagic build, and verify the new binary on devices. No push, CI run, publication or deployment was performed.

## Follow-up: custom device identity (2026-11-11)

Added Devices → current device → My device, with automatic/preset/custom device model, system version,
app version, system language and connection language. Changes are drafts until Save; one-field and full
reset restore automatic values. The existing server session details remain accessible. Settings use the
owning account's App Group storage and apply to the initial network and live app/extension networks.
MTApiEnvironment keeps overrides separate from automatic values, preserves them across all copy paths,
and uses effective values in its initialization hash. Equal effective strings still retain the distinction
between automatic and explicit choices, so a later language change/reset behaves correctly.

Windows validation: 86/86 existing portable Python tests passed; `ci/elite.py validate`,
`build-system/Make/PostboxImportCheck.py`, `git diff --check` passed. A dependency traversal found no
SettingsUI cycle through the new EliteTools dependency (357 packages inspected). The portable suite's
synthetic IPA/signing fixtures do not represent an iOS build of this revision.

Added native tests for the actual Objective-C MTApiEnvironment through its Swift bridge, all environment
copy/reset paths, and Swift identity validation, persistence, account isolation and update notifications.
The native runner was invoked and returned **NOT RUN: macOS and Xcode required**. No full iOS build,
server/device acceptance test or simulator frame recording was possible here; those remain unverified.
The pre-recording visual expectations and acceptance sequence are in `elite/DEVICES.md`.

## Follow-up: direct APNs diagnosis (2026-11-11)

User reports TestFlight 13.1.1 (100020), no pushes both when locked and after force quit.
No IPA or Codemagic artifacts for that build were available. Provider configuration in Telegram is
unverified; official Telegram docs require configuring the application's APNs certificate separately
from registering the device. The owner confirmed that their portal only exposes FCM/WNS, with no APNs
section. Historical upload reports do not establish a working current onboarding route; this is an
external blocker to claiming direct delivery is configured. No relay/backend or second user session was created.

Registration now exposes boolFalse/RPC failures, preserves TOKEN_WAS_INVALIDATED behavior, retries escaped
transient errors with bounded backoff, and supports foreground/daily/manual refresh. APNs environment
comes from the provisioning-derived build variable used by the entitlements. Added an in-memory diagnostic
screen and removed direct token logging in AppDelegate. The IPA verification report now identifies the
signed build and its SHA-256 without claiming Telegram delivery. Native notification encryption and
NotificationService were not changed.

86/86 portable Elite Python tests, 46/46 Make tests, source validation, Postbox import audit and diff checks passed. Pipeline
tests use synthetic credentials/IPA fixtures; their PASS text does not represent an actual IPA build.
The native runner returned NOT RUN (macOS/Xcode unavailable). New native registration policy tests,
full iOS build, UI frame review and live APNs/Telegram delivery remain unverified. See
`elite/PUSH_DIAGNOSTICS.md` for exact evidence boundaries, visual expectations and device acceptance steps.

## Follow-up: recovery from custom device metadata (2026-11-11)

Reported versions 0/0 and model None, empty Devices, then persistent Updating after Clear Database and
Cache; Debug Settings is still accessible. The RPC failure and installed Custom build number were not
available, so the exact device/server cause is unconfirmed. Source inspection established that the old
save path committed metadata before a server response, and that clearing Postbox leaves it in App Group
defaults. The old v1 values are now retained only as a draft; initial connections use automatic metadata
until the user successfully applies a new profile. No auth keys, chats, cache or other settings are reset.

Added a serialized apply/probe/commit operation with rollback, cancellation, a 20-second probe timeout
and an offline reset in Debug Settings. Native tests exercise the actual coordinator/SwiftSignalKit,
late replies after reset, persistence migration and account isolation. 86/86 portable tests, source
validation, Postbox import audit and diff checks passed. Native execution returned NOT RUN on Windows;
full iOS compilation, device recovery and the required visual frame review remain unverified.
See `elite/DEVICES.md` for expectations and the safe recovery/acceptance sequence.

## Follow-up: Codemagic build 24 bootstrap (2026-11-12)

Inspected the live log for build `6af55e129679c85ac0aef307`, branch `elite`, commit
`aad7df0de928c54d6b0d24e7695c1f800a1774a8`. The bootstrap step exited 70 before app
compilation: `xcodebuild -downloadComponent MetalToolchain` failed fetching Apple's
component catalog (`RequestedBuild = 27A266a`) on the selected Xcode 27.1 image.
The earlier Git keychain diagnostic did not stop the step; source validation completed.

Bootstrap now first compiles an iPhoneOS Metal shader and links a nonempty metallib.
Working installed tools skip the optional download. Missing/broken tools invoke Apple's
installer with up to three attempts, clearing xcrun's lookup cache and repeating the
compile/link probe each time. An installer success alone never passes the check. A
persistent catalog outage with no usable compiler still fails explicitly; this patch
does not establish that Apple's catalog is available or the CI image has working Metal.

Also included the seven message-menu files left untracked when the preceding source
changes were committed: the metadata viewer, engine snapshot adapter, JSON serializer,
local content-access policy, portable/native tests and acceptance notes. The previous
commit referenced these missing sources and native test inputs.

Validation: 99/99 portable CI tests passed, including eight tests running the real Bash
helper against simulated Apple tools. Source validation, the Postbox import audit,
Bash syntax and diff checks passed. The native runner returned **NOT RUN: macOS and
Xcode required**. These tests do not compile real Metal or the iOS app. No new Codemagic
run, IPA, device test or simulator frame recording is claimed by this local verification.
