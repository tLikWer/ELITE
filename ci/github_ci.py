#!/usr/bin/env python3
"""GitHub runner setup, existing Apple profiles, and verified IPA publication."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import secrets
import sys

import elite


def preflight():
    elite.make_configuration(os.environ, elite.project())
    for key in ("ELITE_P12_BASE64", "APP_STORE_CONNECT_KEY_IDENTIFIER",
                "APP_STORE_CONNECT_ISSUER_ID", "APP_STORE_CONNECT_PRIVATE_KEY"):
        elite.required(os.environ, key)
    elite.require("ELITE_P12_PASSWORD" in os.environ, "Set ELITE_P12_PASSWORD (may be empty for an unencrypted P12)")
    distribution_certificate(elite.decode_secret(os.environ, "ELITE_P12_BASE64"), os.environ["ELITE_P12_PASSWORD"])
    elite.build_number(os.environ)
    print("PASS: required GitHub build inputs are present and P12 private key is usable")


def select_xcode():
    version = elite.read_json(elite.ROOT / "versions.json")["xcode"]
    developer = Path("/Applications") / f"Xcode_{version}.app/Contents/Developer"
    elite.require(developer.is_dir(), f"Runner lacks Xcode {version}; select the matching GitHub image")
    os.environ["DEVELOPER_DIR"] = str(developer)
    with Path(elite.required(os.environ, "GITHUB_ENV")).open("a", encoding="utf-8") as output:
        output.write(f"DEVELOPER_DIR={developer}\n")
    elite.check_host(require_build_space=False)


def choose_profiles(candidates, config, certificate_der):
    """Choose the latest valid profile for every exact app ID and P12 certificate."""
    chosen = {}
    expected = {config["team_id"] + "." + config["bundle_id"] + suffix: (name, suffix)
                for name, suffix in elite.expected_profiles(elite.project()).items()}
    for content, profile in candidates:
        match = expected.get(profile.get("Entitlements", {}).get("application-identifier"))
        if not match or certificate_der not in profile.get("DeveloperCertificates", []):
            continue
        name, suffix = match
        try:
            elite.validate_profile(profile, config, suffix)
        except elite.ConfigError:
            continue
        expires = profile["ExpirationDate"]
        if name not in chosen or expires > chosen[name][0]:
            chosen[name] = (expires, content)
    missing = set(elite.expected_profiles(elite.project())) - set(chosen)
    elite.require(not missing, "Missing valid App Store profiles matching the P12: " + ", ".join(sorted(missing)))
    return {name: item[1] for name, item in chosen.items()}


def distribution_certificate(data, password):
    from cryptography.hazmat.primitives.serialization import pkcs12
    try:
        key, certificate, _ = pkcs12.load_key_and_certificates(
            data, password.encode() or None)
    except ValueError:
        raise elite.ConfigError("Cannot open ELITE_P12_BASE64; check ELITE_P12_PASSWORD") from None
    elite.require(key is not None and certificate is not None, "P12 must contain a certificate and its private key")
    return certificate


def download_profiles(config, p12, destination):
    from cryptography.hazmat.primitives.serialization import Encoding
    certificate = distribution_certificate(p12.read_bytes(), os.environ.get("ELITE_P12_PASSWORD", ""))
    # Read existing profiles only: never create/revoke certificates or regenerate profiles.
    response = json.loads(elite.capture([
        "app-store-connect", "profiles", "list", "--type", "IOS_APP_STORE", "--state", "ACTIVE", "--json",
    ]))
    if isinstance(response, dict):
        response = response.get("data")
    elite.require(isinstance(response, list), "Apple returned invalid profile metadata")
    candidates = []
    temporary = destination.parent / "profile-candidate.mobileprovision"
    try:
        for record in response:
            encoded = record.get("attributes", {}).get("profileContent")
            if not encoded:
                continue
            content = base64.b64decode(encoded, validate=True)
            temporary.write_bytes(content)
            temporary.chmod(0o600)
            profile = plistlib.loads(elite.capture(["security", "cms", "-D", "-i", temporary], binary=True))
            candidates.append((content, profile))
        for name, content in choose_profiles(candidates, config, certificate.public_bytes(Encoding.DER)).items():
            path = destination / (name + ".mobileprovision")
            path.write_bytes(content)
            path.chmod(0o600)
    finally:
        temporary.unlink(missing_ok=True)
    print("Downloaded existing profiles for all Elite targets")


def keychain_path():
    return Path(elite.required(os.environ, "RUNNER_TEMP")) / "elite-signing.keychain-db"


def import_certificate():
    os.environ["ELITE_KEYCHAIN_PASSWORD"] = secrets.token_hex(32)
    path = keychain_path()
    elite.require(not path.exists(), "Elite signing keychain already exists")
    elite.capture(["keychain", "--path", path, "initialize", "--password", "@env:ELITE_KEYCHAIN_PASSWORD"])
    elite.capture(["keychain", "--path", path, "add-certificates", "--silent",
                   "--certificate", elite.PRIVATE / "signing/certs/distribution.p12",
                   "--certificate-password", "@env:ELITE_P12_PASSWORD"])
    elite.capture(["security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:",
                   "-s", "-k", os.environ["ELITE_KEYCHAIN_PASSWORD"], path])
    print("Imported distribution identity into temporary runner keychain")


def cleanup():
    try:
        path = keychain_path()
        if path.exists():
            elite.capture(["keychain", "use-login"])
            elite.capture(["keychain", "--path", path, "delete"])
    finally:
        elite.cleanup()


def publish():
    ipa = elite.ARTIFACTS / "Elite.ipa"
    report = elite.read_json(elite.ARTIFACTS / "verification.json")
    metadata = elite.read_json(elite.ARTIFACTS / "build-metadata.json")
    elite.require(report.get("codesign_verified") is True, "IPA signature verification is required")
    with ipa.open("rb") as source:
        digest = hashlib.file_digest(source, "sha256").hexdigest()
    elite.require(digest == report.get("ipa_sha256") == metadata.get("ipa_sha256"),
                  "IPA changed after verification; refusing to publish")
    # Refresh app access immediately before upload, including when no build was needed.
    elite.check_publishing()
    app_id = elite.required(os.environ, "APP_STORE_APPLE_ID")
    os.environ["APP_STORE_CONNECT_ALTOOL_ADDITIONAL_ARGUMENTS"] = f"--apple-id {app_id}"
    # No --submit-to-testflight / --submit-to-app-store: upload for internal testing only.
    elite.capture(["app-store-connect", "publish", "--path", ipa])
    elite.write_json(elite.ARTIFACTS / "upload.json", {
        "app_id": app_id, "ipa_sha256": digest, "uploaded": True,
        "submitted_for_review": False,
    })
    print("PASS: verified IPA uploaded to App Store Connect; Apple processing follows")


def main():
    commands = {"preflight": preflight, "select-xcode": select_xcode,
                "import-certificate": import_certificate, "cleanup": cleanup, "publish": publish}
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=commands)
    args = parser.parse_args()
    try:
        commands[args.command]()
    except (elite.ConfigError, OSError, ValueError) as exc:
        print("ERROR: " + elite.redact(str(exc), os.environ), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
