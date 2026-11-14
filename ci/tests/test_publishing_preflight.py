"""App identity and publisher environment handoff, without contacting Apple."""
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import elite


class PublishingPreflightTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.env_file = Path(self.tmp.name).resolve() / "cm_env"
        self.env_file.write_text("EXISTING=value\n")
        self.env = {"TELEGRAM_API_ID": "123456789", "TELEGRAM_API_HASH": "a" * 32,
                    "APPLE_TEAM_ID": "TESTTEAM01", "APP_STORE_APPLE_ID": "1234567890",
                    "CM_ENV": str(self.env_file)}
        self.app = {"type": "apps", "id": "1234567890",
                    "attributes": {"bundleId": elite.project()["bundle_id"]}}

    def run_preflight(self, response):
        with patch.dict(elite.os.environ, self.env, clear=True), \
             patch.object(elite, "capture", return_value=json.dumps(response)) as capture, \
             redirect_stdout(io.StringIO()) as output:
            elite.check_publishing()
        self.assertNotIn("a" * 32, output.getvalue())
        return capture

    def test_valid_app_pins_numeric_id_for_altool_and_preserves_existing_environment(self):
        for response in (self.app, {"data": self.app}):
            with self.subTest(envelope="data" in response):
                self.env_file.write_text("EXISTING=value\n")
                capture = self.run_preflight(response)
                capture.assert_called_once_with(["app-store-connect", "apps", "get", "1234567890", "--json"])
                self.assertEqual(self.env_file.read_text(),
                    "EXISTING=value\n\nAPP_STORE_CONNECT_ALTOOL_ADDITIONAL_ARGUMENTS=--apple-id 1234567890\n")

    def test_wrong_app_bundle_and_malformed_response_do_not_configure_publishing(self):
        for response in ({"id": "9876543210", "attributes": self.app["attributes"]},
                         dict(self.app, attributes={"bundleId": "org.someone.else"}),
                         dict(self.app, attributes=None), [], {"data": []}):
            with self.subTest(response=response), self.assertRaises(elite.ConfigError):
                self.run_preflight(response)
            self.assertEqual(self.env_file.read_text(), "EXISTING=value\n")

    def test_api_failure_is_early_actionable_and_does_not_leak_output(self):
        with patch.dict(elite.os.environ, self.env, clear=True), \
             patch.object(elite, "capture", side_effect=elite.ConfigError("sensitive test output")):
            with self.assertRaisesRegex(elite.ConfigError, "API key access") as raised:
                elite.check_publishing()
        self.assertNotIn("sensitive", str(raised.exception))
        self.assertEqual(self.env_file.read_text(), "EXISTING=value\n")

    def test_invalid_json_is_rejected_without_exporting_an_app_id(self):
        with patch.dict(elite.os.environ, self.env, clear=True), \
             patch.object(elite, "capture", return_value="not JSON"):
            with self.assertRaisesRegex(elite.ConfigError, "invalid app metadata"):
                elite.check_publishing()
        self.assertEqual(self.env_file.read_text(), "EXISTING=value\n")

    def test_missing_environment_handoff_fails_before_compilation(self):
        del self.env["CM_ENV"]
        with self.assertRaisesRegex(elite.ConfigError, "CM_ENV"):
            self.run_preflight(self.app)


if __name__ == "__main__":
    unittest.main()
