"""Exercise release provenance, real ZIP handling, and the upload-only boundary."""
import copy
import hashlib
import io
import json
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import warnings
import zipfile
from contextlib import redirect_stderr

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import elite
import github_artifact as artifact_tool


class ArtifactTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.run_id = 45658559364
        self.artifact_id = 15047033385
        self.repository = "tLikWer/ELITE"
        self.commit = "a" * 40
        self.settings = elite.project()
        self.run = {
            "id": self.run_id, "status": "completed", "conclusion": "success",
            "event": "workflow_dispatch", "path": ".github/workflows/elite-ios.yml",
            "head_branch": "elite", "head_sha": self.commit,
            "repository": {"id": 1000, "full_name": self.repository},
            "head_repository": {"id": 1000, "full_name": self.repository},
            "run_number": 9, "run_attempt": 1,
        }
        self.artifact = {
            "id": self.artifact_id, "name": "Elite-iOS-9-1", "expired": False,
            "size_in_bytes": 1000, "digest": "sha256:" + "b" * 64,
            "workflow_run": {"id": self.run_id, "repository_id": 1000,
                             "head_repository_id": 1000, "head_branch": "elite",
                             "head_sha": self.commit},
        }
        self.ipa = b"FIXTURE IPA - never submitted to Apple"
        self.digest = hashlib.sha256(self.ipa).hexdigest()
        self.metadata = {
            "elite_commit": self.commit, "bundle_id": self.settings["bundle_id"],
            "build_number": "200901", "versions": {"app": "13.2.0"},
            "ipa_sha256": self.digest,
        }
        self.report = {
            "codesign_verified": True, "production_apns": True, "ipa_sha256": self.digest,
            "signed_bundles": [self.settings["bundle_id"] + suffix
                               for suffix in elite.expected_profiles(self.settings).values()],
            "push_identity": {"bundle_id": self.settings["bundle_id"], "build_number": "200901",
                              "version": "13.2.0", "aps_environment": "production",
                              "profile_aps_environment": "production"},
        }
        self.archive = self.root / "artifact.zip"
        self.make_archive()
        self.env = {"GITHUB_REPOSITORY": self.repository, "SOURCE_RUN_ID": str(self.run_id),
                    "SOURCE_ARTIFACT_ID": str(self.artifact_id), "RUNNER_TEMP": str(self.root),
                    "GITHUB_OUTPUT": str(self.root / "github-output")}

    def make_archive(self, extra=(), omit=()):
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            with zipfile.ZipFile(self.archive, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                for name, content in (("Elite.ipa", self.ipa),
                                      ("build-metadata.json", json.dumps(self.metadata)),
                                      ("verification.json", json.dumps(self.report)),
                                      ("build.log", "diagnostic not to be extracted")):
                    if name not in omit:
                        archive.writestr(name, content)
                for name, content in extra:
                    archive.writestr(name, content)
        self.artifact["digest"] = "sha256:" + artifact_tool.file_digest(self.archive)
        self.artifact["size_in_bytes"] = self.archive.stat().st_size

    def provenance(self, run=None, artifact=None):
        return artifact_tool.validate_source(
            self.run if run is None else run, self.artifact if artifact is None else artifact,
            self.repository, self.run_id, self.artifact_id,
        )

    def extract(self):
        stage = self.root / "stage"
        artifact_tool.extract_release(self.archive, stage, self.provenance()["archive_sha256"])
        return stage

    def test_successful_release_is_bound_to_exact_run_attempt_commit_and_artifact(self):
        result = self.provenance()
        self.assertEqual(result["source_run_id"], self.run_id)
        self.assertEqual(result["source_artifact_id"], self.artifact_id)
        self.assertEqual(result["source_commit"], self.commit)
        self.assertEqual(result["artifact_name"], "Elite-iOS-9-1")
        self.assertEqual(result["archive_sha256"], artifact_tool.file_digest(self.archive))

    def test_failed_unfinished_wrong_workflow_or_nonmanual_run_is_rejected(self):
        changes = [("id", self.run_id + 1), ("status", "in_progress"), ("conclusion", "failure"),
                   ("event", "pull_request"), ("path", ".github/workflows/other.yml"),
                   ("head_branch", "main"), ("head_sha", "invalid"),
                   ("run_number", True), ("run_attempt", 0)]
        for field, value in changes:
            with self.subTest(field=field), self.assertRaises(elite.ConfigError):
                self.provenance(run=dict(self.run, **{field: value}))

    def test_source_repository_and_fork_identity_are_checked(self):
        for field in ("repository", "head_repository"):
            for value in (None, {"id": 1001, "full_name": self.repository},
                          {"id": 1000, "full_name": "someone/ELITE"},
                          {"id": 1000, "full_name": None}):
                with self.subTest(field=field, value=value), self.assertRaises(elite.ConfigError):
                    self.provenance(run=dict(self.run, **{field: value}))

    def test_expired_wrong_attempt_or_unhashed_artifact_is_rejected(self):
        changes = [("id", self.artifact_id + 1), ("expired", True), ("expired", None),
                   ("name", "Elite-iOS-9-2"), ("digest", None), ("digest", "sha256:abc"),
                   ("size_in_bytes", 0), ("size_in_bytes", artifact_tool.MAX_ARCHIVE_BYTES + 1)]
        for field, value in changes:
            with self.subTest(field=field), self.assertRaises(elite.ConfigError):
                self.provenance(artifact=dict(self.artifact, **{field: value}))

    def test_artifact_embedded_run_and_repository_ids_must_match(self):
        for field, value in (("id", self.run_id + 1), ("head_sha", "c" * 40),
                             ("repository_id", 1001), ("head_repository_id", 1001),
                             ("head_branch", "main")):
            changed = copy.deepcopy(self.artifact)
            changed["workflow_run"][field] = value
            with self.subTest(field=field), self.assertRaises(elite.ConfigError):
                self.provenance(artifact=changed)

    def test_real_archive_extracts_only_publication_inputs(self):
        stage = self.extract()
        self.assertEqual({path.name for path in stage.iterdir()}, set(artifact_tool.REQUIRED_FILES))
        self.assertEqual((stage / "Elite.ipa").read_bytes(), self.ipa)
        result = artifact_tool.validate_release(stage, self.provenance(), self.settings)
        self.assertEqual(result["build_number"], "200901")
        self.assertEqual(result["ipa_sha256"], self.digest)

    def test_wrong_zip_digest_fails_before_extraction(self):
        stage = self.root / "stage"
        with self.assertRaisesRegex(elite.ConfigError, "archive SHA256"):
            artifact_tool.extract_release(self.archive, stage, "0" * 64)
        self.assertFalse(stage.exists())

    def test_traversal_absolute_backslash_and_duplicate_paths_fail_before_extraction(self):
        for name in ("../outside", "/outside", "sub/../../outside", "a\\outside", "C:/outside",
                     "./outside", "a//outside", "Elite.ipa", "elite.IPA"):
            self.make_archive(extra=[(name, b"untrusted")])
            if "\\" in name:
                # Windows' ZIP writer normalizes separators. Put the malicious raw
                # name into both same-length ZIP headers to test the reader itself.
                self.archive.write_bytes(self.archive.read_bytes().replace(
                    name.replace("\\", "/").encode(), name.encode()))
                self.artifact["digest"] = "sha256:" + artifact_tool.file_digest(self.archive)
            with self.subTest(name=name), self.assertRaises(elite.ConfigError):
                self.extract()
            self.assertFalse((self.root / "stage").exists())
        self.assertFalse((self.root / "outside").exists())

    def test_symlink_special_file_and_duplicate_directory_entries_are_rejected(self):
        for mode in (stat.S_IFLNK, stat.S_IFIFO, stat.S_IFSOCK):
            link = zipfile.ZipInfo("extra")
            link.create_system = 3
            link.external_attr = (mode | 0o777) << 16
            self.make_archive(extra=[(link, "../../outside")])
            with self.subTest(mode=mode), self.assertRaisesRegex(elite.ConfigError, "symlink or special"):
                self.extract()
        self.make_archive(extra=[("extra/", b""), ("extra", b"file")])
        with self.assertRaisesRegex(elite.ConfigError, "duplicate"):
            self.extract()

    def test_missing_or_invalid_reports_and_corrupt_zip_are_rejected(self):
        for name in artifact_tool.REQUIRED_FILES:
            self.make_archive(omit=[name])
            with self.subTest(name=name), self.assertRaisesRegex(elite.ConfigError, "missing publication"):
                self.extract()
        self.archive.write_bytes(b"NOT ZIP")
        with self.assertRaisesRegex(elite.ConfigError, "ZIP is invalid"):
            artifact_tool.extract_release(self.archive, self.root / "stage", artifact_tool.file_digest(self.archive))

    def test_ipa_and_report_hashes_and_commit_must_all_match(self):
        changes = [("metadata", "ipa_sha256", "0" * 64), ("report", "ipa_sha256", "0" * 64),
                   ("metadata", "elite_commit", "c" * 40),
                   ("metadata", "bundle_id", "com.other.app"),
                   ("report", "codesign_verified", 1), ("report", "production_apns", False)]
        for target, field, value in changes:
            original = copy.deepcopy(getattr(self, target))
            getattr(self, target)[field] = value
            self.make_archive()
            stage = self.extract()
            with self.subTest(target=target, field=field), self.assertRaises(elite.ConfigError):
                artifact_tool.validate_release(stage, self.provenance(), self.settings)
            shutil.rmtree(stage)
            setattr(self, target, original)

    def test_invalid_json_report_is_rejected_without_printing_its_content(self):
        self.make_archive(omit=["verification.json"], extra=[("verification.json", "secret-not-json")])
        stage = self.extract()
        with self.assertRaises(elite.ConfigError) as error:
            artifact_tool.validate_release(stage, self.provenance(), self.settings)
        self.assertNotIn("secret-not-json", str(error.exception))

    def test_missing_extra_or_duplicate_signed_bundles_are_rejected(self):
        original = self.report["signed_bundles"]
        for values in (original[:-1], original + ["com.other.app"], original[:-1] + [original[0]],
                       original[:-1] + [{}]):
            self.report["signed_bundles"] = values
            self.make_archive()
            stage = self.extract()
            with self.assertRaisesRegex(elite.ConfigError, "signed bundle set"):
                artifact_tool.validate_release(stage, self.provenance(), self.settings)
            shutil.rmtree(stage)

    def test_signed_identity_version_build_and_production_apns_must_match(self):
        for field, value in (("bundle_id", "com.other.app"), ("version", "12.0"),
                             ("build_number", "200902"), ("aps_environment", "development"),
                             ("profile_aps_environment", "development")):
            original = self.report["push_identity"][field]
            self.report["push_identity"][field] = value
            self.make_archive()
            stage = self.extract()
            with self.subTest(field=field), self.assertRaisesRegex(elite.ConfigError, "identity"):
                artifact_tool.validate_release(stage, self.provenance(), self.settings)
            shutil.rmtree(stage)
            self.report["push_identity"][field] = original

    def test_end_to_end_retrieval_records_provenance_without_invoking_apple_or_build(self):
        destination = self.root / "artifacts"
        def download(endpoint, output):
            self.assertEqual(endpoint, f"repos/{self.repository}/actions/artifacts/{self.artifact_id}/zip")
            shutil.copyfile(self.archive, output)
        with patch.object(elite, "ARTIFACTS", destination), \
             patch.object(artifact_tool, "api_json", side_effect=[self.run, self.artifact]) as api, \
             patch.object(artifact_tool, "download_archive", side_effect=download), \
             patch.object(elite, "capture") as capture:
            result = artifact_tool.retrieve(self.env)
        self.assertEqual(api.call_count, 2)
        capture.assert_not_called()
        self.assertEqual((destination / "Elite.ipa").read_bytes(), self.ipa)
        self.assertEqual(elite.read_json(destination / "source-artifact.json"), result)
        self.assertEqual({path.name for path in destination.iterdir()},
                         set(artifact_tool.REQUIRED_FILES) | {"source-artifact.json"})
        output = Path(self.env["GITHUB_OUTPUT"]).read_text()
        self.assertIn("build_number=200901\n", output)
        self.assertIn("ipa_sha256=" + self.digest, output)
        self.assertFalse(list(self.root.glob("elite-source-artifact-*")))

    def test_untrusted_run_never_downloads_or_creates_publication_files(self):
        self.run["conclusion"] = "failure"
        destination = self.root / "artifacts"
        with patch.object(elite, "ARTIFACTS", destination), \
             patch.object(artifact_tool, "api_json", side_effect=[self.run, self.artifact]), \
             patch.object(artifact_tool, "download_archive") as download, self.assertRaises(elite.ConfigError):
            artifact_tool.retrieve(self.env)
        download.assert_not_called()
        self.assertFalse(destination.exists())
        self.assertFalse(Path(self.env["GITHUB_OUTPUT"]).exists())

    def test_bad_report_never_publishes_staged_files(self):
        self.report["codesign_verified"] = False
        self.make_archive()
        destination = self.root / "artifacts"
        with patch.object(elite, "ARTIFACTS", destination), \
             patch.object(artifact_tool, "api_json", side_effect=[self.run, self.artifact]), \
             patch.object(artifact_tool, "download_archive", side_effect=lambda _, output: shutil.copyfile(self.archive, output)), \
             self.assertRaises(elite.ConfigError):
            artifact_tool.retrieve(self.env)
        self.assertFalse(destination.exists())
        self.assertFalse(list(self.root.glob("elite-source-artifact-*")))

    def test_existing_ipa_is_not_overwritten_or_combined_with_another_release(self):
        destination = self.root / "artifacts"
        destination.mkdir()
        (destination / "Elite.ipa").write_bytes(b"existing")
        with patch.object(elite, "ARTIFACTS", destination), \
             patch.object(artifact_tool, "api_json", side_effect=[self.run, self.artifact]), \
             patch.object(artifact_tool, "download_archive") as download, self.assertRaises(elite.ConfigError):
            artifact_tool.retrieve(self.env)
        download.assert_not_called()
        self.assertEqual((destination / "Elite.ipa").read_bytes(), b"existing")

    def test_invalid_ids_cannot_be_interpolated_into_gh_commands(self):
        for value in ("0", "-1", "1; echo token", "1/../../", "1\nother", "1.5"):
            with self.subTest(value=value), patch.object(artifact_tool, "api_json") as api, \
                 self.assertRaises(elite.ConfigError):
                artifact_tool.retrieve(dict(self.env, SOURCE_ARTIFACT_ID=value))
            api.assert_not_called()

    def test_gh_errors_and_timeouts_do_not_expose_output_or_tokens(self):
        result = SimpleNamespace(returncode=1, stdout=b"token-test-secret", stderr=b"token-test-secret")
        for effect in (None, subprocess.TimeoutExpired("gh token-test-secret", 1)):
            with patch.object(artifact_tool.subprocess, "run", return_value=result, side_effect=effect):
                with self.assertRaises(elite.ConfigError) as error:
                    artifact_tool.api_json("repos/owner/repo/actions/runs/1")
            self.assertNotIn("token-test-secret", str(error.exception))
        with patch.object(artifact_tool, "retrieve", side_effect=OSError("token-test-secret")), \
             redirect_stderr(io.StringIO()) as output:
            self.assertEqual(artifact_tool.main(), 1)
        self.assertNotIn("token-test-secret", output.getvalue())

    def test_gh_download_streams_binary_zip_without_shell_or_auth_arguments(self):
        target = self.root / "download.zip"
        def run(command, **kwargs):
            self.assertEqual(command, ["gh", "api", "--method", "GET", "repos/owner/repo/actions/artifacts/1/zip"])
            self.assertNotIn("shell", kwargs)
            kwargs["stdout"].write(b"downloaded ZIP")
            return SimpleNamespace(returncode=0)
        with patch.object(artifact_tool.subprocess, "run", side_effect=run):
            artifact_tool.download_archive("repos/owner/repo/actions/artifacts/1/zip", target)
        self.assertEqual(target.read_bytes(), b"downloaded ZIP")

    def test_controlled_validation_error_identifies_the_blocked_gate(self):
        with patch.object(artifact_tool, "retrieve", side_effect=elite.ConfigError("Source commit is invalid")), \
             redirect_stderr(io.StringIO()) as output:
            self.assertEqual(artifact_tool.main(), 1)
        self.assertIn("Source commit is invalid", output.getvalue())


if __name__ == "__main__":
    unittest.main()
