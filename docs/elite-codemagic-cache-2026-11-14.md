# Codemagic build 26: compile fix and repeat-build cache

Observed failing build: `6af899cc90e83b09c4fa4722`, commit
`fe470e78b62c2d73a039b99b12557b687a047c3a`.
The downloaded `ELITE_26_artifacts.zip` contains the complete `artifacts/build.log`.
All compiler errors are the `textAlertController(context:...)` calls at lines 33,
62 and 70 of `ChatControllerEliteQuickActions.swift`. The convenience overload is
owned by `PresentationDataUtils`, which was already a TelegramUI Bazel dependency
but was missing from this file's imports. The import is now present.

The failed run took 35m 11s; the full-build stage took 31m 31s. Bazel reported
1878.902 seconds, critical path 1100.72 seconds, and 9588 processes (1716 internal,
7138 local, 734 worker). These timings describe the failed run, not the duration
of a successful IPA build.

## Changes

- The workflow restores a Bazel disk cache before the official full-target build
  and saves it after IPA signature verification. It retains the M2 instance and
  existing memory/parallelism limits, release optimizations, symbols and signing.
- Codemagic persists only `build-input/elite-ci-cache`, containing an AES-GCM
  encrypted ZIP. Plaintext, raw action results and signing/configuration files
  still go through the existing release cleanup. The key is derived with HKDF
  from the existing protected Telegram API hash and bound to the API ID, app
  bundle and pinned toolchain; no new secret needs to be configured. Each save
  uses a fresh nonce. Authentication completes before archive extraction.
- The cache stays below 2.7 GB, within the personal-workflow 3 GB allowance. It
  keeps the action index and recent content blobs, omitting entries that do not
  fit. Bazel treats an action with missing blobs as a cache miss. ZIP extraction
  accepts only regular AC/CAS files, checks paths/duplicates and limits expanded
  size. Cache problems are nonfatal and do not expose exception contents.
- The optional cache library is installed from a pinned binary wheel. Cache
  dependency installation failure falls back to a clean build.
- Routine releases stop on compilation failure. Set `ELITE_CONTINUE_ON_ERROR=1`
  when collecting multiple independent failures in one full-build pass.
- `artifacts/build-performance.json` records wrapper duration, exit status and
  Bazel's elapsed/critical-path/process summary, including disk-cache hits when
  reported. Restore/save durations and cache size are logged separately.
- Set `ELITE_BAZEL_CACHE=0` to bypass the cache for a diagnostic clean build.

## Verification and remaining measurements

Windows checks passed: the existing 99 CI tests plus 9 new cache/release tests,
46 Make tests, source validation, Postbox import guard, Bash syntax, Codemagic
JSON schema validation and `git diff --check`. Cache tests perform real AES-GCM
encryption/decryption and disk round trips, including multiple streaming chunks,
wrong keys, changed toolchain, corruption, size limits, cleanup and failed saves.
Release tests use synthetic subprocess/signing results; they are not iOS builds.

No native compilation or new Codemagic run was performed from this environment.
The Git remote rejected noninteractive access because no GitHub credentials were
available. Commit/push these changes to `elite`, then run the existing workflow.
The first successful run seeds Codemagic's cache; compare the next run on the
same toolchain using both build-performance.json and the total Codemagic time
(including cache download/upload). No speedup percentage has been measured yet.

## Build 27 follow-up

Build `6af8a9b690e83b09c4fa4cd4` at commit `ef89cc884a` stopped in the Python
test stage after 3m 40s, before native compilation. The cache cleanup test patched
`elite.ROOT` with an unresolved temporary path. On macOS, `/var` resolves through
`/private/var`, so the cleanup containment guard correctly rejected the mismatch.
The fixture now resolves its temporary root, matching the production ROOT setup;
the production cleanup guard is unchanged.

Reproduced the identical exception on Windows using a junction as the temporary
directory root before the fix. After the fix, all 108 CI tests passed with that
same aliased temporary root (28.827s); `git diff --check` also passed. This verifies
the reported test failure, not a new native iOS/Codemagic build.

References:

- [Codemagic caching](https://docs.codemagic.io/knowledge-codemagic/caching/):
  workflow cache paths, successful-build seeding, storage limits and expiry.
- [Bazel 9.2 disk-cache implementation](https://github.com/bazelbuild/bazel/blob/9.2.0/src/main/java/com/google/devtools/build/lib/remote/disk/DiskCacheClient.java):
  AC/CAS layout, modification times and missing-blob cache misses.
- [PyCA streaming authenticated encryption](https://cryptography.io/en/latest/hazmat/primitives/symmetric-encryption/):
  GCM nonce/tag requirements and authentication before using plaintext.
