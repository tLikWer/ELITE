"""Run the actual TDLib shell driver with test-only tool substitutes.

These tests exercise command orchestration, not C++/iOS compilation.
"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
GIT_BASH = Path(os.environ.get("ProgramFiles", "C:/Program Files")) / "Git/bin/bash.exe"
BASH = str(GIT_BASH) if os.name == "nt" and GIT_BASH.exists() else shutil.which("bash")


@unittest.skipUnless(BASH, "Bash is required to exercise native build scripts")
class TdDriverTests(unittest.TestCase):
    def posix_path(self, path):
        if os.name != "nt":
            return str(path)
        return subprocess.check_output(
            [BASH, "--noprofile", "--norc", "-c", 'cygpath -u "$1"', "path", str(path)],
            text=True,
        ).strip()

    def run_driver(self, arch, fail_configure=False):
        with tempfile.TemporaryDirectory(prefix="elite-td-test-") as tmp:
            root = Path(tmp)
            tools = root / "tools"
            tools.mkdir()
            (root / "work").mkdir()
            scripts = {
                "cmake": '''#!/bin/sh
printf '%s\\t' "$@" >> "$TEST_COMMAND_LOG"
printf '\\n' >> "$TEST_COMMAND_LOG"
if [ "$1" != "--build" ] && [ "$TEST_FAIL_CONFIGURE" = "1" ]; then
    exit 17
fi
''',
                "xcode-select": '#!/bin/sh\nprintf "/test/Xcode.app/Contents/Developer\\n"\n',
                "sysctl": '#!/bin/sh\necho "UNEXPECTED_SYSCTL" >&2\nexit 99\n',
                "ccache": '#!/bin/sh\necho "UNEXPECTED_CCACHE" >&2\nexit 99\n',
            }
            for name, script in scripts.items():
                path = tools / name
                path.write_text(script, encoding="utf-8", newline="\n")
                path.chmod(0o755)
            result = subprocess.run([
                BASH, "--noprofile", "--norc", "-c",
                'export PATH="$1/tools:/usr/bin:/bin"; '
                'export TEST_COMMAND_LOG="$1/commands.log" TEST_FAIL_CONFIGURE="$4"; '
                'exec /bin/bash "$2" "$3" "$1/work/td" "$1/work" "$1/openssl"',
                "td-test", self.posix_path(root),
                self.posix_path(ROOT / "third-party/td/build-td-bazel.sh"),
                arch, "1" if fail_configure else "0",
            ], capture_output=True, text=True, timeout=30)
            log = root / "commands.log"
            calls = [line.rstrip("\t").split("\t") for line in log.read_text().splitlines()] if log.exists() else []
            return result, calls

    def test_host_and_target_builds_disable_inner_cache_and_bound_parallelism(self):
        for arch in ("arm64", "sim_arm64", "macos_arm64"):
            with self.subTest(arch=arch):
                result, calls = self.run_driver(arch)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertNotIn("UNEXPECTED_", result.stderr)
                self.assertEqual(len(calls), 4)
                for call in (calls[0], calls[2]):
                    self.assertIn("-DCCACHE_FOUND=OFF", call)
                self.assertEqual(calls[1], ["--build", ".", "--parallel", "4"])
                self.assertEqual(calls[3], ["--build", ".", "--target", "tde2e", "--parallel", "4"])

    def test_native_configuration_failure_stops_before_cross_compile(self):
        result, calls = self.run_driver("arm64", fail_configure=True)
        self.assertEqual(result.returncode, 17, result.stderr)
        self.assertEqual(len(calls), 1)


if __name__ == "__main__":
    unittest.main()
