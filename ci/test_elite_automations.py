#!/usr/bin/env python3
"""Run the production Foundation automation engine's portable XCTest suite."""
from pathlib import Path
import ast
import platform
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "submodules/EliteAutomation"


def validate_bazel_targets():
    # This BUILD uses the Python-compatible Starlark subset. Parse declarations;
    # do not pretend this checks Bazel analysis, Xcode linking or application ABI.
    tree = ast.parse((PACKAGE / "BUILD").read_text(encoding="utf-8"))
    targets = {}
    for node in tree.body:
        if not isinstance(node, ast.Expr) or not isinstance(node.value, ast.Call):
            continue
        call = node.value
        if not isinstance(call.func, ast.Name) or call.func.id not in {"swift_library", "swift_test"}:
            continue
        arguments = {argument.arg: argument.value for argument in call.keywords}
        name = ast.literal_eval(arguments["name"])
        if name in targets:
            raise ValueError(f"Duplicate Bazel target: {name}")
        targets[name] = (call.func.id, arguments)
    if targets.get("EliteAutomation", (None,))[0] != "swift_library":
        raise ValueError("Missing EliteAutomation Swift library target")
    kind, arguments = targets.get("EliteAutomationTests", (None, {}))
    if kind != "swift_test" or ":EliteAutomation" not in ast.literal_eval(arguments.get("deps", ast.List(elts=[]))):
        raise ValueError("The host test target must depend on the production engine")


def run_automation_tests(scratch=None):
    validate_bazel_targets()
    launcher = ["xcrun", "swift"] if platform.system() == "Darwin" else [shutil.which("swift") or "swift"]
    command = [*launcher, "test", "--package-path", str(PACKAGE), "--jobs", "2"]
    if scratch is not None:
        command.extend(["--scratch-path", str(scratch)])
    subprocess.run(command, check=True, timeout=300)
    print("PASS production EliteAutomation XCTest suite and Bazel target declarations")


if __name__ == "__main__":
    run_automation_tests()
