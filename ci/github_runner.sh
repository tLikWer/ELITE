#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Only the disposable GitHub-hosted VM may discard preinstalled Xcode copies.
[[ "${GITHUB_ACTIONS:-}" == "true" && "${RUNNER_ENVIRONMENT:-}" == "github-hosted" ]] || {
  echo 'This setup is only for ephemeral GitHub-hosted runners.' >&2
  exit 1
}
selected="$(python3 -c 'import json; print("/Applications/Xcode_" + json.load(open("versions.json"))["xcode"] + ".app")')"
[[ -d "$selected/Contents/Developer" ]] || exit 1
selected="$(cd "$selected" && pwd -P)"
export DEVELOPER_DIR="$selected/Contents/Developer"

# Standard macOS images have limited free disk. Keep the pinned toolchain and
# all SDKs it contains; remove only other preinstalled Xcode application bundles.
for candidate in /Applications/Xcode*.app; do
  [[ -d "$candidate" && ! -L "$candidate" ]] || continue
  resolved="$(cd "$candidate" && pwd -P)"
  if [[ "$resolved" == /Applications/Xcode*.app && "$resolved" != "$selected" ]]; then
    echo "Removing unused runner toolchain: $resolved"
    sudo rm -rf -- "$resolved"
  fi
done
df -h .
python3 ci/elite.py check-host
