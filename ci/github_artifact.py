#!/usr/bin/env python3
"""Retrieve a verified IPA from one trusted, successful GitHub release run."""
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile
import zlib

import elite


RELEASE_WORKFLOW = ".github/workflows/elite-ios.yml"
REQUIRED_FILES = ("Elite.ipa", "build-metadata.json", "verification.json")
MAX_ARCHIVE_BYTES = 8 * 1024**3
MAX_JSON_BYTES = 1024**2


def require(condition, message):
    elite.require(condition, message)


def positive_id(value, label):
    require(isinstance(value, str) and re.fullmatch(r"[1-9][0-9]{0,19}", value),
            f"{label} must be a positive numeric ID")
    return int(value)


def integer(value):
    return type(value) is int and value > 0


def api_json(endpoint):
    try:
        result = subprocess.run(
            ["gh", "api", "--method", "GET", endpoint],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        raise elite.ConfigError("Could not read GitHub release metadata") from None
    require(result.returncode == 0, "GitHub release metadata request failed")
    try:
        value = json.loads(result.stdout)
    except (ValueError, UnicodeError):
        raise elite.ConfigError("GitHub returned invalid release metadata") from None
    require(isinstance(value, dict), "GitHub returned invalid release metadata")
    return value


def validate_source(run, artifact, repository, run_id, artifact_id):
    """Bind an immutable artifact ID to the successful release run that made it."""
    require(isinstance(run, dict) and isinstance(artifact, dict), "Invalid source metadata")
    require(type(run.get("id")) is int and run["id"] == run_id, "Source run ID mismatch")
    require(run.get("status") == "completed" and run.get("conclusion") == "success",
            "Source release run must have completed successfully")
    require(run.get("event") == "workflow_dispatch" and run.get("path") == RELEASE_WORKFLOW,
            "Source run is not the manually dispatched Elite release workflow")
    require(run.get("head_branch") == "elite", "Source release must use the elite branch")
    source_repo = run.get("repository")
    head_repo = run.get("head_repository")
    require(isinstance(source_repo, dict) and isinstance(head_repo, dict), "Source repositories are missing")
    require(isinstance(source_repo.get("full_name"), str) and isinstance(head_repo.get("full_name"), str)
            and source_repo["full_name"].casefold() == repository.casefold()
            and head_repo.get("full_name", "").casefold() == repository.casefold()
            and integer(source_repo.get("id")) and integer(head_repo.get("id"))
            and source_repo["id"] == head_repo["id"],
            "Source release must originate in this repository, not a fork")
    head_sha = run.get("head_sha")
    require(isinstance(head_sha, str) and re.fullmatch(r"[a-f0-9]{40}", head_sha),
            "Source commit is invalid")
    require(integer(run.get("run_number")) and integer(run.get("run_attempt")),
            "Source run number or attempt is invalid")
    expected_name = f"Elite-iOS-{run['run_number']}-{run['run_attempt']}"
    require(type(artifact.get("id")) is int and artifact["id"] == artifact_id,
            "Source artifact ID mismatch")
    require(artifact.get("name") == expected_name, "Artifact belongs to another release attempt")
    require(artifact.get("expired") is False, "Source artifact has expired")
    require(integer(artifact.get("size_in_bytes")) and artifact["size_in_bytes"] <= MAX_ARCHIVE_BYTES,
            "Artifact archive size is invalid")
    origin = artifact.get("workflow_run")
    require(isinstance(origin, dict)
            and type(origin.get("id")) is int and origin["id"] == run_id
            and origin.get("repository_id") == source_repo["id"]
            and origin.get("head_repository_id") == source_repo["id"]
            and origin.get("head_branch") == "elite" and origin.get("head_sha") == head_sha,
            "Artifact is not bound to the selected source run and commit")
    digest = artifact.get("digest")
    require(isinstance(digest, str) and re.fullmatch(r"sha256:[a-f0-9]{64}", digest),
            "GitHub artifact SHA256 is missing or invalid")
    return {
        "repository": repository, "source_run_id": run_id,
        "source_artifact_id": artifact_id, "source_workflow": RELEASE_WORKFLOW,
        "run_number": run["run_number"], "run_attempt": run["run_attempt"],
        "source_commit": head_sha, "artifact_name": expected_name,
        "archive_sha256": digest.removeprefix("sha256:"),
    }


def download_archive(endpoint, destination):
    # gh owns authentication and the short-lived GitHub download redirect.
    # Never put a token, response body, or redirect URL into the log.
    try:
        with destination.open("wb") as output:
            destination.chmod(0o600)
            result = subprocess.run(
                ["gh", "api", "--method", "GET", endpoint],
                stdout=output, stderr=subprocess.PIPE, timeout=600, check=False,
            )
    except (OSError, subprocess.TimeoutExpired):
        raise elite.ConfigError("Could not download the selected GitHub artifact") from None
    require(result.returncode == 0, "GitHub artifact download failed")


def file_digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def extract_release(archive_path, destination, expected_digest):
    """Check the downloaded ZIP before copying only the three publication inputs."""
    require(0 < archive_path.stat().st_size <= MAX_ARCHIVE_BYTES, "Downloaded archive size is invalid")
    require(file_digest(archive_path) == expected_digest, "GitHub artifact archive SHA256 mismatch")
    try:
        with zipfile.ZipFile(archive_path) as archive:
            names = set()
            required = {}
            for item in archive.infolist():
                name = item.orig_filename
                parts = name.rstrip("/").split("/")
                mode = item.external_attr >> 16
                require(name and "\\" not in name and "\x00" not in name and ":" not in name
                        and not PurePosixPath(name).is_absolute()
                        and all(part not in ("", ".", "..") for part in parts),
                        "Artifact contains an unsafe archive path")
                canonical = name.rstrip("/").casefold()
                require(canonical not in names, "Artifact contains duplicate archive entries")
                names.add(canonical)
                require(stat.S_IFMT(mode) in (0, stat.S_IFREG, stat.S_IFDIR),
                        "Artifact contains a symlink or special file")
                require(not item.flag_bits & 1, "Encrypted artifact entries are not supported")
                if name in REQUIRED_FILES:
                    require(not item.is_dir() and stat.S_IFMT(mode) != stat.S_IFDIR,
                            "Required artifact input is not a regular file")
                    limit = MAX_ARCHIVE_BYTES if name == "Elite.ipa" else MAX_JSON_BYTES
                    require(0 < item.file_size <= limit, "Required artifact input size is invalid")
                    required[name] = item
            require(set(required) == set(REQUIRED_FILES), "Artifact is missing publication inputs")
            destination.mkdir(parents=True, exist_ok=False)
            for name in REQUIRED_FILES:
                path = destination / name
                with archive.open(required[name]) as source, path.open("xb") as output:
                    path.chmod(0o600)
                    shutil.copyfileobj(source, output, length=1024**2)
    except (zipfile.BadZipFile, RuntimeError, EOFError, NotImplementedError, zlib.error):
        raise elite.ConfigError("Artifact ZIP is invalid or unsupported") from None


def validate_release(directory, provenance, settings):
    try:
        metadata = elite.read_json(directory / "build-metadata.json")
        report = elite.read_json(directory / "verification.json")
    except (ValueError, UnicodeError):
        raise elite.ConfigError("Artifact release reports are invalid") from None
    require(isinstance(metadata, dict) and isinstance(report, dict), "Artifact release reports are invalid")
    require(metadata.get("elite_commit") == provenance["source_commit"], "IPA metadata commit mismatch")
    require(metadata.get("bundle_id") == settings["bundle_id"], "IPA metadata Bundle ID mismatch")
    require(report.get("codesign_verified") is True and report.get("production_apns") is True,
            "IPA must have verified signatures and production APNs")
    expected = {settings["bundle_id"] + suffix for suffix in elite.expected_profiles(settings).values()}
    signed = report.get("signed_bundles")
    require(isinstance(signed, list) and all(isinstance(value, str) for value in signed)
            and len(signed) == len(expected) and set(signed) == expected,
            "IPA signed bundle set is incomplete or unexpected")
    number = metadata.get("build_number")
    require(isinstance(number, str) and re.fullmatch(r"[0-9]{1,9}", number) and int(number) > 0,
            "IPA build number is invalid")
    versions = metadata.get("versions")
    require(isinstance(versions, dict) and isinstance(versions.get("app"), str)
            and re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,3}", versions["app"]),
            "IPA app version is invalid")
    identity = report.get("push_identity")
    require(isinstance(identity, dict) and identity.get("bundle_id") == settings["bundle_id"]
            and identity.get("build_number") == number and identity.get("version") == versions["app"]
            and identity.get("aps_environment") == "production"
            and identity.get("profile_aps_environment") == "production",
            "Signed IPA identity does not match release metadata")
    digest = file_digest(directory / "Elite.ipa")
    require(digest == metadata.get("ipa_sha256") == report.get("ipa_sha256"),
            "IPA SHA256 does not match its verified release reports")
    return dict(provenance, build_number=number, ipa_sha256=digest)


