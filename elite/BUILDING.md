# Building Elite

The build uses Telegram's [Make.py](../build-system/Make/Make.py) and Bazel. [versions.json](../versions.json) pins the toolchain and Bazel checksum. Thirteen submodule revisions come from [Telegram-iOS 13.5](https://github.com/TelegramMessenger/Telegram-iOS/tree/4334a025cfdfcbf10ed5d98d5f07914797e7c19f). Elite pins [TinyLID](https://github.com/dkaraush/tinylid/tree/64739ceb84a49d2b57bf2b017ac5a70cb6659a4f) separately to pick up its license. Bazel loads additional toolchains and archives through [MODULE.bazel](../MODULE.bazel) and its lock file.

## Local development

Follow the [recursive checkout steps](../README.md#build-and-test). On Windows you can use `git -c core.longpaths=true clone` for long paths. If Git rejects a submodule hook during checkout, review that hook before resuming `git submodule update --init --recursive`.

Run the checks listed in [CONTRIBUTING.md](../CONTRIBUTING.md) before setting up Xcode. To generate a project on a compatible Mac, start with the [upstream Xcode project instructions](../README.upstream.md#generate-an-xcode-project) and [simulator provisioning option](../README.upstream.md#codesigning-is-not-required-for-simulator-only-builds). Make a local copy of the [minimal configuration template](../build-system/template_minimal_development_configuration.json) and supply your own build configuration and [Telegram application credentials](https://core.telegram.org/api/obtaining_api_id). The clean-checkout simulator path still needs end-to-end verification for Elite.

## Maintainer release build

The release path needs your Apple Developer team and App Store Connect app, a distribution certificate and private key, and seven matching App Store profiles for the main app and six extensions. See [SIGNING.md](SIGNING.md) for exact IDs, App Groups, iCloud, and provisioning requirements. Keep credentials in private local storage or the CI provider's secret store. Use your own Telegram API ID and hash. The upstream sample profiles and credentials are historical reference material.

| CI provider | Entry point |
| --- | --- |
| GitHub Actions | [Signed Bazel IPA and TestFlight](GITHUB_ACTIONS.md). The signed workflows are scoped to the configured owner repository and branch. |
| Codemagic | [`elite-ios`](../codemagic.yaml). Apple Silicon `mac_mini_m2`, Xcode 27.1, manual runs, owner-managed signing assets and App Store Connect integration. |
| CircleCI | [Manual pipeline](../.circleci/README.md). The documented live host check failed its macOS version guard. |

Codemagic's managed-signing path uses the `elite_credentials` group for Telegram credentials, `APPLE_TEAM_ID`, and the numeric `APP_STORE_APPLE_ID`. The alternate file-based path in the release helpers accepts `ELITE_P12_BASE64`, `ELITE_P12_PASSWORD`, and `ELITE_PROFILES_ZIP_BASE64`. [`ci/prepare-secrets.ps1`](../ci/prepare-secrets.ps1) prepares the encoded P12 and profile ZIP under the ignored `elite-private/upload/` directory. Keep that output private. `ELITE_PREMIUM_PRODUCT_ID` is optional and requires a real, supported StoreKit configuration. `ELITE_BUILD_NUMBER` can override provider numbering. Use a number above the latest upload to the same Apple app.

Codemagic's default `TestFlight` stage builds and verifies the IPA. On a cold build that exceeds the runner limit, run `PrepareDependencies` and then `TestFlightFromCache` in the same workflow. The first stage compiles dependencies and saves an encrypted cache. The second requires that cache, builds the full app, then verifies the IPA. Signed workflows keep the verified IPA, dSYMs, and diagnostics according to their configured artifact retention. Review these artifacts before sharing them. Client binaries can embed the Telegram API credentials used to build them.

A verified upload still needs Apple processing and internal tester assignment. Codemagic's `submit_to_testflight: false` skips external Beta App Review while allowing the upload. See [Codemagic publishing](https://docs.codemagic.io/yaml-publishing/app-store-connect/) and [Apple's internal testing guide](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/).

## Third-party client limits

- APNs and background call delivery are separate from code signing. [Signing and push](SIGNING.md) · [Push diagnosis](PUSH_DIAGNOSTICS.md)
- Telegram-owned Universal Links, some restricted Apple entitlements, and Telegram's StoreKit and merchant credentials require separate authorization. The app retains upstream URL schemes and has a project-specific scheme. Server-side access and payment behavior need real-account validation.
- The Watch app is optional. Its source is retained and embedding is off by default. A Watch distribution build requires enabling `embed_watch_app` in [project settings](project.json) and supplying the additional Watch profile. See [signing requirements](SIGNING.md).
- Use the [upgrade notes](UPGRADE_13_5.md) for storage compatibility and changed settings/profile routes. The [verification record](VERIFICATION.md) tracks older builds and device observations.
