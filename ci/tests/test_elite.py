import base64
import copy
import datetime as dt
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import elite


class ConfigurationTests(unittest.TestCase):
    def setUp(self):
        self.env = {"TELEGRAM_API_ID": "123456789", "TELEGRAM_API_HASH": "a" * 32,
                    "APPLE_TEAM_ID": "TESTTEAM01", "APP_STORE_APPLE_ID": "1234567890"}
        self.settings = elite.project()

    def test_upstream_shape_and_features(self):
        config = elite.make_configuration(self.env, self.settings)
        self.assertTrue(config["enable_icloud"])
        self.assertTrue(config["enable_siri"])
        self.assertEqual(config["is_appstore_build"], "true")
        self.assertEqual(config["premium_iap_product_id"], "")
        self.assertEqual(config["app_specific_url_scheme"], self.settings["url_scheme"])

    def test_missing_credentials_fail_closed(self):
        for key in self.env:
            with self.subTest(key=key), self.assertRaises(elite.ConfigError):
                elite.make_configuration({k: v for k, v in self.env.items() if k != key}, self.settings)

    def test_official_credentials_and_invalid_values_rejected(self):
        cases = {"TELEGRAM_API_ID": ["8", "0", "-1", "2147483648", '1"\n'],
                 "TELEGRAM_API_HASH": ["", "0" * 32, 'a"\n' * 16],
                 "APPLE_TEAM_ID": ["C67CF9S4VU", "short", "abcdefghij"],
                 "APP_STORE_APPLE_ID": ["686449807", "0", "app.id"],
                 "ELITE_PREMIUM_PRODUCT_ID": ["org.telegram.telegramPremium.monthly", 'a"']}
        for key, values in cases.items():
            for value in values:
                with self.subTest(key=key, value=value), self.assertRaises(elite.ConfigError):
                    elite.make_configuration(dict(self.env, **{key: value}), self.settings)

    def test_bundle_and_scheme_cannot_inject_starlark_or_xml(self):
        for key, value in [("bundle_id", 'org.test.a"'), ("bundle_id", "ph.telegra.Telegraph"), ("url_scheme", "tg"), ("url_scheme", "elite</string>")]:
            with self.subTest(key=key), self.assertRaises(elite.ConfigError):
                elite.make_configuration(self.env, dict(self.settings, **{key: value}))

    def test_build_number_is_project_scoped_and_overridable(self):
        self.assertEqual(elite.build_number({"PROJECT_BUILD_NUMBER": "13"}), "100013")
        self.assertEqual(elite.build_number({"ELITE_BUILD_NUMBER": "200001"}), "200001")
        for env in ({}, {"ELITE_BUILD_NUMBER": "-1"}, {"ELITE_BUILD_NUMBER": "1000000000"}, {"PROJECT_BUILD_NUMBER": "x"}):
            with self.assertRaises(elite.ConfigError):
                elite.build_number(env)

    def test_secret_redaction(self):
        self.assertNotIn("a" * 32, elite.redact("hash=" + "a" * 32, self.env))


