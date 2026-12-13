"""Exercise release failure paths without real credentials or an Apple toolchain."""
import datetime as dt
import io
from pathlib import Path
import plistlib
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import elite
from app_store_checks import PURPOSE_KEYS, source_contract


class BuildFailureTests(unittest.TestCase):
    def test_dependency_stage_uses_release_platform_and_never_exports_ipa(self):
        from build_contract import evaluate_rule_arguments
        from types import SimpleNamespace
        targets = evaluate_rule_arguments()
        deps = targets["EliteBuildDependencies"]
        self.assertEqual(deps["platform_type"], "ios")
        self.assertEqual(deps["minimum_os_version"], targets["Telegram"]["minimum_os_version"])
        self.assertIn("manual", deps["tags"])
        for label in deps["deps"]:
            package, _, target = label[2:].partition(":")
            self.assertIn('name = "' + (target or Path(package).name) + '"',
                          (elite.ROOT / package / "BUILD").read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            (root / "build-input").mkdir()
            artifacts = root / "artifacts"
            artifacts.mkdir()
            (artifacts / "Elite.ipa").write_bytes(b"OLD")
            elite.write_json(root / "private/configuration.json", {"api_hash": "a" * 32})
            process = SimpleNamespace(stdout=io.StringIO(""), wait=lambda: 0)
            with patch.object(elite, "ROOT", root), patch.object(elite, "PRIVATE", root / "private"), \
                 patch.object(elite, "ARTIFACTS", artifacts), patch.object(elite, "check_host"), \
                 patch.object(elite, "project", return_value={"embed_watch_app": False}), \
                 patch.dict(elite.os.environ, {"PROJECT_BUILD_NUMBER": "31"}, clear=True), \
                 patch.object(elite.subprocess, "Popen", return_value=process) as popen:
                elite.build(dependencies_only=True)
            command = popen.call_args.args[0]
            self.assertIn("--target=//Telegram:EliteBuildDependencies", command)
            self.assertIn("--configuration=release_arm64", command)
            self.assertFalse(any(arg.startswith("--outputBuildArtifactsPath") for arg in command))
            self.assertFalse((artifacts / "Elite.ipa").exists())
            self.assertFalse((artifacts / "build-metadata.json").exists())

    def test_compile_failure_is_fail_fast_sanitized_and_records_timing_without_stale_ipa(self):
        from types import SimpleNamespace
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            private = root / "private"
            artifacts = root / "artifacts"
            artifacts.mkdir()
            elite.write_json(private / "configuration.json", {"api_hash": "a" * 32})
            for diagnostic in (False, True):
                (artifacts / "Elite.ipa").write_bytes(b"PREVIOUS IPA")
                env = {"ELITE_BUILD_NUMBER": "100027", "TELEGRAM_API_HASH": "a" * 32}
                if diagnostic:
                    env["ELITE_CONTINUE_ON_ERROR"] = "1"
                process = SimpleNamespace(stdout=io.StringIO(
                    "error: " + "a" * 32 + "\nINFO: Elapsed time: 2s, Critical Path: 1s\n"
                    "INFO: 10 processes: 7 disk cache hit, 3 local.\n"), wait=lambda: 1)
                with patch.object(elite, "ROOT", root), patch.object(elite, "PRIVATE", private), \
                     patch.object(elite, "ARTIFACTS", artifacts), patch.object(elite, "check_host"), \
                     patch.object(elite, "project", return_value={"embed_watch_app": False}), \
                     patch.dict(elite.os.environ, env, clear=True), \
                     patch.object(elite.subprocess, "Popen", return_value=process) as popen:
                    with self.assertRaisesRegex(elite.ConfigError, "Official Bazel build failed"):
                        elite.build()
                command = popen.call_args.args[0]
                self.assertEqual("--continueOnError" in command, diagnostic)
                self.assertIn("--configuration=release_arm64", command)
                self.assertIn("build-system/Make/Make.py", command)
                self.assertNotIn("--target", command)
                self.assertFalse((artifacts / "Elite.ipa").exists())
                self.assertNotIn("a" * 32, (artifacts / "build.log").read_text())
                metrics = elite.read_json(artifacts / "build-performance.json")
                self.assertEqual(metrics["exit_code"], 1)
                self.assertGreaterEqual(metrics["elapsed_seconds"], 0)
                self.assertEqual(len(metrics["bazel_summary"]), 2)


class HostTests(unittest.TestCase):
    def test_disk_reserve_is_only_required_before_compilation(self):
        with patch.object(elite.platform, "system", return_value="Darwin"), \
             patch.object(elite.platform, "machine", return_value="arm64"), \
             patch.object(elite.platform, "mac_ver", return_value=("27.0.1", (), "")), \
             patch.object(elite, "capture", return_value="Xcode 27.1\nBuild version test"), \
             patch.object(elite.shutil, "disk_usage", return_value=shutil._ntuple_diskusage(100, 90, 10)):
            with self.assertRaisesRegex(elite.ConfigError, "45 GiB"):
                elite.check_host()
            elite.check_host(require_build_space=False)


class IpaGateTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.private = root / "private"
        self.artifacts = root / "artifacts"
        self.artifacts.mkdir()
        self.config = elite.make_configuration({
            "TELEGRAM_API_ID": "123456789", "TELEGRAM_API_HASH": "a" * 32,
            "APPLE_TEAM_ID": "TESTTEAM01", "APP_STORE_APPLE_ID": "1234567890",
        }, elite.project())
        elite.write_json(self.private / "configuration.json", self.config)
        elite.write_json(self.artifacts / "build-metadata.json", {
            "build_number": "100006", "versions": {"app": "13.1.1"},
        })
        (self.private / "output").mkdir()
        (self.private / "output/Telegram.ipa").write_bytes(b"TEST IPA")
        (self.private / "output/Telegram.DSYMs.zip").write_bytes(b"TEST SYMBOLS")
        self.fail_signature = False
        self.missing_extension = False
        self.bad_cloud_services = False
        self.missing_store_icon = False
        self.embedded_apple_font = False
        self.sandbox_signature = False
        self.wrong_signed_bundle = False
        self.store_info, self.icon_folders = source_contract()
        for name, value in (("PRIVATE", self.private), ("ARTIFACTS", self.artifacts)):
            p = patch.object(elite, name, value)
            p.start()
            self.addCleanup(p.stop)
        p = patch.object(elite, "check_host")
        self.host = p.start()
        self.addCleanup(p.stop)
        p = patch.object(elite, "capture", side_effect=self.capture)
        p.start()
        self.addCleanup(p.stop)

    def entitlements(self, suffix):
        config = self.config
        bundle = config["bundle_id"]
        return {
            "application-identifier": config["team_id"] + "." + bundle + suffix,
            "get-task-allow": False, "beta-reports-active": True,
            "aps-environment": "production", "com.apple.developer.siri": True,
            "com.apple.security.application-groups": ["group." + bundle],
            "com.apple.developer.icloud-container-identifiers": ["iCloud." + bundle],
            "com.apple.developer.icloud-services": ["CloudKit", "CloudDocuments"],
            "com.apple.developer.ubiquity-kvstore-identifier": config["team_id"] + "." + bundle,
        }

    def capture(self, args, binary=False):
        if args[0] == "ditto":
            self.assertEqual(Path(args[3]), self.private / "output/Telegram.ipa")
            app = Path(args[4]) / "Payload/Telegram.app"
            for name, suffix in elite.PROFILE_SUFFIXES.items():
                if self.missing_extension and name == "Share":
                    continue
                bundle = app if not suffix else app / "PlugIns" / (name + ".appex")
                bundle.mkdir(parents=True, exist_ok=True)
                info = {
                    "CFBundleIdentifier": self.config["bundle_id"] + suffix,
                    "CFBundleDisplayName": "Elite", "CFBundleVersion": "100006",
                    "CFBundleShortVersionString": "13.1.1", "CFBundleExecutable": name,
                    "MinimumOSVersion": "15.0",
                    "CFBundleURLTypes": [{"CFBundleURLSchemes": [elite.project()["url_scheme"]]}],
                }
                if not suffix:
                    for key in (*PURPOSE_KEYS, "CFBundleIcons", "CFBundleIcons~ipad"):
                        info[key] = self.store_info[key]
                (bundle / "Info.plist").write_bytes(plistlib.dumps(info))
            for folder in self.icon_folders:
                for icon in folder.glob("*.png"):
                    if self.missing_store_icon and icon.name == "WhiteFilledIconLargeIpad@2x.png":
                        continue
                    (app / icon.name).write_bytes(icon.read_bytes())
            if self.embedded_apple_font:
                source = elite.ROOT / "submodules/TelegramUI/Resources/Fonts/AremacFS-Regular.otf"
                (app / "RenamedFont.otf").write_bytes(source.read_bytes())
            return ""
        if args[0] == "lipo":
            return "arm64"
        if args[0] == "codesign" and "--verify" in args:
            if self.fail_signature:
                raise elite.ConfigError("test signature failure")
            return ""
        bundle = Path(args[-1]).parent if args[0] == "security" else Path(args[-1])
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        suffix = info["CFBundleIdentifier"][len(self.config["bundle_id"]):]
        ent = self.entitlements(suffix)
        if args[0] == "codesign":
            if self.sandbox_signature and not suffix:
                ent["aps-environment"] = "development"
            if self.wrong_signed_bundle and not suffix:
                ent["application-identifier"] = self.config["team_id"] + ".another.app"
            if self.bad_cloud_services and not suffix:
                ent["com.apple.developer.icloud-services"] = ["*"]
            return plistlib.dumps(ent)
        if args[0] == "security":
            return plistlib.dumps({
                "ExpirationDate": dt.datetime(2099, 1, 1),
                "TeamIdentifier": [self.config["team_id"]],
                "ApplicationIdentifierPrefix": [self.config["team_id"]],
                "DeveloperCertificates": [b"TEST ONLY"], "Entitlements": ent,
            })
        self.fail(f"Unexpected command: {args[0]}")

    def test_valid_seven_bundle_ipa_is_exported_only_after_verification(self):
        elite.verify_ipa()
        self.assertEqual((self.artifacts / "Elite.ipa").read_bytes(), b"TEST IPA")
        self.assertFalse((self.artifacts / "Elite.ipa.pending").exists())
        report = elite.read_json(self.artifacts / "verification.json")
        self.assertEqual(len(report["signed_bundles"]), 7)
        self.assertEqual(report["push_identity"]["build_number"], "100006")
        self.assertEqual(report["push_identity"]["aps_environment"], "production")
        self.assertEqual(report["push_identity"]["bundle_id"], self.config["bundle_id"])
        self.assertEqual(report["push_identity"]["telegram_api_id_from_configuration"], self.config["api_id"])
        self.assertEqual(report["ipa_sha256"], elite.hashlib.sha256(b"TEST IPA").hexdigest())
        self.assertFalse(report["telegram_push_delivery_tested"])
        self.assertNotIn("api_hash", report["push_identity"])
        self.host.assert_called_once_with(require_build_space=False)

    def test_verification_failures_never_expose_an_ipa_to_publishing(self):
        for flag in ("fail_signature", "missing_extension", "bad_cloud_services", "missing_store_icon", "embedded_apple_font", "sandbox_signature", "wrong_signed_bundle"):
            with self.subTest(flag=flag):
                setattr(self, flag, True)
                with self.assertRaises(elite.ConfigError):
                    elite.verify_ipa()
                setattr(self, flag, False)
                self.assertFalse((self.artifacts / "Elite.ipa").exists())
                self.assertFalse((self.artifacts / "verification.json").exists())

    def test_failed_artifact_copy_does_not_expose_partial_ipa(self):
        real_copy = shutil.copyfile

        def failing_copy(source, destination):
            if Path(destination).name == "Elite.ipa.pending":
                Path(destination).write_bytes(b"PARTIAL")
                raise OSError("test disk full")
            return real_copy(source, destination)

        with patch.object(elite.shutil, "copyfile", side_effect=failing_copy):
            with self.assertRaisesRegex(OSError, "disk full"):
                elite.verify_ipa()
        self.assertFalse((self.artifacts / "Elite.ipa").exists())


if __name__ == "__main__":
    unittest.main()
