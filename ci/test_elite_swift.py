#!/usr/bin/env python3
"""Fast native policy tests using the real SwiftSignalKit, before the full Bazel build."""
from pathlib import Path
import platform
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "submodules/TelegramCore/Sources"


def main():
    if platform.system() != "Darwin":
        raise SystemExit("NOT RUN: native Elite tests require macOS and Xcode (run in Codemagic).")
    with tempfile.TemporaryDirectory(prefix="elite-swift-tests-") as directory:
        out = Path(directory)
        signal_sources = sorted((ROOT / "submodules/SSignalKit/SwiftSignalKit/Source").rglob("*.swift"))
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-emit-library", "-emit-module",
            "-module-name", "SwiftSignalKit", "-emit-module-path", str(out / "SwiftSignalKit.swiftmodule"),
            "-o", str(out / "libSwiftSignalKit.dylib"), *map(str, signal_sources),
        ], check=True)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
            "-I", str(out), "-L", str(out), "-lSwiftSignalKit", "-Xlinker", "-rpath", "-Xlinker", str(out),
            str(CORE / "Network/EliteReadReceiptSettings.swift"),
            str(CORE / "Network/EliteReadReceiptGate.swift"),
            str(CORE / "Network/EliteSettingsUpdates.swift"),
            str(CORE / "Settings/EliteContentTools.swift"),
            str(CORE / "SyncCore/SyncCore_SecretChatLayer.swift"),
            str(CORE / "State/EliteSecretChatReceiptPolicy.swift"),
            str(ROOT / "ci/tests/EliteReadReceiptTests.swift"), "-o", str(out / "EliteReadReceiptTests"),
        ], check=True)
        subprocess.run([str(out / "EliteReadReceiptTests")], check=True, timeout=30)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
            str(CORE / "Settings/EliteContentTools.swift"),
            str(CORE / "Settings/EliteMessageArchive.swift"),
            str(ROOT / "ci/tests/EliteContentToolsTests.swift"),
            "-o", str(out / "EliteContentToolsTests"),
        ], check=True)
        subprocess.run([str(out / "EliteContentToolsTests")], check=True, timeout=60)
        # Parse the integration files too. This is syntax validation, not UIKit typechecking.
        integration = [
            *sorted((ROOT / "submodules/EliteTools/Sources").glob("*.swift")),
            *sorted((CORE / "TelegramEngine/Messages").glob("Elite*.swift")),
            CORE / "State/AccountStateManagementUtils.swift",
            CORE / "SyncCore/SyncCore_Namespaces.swift",
            ROOT / "submodules/TelegramUI/Sources/ChatHistoryEntriesForView.swift",
            ROOT / "submodules/TelegramUI/Sources/ChatHistoryListNode.swift",
            ROOT / "submodules/TelegramUI/Sources/OpenUrl.swift",
            ROOT / "submodules/TelegramUI/Sources/SharedMediaPlayer.swift",
            ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift",
            ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerOpenLinkContextMenu.swift",
            ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift",
            CORE / "State/ManagedAccountPresence.swift", CORE / "State/ManagedLocalInputActivities.swift",
            CORE / "TelegramEngine/Messages/MarkMessageContentAsConsumedInteractively.swift",
            CORE / "TelegramEngine/Messages/TelegramEngineMessages.swift",
            ROOT / "submodules/TelegramUI/Sources/ChatController.swift",
            ROOT / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift",
            ROOT / "submodules/TelegramCallsUI/Sources/PresentationCallManager.swift",
            CORE / "Network/Network.swift", CORE / "Network/MultiplexedRequestManager.swift",
            CORE / "State/ManagedSecretChatOutgoingOperations.swift", CORE / "State/SynchronizePeerReadState.swift",
            CORE / "SyncCore/SyncCore_SecretChatState.swift", CORE / "SyncCore/SyncCore_SecretChatOutgoingOperation.swift",
            ROOT / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift",
            ROOT / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreenSettingsActions.swift",
            ROOT / "submodules/SettingsUI/Sources/LogoutOptionsController.swift",
            ROOT / "submodules/SettingsUI/Sources/DeleteAccountOptionsController.swift",
            ROOT / "submodules/AccountUtils/Sources/AccountUtils.swift",
        ]
        subprocess.run(["xcrun", "swiftc", "-frontend", "-parse", *map(str, integration)], check=True)
        print("PASS native Elite receipt/content/archive tests and integration syntax checks (UIKit typechecking requires full Bazel build)")


if __name__ == "__main__":
    main()
