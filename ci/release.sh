#!/usr/bin/env bash
set -euo pipefail
set +x
cd "$(dirname "$0")/.."
trap 'python3 ci/elite.py cleanup' EXIT
python3 ci/elite.py prepare
if [[ "${ELITE_SIGNING_SOURCE:-}" != "codemagic" ]]; then
  if [[ "${ELITE_SIGNING_SOURCE:-}" == "github" ]]; then
    python3 ci/github_ci.py import-certificate
  else
    keychain initialize
    keychain add-certificates --silent --certificate elite-private/signing/certs/distribution.p12 --certificate-password @env:ELITE_P12_PASSWORD
  fi
fi
python3 ci/elite.py check-identity
python3 ci/bazel_cache.py restore
python3 ci/elite.py build
python3 ci/test_elite_storage.py
python3 ci/elite.py verify-ipa
python3 ci/bazel_cache.py save
