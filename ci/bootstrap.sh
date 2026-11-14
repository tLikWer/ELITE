#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

python3 ci/elite.py check-host
python3 ci/elite.py check-publishing
command -v git-lfs >/dev/null
# A personal fork need not contain Telegram's tags; only the pinned commit matters.
# Restore ancestry when the CI checkout is shallow before checking source provenance.
if [ "$(git rev-parse --is-shallow-repository)" = "true" ]; then
  git fetch --unshallow
fi
git submodule sync --recursive
git submodule update --init --recursive --jobs 4
git lfs install --local
git lfs pull
git submodule foreach --recursive 'git lfs pull'
python3 ci/elite.py validate

# Cache support is optional: a package download failure must not break an iOS build.
# Keep the pinned wheel in a private CI-only location, outside Codemagic cache_paths.
if ! python3 -m pip install --disable-pip-version-check --only-binary=:all: \
  --target build-input/cache-python -r ci/requirements-cache.txt; then
  echo "Encrypted build cache unavailable; continuing with a clean build."
fi

# Make.py downloads the exact SHA256-checked Bazel in versions.json.
# MODULE.bazel pins/fetches Rust, CMake, Meson, Ninja and the remaining archives.
# Apple SDKs, clang, Swift and actool come from the selected Xcode image.
xcrun --find clang
xcrun --find swiftc
xcrun --find actool
# Probe installed Metal before depending on Apple's component catalog. A catalog
# outage must not fail a machine that can already compile and link iOS shaders.
bash ci/ensure_metal_toolchain.sh
