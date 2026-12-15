# Changelog

## Unreleased

Draft for the first public source release. Review the data-handling changes against the Telegram API Terms before selecting the release scope.

### Added

- An on-device automation engine with a visual editor, preview, workflow import/export, and private-chat buttons. Local message templates use Telegram's composer and pending-message queue.
- Per-account avatar and peer appearance settings, custom device metadata, easier account switching, and Elite app icons.
- Text sequences, reply-triggered sending, phrase filters, link cleanup, media conversion, message metadata, conversation export, and local presentation revisions.
- Account-level controls for read receipts and activity, local edit/deletion history, and changes to expiring and protected content handling. See the [feature notes](README.md#what-elite-adds) for limitations and policy concerns.

### Engineering

- Updated the fork to Telegram-iOS 13.5. The [upgrade notes](elite/UPGRADE_13_5.md) cover Postbox compatibility for existing Elite accounts.
- Added portable tests for the automation engine and build contracts, Swift integration checks, and manual Bazel release workflows with IPA signature and entitlement checks.

### Known limitations

- Telegram-originated APNs delivery and background calls depend on service-side registration. See [Signing and push](elite/SIGNING.md#push-delivery-is-separate-from-build-signing).
- The automation editor and local presentation changes still need device coverage. Workflow export omits message-template media and metadata.
