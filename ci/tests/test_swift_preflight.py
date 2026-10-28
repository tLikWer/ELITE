"""Verify native compiler inputs on hosts that cannot run Xcode."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("elite_swift_preflight", ROOT / "ci/test_elite_swift.py")
preflight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preflight)


class PostboxPreflightTests(unittest.TestCase):
    def test_actual_compiler_command_includes_production_comparator(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(preflight.subprocess, "run") as run:
            preflight.test_archive_postbox(Path(directory))
        commands = [call.args[0] for call in run.call_args_list]
        swift = [command for command in commands if command[:2] == ["xcrun", "swiftc"]]
        self.assertEqual(len(swift), 1)
        sources = [Path(arg) for arg in swift[0] if arg.endswith(".swift")]
        self.assertIn(ROOT / "submodules/Postbox/Sources/ValueBoxKey.swift", sources)
        self.assertIn(ROOT / "submodules/Postbox/Sources/Coding.swift", sources)
        self.assertIn(ROOT / "ci/tests/EliteArchivePostboxTests.swift", sources)
        self.assertEqual(len(sources), len(set(sources)))
        for source in sources:
            self.assertTrue(source.is_file(), str(source))
        self.assertEqual(commands[-1], [swift[0][-1]])
        for call in run.call_args_list:
            self.assertTrue(call.kwargs["check"])


if __name__ == "__main__":
    unittest.main()
