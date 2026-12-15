# GitHub Actions: Bazel → signed IPA → TestFlight

Three workflows are available on the `elite` branch:

- **Elite checks** runs source audits, portable tests and the Postbox guard on pushes and pull requests. It never receives signing or Telegram credentials.
- **Elite iOS - Bazel IPA** starts manually from Actions → Run workflow. It compiles the complete `Telegram/Telegram` target through `Make.py`, signs all seven bundles, verifies the IPA, saves artifacts and optionally uploads to App Store Connect for internal TestFlight. It does not submit to Beta App Review or App Store review.
- **Elite iOS - Upload existing IPA** accepts a successful signed build's run ID and artifact ID. It validates the source artifact and uploads the same IPA to internal TestFlight while the artifact is available.

The build uses GitHub's Apple Silicon `xcode-27` runner, explicitly selects Xcode 27.1 from `versions.json`, and uses the SHA256-pinned Bazel 9.2.0. The `codemagic-cli-tools` package runs locally on GitHub for Apple API/signing utilities; the Codemagic service, integration and build-minute balance are not involved.

## Repository secrets

Set these in Settings → Secrets and variables → Actions → Repository secrets. Never paste their values into source files or workflow YAML.

| Secret | Value |
| --- | --- |
| `TELEGRAM_API_ID` | Existing Elite Telegram API ID |
| `TELEGRAM_API_HASH` | Its API hash |
| `APPLE_TEAM_ID` | Apple Developer Team ID used by existing Elite signing |
| `APP_STORE_APPLE_ID` | Numeric ID of the existing Elite App Store Connect record |
| `ELITE_P12_BASE64` | Base64 of the existing Distribution P12, including its private key |
| `ELITE_P12_PASSWORD` | P12 password; may be empty only for an unencrypted P12 |
| `APP_STORE_CONNECT_KEY_IDENTIFIER` | ID of the existing App Store Connect API key |
| `APP_STORE_CONNECT_ISSUER_ID` | Team API key issuer UUID |
| `APP_STORE_CONNECT_PRIVATE_KEY` | Complete contents of that key's `.p8` file |

The API key needs access to the Elite app and to Certificates, Identifiers & Profiles. Existing active App Store profiles are downloaded directly from Apple, filtered by exact app/extension ID, capabilities, expiry and the imported certificate. No certificates or profiles are created or revoked. There is no profile ZIP secret to exceed GitHub's 48 KB secret limit.

## Running

Open **Elite iOS - Bazel IPA** in the repository's Actions tab, select `elite`, then Run workflow. Leave **Upload verified IPA…** enabled for TestFlight, or disable it for an IPA artifact only. An Ubuntu input check rejects missing credentials before starting the macOS build. Apple app access and identity are checked before compilation in either mode. Both signed workflows are scoped to the owner repository and `elite` in their YAML.

The automatic build number is `200000 + GITHUB_RUN_NUMBER * 100 + GITHUB_RUN_ATTEMPT`, so a retry gets a different number. The optional input overrides it when needed; always use a number greater than the last uploaded build. If switching back to Codemagic after a GitHub upload, also override Codemagic's number (its default range starts at 100000).

The runner needs at least 45 GiB free after checkout. Setup removes unused Xcode app bundles, simulator runtimes (through `simctl`) and the Android SDK from the disposable GitHub VM, preserving the pinned Xcode and its platform SDKs. This job uses host Swift tests and a device IPA, so it does not need simulators. A build stops early if the image is incompatible or still has insufficient space. No paid larger runner or billing change is enabled by these workflows. GitHub's private-repository usage limits and macOS rates apply.

The Bazel cache is encrypted before GitHub stores it; raw outputs, configuration files and signing keys are excluded. Artifacts retain only the verified IPA, symbols, metadata and sanitized diagnostics for seven days. Temporary signing files and the runner keychain are cleaned in an `always()` step. The downloaded IPA can still contain the API credentials required by the app, as any distributable client does.

After upload, Apple processes the build. Internal TestFlight availability depends on that processing and the existing internal group settings. A successful CI run does not prove runtime behavior or animation quality on iPhone.
