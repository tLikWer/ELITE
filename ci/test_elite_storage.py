"""Real Postbox transaction regression tests on the macOS host after the full app build."""
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
version = json.loads((ROOT / "versions.json").read_text())["bazel"].split(":", 1)[0]
bazel = ROOT / "build-input" / f"bazel-{version}-darwin-arm64"
subprocess.run([
    str(bazel), "test", "//submodules/Postbox:MessageContentOverrideHostTests",
    "--@build_bazel_rules_swift//swift:copt=-enable-testing",
    "--disk_cache=" + str(ROOT / "build-input/bazel-cache"), "--test_output=errors",
], cwd=ROOT, check=True)
