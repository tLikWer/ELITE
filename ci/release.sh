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
case "${1:-TestFlight}" in
  PrepareDependencies)
    python3 ci/bazel_cache.py check
    python3 ci/elite.py build-dependencies
    python3 ci/bazel_cache.py save --required
    exit 0
    ;;
  TestFlightFromCache)
    python3 ci/bazel_cache.py restore --required
    ;;
  TestFlight)
    python3 ci/bazel_cache.py restore
    ;;
  *)
    echo "Unknown release stage" >&2
    exit 1
    ;;
esac
python3 ci/elite.py build
python3 ci/test_elite_storage.py
python3 ci/elite.py verify-ipa
python3 ci/bazel_cache.py save
