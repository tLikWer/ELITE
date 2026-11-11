# Apple signing and Telegram push

Canonical Bundle ID: `elite/project.json`. Replace the initial ID consistently in Apple registrations if you change it.

Shared App Group: **`group.org.elite.messenger.a9f47c2e6b10`**.

| Profile | Explicit App ID | Capabilities |
|---|---|---|
| `Telegram.mobileprovision` | `org.elite.messenger.a9f47c2e6b10` | App Groups, Push Notifications, Siri, iCloud |
| `Share.mobileprovision` | `org.elite.messenger.a9f47c2e6b10.Share` | Same App Group |
| `NotificationContent.mobileprovision` | `org.elite.messenger.a9f47c2e6b10.NotificationContent` | Same App Group |
| `NotificationService.mobileprovision` | `org.elite.messenger.a9f47c2e6b10.NotificationService` | Same App Group |
| `Intents.mobileprovision` | `org.elite.messenger.a9f47c2e6b10.SiriIntents` | Same App Group |
| `Widget.mobileprovision` | `org.elite.messenger.a9f47c2e6b10.Widget` | Same App Group |
| `BroadcastUpload.mobileprovision` | `org.elite.messenger.a9f47c2e6b10.BroadcastUpload` | Same App Group |
| Optional `WatchApp.mobileprovision` | `org.elite.messenger.a9f47c2e6b10.watchkitapp` | Only when `embed_watch_app` is true |

Register iCloud container **`iCloud.org.elite.messenger.a9f47c2e6b10`** for the main App ID. Enable CloudKit, iCloud Documents and key-value storage. Distribution uses Production. CloudKit production schema/container availability must be checked in your account; a provisioning profile alone is not a CloudKit deployment.

Create **App Store Connect distribution profiles** (often labelled App Store) for each target, using your Apple Distribution certificate. Development, Ad Hoc, Enterprise and wildcard profiles are rejected. App ID Prefix must equal Team ID: the upstream helper maps profiles using that prefix. Use newly registered IDs if your account contains old legacy prefixes.

Every iOS extension needs the App Group for shared encrypted data/preferences. Upstream Bazel extracts entitlements from the extension profile where there is no explicit entitlement file; Share has an explicit App Group entitlement. Profiles must therefore carry App Groups even if their build rule does not declare it separately.

ZIP filenames can be arbitrary distinct `.mobileprovision` names: CI identifies signed App IDs and renames files for upstream. ZIP must be flat, with no directories, `__MACOSX`, P12, duplicate profiles or unrelated apps. Seven profiles normally; eight for modern Watch. The old `.watchkitapp.watchkitextension` profile is not used by the current optional Watch target.

Regenerate profiles after certificate/capability changes. Private keys and credentials never belong in Git. `build-system/fake-codesigning` is upstream sample material, **not used by Elite CI**.

## Push delivery is separate from build signing

1. Enable Push Notifications on the main App ID; TestFlight profiles must contain `aps-environment=production`.
2. APNs provider credentials for the main App ID must be available to the sender (Telegram). A distribution-signing P12 is **not** an APNs provider credential; creating a `.p8` in Apple Developer does not give it to Telegram.
3. [Telegram's push documentation](https://core.telegram.org/api/push-updates) mentions application certificates in application settings. **Availability of that interface is not established by this statement.** On 2026-11-11 the Elite owner reported only FCM/WNS fields, with no APNs section. Do not instruct uploading a key through a nonexistent form. A historical certificate URL is documented in [PUSH_DIAGNOSTICS.md](PUSH_DIAGNOSTICS.md), with its current availability explicitly unverified.
4. A current public `.p8` registration API/procedure was not found in the checked official materials. If the historical form is unavailable, request clarification from Telegram before preparing provider credentials for upload. A working manual onboarding route is not confirmed. Neither a successful build nor an Apple certificate alone proves Telegram-originated push is enabled.
5. On TestFlight: grant notifications, have a contact send messages while Elite is backgrounded, test media previews, and place an incoming audio/video call with the phone locked. Test dismissal from the app switcher separately. Verify certificate expiry/server registration if foreground updates work but background delivery fails. No second user session is needed for this test.

For the 13.1.1 (100020) incident, client changes, Codemagic artifact locations and the Apple Console test,
see [PUSH_DIAGNOSTICS.md](PUSH_DIAGNOSTICS.md). APNs delivery has not been confirmed on a device.

The real upstream MTProto client registers tokens directly with Telegram. No backend, proxy, fake push service or polling replacement is introduced.

## Store description

Suggested opening:

> Elite — неофициальный клиент, использующий Telegram API и являющийся частью экосистемы Telegram. Приложение не является официальным продуктом Telegram.

Add your source-code, privacy-policy and support URLs. Preserve official sponsored messages and privacy behaviour. GPL source obligations remain applicable. Review [Telegram terms](https://core.telegram.org/api/terms) and current Apple requirements before distributing; configuration cannot guarantee acceptance.
