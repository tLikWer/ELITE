"""Real cache encryption/archive round trips; no Bazel or Apple-toolchain simulation."""
import contextlib
import io
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import bazel_cache as cache
import elite

try:
    from cryptography.exceptions import InvalidTag
except ImportError:
    InvalidTag = None


class CacheArchiveTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        # Match elite.ROOT's canonical path. macOS TMPDIR commonly starts with
        # /var, which resolves through a symlink to /private/var; cleanup compares
        # resolved descendants against ROOT to prevent deleting outside it.
        self.root = Path(self.tmp.name).resolve()
        self.disk = self.root / "build-input/bazel-cache"
        (self.root / "elite").mkdir()
        (self.root / "elite-private").mkdir()
        (self.root / "versions.json").write_text(json.dumps({"xcode": "27.1", "bazel": "9.2.0"}))
        (self.root / "elite/project.json").write_text(json.dumps({"bundle_id": "test.elite.app"}))
        self.env = {"TELEGRAM_API_HASH": "a" * 32, "TELEGRAM_API_ID": "123456789"}
        self.sealed = self.root / "build-input/elite-ci-cache/bazel-cache.aesgcm"

    def blob(self, content=b"private test-only API hash = " + b"a" * 32, namespace="cas"):
        digest = cache.hashlib.sha256(content).hexdigest()
        name = f"{namespace}/{digest[:2]}/{digest}"
        path = self.disk / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
        return name

    def test_archive_budget_excludes_oversized_blobs_but_retains_action_index(self):
        small = self.blob(b"action metadata", "ac")
        large = self.blob(os.urandom(20000))
        archive = self.root / "test.zip"
        report = cache.pack(self.disk, archive, max_bytes=9000)
        self.assertEqual(report["files"], 1)
        self.assertEqual(report["omitted_files"], 1)
        self.assertLess(archive.stat().st_size + len(cache.MAGIC) + 28, 9000)
        with zipfile.ZipFile(archive) as reader:
            self.assertEqual(reader.namelist(), [small])
            self.assertNotIn(large, reader.namelist())

    def test_unexpected_paths_links_and_oversize_rejected_before_extraction(self):
        name = "cas/aa/" + "a" * 64
        for bad in ("../escaped", "/absolute", "cas/aa/../../escaped", "elite-private/cert.p12"):
            with self.subTest(name=bad):
                archive = self.root / "test.zip"
                with zipfile.ZipFile(archive, "w") as writer:
                    writer.writestr(bad, b"bad")
                with self.assertRaises(ValueError):
                    cache.unpack(archive, self.root / "unpacked")
                self.assertFalse((self.root / "unpacked").exists())
        archive = self.root / "link.zip"
        with zipfile.ZipFile(archive, "w") as writer:
            entry = zipfile.ZipInfo(name)
            entry.external_attr = 0o120777 << 16
            writer.writestr(entry, "../../elsewhere")
        with self.assertRaises(ValueError):
            cache.unpack(archive, self.root / "unpacked")
        archive = self.root / "oversize.zip"
        with zipfile.ZipFile(archive, "w") as writer:
            writer.writestr(name, b"a" * 100)
        with patch.object(cache, "MAX_EXPANDED", 99), self.assertRaises(ValueError):
            cache.unpack(archive, self.root / "unpacked")

    def test_cold_cache_does_not_require_key_or_change_disk_cache(self):
        cache.run("restore", self.root, {})
        self.assertFalse(self.disk.exists())

    def test_required_cache_does_not_fall_back_to_a_cold_release(self):
        for operation in ("save", "restore"):
            with self.assertRaises(ValueError):
                cache.run(operation, self.root, self.env, required=True)
        with self.assertRaises(ValueError):
            cache.run("check", self.root, {"ELITE_BAZEL_CACHE": "0"})
        with patch.object(sys, "argv", ["bazel_cache.py", "restore", "--required"]), \
             patch.object(cache, "run", side_effect=ValueError("PRIVATE DATA")), \
             self.assertRaises(SystemExit) as result:
            cache.main()
        self.assertNotIn("PRIVATE DATA", str(result.exception))

    @unittest.skipUnless(InvalidTag, "Install ci/requirements-cache.txt to test encryption")
    def test_preparation_requires_index_and_blobs_and_can_resume(self):
        cache.run("check", self.root, self.env)
        blob = self.blob()
        with self.assertRaises(ValueError):
            cache.run("save", self.root, self.env, required=True)
        self.assertFalse(self.sealed.exists())
        index = self.blob(b"test result", "ac")
        cache.run("save", self.root, self.env, required=True)
        shutil.rmtree(self.disk)
        cache.run("restore", self.root, self.env, required=True)
        self.assertTrue((self.disk / blob).is_file())
        self.assertTrue((self.disk / index).is_file())

    @unittest.skipUnless(InvalidTag, "Install ci/requirements-cache.txt to test encryption")
    def test_streaming_round_trip_crosses_several_chunk_boundaries(self):
        source = self.root / "large.zip"
        plaintext = os.urandom(cache.CHUNK * 2 + 37)
        source.write_bytes(plaintext)
        ciphertext = self.root / "encrypted"
        restored = self.root / "restored"
        key = os.urandom(32)
        cache.encrypt(source, ciphertext, key)
        cache.decrypt(ciphertext, restored, key)
        self.assertEqual(restored.read_bytes(), plaintext)

    @unittest.skipUnless(InvalidTag, "Install ci/requirements-cache.txt to test encryption")
    def test_encrypted_round_trip_survives_release_cleanup(self):
        name = self.blob()
        expected = (self.disk / name).read_bytes()
        self.blob(b"action result", "ac")
        with contextlib.redirect_stdout(io.StringIO()) as output:
            cache.run("save", self.root, self.env)
            first = self.sealed.read_bytes()
            cache.run("save", self.root, self.env)
            self.assertNotEqual(first, self.sealed.read_bytes())  # fresh nonce per save
            with patch.object(elite, "ROOT", self.root), patch.object(elite, "PRIVATE", self.root / "elite-private"):
                elite.cleanup()
            self.assertFalse(self.disk.exists())
            self.assertFalse((self.root / "elite-private").exists())
            self.assertTrue(self.sealed.is_file())
            (self.root / "elite-private").mkdir()
            cache.run("restore", self.root, self.env)
        self.assertEqual((self.disk / name).read_bytes(), expected)
        self.assertNotIn(b"a" * 32, first)
        self.assertNotIn("a" * 32, output.getvalue())
        self.assertEqual(list((self.root / "elite-private").iterdir()), [])

    @unittest.skipUnless(InvalidTag, "Install ci/requirements-cache.txt to test encryption")
    def test_wrong_key_toolchain_and_tampering_never_restore_plaintext(self):
        self.blob()
        cache.run("save", self.root, self.env)
        shutil.rmtree(self.disk)
        for env in (dict(self.env, TELEGRAM_API_HASH="b" * 32),
                    dict(self.env, TELEGRAM_API_ID="987654321")):
            with self.assertRaises(InvalidTag):
                cache.run("restore", self.root, env)
            self.assertFalse(self.disk.exists())
            self.assertEqual(list((self.root / "elite-private").iterdir()), [])
        versions = self.root / "versions.json"
        previous = versions.read_text()
        versions.write_text('{"xcode":"28.0","bazel":"9.2.0"}')
        with self.assertRaises(InvalidTag):
            cache.run("restore", self.root, self.env)
        versions.write_text(previous)
        original = self.sealed.read_bytes()
        for location in (0, len(cache.MAGIC), len(cache.MAGIC) + 15, len(original) - 1):
            modified = bytearray(original)
            modified[location] ^= 1
            self.sealed.write_bytes(modified)
            with self.assertRaises((ValueError, InvalidTag)):
                cache.run("restore", self.root, self.env)
            self.assertFalse(self.disk.exists())
            self.assertEqual(list((self.root / "elite-private").iterdir()), [])

    @unittest.skipUnless(InvalidTag, "Install ci/requirements-cache.txt to test encryption")
    def test_failed_save_preserves_previous_encrypted_cache(self):
        self.blob()
        cache.run("save", self.root, self.env)
        before = self.sealed.read_bytes()
        with patch.object(cache, "encrypt", side_effect=OSError("test disk full")), self.assertRaises(OSError):
            cache.run("save", self.root, self.env)
        self.assertEqual(self.sealed.read_bytes(), before)
        self.assertEqual(list((self.root / "elite-private").iterdir()), [])

    def test_cli_cache_failure_is_nonfatal_and_does_not_print_sensitive_exception(self):
        with patch.object(sys, "argv", ["bazel_cache.py", "restore"]), \
             patch.object(cache, "run", side_effect=ValueError("PRIVATE DATA")), \
             contextlib.redirect_stdout(io.StringIO()) as output:
            cache.main()
        self.assertIn("continuing without it", output.getvalue())
        self.assertNotIn("PRIVATE DATA", output.getvalue())


if __name__ == "__main__":
    unittest.main()
