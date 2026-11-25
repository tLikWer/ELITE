"""GitHub release boundaries and real profile-selection failure cases."""
import copy
import datetime as dt
import hashlib
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import elite
import github_ci
import test_elite

try:
    import yaml
except ImportError:
    yaml = None


class GitHubBuildNumbers(unittest.TestCase):
    def test_runs_and_retries_have_distinct_numbers(self):
        env = {"GITHUB_ACTIONS": "true", "GITHUB_RUN_NUMBER": "7", "GITHUB_RUN_ATTEMPT": "1"}
        self.assertEqual(elite.build_number(env), "200701")
        self.assertEqual(elite.build_number(dict(env, GITHUB_RUN_ATTEMPT="2")), "200702")
        self.assertEqual(elite.build_number(dict(env, GITHUB_RUN_NUMBER="8")), "200801")
        self.assertEqual(elite.build_number(dict(env, ELITE_BUILD_NUMBER="300001")), "300001")

    def test_invalid_run_numbers_and_attempts_fail_before_build(self):
        for run, attempt in [("", "1"), ("0", "1"), ("1", "0"), ("1", "100"), ("999999999", "1")]:
            with self.subTest(run=run, attempt=attempt), self.assertRaises(elite.ConfigError):
                elite.build_number({"GITHUB_ACTIONS": "true", "GITHUB_RUN_NUMBER": run, "GITHUB_RUN_ATTEMPT": attempt})


class GitHubProfiles(unittest.TestCase):
    def setUp(self):
        fixture = test_elite.ProfileTests()
        fixture.setUp()
        self.config = fixture.config
        self.candidates = []
        for name, suffix in elite.expected_profiles(elite.project()).items():
            profile = copy.deepcopy(fixture.profile)
            profile["Entitlements"]["application-identifier"] += suffix
            self.candidates.append((name.encode(), profile))

    def test_selects_all_exact_app_ids_and_ignores_other_apps_and_certificates(self):
        other_app = copy.deepcopy(self.candidates[0][1])
        other_app["Entitlements"]["application-identifier"] += ".unrelated"
        other_cert = copy.deepcopy(self.candidates[0][1])
        other_cert["DeveloperCertificates"] = [b"OTHER CERTIFICATE"]
        result = github_ci.choose_profiles(self.candidates + [(b"other", other_app), (b"wrong", other_cert)],
                                           self.config, b"TEST ONLY")
        self.assertEqual(set(result), set(elite.PROFILE_SUFFIXES))
        self.assertEqual(result["Telegram"], b"Telegram")

    def test_newest_valid_profile_wins_and_expired_profile_is_skipped(self):
        newest = copy.deepcopy(self.candidates[0][1])
        newest["ExpirationDate"] = dt.datetime(2100, 1, 1)
        expired = copy.deepcopy(newest)
        expired["ExpirationDate"] = dt.datetime(2000, 1, 1)
        result = github_ci.choose_profiles(self.candidates + [(b"newest", newest), (b"expired", expired)],
                                           self.config, b"TEST ONLY")
        self.assertEqual(result["Telegram"], b"newest")

    def test_missing_profile_wrong_certificate_or_bad_capability_fails_closed(self):
        for candidates, cert in [(self.candidates[1:], b"TEST ONLY"), (self.candidates, b"WRONG")]:
            with self.assertRaises(elite.ConfigError):
                github_ci.choose_profiles(candidates, self.config, cert)
        self.candidates[0][1]["Entitlements"]["aps-environment"] = "development"
        with self.assertRaisesRegex(elite.ConfigError, "Telegram"):
            github_ci.choose_profiles(self.candidates, self.config, b"TEST ONLY")


