#!/usr/bin/env python3
"""Elite's credential boundary and Bazel CI driver. Python standard library only."""
import argparse
import base64
import datetime as dt
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PRIVATE = ROOT / "elite-private"
ARTIFACTS = ROOT / "artifacts"
PROFILE_SUFFIXES = {
    "Telegram": "", "Share": ".Share", "NotificationContent": ".NotificationContent",
    "NotificationService": ".NotificationService", "Intents": ".SiriIntents",
    "Widget": ".Widget", "BroadcastUpload": ".BroadcastUpload",
}


class ConfigError(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise ConfigError(message)


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def project():
    return read_json(ROOT / "elite/project.json")


def write_json(path, value, private=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    if private:
        path.chmod(0o600)


def capture(args, binary=False):
    result = subprocess.run([str(x) for x in args], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    require(result.returncode == 0, f"{args[0]} failed (exit {result.returncode}); command output omitted to protect credentials")
    return result.stdout if binary else result.stdout.decode("utf-8").strip()


def required(env, key):
    value = env.get(key, "").strip()
    require(bool(value), f"Set {key} in GitHub Actions secrets or the Codemagic elite_credentials group")
    return value


def make_configuration(env, settings):
    api_id = required(env, "TELEGRAM_API_ID")
    api_hash = required(env, "TELEGRAM_API_HASH")
    team = required(env, "APPLE_TEAM_ID")
    store = required(env, "APP_STORE_APPLE_ID")
    bundle = settings["bundle_id"]
    scheme = settings["url_scheme"]
    require(re.fullmatch(r"[1-9][0-9]{0,9}", api_id) and int(api_id) < 2**31, "TELEGRAM_API_ID must be a positive Int32")
    require(int(api_id) not in (1, 4, 6, 8, 9, 2040), "Use your own Telegram API ID, not a public/official sample")
    require(re.fullmatch(r"[a-fA-F0-9]{32}", api_hash), "TELEGRAM_API_HASH must contain 32 hexadecimal characters")
    require(api_hash.lower() != "0" * 32, "TELEGRAM_API_HASH is a placeholder")
    require(re.fullmatch(r"[A-Z0-9]{10}", team), "APPLE_TEAM_ID must contain 10 uppercase letters/digits")
    require(team != "C67CF9S4VU", "Do not use Telegram's Apple Team ID")
    require(re.fullmatch(r"[1-9][0-9]{5,14}", store) and store != "686449807", "APP_STORE_APPLE_ID must be your own numeric App Store Connect app ID")
    require(re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+){2,}", bundle), "Invalid elite/project.json bundle_id")
    require(bundle not in ("ph.telegra.Telegraph", "org.telegram.Telegram-iOS"), "Use a unique Bundle ID")
    require(re.fullmatch(r"[a-z][a-z0-9-]+", scheme) and scheme not in ("tg", "telegram"), "Use a unique URL scheme")
    premium = env.get("ELITE_PREMIUM_PRODUCT_ID", "").strip()
    require(not premium or re.fullmatch(r"[A-Za-z0-9._-]+", premium), "Invalid ELITE_PREMIUM_PRODUCT_ID")
    require(not premium.startswith("org.telegram."), "Do not use Telegram's StoreKit product IDs")
    return {
        "bundle_id": bundle, "api_id": api_id, "api_hash": api_hash, "team_id": team,
        "app_center_id": "0", "is_internal_build": "false", "is_appstore_build": "true",
        "appstore_id": store, "app_specific_url_scheme": scheme,
        "premium_iap_product_id": premium,
        "enable_siri": settings["enable_siri"], "enable_icloud": settings["enable_icloud"],
    }


def expected_profiles(settings):
    result = dict(PROFILE_SUFFIXES)
    if settings["embed_watch_app"]:
        result["WatchApp"] = ".watchkitapp"
    return result


def validate_icloud_services(value, *, provisioning_profile=False):
    # Apple TN2415: profiles may authorize iCloud services with a wildcard.
    # The signed app must instead declare concrete services, never "*".
    # https://developer.apple.com/library/archive/technotes/tn2415/_index.html
    services = [value] if isinstance(value, str) else value
    require(isinstance(services, list) and all(isinstance(item, str) for item in services),
            "iCloud services must be a string or list of strings")
    expected = {"CloudKit", "CloudDocuments"}
    permitted = ("*" in services or expected.issubset(services)) if provisioning_profile else set(services) == expected
    require(permitted, f"Enable both CloudKit and iCloud Documents (services: {services!r})")


def validate_profile(profile, config, suffix, now=None):
    now = now or dt.datetime.now(dt.timezone.utc)
    expires = profile.get("ExpirationDate")
    require(isinstance(expires, dt.datetime), "Provisioning profile has no expiration date")
    if expires.tzinfo is None:
        expires = expires.replace(tzinfo=dt.timezone.utc)
    require(expires > now, "Provisioning profile expired")
    require(profile.get("TeamIdentifier") == [config["team_id"]], "Profile belongs to another Apple team")
    # Telegram's build helper maps profiles using Team ID as the App ID prefix.
    require(profile.get("ApplicationIdentifierPrefix") == [config["team_id"]], "Legacy App ID prefixes are unsupported: create new App IDs under your Team ID")
    ent = profile.get("Entitlements", {})
    require(ent.get("application-identifier") == config["team_id"] + "." + config["bundle_id"] + suffix, "Profile Bundle ID does not match the expected app/extension")
    require(ent.get("get-task-allow") is False, "Use an App Store distribution profile, not development")
    require("ProvisionedDevices" not in profile and not profile.get("ProvisionsAllDevices"), "Ad Hoc/Enterprise profiles cannot be uploaded to TestFlight")
    require(ent.get("beta-reports-active") is True, "Profile must support App Store/TestFlight distribution")
    require(profile.get("DeveloperCertificates"), "Profile has no distribution certificate")
    if suffix != ".watchkitapp":
        require("group." + config["bundle_id"] in ent.get("com.apple.security.application-groups", []), "Enable the shared App Group on every iOS target and regenerate its profile")
    if suffix == "":
        require(ent.get("aps-environment") == "production", "Main profile must have production Push Notifications")
        if config["enable_siri"]:
            require(ent.get("com.apple.developer.siri") is True, "Enable Siri on the main App ID")
        if config["enable_icloud"]:
            require("iCloud." + config["bundle_id"] in ent.get("com.apple.developer.icloud-container-identifiers", []), "Add the matching iCloud container to the main App ID")
            validate_icloud_services(ent.get("com.apple.developer.icloud-services", []), provisioning_profile=True)
            require(ent.get("com.apple.developer.ubiquity-kvstore-identifier") in (config["team_id"] + ".*", config["team_id"] + "." + config["bundle_id"]), "Enable iCloud key-value storage")
    return ent


def unpack_profiles(data, destination):
    """Accept a flat ZIP of profiles; never extract attacker-controlled paths."""
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        entries = archive.infolist()
        require(1 <= len(entries) <= 32, "Profile ZIP must contain 1-32 files")
        require(sum(x.file_size for x in entries) <= 16 * 1024 * 1024, "Profile ZIP is too large")
        names = set()
        for entry in entries:
            name = entry.filename
            require(not entry.is_dir() and PurePosixPath(name).name == name and "\\" not in name and ":" not in name, "Profile ZIP must be flat (no folders or paths)")
            require(name.endswith(".mobileprovision") and name not in names, "Profile ZIP may contain only distinct .mobileprovision files")
            require((entry.external_attr >> 16) & 0o170000 != 0o120000, "Profile ZIP must not contain symbolic links")
            names.add(name)
            path = destination / name
            path.write_bytes(archive.read(entry))
            path.chmod(0o600)


def decode_secret(env, key):
    value = required(env, key)
    try:
        return base64.b64decode("".join(value.split()), validate=True)
    except ValueError:
        raise ConfigError(f"{key} must be valid Base64") from None


def check_host(*, require_build_space=True):
    require(platform.system() == "Darwin", "iOS compilation/signing requires macOS + Xcode; Windows supports 'validate' and the portable tests only")
    require(platform.machine() == "arm64", "Use an Apple Silicon macOS runner")
    versions = read_json(ROOT / "versions.json")
    actual = capture(["xcodebuild", "-version"]).splitlines()[0]
    require(actual == "Xcode " + versions["xcode"], f"Expected Xcode {versions['xcode']}; selected {actual}")
    require(int(platform.mac_ver()[0].split('.')[0]) >= int(versions["macos"]), "macOS image is older than versions.json")
    if require_build_space:
        require(shutil.disk_usage(ROOT).free >= 45 * 1024**3, "At least 45 GiB of free disk space is required before the iOS build")
    print(f"Apple Silicon / {actual} / macOS {platform.mac_ver()[0]}")


def validate():
    from app_store_checks import validate_source
    from elite_feature_checks import validate as validate_features
    from elite_tools_checks import validate as validate_tools
    try:
        validate_source()
        feature_audit = validate_features()
        tools_audit = validate_tools()
    except ValueError as exc:
        raise ConfigError(str(exc)) from None
    print(f"PASS: Elite source audit: {feature_audit['receipt_methods']} receipt methods, {feature_audit['reviewed_receipt_calls']} reviewed call sites (not runtime verification)")
    print(f"PASS: Elite tools source audit: {tools_audit} (not runtime verification)")
    settings = project()
    require(settings["display_name"] == "Elite", "Unexpected display name")
    upstream = capture(["git", "rev-parse", settings["upstream_commit"] + "^{commit}"])
    require(upstream == settings["upstream_commit"], "Pinned upstream commit is unavailable")
    capture(["git", "merge-base", "--is-ancestor", upstream, "HEAD"])
    status = capture(["git", "submodule", "status", "--recursive"])
    # capture().strip() removes the first leading space; inspect all other status markers.
    require(not any(line[:1] in "-+U" for line in status.splitlines()), "Some submodules are missing or not at the pinned commit")

    def pinned_modules(revision):
        entries = capture(["git", "ls-tree", "-r", revision], binary=True).splitlines()
        pins = {}
        for entry in entries:
            if entry.startswith(b"160000 commit "):
                metadata, path = entry.split(b"\t", 1)
                pins[path] = metadata.removeprefix(b"160000 commit ")
        return pins

    expected_pins = pinned_modules(upstream)
    tinylid_path = b"third-party/tinylid/tinylid"
    require(tinylid_path in expected_pins, "TinyLID is missing from the pinned upstream release")
    # Use the first TinyLID revision with both the GPL text and the Cargo license declaration.
    expected_pins[tinylid_path] = b"64739ceb84a49d2b57bf2b017ac5a70cb6659a4f"
    require(pinned_modules("HEAD") == expected_pins, "Submodule paths or commits differ from Elite's pinned revisions")
    modules = (ROOT / ".gitmodules").read_text(encoding="utf-8")
    require("url=../" not in modules and "url = ../" not in modules, "Relative Git URLs break personal forks")
    build = (ROOT / "Telegram/BUILD").read_text(encoding="utf-8")
    require("<key>CFBundleDisplayName</key>\n    <string>Telegram</string>" not in build, "Main display name is not Elite")
    require("<string>Elite</string>" in build, "Missing Elite branding")
    for target in ["ShareExtension", "NotificationContentExtension", "NotificationServiceExtension", "IntentsExtension", "WidgetExtension", "BroadcastUploadExtension"]:
        require('name = "' + target + '"' in build, f"Missing {target}")
    versions = read_json(ROOT / "versions.json")
    require(settings["upstream_tag"] == "release-" + versions["app"], "App version differs from the pinned Telegram release")
    yaml = (ROOT / "codemagic.yaml").read_text(encoding="utf-8")
    require('xcode: "' + versions["xcode"] + '"' in yaml, "Codemagic Xcode does not match versions.json")
    require(not re.search(r"^\s*triggering:", yaml, re.M), "Automatic triggers must remain opt-in")
    if re.search(r"^\s*publishing:", yaml, re.M):
        require(re.search(r"^\s*submit_to_testflight:\s*false\s*$", yaml, re.M)
                and re.search(r"^\s*submit_to_app_store:\s*false\s*$", yaml, re.M),
                "Personal TestFlight uploads must not submit to external beta review or App Store review")
    require(not (ROOT / ".gitlab-ci.yml").exists(), "Upstream deployment CI must remain archived")
    workflows = ROOT / ".github/workflows"
    reviewed = {"elite-checks.yml", "elite-ios.yml", "elite-testflight.yml"}
    require(all(path.name in reviewed for pattern in ("*.yml", "*.yaml") for path in workflows.glob(pattern)),
            "Review new GitHub workflows before enabling automatic runs or publishing")
    for path in (ROOT / "ci").rglob("*.py"):
        compile(path.read_text(encoding="utf-8"), str(path), "exec")
    # Exercise the REAL upstream parser with synthetic test-only values, never build with them.
    sample = {"TELEGRAM_API_ID": "123456789", "TELEGRAM_API_HASH": "a" * 32, "APPLE_TEAM_ID": "TESTTEAM01", "APP_STORE_APPLE_ID": "1234567890"}
    config = make_configuration(sample, settings)
    sys.path.insert(0, str(ROOT / "build-system/Make"))
    from BuildConfiguration import build_configuration_from_json
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "config.json"
        write_json(path, config)
        parsed = build_configuration_from_json(str(path))
        require(parsed.bundle_id == settings["bundle_id"] and parsed.enable_siri and parsed.enable_icloud, "Upstream configuration parser mismatch")
    print(f"PASS: upstream {upstream[:12]}, {len(status.splitlines())} pinned submodules, branding, six iOS extensions, Xcode pin and upstream configuration parser")


def prepare():
    check_host()
    config = make_configuration(os.environ, project())
    managed_signing = os.environ.get("ELITE_SIGNING_SOURCE") == "codemagic"
    if not managed_signing:
        require("ELITE_P12_PASSWORD" in os.environ, "Set ELITE_P12_PASSWORD (empty is allowed only for an unencrypted P12)")
    require(not PRIVATE.exists(), "elite-private already exists; run cleanup before preparing again")
    PRIVATE.mkdir(mode=0o700)
    try:
        raw = PRIVATE / "incoming"
        profiles = PRIVATE / "signing/profiles"
        certs = PRIVATE / "signing/certs"
        for path in [raw, profiles, certs]:
            path.mkdir(parents=True, mode=0o700)
        if managed_signing:
            # Codemagic ios_signing imports the selected certificate into its keychain.
            # The workflow fetches only the seven explicitly referenced Elite profiles.
            source = Path.home() / "Library/MobileDevice/Provisioning Profiles"
            require(source.is_dir(), "Codemagic provisioning profile directory is missing")
            for path in source.glob("*.mobileprovision"):
                shutil.copyfile(path, raw / path.name)
        else:
            p12 = certs / "distribution.p12"
            p12.write_bytes(decode_secret(os.environ, "ELITE_P12_BASE64"))
            p12.chmod(0o600)
            if os.environ.get("ELITE_SIGNING_SOURCE") == "github":
                from github_ci import download_profiles
                download_profiles(config, p12, raw)
            else:
                unpack_profiles(decode_secret(os.environ, "ELITE_PROFILES_ZIP_BASE64"), raw)
        expected = expected_profiles(project())
        found = set()
        for path in raw.iterdir():
            profile = plistlib.loads(capture(["security", "cms", "-D", "-i", path], binary=True))
            app_id = profile.get("Entitlements", {}).get("application-identifier", "")
            matches = [name for name, suffix in expected.items() if app_id == config["team_id"] + "." + config["bundle_id"] + suffix]
            require(len(matches) == 1, "ZIP contains a profile for an unexpected app/team")
            name = matches[0]
            require(name not in found, f"Duplicate profile for {name}")
            try:
                validate_profile(profile, config, expected[name])
            except ConfigError as exc:
                raise ConfigError(f"{name}: {exc}") from None
            shutil.copyfile(path, profiles / (name + ".mobileprovision"))
            found.add(name)
        require(found == set(expected), "Missing App Store profiles: " + ", ".join(sorted(set(expected) - found)))
        write_json(PRIVATE / "configuration.json", config, private=True)
        (ROOT / "build-input").mkdir(exist_ok=True)
        (ROOT / "build-input/elite.bazelrc").write_text("build --jobs=4\nbuild --local_resources=memory=HOST_RAM*0.65\n", encoding="utf-8")
        print(f"Validated {len(found)} App Store profiles; private configuration prepared (values not printed)")
    except Exception:
        shutil.rmtree(PRIVATE)
        raise


def check_identity():
    config = read_json(PRIVATE / "configuration.json")
    identities = capture(["security", "find-identity", "-v", "-p", "codesigning"])
    valid = set(re.findall(r'\b([A-Fa-f0-9]{40})\s+"(?:Apple Distribution|iPhone Distribution):[^\n]+"', identities))
    valid = {x.upper() for x in valid}
    require(valid, "No valid Apple Distribution identity with private key was imported")
    for name, suffix in expected_profiles(project()).items():
        profile = plistlib.loads(capture(["security", "cms", "-D", "-i", PRIVATE / "signing/profiles" / (name + ".mobileprovision")], binary=True))
        validate_profile(profile, config, suffix)
        hashes = {hashlib.sha1(cert).hexdigest().upper() for cert in profile["DeveloperCertificates"]}
        require(bool(hashes & valid), f"{name} profile does not include the imported Distribution certificate")
    print("PASS: all profiles match a usable Distribution identity")


def check_publishing():
    """Check the API key's app access before compiling, then pin altool's target."""
    config = make_configuration(os.environ, project())
    app_id = config["appstore_id"]
    try:
        response = capture(["app-store-connect", "apps", "get", app_id, "--json"])
    except ConfigError:
        raise ConfigError("App Store Connect cannot read APP_STORE_APPLE_ID with the selected integration. "
                          "Check the app ID, API key access and Apple team before building.") from None
    try:
        app = json.loads(response)
    except json.JSONDecodeError:
        raise ConfigError("App Store Connect returned invalid app metadata") from None
    if isinstance(app, dict) and "data" in app:
        app = app["data"]
    require(isinstance(app, dict) and app.get("id") == app_id,
            "App Store Connect returned a different application ID")
    attributes = app.get("attributes", {})
    require(isinstance(attributes, dict) and attributes.get("bundleId") == config["bundle_id"],
            "APP_STORE_APPLE_ID belongs to a different Bundle ID; correct elite_credentials")
    env_path = os.environ.get("GITHUB_ENV") or os.environ.get("CM_ENV")
    require(env_path, "GITHUB_ENV or CM_ENV is required to configure the publishing step")
    # This is the numeric app record ID, NOT publish --apple-id (the login email).
    # The built-in publisher forwards this documented environment option to altool.
    with Path(env_path).open("a", encoding="utf-8") as env_file:
        env_file.write(f"\nAPP_STORE_CONNECT_ALTOOL_ADDITIONAL_ARGUMENTS=--apple-id {app_id}\n")
    print("PASS: App Store Connect app ID and Bundle ID match; explicit altool app ID configured")


def build_number(env):
    explicit = env.get("ELITE_BUILD_NUMBER", "").strip()
    if explicit:
        require(explicit.isdigit() and 0 < int(explicit) <= 999999999, "ELITE_BUILD_NUMBER must be 1..999999999")
        return explicit
    if env.get("GITHUB_ACTIONS") == "true":
        # Distinct from Codemagic's 100000 range; a rerun must get a new number.
        run = env.get("GITHUB_RUN_NUMBER", "")
        attempt = env.get("GITHUB_RUN_ATTEMPT", "")
        require(run.isdigit() and attempt.isdigit() and 1 <= int(attempt) < 100,
                "GitHub run number/attempt is missing or invalid")
        number = 200000 + int(run) * 100 + int(attempt)
        require(0 < int(run) and number <= 999999999, "GitHub build number is out of range")
        return str(number)
    index = env.get("PROJECT_BUILD_NUMBER", "").strip()
    require(index.isdigit(), "Set ELITE_BUILD_NUMBER outside Codemagic (or when continuing an existing version)")
    offset = env.get("ELITE_BUILD_NUMBER_OFFSET", "100000")
    require(offset.isdigit(), "ELITE_BUILD_NUMBER_OFFSET must be nonnegative")
    number = int(index) + int(offset)
    require(0 < number <= 999999999, "Computed build number is out of range")
    return str(number)


def redact(line, env):
    for key in ("TELEGRAM_API_HASH", "ELITE_P12_PASSWORD", "ELITE_P12_BASE64", "ELITE_PROFILES_ZIP_BASE64",
                "APP_STORE_CONNECT_PRIVATE_KEY", "ELITE_KEYCHAIN_PASSWORD"):
        value = env.get(key, "")
        if value:
            line = line.replace(value, "[REDACTED]")
    return line


def build(*, dependencies_only=False):
    check_host()
    number = build_number(os.environ)
    config = read_json(PRIVATE / "configuration.json")
    settings = project()
    ARTIFACTS.mkdir(exist_ok=True)
    # Never leave a previous successful IPA beside a failed build.
    for name in ("Elite.ipa", "Elite.DSYMs.zip", "verification.json", "build-metadata.json", "build-performance.json"):
        (ARTIFACTS / name).unlink(missing_ok=True)
    args = [sys.executable, "build-system/Make/Make.py", "--cacheDir=" + str(ROOT / "build-input/bazel-cache"),
            "build", "--configurationPath=" + str(PRIVATE / "configuration.json"),
            "--codesigningInformationPath=" + str(PRIVATE / "signing"), "--buildNumber=" + number,
            "--configuration=release_arm64"]
    if dependencies_only:
        # The isolated graph is mostly C/C++ objects. Retain the memory budget
        # and keep the four-job limit for the much larger Swift UI build.
        with (ROOT / "build-input/elite.bazelrc").open("a", encoding="utf-8") as rc:
            rc.write("build --jobs=6\n")
        args.append("--target=//Telegram:EliteBuildDependencies")
    else:
        args.append("--outputBuildArtifactsPath=" + str(PRIVATE / "output"))
    # Fail fast for routine releases. Opt in when collecting several independent errors.
    if os.environ.get("ELITE_CONTINUE_ON_ERROR") == "1":
        args.append("--continueOnError")
    if settings["embed_watch_app"]:
        args += ["--embedWatchApp", "--watchApiId=" + config["api_id"], "--watchApiHash=" + config["api_hash"],
                 "--watchProvisioningProfile=" + str(PRIVATE / "signing/profiles/WatchApp.mobileprovision")]
    started = time.monotonic()
    bazel_summary = []
    with (ARTIFACTS / "build.log").open("w", encoding="utf-8") as log:
        proc = subprocess.Popen(args, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace")
        for line in proc.stdout:
            safe = redact(line, os.environ).replace(config["api_hash"], "[REDACTED]")
            print(safe, end="", flush=True)
            log.write(safe)
            if safe.startswith("INFO:") and ("Elapsed time:" in safe or " processes:" in safe):
                bazel_summary.append(safe.strip())
        status = proc.wait()
    write_json(ARTIFACTS / "build-performance.json", {
        "elapsed_seconds": round(time.monotonic() - started, 2),
        "exit_code": status, "bazel_summary": bazel_summary,
    })
    require(status == 0, "Official Bazel build failed; see sanitized artifacts/build.log")
    if dependencies_only:
        print("Built release dependencies for the encrypted cache. No IPA was produced.")
        return
    # Leave uploadable files private until verify_ipa has checked every bundle.
    # Codemagic publishing can run after a failed script.
    write_json(ARTIFACTS / "build-metadata.json", {
        "elite_commit": capture(["git", "rev-parse", "HEAD"]), "upstream_commit": settings["upstream_commit"],
        "bundle_id": config["bundle_id"], "build_number": number, "versions": read_json(ROOT / "versions.json"),
        "submodules": capture(["git", "submodule", "status", "--recursive"]).splitlines(),
        "ipa_sha256": hashlib.sha256((PRIVATE / "output/Telegram.ipa").read_bytes()).hexdigest(),
    })


def verify_ipa():
    # The compiler has already consumed part of the pre-build disk allowance.
    check_host(require_build_space=False)
    config = read_json(PRIVATE / "configuration.json")
    metadata = read_json(ARTIFACTS / "build-metadata.json")
    with tempfile.TemporaryDirectory(prefix="elite-ipa-") as tmp:
        capture(["ditto", "-x", "-k", PRIVATE / "output/Telegram.ipa", tmp])
        apps = list((Path(tmp) / "Payload").glob("*.app"))
        require(len(apps) == 1, "IPA must contain exactly one app")
        app = apps[0]
        from app_store_checks import validate_bundle
        try:
            validate_bundle(app, plistlib.loads((app / "Info.plist").read_bytes()))
        except ValueError as exc:
            raise ConfigError(str(exc)) from None
        bundles = [app] + list((app / "PlugIns").glob("*.appex")) + list((app / "Watch").glob("*.app"))
        expected = {config["bundle_id"] + suffix: name for name, suffix in expected_profiles(project()).items()}
        checked = []
        for bundle in bundles:
            info = plistlib.loads((bundle / "Info.plist").read_bytes())
            bid = info["CFBundleIdentifier"]
            require(bid in expected, "Unexpected signed bundle in IPA")
            require(info.get("CFBundleDisplayName") == "Elite", f"{bid}: display name is not Elite")
            require(info["CFBundleVersion"] == metadata["build_number"], "App/extension build numbers do not match")
            require(info["CFBundleShortVersionString"] == metadata["versions"]["app"], "App/extension release versions do not match")
            require("arm64" in capture(["lipo", "-archs", bundle / info["CFBundleExecutable"]]), "Device binary is not arm64")
            capture(["codesign", "--verify", "--deep", "--strict", bundle])
            ent = plistlib.loads(capture(["codesign", "-d", "--entitlements", ":-", bundle], binary=True))
            require(ent.get("application-identifier") == config["team_id"] + "." + bid, "Signed application-identifier mismatch")
            require(not ent.get("get-task-allow", False), "IPA has debug entitlements")
            suffix = bid[len(config["bundle_id"]):]
            profile = plistlib.loads(capture(["security", "cms", "-D", "-i", bundle / "embedded.mobileprovision"], binary=True))
            validate_profile(profile, config, suffix)
            if suffix != ".watchkitapp":
                require("group." + config["bundle_id"] in ent.get("com.apple.security.application-groups", []), f"{bid}: shared App Group missing from actual signature")
            if bundle == app:
                if config["enable_icloud"]:
                    validate_icloud_services(ent.get("com.apple.developer.icloud-services", []))
                require(ent.get("aps-environment") == "production", "IPA is not signed for production APNs")
                require(info.get("MinimumOSVersion") == "15.0", "Unexpected iOS deployment target")
                schemes = [scheme for item in info.get("CFBundleURLTypes", []) for scheme in item.get("CFBundleURLSchemes", [])]
                require(project()["url_scheme"] in schemes, "Elite URL scheme missing")
                push_identity = {
                    "bundle_id": bid,
                    "application_identifier": ent["application-identifier"],
                    "aps_environment": ent["aps-environment"],
                    "profile_aps_environment": profile["Entitlements"]["aps-environment"],
                    "version": info["CFBundleShortVersionString"],
                    "build_number": info["CFBundleVersion"],
                    "telegram_api_id_from_configuration": config["api_id"],
                }
            checked.append(bid)
        require(set(checked) == set(expected) and len(checked) == len(expected), "Required extension or Watch app missing/duplicated in IPA")
    with (PRIVATE / "output/Telegram.ipa").open("rb") as ipa_file:
        ipa_hash = hashlib.sha256()
        for block in iter(lambda: ipa_file.read(1024 * 1024), b""):
            ipa_hash.update(block)
    write_json(ARTIFACTS / "verification.json", {
        "signed_bundles": checked, "production_apns": True, "codesign_verified": True,
        "app_store_resource_checks": True, "push_identity": push_identity,
        "ipa_sha256": ipa_hash.hexdigest(), "runtime_tested": False,
        "telegram_push_delivery_tested": False, "apple_upload_validated": False,
    })
    shutil.copyfile(PRIVATE / "output/Telegram.DSYMs.zip", ARTIFACTS / "Elite.DSYMs.zip")
    # Expose the IPA last, only after signature/entitlement verification succeeds.
    pending = ARTIFACTS / "Elite.ipa.pending"
    shutil.copyfile(PRIVATE / "output/Telegram.ipa", pending)
    pending.replace(ARTIFACTS / "Elite.ipa")
    print(f"PASS: signed IPA and all {len(checked)} app/extension bundles; device/runtime testing remains required")


def cleanup():
    # Fixed workspace-local paths only. The ephemeral Codemagic keychain is VM-owned.
    for path in (PRIVATE, ROOT / "build-input/configuration-repository", ROOT / "build-input/configuration-repository-workdir", ROOT / "build-input/bazel-cache"):
        require(path.resolve().is_relative_to(ROOT), "Cleanup path escaped the workspace")
        if path.exists():
            shutil.rmtree(path)
    (ROOT / "build-input/elite.bazelrc").unlink(missing_ok=True)
    print("Removed temporary API/signing files and local action cache")


def main():
    commands = {"validate": validate, "check-host": check_host, "prepare": prepare, "check-identity": check_identity, "check-publishing": check_publishing, "build": build, "verify-ipa": verify_ipa, "cleanup": cleanup,
                "build-dependencies": lambda: build(dependencies_only=True)}
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=commands)
    args = parser.parse_args()
    os.chdir(ROOT)
    try:
        commands[args.command]()
    except (ConfigError, OSError, zipfile.BadZipFile, plistlib.InvalidFileException) as exc:
        print("ERROR: " + redact(str(exc), os.environ), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
