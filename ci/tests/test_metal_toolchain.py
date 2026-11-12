"""Run the real Metal bootstrap control flow with fake Apple tools, without network or Xcode."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
GIT_BASH = Path(os.environ.get("ProgramFiles", "C:/Program Files")) / "Git/bin/bash.exe"
BASH = str(GIT_BASH) if os.name == "nt" and GIT_BASH.exists() else shutil.which("bash")


@unittest.skipUnless(BASH, "Bash is required to exercise the Metal installer")
class MetalToolchainTests(unittest.TestCase):
    def posix_path(self, path):
        if os.name != "nt":
            return str(path)
        return subprocess.check_output([BASH, "--noprofile", "--norc", "-c", 'cygpath -u "$1"', "path", str(path)], text=True).strip()

    def run_installer(self, *, ready=False, install_at=1, installer_exit=0, broken_linker=False, empty_outputs=False):
        with tempfile.TemporaryDirectory(prefix="elite-metal-test-") as tmp:
            root = Path(tmp)
            (root / "tools").mkdir()
            (root / "scratch").mkdir()
            if ready:
                (root / "ready").touch()
            scripts = {
                "xcrun": '''#!/bin/bash
printf 'xcrun %s\\n' "$*" >> "$TEST_ROOT/commands.log"
if [ "$1" = "--kill-cache" ]; then exit 0; fi
if [ "$1" = "--find" ] || [ "${2:-}" = "-v" ]; then exit 0; fi
if [ "$1" != "--sdk" ] || [ "$2" != "iphoneos" ]; then exit 99; fi
if [ ! -f "$TEST_ROOT/ready" ]; then echo "missing Metal Toolchain" >&2; exit 72; fi
if [ "$3" = "metallib" ] && [ "$TEST_BROKEN_LINKER" = "1" ]; then echo "linker unavailable" >&2; exit 1; fi
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-o" ]; then
    if [ "$TEST_EMPTY_OUTPUTS" = "0" ]; then printf artifact > "$2"; fi
    exit 0
  fi
  shift
done
exit 98
''',
                "xcodebuild": '''#!/bin/bash
printf 'xcodebuild %s\\n' "$*" >> "$TEST_ROOT/commands.log"
test "$*" = "-downloadComponent MetalToolchain" || exit 97
count=0
if [ -f "$TEST_ROOT/attempts" ]; then count=$(cat "$TEST_ROOT/attempts"); fi
count=$((count + 1))
echo "$count" > "$TEST_ROOT/attempts"
if [ "$count" -eq "$TEST_INSTALL_AT" ]; then touch "$TEST_ROOT/ready"; fi
if [ ! -f "$TEST_ROOT/ready" ]; then echo "Failed fetching catalog" >&2; exit 70; fi
exit "$TEST_INSTALLER_EXIT"
''',
                "sleep": '#!/bin/bash\nprintf "sleep %s\\n" "$*" >> "$TEST_ROOT/commands.log"\n',
            }
            for name, script in scripts.items():
                path = root / "tools" / name
                path.write_text(script, encoding="utf-8", newline="\n")
                path.chmod(0o755)
            environment = dict(os.environ, TEST_INSTALL_AT=str(install_at), TEST_INSTALLER_EXIT=str(installer_exit),
                               TEST_BROKEN_LINKER=str(int(broken_linker)), TEST_EMPTY_OUTPUTS=str(int(empty_outputs)))
            result = subprocess.run([
                BASH, "--noprofile", "--norc", "-c",
                'export TEST_ROOT="$1" TMPDIR="$1/scratch" PATH="$1/tools:/usr/bin:/bin"; exec /bin/bash "$2"',
                "metal-test", self.posix_path(root), self.posix_path(ROOT / "ci/ensure_metal_toolchain.sh"),
            ], env=environment, text=True, capture_output=True, timeout=30)
            calls = (root / "commands.log").read_text().splitlines()
            self.assertEqual(list((root / "scratch").iterdir()), [], "Probe must clean its own scratch files")
            return result, calls

    def test_installed_compiler_does_not_contact_failing_catalog(self):
        result, calls = self.run_installer(ready=True, install_at=99)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(any(c.startswith("xcodebuild") for c in calls))
        self.assertTrue(any(c.startswith("xcrun --sdk iphoneos metal -c") for c in calls))
        self.assertTrue(any(c.startswith("xcrun --sdk iphoneos metallib ") for c in calls))

    def test_missing_component_is_installed_then_compiled(self):
        result, calls = self.run_installer()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(sum(c.startswith("xcodebuild") for c in calls), 1)
        self.assertNotIn("sleep 15", calls)

    def test_catalog_failure_retries_then_recovers(self):
        result, calls = self.run_installer(install_at=2)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(sum(c.startswith("xcodebuild") for c in calls), 2)
        self.assertIn("sleep 15", calls)
        self.assertNotIn("sleep 30", calls)

    def test_persistent_catalog_failure_remains_a_failure(self):
        result, calls = self.run_installer(install_at=99)
        self.assertEqual(result.returncode, 70)
        self.assertEqual(sum(c.startswith("xcodebuild") for c in calls), 3)
        self.assertEqual([c for c in calls if c.startswith("sleep")], ["sleep 15", "sleep 30"])
        self.assertNotIn("PASS:", result.stdout)
        self.assertIn("app build has not started", result.stderr)

    def test_installer_error_is_not_fatal_if_compiler_really_works(self):
        result, _ = self.run_installer(installer_exit=70)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("installer failed (exit 70)", result.stderr)

    def test_installer_success_does_not_hide_broken_linker(self):
        result, _ = self.run_installer(broken_linker=True)
        self.assertEqual(result.returncode, 70)
        self.assertNotIn("PASS:", result.stdout)

    def test_successful_launcher_without_output_is_not_compilation(self):
        result, _ = self.run_installer(ready=True, empty_outputs=True)
        self.assertEqual(result.returncode, 70)
        self.assertNotIn("PASS:", result.stdout)

    def test_bootstrap_uses_probe_instead_of_unconditional_download(self):
        source = (ROOT / "ci/bootstrap.sh").read_text(encoding="utf-8")
        self.assertIn("bash ci/ensure_metal_toolchain.sh", source)
        self.assertNotIn("xcodebuild -downloadComponent", source)


if __name__ == "__main__":
    unittest.main()
