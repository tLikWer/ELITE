# Verification record — 2026-10-26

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
