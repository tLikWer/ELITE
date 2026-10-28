# Elite on CircleCI

Project: `tLikWer ELITE / ELITE`; pipeline: `elite-ios-bazel`.
Config and checkout repository: `tLikWer/ELITE`; branch: `elite`.
Config path: `.circleci/config.yml`. Keep automatic GitHub and schedule triggers disabled.

Run the pipeline manually from CircleCI. With the default `release=false`, it only
checks the macOS runner against `versions.json`; it neither signs nor publishes.
For a full build set `release=true` and `build_number` to a new numeric build number
above the latest one in App Store Connect. Explicit numbering avoids collisions
with Codemagic's separate build counter. `publish=true` uploads the verified IPA
for internal TestFlight use; `publish=false` only saves artifacts. Neither mode
submits the app to external beta review or App Store review.

The release reuses `ci/bootstrap.sh`, all five Codemagic validation/test commands,
and `ci/release.sh`. Xcode is pinned to 27.1.0 on Apple Silicon `m4pro.medium`.
The repository's macOS 27 minimum remains enforced. CircleCI's published Xcode
27.1 image lists macOS 26.6.2. The first live host-only run on 2026-10-28 confirmed
macOS 26.6.2 (25G83), Xcode 27.1 (27A9275), and failed with
`ERROR: macOS image is older than versions.json`. A compatible image/runner is
required before release; the repository's toolchain guard remains enforced.

## Project environment variables

Add values through CircleCI Project Settings -> Environment Variables. Do not
commit them or paste them into chat. Codemagic's stored signing identities and
`SavdoGO` integration are not automatically shared with CircleCI.

| Variable | Source |
| --- | --- |
| `TELEGRAM_API_ID` | Same application API ID as Codemagic |
| `TELEGRAM_API_HASH` | Same secret API hash as Codemagic |
| `APPLE_TEAM_ID` | Same Apple team |
| `APP_STORE_APPLE_ID` | Elite's numeric App Store Connect app ID |
| `ELITE_P12_BASE64` | Distribution certificate including its private key, base64 |
| `ELITE_P12_PASSWORD` | Its password; present but empty only if genuinely unencrypted |
| `ELITE_PROFILES_ZIP_BASE64` | Base64 flat ZIP of the seven matching App Store profiles |
| `APP_STORE_CONNECT_KEY_ID` | Existing App Store Connect API key ID, for publishing |
| `APP_STORE_CONNECT_ISSUER_ID` | API issuer ID, for publishing |
| `APP_STORE_CONNECT_PRIVATE_KEY` | Full original `.p8` PEM contents, for publishing |

Use the existing `ci/prepare-secrets.ps1` to prepare the P12 and profile ZIP locally.
The same profile/team/entitlement/signature checks run before IPA publication.
The keychain helper is Codemagic's published CLI tools version 0.70.1 in a temporary
virtual environment. Compiled outputs and secret files are never cached or
persisted as workspaces. Release inputs and the temporary publishing key are cleaned
up; CircleCI destroys the build VM after the job.

## Verification boundary

A valid configuration or a passing host check is not a successful IPA build.
Full acceptance requires the release job to pass, the verified `Elite.ipa` and
symbols to appear as artifacts, and (when publishing) successful App Store Connect
processing. Windows can validate configuration and run portable checks but cannot
build or sign this iOS application.
