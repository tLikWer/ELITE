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
2. Create your own APNs provider certificate for that main App ID, including its provider private key in the format Telegram requests. For the upstream VoIP registration path, configure corresponding VoIP credentials/topic if required by Telegram's application settings. A distribution-signing P12 is **not** an APNs provider credential.
3. Configure credentials for **your API ID** in [my.telegram.org/apps](https://my.telegram.org/apps). [Telegram's push documentation](https://core.telegram.org/api/push-updates) requires application certificates in application settings and separately describes APNs and APNs VoIP token registrations. It does not establish a public self-service `.p8` APNs upload procedure; this project does not invent one.
4. If certificate fields are unavailable for your account, request the supported setup from Telegram. Neither a successful build nor an Apple certificate alone proves Telegram-originated push is enabled. This requires your account and possibly Telegram's cooperation.
5. On TestFlight: grant notifications, send messages while Elite is backgrounded, test media previews, and place an incoming audio/video call with the phone locked. Repeat with both clients installed. Verify certificate expiry/server registration if foreground updates work but background delivery fails.

The real upstream MTProto client registers tokens directly with Telegram. No backend, proxy, fake push service or polling replacement is introduced.

## Store description

Suggested opening:

> Elite — неофициальный клиент, использующий Telegram API и являющийся частью экосистемы Telegram. Приложение не является официальным продуктом Telegram.

Add your source-code, privacy-policy and support URLs. Preserve official sponsored messages and privacy behaviour. GPL source obligations remain applicable. Review [Telegram terms](https://core.telegram.org/api/terms) and current Apple requirements before distributing; configuration cannot guarantee acceptance.