class ProfileTests(unittest.TestCase):
    def setUp(self):
        self.config = elite.make_configuration({"TELEGRAM_API_ID": "123456789", "TELEGRAM_API_HASH": "a" * 32, "APPLE_TEAM_ID": "TESTTEAM01", "APP_STORE_APPLE_ID": "1234567890"}, elite.project())
        bundle = self.config["bundle_id"]
        self.profile = {
            "ExpirationDate": dt.datetime(2099, 1, 1), "TeamIdentifier": ["TESTTEAM01"],
            "ApplicationIdentifierPrefix": ["TESTTEAM01"], "DeveloperCertificates": [b"TEST ONLY"],
            "Entitlements": {"application-identifier": "TESTTEAM01." + bundle,
                             "get-task-allow": False, "beta-reports-active": True,
                             "aps-environment": "production", "com.apple.developer.siri": True,
                             "com.apple.security.application-groups": ["group." + bundle],
                             "com.apple.developer.icloud-container-identifiers": ["iCloud." + bundle],
                             "com.apple.developer.icloud-services": ["CloudKit", "CloudDocuments"],
                             "com.apple.developer.ubiquity-kvstore-identifier": "TESTTEAM01.*"},
        }

    def test_complete_distribution_profile(self):
        elite.validate_profile(self.profile, self.config, "")

    def test_apple_icloud_profile_wildcards(self):
        for value in ("*", ["*"]):
            with self.subTest(value=value):
                self.profile["Entitlements"]["com.apple.developer.icloud-services"] = value
                elite.validate_profile(self.profile, self.config, "")

    def test_partial_or_invalid_icloud_profile_services_rejected(self):
        for value in ([], ["CloudKit"], ["CloudDocuments"], "CloudKit", None, {"*": True}, [None]):
            with self.subTest(value=value), self.assertRaises(elite.ConfigError):
                elite.validate_icloud_services(value, provisioning_profile=True)

    def test_signed_app_requires_concrete_icloud_services(self):
        elite.validate_icloud_services(["CloudKit", "CloudDocuments"])
        for value in ("*", ["*"], ["CloudKit"], ["CloudDocuments"], ["CloudKit", "CloudDocuments", "*"]):
            with self.subTest(value=value), self.assertRaises(elite.ConfigError):
                elite.validate_icloud_services(value)

    def test_extension_profile_matches_exact_suffix(self):
        self.profile["Entitlements"]["application-identifier"] += ".Share"
        elite.validate_profile(self.profile, self.config, ".Share")
        with self.assertRaises(elite.ConfigError):
            elite.validate_profile(self.profile, self.config, ".Widget")

    def test_bad_distribution_metadata_rejected(self):
        for key, value in [("ExpirationDate", dt.datetime(2000, 1, 1)), ("TeamIdentifier", ["OTHERTEAM1"]), ("ApplicationIdentifierPrefix", ["OLDPREFIX1"]), ("ProvisionedDevices", ["test-device"]), ("ProvisionsAllDevices", True), ("DeveloperCertificates", [])]:
            with self.subTest(key=key), self.assertRaises(elite.ConfigError):
                elite.validate_profile(dict(self.profile, **{key: value}), self.config, "")

    def test_missing_capabilities_rejected(self):
        for key in list(self.profile["Entitlements"]):
            modified = copy.deepcopy(self.profile)
            del modified["Entitlements"][key]
            with self.subTest(key=key), self.assertRaises(elite.ConfigError):
                elite.validate_profile(modified, self.config, "")

    def test_development_push_rejected(self):
        self.profile["Entitlements"]["aps-environment"] = "development"
        with self.assertRaises(elite.ConfigError):
            elite.validate_profile(self.profile, self.config, "")

    def test_watch_profile_is_separate_and_optional(self):
        self.assertEqual(len(elite.expected_profiles(elite.project())), 7)
        self.assertEqual(len(elite.expected_profiles(dict(elite.project(), embed_watch_app=True))), 8)


class ArchiveTests(unittest.TestCase):
    def archive(self, name):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as z:
            z.writestr(name, b"test-only")
        return data.getvalue()

    def test_flat_profile_zip(self):
        with tempfile.TemporaryDirectory() as tmp:
            elite.unpack_profiles(self.archive("Main.mobileprovision"), Path(tmp))
            self.assertEqual((Path(tmp) / "Main.mobileprovision").read_bytes(), b"test-only")

    def test_traversal_nested_paths_and_other_files_rejected(self):
        for name in ("../escape.mobileprovision", "/escape.mobileprovision", "sub/main.mobileprovision", "..\\escape.mobileprovision", "C:escape.mobileprovision", "cert.p12"):
            with self.subTest(name=name), tempfile.TemporaryDirectory() as tmp, self.assertRaises(elite.ConfigError):
                elite.unpack_profiles(self.archive(name), Path(tmp))

    def test_invalid_base64_never_echoes_secret(self):
        with self.assertRaises(elite.ConfigError) as raised:
            elite.decode_secret({"SECRET": "***private-value***"}, "SECRET")
        self.assertNotIn("private-value", str(raised.exception))

    def test_valid_base64(self):
        self.assertEqual(elite.decode_secret({"SECRET": base64.b64encode(b"test").decode()}, "SECRET"), b"test")


if __name__ == "__main__":
    unittest.main()