class GitHubPublishing(unittest.TestCase):
    @unittest.skipUnless(importlib.util.find_spec("codemagic"), "Requires the pinned release CLI")
    def test_keychain_commands_are_accepted_by_the_pinned_cli(self):
        # Exercise the real parser without touching a macOS keychain. In particular,
        # --path belongs after the subcommand, not before it.
        def parse_command(command):
            if command[0] == "keychain":
                result = subprocess.run([
                    sys.executable, "-c", "from codemagic.tools.keychain import Keychain; Keychain.invoke_cli()",
                    *map(str, command[1:]), "--help",
                ], capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
            return ""

        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "elite-signing.keychain-db"
            with patch.object(github_ci, "keychain_path", return_value=path), \
                 patch.object(elite, "capture", side_effect=parse_command), \
                 patch.dict(elite.os.environ, {"ELITE_P12_PASSWORD": "test-only"}), \
                 patch.object(elite, "cleanup"):
                github_ci.import_certificate()
                path.touch()
                github_ci.cleanup()

    def test_github_environment_receives_validated_numeric_apple_id(self):
        with tempfile.TemporaryDirectory() as directory:
            env_path = Path(directory) / "github-env"
            env = {"TELEGRAM_API_ID": "123456789", "TELEGRAM_API_HASH": "a" * 32,
                   "APPLE_TEAM_ID": "TESTTEAM01", "APP_STORE_APPLE_ID": "1234567890",
                   "GITHUB_ENV": str(env_path)}
            response = '{"id":"1234567890","attributes":{"bundleId":"' + elite.project()["bundle_id"] + '"}}'
            with patch.dict(elite.os.environ, env, clear=True), patch.object(elite, "capture", return_value=response):
                elite.check_publishing()
            self.assertIn("--apple-id 1234567890", env_path.read_text())

    def test_modified_or_unverified_ipa_never_calls_apple(self):
        with tempfile.TemporaryDirectory() as directory:
            artifacts = Path(directory)
            (artifacts / "Elite.ipa").write_bytes(b"IPA")
            digest = hashlib.sha256(b"IPA").hexdigest()
            elite.write_json(artifacts / "build-metadata.json", {"ipa_sha256": digest})
            for verified, report_digest in [(False, digest), (True, "different")]:
                elite.write_json(artifacts / "verification.json", {"codesign_verified": verified, "ipa_sha256": report_digest})
                with patch.object(elite, "ARTIFACTS", artifacts), patch.object(elite, "capture") as capture, \
                     patch.object(elite, "check_publishing") as check, self.assertRaises(elite.ConfigError):
                    github_ci.publish()
                capture.assert_not_called()
                check.assert_not_called()

    def test_verified_ipa_upload_does_not_submit_for_review(self):
        with tempfile.TemporaryDirectory() as directory:
            artifacts = Path(directory)
            ipa = artifacts / "Elite.ipa"
            ipa.write_bytes(b"IPA")
            digest = hashlib.sha256(b"IPA").hexdigest()
            elite.write_json(artifacts / "build-metadata.json", {"ipa_sha256": digest})
            elite.write_json(artifacts / "verification.json", {"codesign_verified": True, "ipa_sha256": digest})
            with patch.object(elite, "ARTIFACTS", artifacts), patch.object(elite, "capture") as capture, \
                 patch.object(elite, "check_publishing"), patch.dict(elite.os.environ, {"APP_STORE_APPLE_ID": "1234567890"}):
                github_ci.publish()
            capture.assert_called_once_with(["app-store-connect", "publish", "--path", ipa])
            self.assertFalse(elite.read_json(artifacts / "upload.json")["submitted_for_review"])

    def test_cleanup_removes_files_even_if_keychain_cleanup_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "elite-signing.keychain-db"
            path.touch()
            with patch.object(github_ci, "keychain_path", return_value=path), \
                 patch.object(elite, "capture", side_effect=elite.ConfigError("test failure")), \
                 patch.object(elite, "cleanup") as cleanup, self.assertRaises(elite.ConfigError):
                github_ci.cleanup()
            cleanup.assert_called_once()


class GitHubWorkflowBoundaries(unittest.TestCase):
    @unittest.skipUnless(yaml, "PyYAML is installed by the GitHub workflows")
    def test_release_is_manual_and_credentials_never_reach_pull_requests(self):
        # BaseLoader keeps YAML 1.1's 'on' token as a string, like Actions' parser.
        root = elite.ROOT / ".github/workflows"
        release = yaml.load((root / "elite-ios.yml").read_text(), Loader=yaml.BaseLoader)
        checks_text = (root / "elite-checks.yml").read_text()
        checks = yaml.load(checks_text, Loader=yaml.BaseLoader)
        self.assertEqual(set(release["on"]), {"workflow_dispatch"})
        self.assertIn("pull_request", checks["on"])
        self.assertNotIn("secrets.", checks_text)
        self.assertEqual(release["permissions"], {"contents": "read"})
        self.assertIn("refs/heads/elite", release["jobs"]["inputs"]["if"])
        build = release["jobs"]["build"]
        self.assertEqual(build["needs"], "inputs")
        self.assertEqual(build["runs-on"], "xcode-27")
        upload = next(step for step in build["steps"] if step.get("run") == "python3 ci/github_ci.py publish")
        self.assertEqual(upload["if"], "inputs.upload_testflight")
        for workflow in (checks, release):
            for job in workflow["jobs"].values():
                for step in job["steps"]:
                    if "uses" in step:
                        self.assertRegex(step["uses"], r"^actions/[a-z-/]+@[a-f0-9]{40}$")
                    if "actions/cache/" in step.get("uses", ""):
                        self.assertEqual(step["with"]["path"], "build-input/elite-ci-cache/bazel-cache.aesgcm")


@unittest.skipUnless(yaml, "PyYAML is installed by the GitHub workflows")
class GitHubExistingArtifactWorkflow(unittest.TestCase):
    def setUp(self):
        root = elite.ROOT / ".github/workflows"
        self.workflow = yaml.load((root / "elite-testflight.yml").read_text(), Loader=yaml.BaseLoader)
        self.release = yaml.load((root / "elite-ios.yml").read_text(), Loader=yaml.BaseLoader)
        self.job = self.workflow["jobs"]["upload"]
        self.steps = self.job["steps"]

    def test_upload_is_manual_and_restricted_to_the_release_repository_and_branch(self):
        self.assertEqual(set(self.workflow["on"]), {"workflow_dispatch"})
        inputs = self.workflow["on"]["workflow_dispatch"]["inputs"]
        self.assertEqual(set(inputs), {"source_run_id", "source_artifact_id"})
        for value in inputs.values():
            self.assertEqual(value["type"], "string")
            self.assertEqual(value["required"], "true")
        self.assertEqual(set(self.workflow["jobs"]), {"upload"})
        self.assertEqual(self.job["if"],
                         "github.repository == 'tLikWer/ELITE' && github.ref == 'refs/heads/elite'")

    def test_upload_has_read_only_permissions_and_serializes_with_release_builds(self):
        self.assertEqual(self.workflow["permissions"], {"contents": "read", "actions": "read"})
        self.assertNotIn("permissions", self.job)
        self.assertEqual(self.workflow["concurrency"], self.release["concurrency"])
        self.assertEqual(self.workflow["concurrency"],
                         {"group": "elite-ios-release", "cancel-in-progress": "false"})
        self.assertNotIn("concurrency", self.job)

    def test_upload_uses_only_pinned_actions_and_publication_commands(self):
        # An exact command allowlist also rejects bootstrap, signing and rebuild
        # commands added to a multiline run step or invoked through another script.
        allowed = {
            "python3 ci/github_artifact.py",
            "python3 -m pip install -r ci/requirements-github.txt",
            "python3 ci/github_ci.py select-xcode",
            "python3 ci/github_ci.py publish",
            "python3 ci/elite.py cleanup",
        }
        commands = [step["run"].strip() for step in self.steps if "run" in step]
        self.assertEqual(set(commands), allowed)
        self.assertEqual(len(commands), len(allowed))
        for step in self.steps:
            if "uses" in step:
                self.assertRegex(step["uses"], r"^actions/[a-z-/]+@[a-f0-9]{40}$")
                if step["uses"].startswith("actions/checkout@"):
                    self.assertEqual(step["with"]["persist-credentials"], "false")

    def test_only_publish_receives_secrets_after_successful_artifact_validation(self):
        source_index = next(index for index, step in enumerate(self.steps)
                            if step.get("run") == "python3 ci/github_artifact.py")
        publish_index = next(index for index, step in enumerate(self.steps)
                             if step.get("run") == "python3 ci/github_ci.py publish")
        self.assertLess(source_index, publish_index)
        self.assertEqual(self.steps[source_index]["env"], {
            "GH_TOKEN": "${{ github.token }}",
            "SOURCE_RUN_ID": "${{ inputs.source_run_id }}",
            "SOURCE_ARTIFACT_ID": "${{ inputs.source_artifact_id }}",
        })
        for index in (source_index, publish_index):
            # Default success() gating must stop publication after a failed download.
            self.assertNotIn("if", self.steps[index])
            self.assertNotIn("continue-on-error", self.steps[index])
        self.assertNotIn("continue-on-error", self.job)
        names = {
            "TELEGRAM_API_ID", "TELEGRAM_API_HASH", "APPLE_TEAM_ID", "APP_STORE_APPLE_ID",
            "APP_STORE_CONNECT_KEY_IDENTIFIER", "APP_STORE_CONNECT_ISSUER_ID",
            "APP_STORE_CONNECT_PRIVATE_KEY",
        }
        self.assertEqual(self.steps[publish_index]["env"],
                         {name: "${{ secrets." + name + " }}" for name in names})
        # No P12, signing certificate, provisioning profile or other private key
        # may reach any step. Only the existing ASC uploader key is needed here.
        without_publish_secrets = copy.deepcopy(self.workflow)
        del without_publish_secrets["jobs"]["upload"]["steps"][publish_index]["env"]
        self.assertNotRegex(str(without_publish_secrets), r"\bsecrets\s*[.\[]")


if __name__ == "__main__":
    unittest.main()
