# Elite Automations

## Implementation map

The existing systems remain the owners of their behavior:

| System | Existing implementation | Automation integration |
| --- | --- | --- |
| Anonymous Mode | `EliteReadReceiptSettings.isEnabled`, network receipt gate | Read/write the same account setting; observe changes from all entry points |
| Spam and EditAnimation | `EliteTextSequenceConfiguration`, `TelegramEngine.Messages.runEliteTextSequence` | One adapter, bounded execution, no independent send/edit loop |
| PRIVATE CHAT BUTTONS | `EliteChatQuickActionsPanelNode`, `ChatControllerEliteQuickActions` | Keep built-in actions; add user workflows to the same header panel |
| Avatar customization | `EliteAvatarStyle`, `EliteAvatarImage`, `AvatarNode`, `PeerAvatar` | Per-peer presentation overrides resolve through the existing avatar renderer |
| Other local options | `EliteReadReceiptSettings` | Expose supported options through typed descriptors |
| Sending | TelegramEngine / existing pending-message manager | Preserve Telegram permissions, delivery, receipt policy and account ownership |

The implementation is split into a Foundation-only `EliteAutomation` library (declarative model,
registry, evaluator, interpreter, store, history), a TelegramCore service (account/event/action adapters),
and the existing EliteTools/TelegramUI presentation layers. The native editor and buttons share the same
workflow model. Unsupported capabilities must not appear as executable actions.

The native Automations entry is in Elite Tools. Its library provides folders, search, a shared nested
block editor, audience presets, typed Magic Variables, undo/redo, drafts, permission review, previews,
history, schedules, buttons and twelve editable disabled examples. Contacts/strangers/bots and selected
or excluded peers use real event fields and Telegram's selector. There is no raw-ID or JSON editor.

Current-chat snapshots supply contact state, unread counts, archive state and available presence.
The corresponding change triggers explicitly monitor the open chat, not every peer in the account.
Presence expiry updates locally; this does not reveal presence hidden by Telegram. Message events
keep the event chat distinct from the currently open chat. Navigation and observed state changes carry
the initiating action's causal chain when the expected transition is observed.

## Execution and storage contract

Definitions, drafts, variables, and history are local and account-scoped. Imports are reviewed before
installation and remain disabled until enabled by the user. Test runs do not call action adapters or
write persistent variables. Runtime budgets limit execution, recursion and network work, not the number
of saved user definitions. A run interrupted by process death must not automatically replay network actions.

Incoming-message events come from committed state replay rather than notification visibility, so a muted
chat remains eligible. The service rejects old replayed messages by the workflow's expiry policy. Modal
presentation over a chat is not a chat-close event. A true switch carries previous/current chat context.

`message.sent` observes confirmed sends from this device's pending-message queue, including albums;
it is not inferred from opening history or syncing another device. Local pending IDs preserve the
automation's causal chain across delivery and process restart, so a send cannot retrigger its own
automation. Local typing start/stop uses the existing activity snapshots and timeout behavior without
changing Anonymous Mode's network suppression. General remote message-edit events are not exposed.

Telegram's existing send facade does not expose an exact `FLOOD_WAIT` duration. It continues to own
Telegram backoff and pending delivery; the automation adapter reports errors without retrying the action.
The generic engine supports a durable `EAError.floodWait` pause for adapters that can supply that value,
and independently reserves network-operation quotas across app restarts.

Test runs can execute an unsaved editor draft without replacing an enabled saved workflow. They never
invoke host actions; host-dependent outputs remain unknown unless an explicit preview value is supplied.
This is a trace of local control flow, not evidence that Telegram would accept a simulated operation.

Automation exports include statically called workflows and remap internal action results and button
references on import. They exclude account variables, outgoing-message origins and execution history.
Device-local media templates are not embedded in the interchange package; import validators reject
missing or unresolved template references instead of installing an apparently runnable send action.

## iOS availability

No background mode, entitlement, signing identifier or APNs integration is added by this subsystem.
The engine runs while the app has execution time. Scheduled work is evaluated when the app is running;
missed work follows its explicit freshness policy. It does not promise a continuously running timer or
execution after force quit. Notification Service Extension execution is not enabled implicitly.

Apple references checked during implementation:

- [Refreshing and maintaining your app using background tasks](https://developer.apple.com/documentation/backgroundtasks/refreshing-and-maintaining-your-app-using-background-tasks)
- [UNNotificationServiceExtension](https://developer.apple.com/documentation/usernotifications/unnotificationserviceextension)

## Visual acceptance contract (before recording)

Use the exact `AGENTS.md` recording workflow on the dedicated simulator. No simulator is available in
the Windows implementation environment; source-level checks do not establish visual acceptance.

Expected frames: Telegram navigation transitions carry complete editor rows together; nested blocks remain
indented without clipping; undo/reorder cannot leave duplicate rows; sheet presentation does not close the
underlying chat; dynamic button icons, badges and state update in one layout pass; extra buttons remain
reachable without covering message input. Avatar gradients stay inside the existing content mask, below
status/story overlays, and stop animating when off-screen or Reduce Motion is enabled. Check light/dark,
long names, large text, open/close, cancel/save/import, and empty/overflowing button panels. Record at real
speed and reference frame indexes and ffprobe timestamps in the acceptance report.

Button feedback should return to its original frame after one pulse (0.36 s), bounce (0.45 s) or shake
(0.35 s). The badge and icon travel together and remain clipped to the same button; unrelated state
updates must not replay an already consumed animation token. A repeated Animate Button action must
produce another complete movement. A button bound to Anonymous Mode must retain Loading/Disabled
while its configured action is in progress. Check that existing built-in quick actions stay disabled
until their own completion even when a custom button changes.

## Delivery status

Implementation and verification are in progress. This document is not a claim of a successful iOS build,
device test, full composer support, or completed visual acceptance.

The portable engine XCTest suite runs with `python ci/test_elite_automations.py` (Swift on PATH) and is
also called by the existing macOS `ci/test_elite_swift.py` preflight. This checks the actual Foundation
interpreter/storage and conflict rules; it does not typecheck TelegramCore/UIKit or validate simulator
frames. `//submodules/EliteAutomation:EliteAutomationTests` is the corresponding Bazel host target.

Current local verification: **57 XCTest cases passed** with Swift 6.4.3 on Windows (47 engine/storage/
button/scheduler/import tests and 10 setting-conflict lease tests). This includes unsaved preview isolation,
causal send-origin persistence and disk-failure rollback, typed button variables and results, missing
template rejection, repeated button animations and retaining a
configured Disabled/Loading state when Anonymous Mode changes. Full iOS integration remains unverified.

Pure transformations include bounded random numbers, random list items, typed equality/contains list
filters, local date weekday/hour extraction, explicit Boolean conversion and Unicode-safe text append.
They run locally and share comparison semantics with visual conditions; incompatible inputs produce
an error instead of silently dropping or coercing values.

## Local presentation: implemented scope and remaining work

`EliteLocalPresentationOverride` stores an optional alias, first name, last name, initials, existing
`EliteAvatarStyle`, gradient descriptor and local photo identity. Values are scoped to the Telegram
account and peer. The native peer selector and image picker configure these values; selected photos
are saved in an account-specific asset directory, separate from Telegram's media cache. Individual
name fields and the local photo can be reset, and the complete peer override or all account overrides
can be removed. The original-data screen displays the original name, avatar, username and Telegram
verification/scam/fake markers without temporarily disabling overrides elsewhere.

The shared avatar renderer supports static gradients and the implemented shift, rotation, aurora,
pulse and rainbow modes, with color, duration, direction and intensity parameters. Aurora, Sunrise,
Midnight and Rainbow are presets. Core Animation layers render animated gradients in `AvatarNode`;
they stop in the background, outside the hierarchy/visible list viewport, or with Reduce Motion.
The existing global avatar style remains the fallback. Static image consumers receive a static avatar,
not an independently running animation.

Local title resolution is wired into chat-list rows, contact rows (including search results using that
component), the chat title, profile header and the shared peer-name component. Chat-list/contact rows
and chat/profile headers observe changes through the account settings store. This does not establish
coverage of every Telegram screen. Search indexing still uses Telegram's original data: displaying an
alias in a result does not make that alias a searchable server or Postbox name. Original Peer records,
identifiers, usernames, permission flags and trust markers are unchanged.

Mesh and Liquid gradients, separate decorative avatar icons, arbitrary chat-header styling, per-chat
theme/color overrides and arbitrary per-peer animation choreography are **not implemented**. The
customization settings preview is static. No recorded simulator frames or iPhone evaluation have been
performed, so animation appearance, clipping and frame pacing remain unverified. The existing native
local-presentation test source is included in macOS preflight; it has not been executed on this Windows
host against the real account settings implementation.

## Message templates: implemented scope and remaining work

The message-template library opens the existing Telegram `ChatController` with a dedicated
`.automationTemplate` custom-contents source. The normal composer and message renderer prepare text,
entities/formatting, photos, videos, albums, captions, files, stickers, GIFs, custom emoji, voice messages,
round video messages, rich text with embedded media, contacts and static locations. Message rows can be
reordered with Telegram's list drag control. Native context menus edit supported text/media and delete
local entries; stickers, round videos, contacts and locations are replaced by deleting and adding them.
The template's recipient is selected in the automation action, outside the composer.

Pressing the composer's send button saves a local template entry. The local contents source never
creates a pending outgoing Telegram message, and local editing bypasses the server edit manager.
Rich-media preupload has no recipient, round-video live upload is disabled, and automatic URL previews
are disabled in both composition and editing. Materialization may download selected cloud media through
Telegram's existing fetch/conversion path; it does not upload prepared messages. Conversion jobs preserve
composition order, and dismissal is blocked while attachments are being saved.

Metadata uses the real Postbox attribute/media codings. Media bytes, including embedded rich media and
custom-emoji files, are copied beside the account's template metadata rather than relying on cache
retention. Only `sendTemplate` enqueues outgoing messages. Its result means **queued**, not delivered;
Telegram's pending-message manager owns uploads, Telegram limits and eventual delivery. This adapter
rejects secret-chat destinations, paid-message chats and a chat's non-normal next-delivery mode instead
of silently scheduling a stale automatic response. Normal runtime operation quotas still apply.

Polls, todos, live locations, paid content, expiring/view-once content and other unsupported media are
unavailable or rejected explicitly. Template text/captions currently contain prepared content: interactive
Magic Variable chips and execution-time substitution inside this native composer are **not implemented**.
Unsubmitted input is not a durable template entry; the user must add it with the save/send control.
Automation import/export does not bundle template metadata or media assets. Import validation rejects
missing/unresolved template references; this is not cross-device media-template transfer.

Additional verification performed on Windows with Swift 6.4.3:

- **9/9 native manifest checks passed**, compiling the production Foundation model with Swift 5 language
  mode and warnings as errors. These cover metadata round trips, identity/version validation, asset path
  traversal rejection and retaining 1,000 message identities without an artificial count cap.
  The opaque Postbox media payload itself was not decoded by this standalone test.
- **6/6 Python integration boundary checks passed** in `ci/test_elite_message_templates.py`. These inspect
  local send/edit routing, disabled preupload, durable media coding and the explicit sending boundary;
  they do not execute UIKit or Telegram delivery.

Full TelegramCore/UIKit typechecking, real media round trips after restart, successful Telegram delivery
and the required recorded visual acceptance remain outstanding. The native composer implementation and
the above tests do not establish completion of the full requested feature set.

## Remaining requested scope

Beyond the media/presentation gaps above, there is no chat-folder membership picker, dedicated weekday
schedule editor, custom-image button picker, or complete adapter coverage for every existing Elite
option. The event catalog contains only connected sources: it does not advertise general remote edits,
every reaction removal, chat creation, or global status/unread/archive observation. Incoming secret and
ephemeral message contents are excluded from automation capture and history. Time schedules run while
the main app has execution time; no new Notification Extension or BGTask integration is installed.

These are remaining implementation tasks, separate from the unavailable iOS verification. The current
change must not be described as satisfying the entire original specification or ready for release.

## Additional verification

The existing portable CI suite completed **136 tests, 6 skipped**. The Postbox import-boundary check
passed. Native-preflight syntax parsing covered **161 Swift paths in three basename-safe batches**;
subsequently edited adapters were parsed again. Duplicate filenames in separate Swift modules are
batched rather than silently omitted. Bazel target declarations were checked, but Bazel analysis,
TelegramCore/UIKit typechecking, linking and full application build were not run on Windows.

Bundle identifiers, APNs entitlements, signing and Codemagic configuration were not changed. No build
was installed, no account/session was modified by a running app, and no real Telegram automation was
executed during these checks. The existing `EliteAPNs/` working directory was left untouched.
