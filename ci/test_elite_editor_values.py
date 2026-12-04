#!/usr/bin/env python3
"""Host regression checks for the production visual editor's Foundation helpers."""
from pathlib import Path
import argparse
import os
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swiftc", default=shutil.which("swiftc") or "swiftc")
    args = parser.parse_args()
    engine = ROOT / "submodules/EliteAutomation/Sources"
    sources = [engine / name for name in ("EAModel.swift", "EARegistry.swift", "EAEvaluator.swift", "EAStore.swift", "EAButtonPresentation.swift")]
    sources += [ROOT / "submodules/EliteTools/Sources/EliteAutomationEditorValues.swift",
                ROOT / "submodules/EliteTools/Sources/EliteAutomationDraftSession.swift",
                ROOT / "ci/tests/EliteAutomationDraftSessionTests.swift",
                ROOT / "ci/tests/EliteAutomationEditorValuesTests.swift"]
    with tempfile.TemporaryDirectory(prefix="elite-editor-values-") as directory:
        executable = Path(directory) / ("EditorValuesTests.exe" if os.name == "nt" else "EditorValuesTests")
        subprocess.run([args.swiftc, "-swift-version", "5", "-warnings-as-errors", "-D", "ELITE_EDITOR_VALUES_STANDALONE", *map(str, sources), "-o", str(executable)], check=True, timeout=180)
        subprocess.run([str(executable)], check=True, timeout=30)


if __name__ == "__main__":
    main()
