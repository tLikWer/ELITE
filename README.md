# Elite for iOS

Elite is an unofficial iOS client that uses the Telegram API. It forks [Telegram-iOS 13.5](https://github.com/TelegramMessenger/Telegram-iOS/tree/4334a025cfdfcbf10ed5d98d5f07914797e7c19f) to add on-device workflow automation, chat tools, and per-account personalization. Chats, calls, media, sign-in, and iOS integrations build on Telegram's client code.

## What Elite adds

- **Automations and chat buttons.** Build workflows from events, conditions, and actions in a visual editor. Assign workflows to private-chat buttons and preview them with sample data. Local message templates can be prepared in the native composer, then queued for sending by a workflow. [Automation design and limitations](elite/AUTOMATIONS.md)
- **Chat and media tools.** Queue a reply until a new message arrives, create timed text sequences, filter phrases, clean links, export conversations, convert media, and inspect message metadata. [Tools](elite/TOOLS.md) · [Message menu](elite/MESSAGE_MENU.md)
- **Local appearance.** Set per-account and per-peer avatar styles, names, and gradients. Elite also has local message and profile presentation overrides, its own icons, and an account picker on the main settings screen. [Local presentation](elite/AUTOMATIONS.md#local-presentation-implemented-scope-and-remaining-work)
- **Modified Telegram behavior.** This source tree contains controls for read receipts and presence, retention of edited, deleted, or expiring content, changes to protected-content handling, and custom device metadata. These changes raise Telegram API compliance concerns. [Read receipts](elite/READ_RECEIPTS.md) · [Expiring media](elite/EXPIRING_MEDIA.md) · [Devices](elite/DEVICES.md) · [Telegram API Terms](https://core.telegram.org/api/terms)

Server-side permissions, quotas, and delivery still apply. Push delivery and background calls depend on Telegram-side APNs registration. See [Apple signing and push](elite/SIGNING.md) for current limits.

## Screenshots

<!-- Maintainer: add screenshots of the automation editor, chat buttons, and local appearance here. Use test accounts and sample conversations. -->

## Build and test

Clone with Git LFS installed and keep the Git history for the upstream comparison:

```sh
git lfs install
git clone --branch elite --recurse-submodules https://github.com/tLikWer/ELITE.git Elite-iOS
cd Elite-iOS
git submodule foreach --recursive 'git lfs pull'
```

The full app uses macOS 27, Xcode 27.1, Bazel 9.2.0, and the 14 submodule revisions pinned by the fork. The deployment target is iOS 15.0. Start with the [build guide](elite/BUILDING.md) for local development, maintainer signing, and CI. The [verification record](elite/VERIFICATION.md) is historical. Treat iOS compilation, TestFlight processing, and feature testing on a device as separate milestones.

The Foundation-only automation engine can be built and tested without an Apple Developer account:

```sh
swift test --package-path submodules/EliteAutomation
```

The package contains the typed workflow model, evaluator, runtime, and persistence. The [automation implementation map](elite/AUTOMATIONS.md#implementation-map) shows how TelegramCore supplies account, event, and action adapters and how the editor reuses the model. The [13.5 upgrade notes](elite/UPGRADE_13_5.md) document the Postbox compatibility work needed to bring an existing fork forward.

## Contribute

See [CONTRIBUTING.md](CONTRIBUTING.md) for local checks and reporting guidance. The [contributor backlog](elite/CONTRIBUTOR_TASKS.md) lists scoped work with code entry points and acceptance criteria. See the [changelog](CHANGELOG.md) for the planned first public source release.

## License and attribution

Elite preserves Telegram-iOS source history and credit. See [LICENSE](LICENSE), [NOTICE.md](NOTICE.md), and the [original build guide](README.upstream.md). Dependencies carry their own notices and terms.