def retrieve(env):
    repository = elite.required(env, "GITHUB_REPOSITORY")
    require(re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository), "Invalid GitHub repository")
    run_id = positive_id(elite.required(env, "SOURCE_RUN_ID"), "SOURCE_RUN_ID")
    artifact_id = positive_id(elite.required(env, "SOURCE_ARTIFACT_ID"), "SOURCE_ARTIFACT_ID")
    temporary_root = Path(elite.required(env, "RUNNER_TEMP"))
    require(temporary_root.is_dir(), "RUNNER_TEMP does not exist")
    run = api_json(f"repos/{repository}/actions/runs/{run_id}")
    artifact = api_json(f"repos/{repository}/actions/artifacts/{artifact_id}")
    provenance = validate_source(run, artifact, repository, run_id, artifact_id)
    require(not any((elite.ARTIFACTS / name).exists()
                    for name in (*REQUIRED_FILES, "source-artifact.json")),
            "Publication destination already contains release inputs")
    with tempfile.TemporaryDirectory(prefix="elite-source-artifact-", dir=temporary_root) as temporary:
        root = Path(temporary)
        archive = root / "source.zip"
        download_archive(f"repos/{repository}/actions/artifacts/{artifact_id}/zip", archive)
        stage = root / "release"
        extract_release(archive, stage, provenance["archive_sha256"])
        provenance = validate_release(stage, provenance, elite.project())
        elite.ARTIFACTS.mkdir(parents=True, exist_ok=True)
        for name in REQUIRED_FILES:
            shutil.copyfile(stage / name, elite.ARTIFACTS / name)
            (elite.ARTIFACTS / name).chmod(0o600)
        elite.write_json(elite.ARTIFACTS / "source-artifact.json", provenance)
    if env.get("GITHUB_OUTPUT"):
        with Path(env["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
            output.write(f"build_number={provenance['build_number']}\n")
            output.write(f"source_commit={provenance['source_commit']}\n")
            output.write(f"ipa_sha256={provenance['ipa_sha256']}\n")
    print(f"PASS: verified source IPA build {provenance['build_number']}; SHA256 {provenance['ipa_sha256']}")
    return provenance


def main():
    try:
        retrieve(os.environ)
    except elite.ConfigError as error:
        # Every validation message is controlled; it contains no API response or secret.
        print("ERROR: " + str(error), file=sys.stderr)
        return 1
    except (OSError, ValueError):
        # Do not expose response bodies, command output, local paths, or credentials.
        print("ERROR: source artifact validation/download failed; publication is blocked", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
