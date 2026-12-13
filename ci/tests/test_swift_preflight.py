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


class SwiftSourceTests(unittest.TestCase):
    def test_reports_issues_across_modules_even_after_a_parser_failure(self):
        paths = [Path("First/Item.swift"), Path("Second/Item.swift"), Path("Third/Item.swift")]
        failure = preflight.subprocess.CalledProcessError(1, "swiftc")
        with patch.object(preflight.subprocess, "run", side_effect=[failure, None, failure]) as run:
            self.assertEqual(preflight.parse_sources(paths, ["swiftc"]), 2)
        self.assertEqual([call.args[0][-1] for call in run.call_args_list], list(map(str, paths)))

    def test_mention_update_does_not_bind_an_unused_value(self):
        path = preflight.CORE / "State/MessageCounterReadAll.swift"
        self.assertEqual(list(preflight.source_issues(path.read_text(encoding="utf-8"))), [])

    def test_unused_mention_binding_is_flagged_before_bazel(self):
        source = "if let attribute = attributes[j] as? Mention { attributes[j] = Mention() }"
        self.assertTrue(any("unused conditional binding" in issue for issue in preflight.source_issues(source)))
        self.assertFalse(list(preflight.source_issues(source.replace("Mention()", "attribute.updated()"))))
        self.assertFalse(list(preflight.source_issues("if attributes[j] is Mention { attributes[j] = Mention() }")))

    def test_themed_overlay_depends_on_the_helper_module(self):
        source = "import OverlayStatusController\nlet overlay = OverlayStatusController(theme: theme, type: type)"
        self.assertTrue(any("PresentationDataUtils" in issue for issue in preflight.source_issues(source)))
        self.assertFalse(list(preflight.source_issues("import PresentationDataUtils\n" + source)))
        self.assertFalse(list(preflight.source_issues(source.replace("theme:", "style:"))))


class PostboxPreflightTests(unittest.TestCase):
    def test_actual_compiler_command_includes_production_comparator(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(preflight.subprocess, "run") as run:
            preflight.test_archive_postbox(Path(directory))
        commands = [call.args[0] for call in run.call_args_list]
        swift = [command for command in commands if command[:2] == ["xcrun", "swiftc"]]
        self.assertEqual(len(swift), 2)
        expected = {"EliteArchivePostboxTests.swift", "EliteExpiringMessageTests.swift"}
        for command in swift:
            sources = [Path(arg) for arg in command if arg.endswith(".swift")]
            self.assertIn(ROOT / "submodules/Postbox/Sources/ValueBoxKey.swift", sources)
            self.assertIn(ROOT / "submodules/Postbox/Sources/Coding.swift", sources)
            tests = {source.name for source in sources} & expected
            self.assertEqual(len(tests), 1)
            expected -= tests
            self.assertEqual(len(sources), len(set(sources)))
            for source in sources:
                self.assertTrue(source.is_file(), str(source))
            self.assertIn([command[-1]], commands, "Every compiled binary must actually execute")
        self.assertFalse(expected)
        for call in run.call_args_list:
            self.assertTrue(call.kwargs["check"])


if __name__ == "__main__":
    unittest.main()
