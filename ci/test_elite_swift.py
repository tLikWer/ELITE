#!/usr/bin/env python3
"""Fast native policy tests using the real SwiftSignalKit, before the full Bazel build."""
from pathlib import Path
import json
import os
import platform
import re
import subprocess
import sys
import tempfile
from test_elite_automations import run_automation_tests

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "submodules/TelegramCore/Sources"


def changed_swift_paths():
    """Include new integration files even if the manual macOS test list hasn't caught up."""
    upstream = json.loads((ROOT / "elite/project.json").read_text(encoding="utf-8"))["upstream_commit"]
    paths = subprocess.check_output(
        ["git", "diff", "--name-only", "-z", "--diff-filter=ACMRT", upstream, "--", "*.swift"], cwd=ROOT
    )
    return [ROOT / os.fsdecode(path) for path in paths.split(b"\0") if path]


def source_issues(source):
    # The parser alone accepts a missing overload import and unused optional bindings.
    # Restrict the latter check to single conditional casts with a flat body.
    if re.search(r"\bOverlayStatusController\s*\(\s*theme\s*:", source) and not re.search(
        r"(?m)^\s*import\s+PresentationDataUtils\b", source
    ):
        yield "OverlayStatusController(theme:type:) requires import PresentationDataUtils"
    for match in re.finditer(r"\bif let (\w+) = [\w.\[\]]+ as\? [\w.]+\s*\{([^{}]*)\}", source):
        name, body = match.groups()
        if name != "_" and not re.search(rf"\b{name}\b", body):
            line = source.count("\n", 0, match.start()) + 1
            yield f"line {line}: unused conditional binding '{name}', use an 'is' check"


def parse_sources(paths, compiler):
    # Swift rejects two files with the same basename, even in separate modules.
    # Short batches also fit the Windows command-line limit.
    batches = []
    windows = platform.system() == "Windows"
    for path in sorted(set(paths)):
        for names, batch in batches:
            if path.name not in names and (not windows or len(batch) < 64):
                names.add(path.name)
                batch.append(path)
                break
        else:
            batches.append(({path.name}, [path]))
    failures = 0
    for _, batch in batches:
        try:
            subprocess.run([*compiler, "-frontend", "-parse", "-warnings-as-errors", *map(str, batch)], check=True)
        except subprocess.CalledProcessError:
            failures += 1
    return failures


def check_sources():
    paths = changed_swift_paths()
    if not paths:
        raise SystemExit("No Swift changes found against the pinned Telegram revision")
    issues = [f"{path.relative_to(ROOT)}: {issue}" for path in paths
              for issue in source_issues(path.read_text(encoding="utf-8"))]
    compiler = ["xcrun", "swiftc"] if platform.system() == "Darwin" else ["swiftc"]
    failures = parse_sources(paths, compiler)
    if failures:
        issues.append(f"Swift syntax checks failed in {failures} batches")
    tests = subprocess.run([sys.executable, "-m", "unittest", "discover", "-s", "ci/tests",
                            "-p", "test_elite_upgrade_compatibility.py"], cwd=ROOT)
    if tests.returncode:
        issues.append("Telegram integration checks failed")
    if issues:
        raise SystemExit("\n".join(issues))
    print(f"PASS: {len(paths)} changed Swift files parsed and checked for known source issues (no iOS type checking)")


def test_archive_postbox(out):
    """Exercise the real persistence codecs; JSON-only tests miss unsupported Codable containers."""
    murmur = ROOT / "submodules/MurMurHash32"
    module = out / "MurMurHash32"
    module.mkdir()
    header = murmur / "PublicHeaders/MurMurHash32/MurMurHash32.h"
    (module / "module.modulemap").write_text(
        "module MurMurHash32 { header " + json.dumps(str(header)) + " export * }\n", encoding="utf-8")
    obj = out / "MurMurHash32.o"
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-fmodules", "-I", str(murmur / "PublicHeaders"),
        "-c", str(murmur / "Sources/MurMurHash32.m"), "-o", str(obj),
    ], check=True)
    postbox = ROOT / "submodules/Postbox/Sources"
    # Coding.swift's MemoryBuffer comparison uses mdb_cmp_memn from ValueBoxKey.swift.
    # Compile the production dependency too; do not substitute a test-only comparator.
    sources = [postbox / "Coding.swift", postbox / "ValueBoxKey.swift", postbox / "PostboxLogging.swift",
               *sorted((postbox / "Utils/Encoder").glob("*.swift")),
               *sorted((postbox / "Utils/Decoder").glob("*.swift"))]
    binary = out / "EliteArchivePostboxTests"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors", "-I", str(module),
        *map(str, sources), str(CORE / "Settings/EliteMessageArchive.swift"), str(CORE / "Settings/EliteReplyQueueState.swift"),
        str(ROOT / "ci/tests/EliteArchivePostboxTests.swift"), str(obj), "-framework", "Foundation",
        "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=60)
    binary = out / "EliteExpiringMessageTests"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors", "-I", str(module),
        *map(str, sources), str(CORE / "Settings/EliteExpiringMessageState.swift"),
        str(ROOT / "ci/tests/EliteExpiringMessageTests.swift"), str(obj), "-framework", "Foundation",
        "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=60)


def main():
    if platform.system() != "Darwin":
        raise SystemExit("NOT RUN: native Elite tests require macOS and Xcode (run in Codemagic).")
    with tempfile.TemporaryDirectory(prefix="elite-swift-tests-") as directory:
        out = Path(directory)
        values_binary = out / "EliteDeviceIdentityValuesTests"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5", "-warnings-as-errors",
            str(CORE / "Settings/EliteDeviceIdentity.swift"), str(ROOT / "ci/tests/EliteDeviceIdentityValuesTests.swift"),
            "-o", str(values_binary),
        ], check=True)
        subprocess.run([str(values_binary)], check=True, timeout=30)
        # Compile the real Objective-C environment and exercise its Swift-imported API.
        mtproto = ROOT / "submodules/MtProtoKit"
        module = out / "MtProtoKit"
        module.mkdir()
        header = mtproto / "PublicHeaders/MtProtoKit/MTApiEnvironment.h"
        (module / "module.modulemap").write_text(
            "module MtProtoKit { header " + json.dumps(str(header)) + " export * }\n", encoding="utf-8")
        obj = out / "MTApiEnvironment.o"
        subprocess.run([
            "xcrun", "clang", "-fobjc-arc", "-fmodules", "-Werror", "-I", str(mtproto / "PublicHeaders"),
            "-c", str(mtproto / "Sources/MTApiEnvironment.m"), "-o", str(obj),
        ], check=True)
        binary = out / "EliteDeviceEnvironmentTests"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5", "-warnings-as-errors", "-I", str(module),
            str(ROOT / "ci/tests/EliteDeviceEnvironmentTests.swift"), str(obj), "-framework", "Foundation",
            "-o", str(binary),
        ], check=True)
        subprocess.run([str(binary)], check=True, timeout=30)
        signal_sources = sorted((ROOT / "submodules/SSignalKit/SwiftSignalKit/Source").rglob("*.swift"))
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-emit-library", "-emit-module",
            "-module-name", "SwiftSignalKit", "-emit-module-path", str(out / "SwiftSignalKit.swiftmodule"),
            "-o", str(out / "libSwiftSignalKit.dylib"), *map(str, signal_sources),
        ], check=True)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
            "-I", str(out), "-L", str(out), "-lSwiftSignalKit", "-Xlinker", "-rpath", "-Xlinker", str(out),
            str(CORE / "Settings/EliteAvatarStyle.swift"),
            str(CORE / "Settings/EliteLocalPresentation.swift"),
            str(CORE / "Settings/EliteDeviceIdentity.swift"),
            str(CORE / "Network/EliteReadReceiptSettings.swift"),
            str(CORE / "Network/EliteReadReceiptGate.swift"),
            str(CORE / "Network/EliteSettingsUpdates.swift"),
            str(CORE / "Settings/EliteVisibleReadTracker.swift"),
            str(CORE / "Settings/EliteContentTools.swift"),
            str(CORE / "SyncCore/SyncCore_SecretChatLayer.swift"),
            str(CORE / "State/EliteSecretChatReceiptPolicy.swift"),
            str(ROOT / "ci/tests/EliteReadReceiptTests.swift"), str(ROOT / "ci/tests/EliteDeviceIdentityTests.swift"),
            str(ROOT / "ci/tests/EliteLocalPresentationTests.swift"),
            "-o", str(out / "EliteReadReceiptTests"),
        ], check=True)
        subprocess.run([str(out / "EliteReadReceiptTests")], check=True, timeout=30)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
            str(CORE / "Settings/EliteAutomationMessageTemplate.swift"),
            str(ROOT / "ci/tests/EliteMessageTemplateTests.swift"),
            "-o", str(out / "EliteMessageTemplateTests"),
        ], check=True)
        subprocess.run([str(out / "EliteMessageTemplateTests")], check=True, timeout=30)
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5", "-warnings-as-errors",
            "-I", str(out), "-L", str(out), "-lSwiftSignalKit", "-Xlinker", "-rpath", "-Xlinker", str(out),
            str(CORE / "Settings/EliteDeviceIdentity.swift"),
            str(CORE / "Network/EliteDeviceIdentityCoordinator.swift"),
            str(ROOT / "ci/tests/EliteDeviceIdentityCoordinatorTests.swift"),
            "-o", str(out / "EliteDeviceIdentityCoordinatorTests"),
        ], check=True)
        subprocess.run([str(out / "EliteDeviceIdentityCoordinatorTests")], check=True, timeout=30)
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5", "-warnings-as-errors",
            "-I", str(out), "-L", str(out), "-lSwiftSignalKit", "-Xlinker", "-rpath", "-Xlinker", str(out),
            str(CORE / "Network/NotificationTokenRegistrationResult.swift"),
            str(CORE / "Network/ElitePushDiagnostics.swift"),
            str(ROOT / "ci/tests/ElitePushRegistrationTests.swift"),
            "-o", str(out / "ElitePushRegistrationTests"),
        ], check=True)
        subprocess.run([str(out / "ElitePushRegistrationTests")], check=True, timeout=30)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
            str(CORE / "Settings/EliteContentTools.swift"),
            str(CORE / "Settings/EliteMessageArchive.swift"),
            str(ROOT / "ci/tests/EliteContentToolsTests.swift"),
            "-o", str(out / "EliteContentToolsTests"),
        ], check=True)
        subprocess.run([str(out / "EliteContentToolsTests")], check=True, timeout=60)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
            str(CORE / "Settings/EliteContentAccess.swift"),
            str(CORE / "Settings/EliteJSONSnapshot.swift"),
            str(ROOT / "ci/tests/EliteMessageMetadataTests.swift"), "-o", str(out / "EliteMessageMetadataTests"),
        ], check=True)
        subprocess.run([str(out / "EliteMessageMetadataTests")], check=True, timeout=30)
        test_archive_postbox(out)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
            str(CORE / "Settings/EliteTextSequence.swift"),
            str(ROOT / "ci/tests/EliteTextSequenceTests.swift"), "-o", str(out / "EliteTextSequenceTests"),
        ], check=True)
        subprocess.run([str(out / "EliteTextSequenceTests")], check=True, timeout=30)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
            str(CORE / "Settings/EliteAvatarStyle.swift"), str(CORE / "Settings/EliteReplyQueueState.swift"),
            str(ROOT / "ci/tests/EliteLocalOptionsTests.swift"), "-o", str(out / "EliteLocalOptionsTests"),
        ], check=True)
        subprocess.run([str(out / "EliteLocalOptionsTests")], check=True, timeout=30)
        # The pure engine tests run on the same host before UIKit/Bazel work.
        run_automation_tests(scratch=out / "EliteAutomationBuild")
        subprocess.run([sys.executable, str(ROOT / "ci/test_elite_editor_values.py")], check=True, timeout=240)
        # Parse the integration files too. This is syntax validation, not UIKit typechecking.
        integration = [
            ROOT / "submodules/DebugSettingsUI/Sources/DebugController.swift",
            CORE / "TelegramEngine/AccountData/RegisterNotificationToken.swift",
            CORE / "TelegramEngine/AccountData/TelegramEngineAccountData.swift",
            ROOT / "submodules/TelegramUI/Sources/AppDelegate.swift",
            ROOT / "submodules/TelegramUI/Sources/SharedAccountContext.swift",
            ROOT / "submodules/SettingsUI/Sources/Privacy and Security/Recent Sessions/RecentSessionsController.swift",
            # Match the Swift source glob of the EliteTools Bazel target.
            *(ROOT / "submodules/EliteTools/Sources").rglob("*.swift"),
            *sorted((CORE / "TelegramEngine/Messages").glob("Elite*.swift")),
            CORE / "State/Sync/StateReplay+Messages.swift",
            CORE / "State/Sync/StateReplay.swift",
            CORE / "State/Sync/SyncResolve.swift",
            CORE / "State/StoredMessageConfirmation.swift",
            CORE / "State/HistoryFillReconciliation.swift",
            CORE / "State/HistoryViewStateValidation.swift",
            CORE / "State/Holes.swift",
            CORE / "PendingMessages/RequestEditMessage.swift",
            CORE / "TelegramEngine/Messages/LoadMessagesIfNecessary.swift",
            CORE / "TelegramEngine/Messages/DeleteMessagesInteractively.swift",
            CORE / "Account/AccountManager.swift",
            CORE / "Account/Account.swift",
            CORE / "SyncCore/SyncCore_Namespaces.swift",
            ROOT / "submodules/TelegramUI/Sources/ChatHistoryEntriesForView.swift",
            ROOT / "submodules/TelegramUI/Sources/ChatHistoryListNode.swift",
            ROOT / "submodules/TelegramUI/Sources/OpenUrl.swift",
            ROOT / "submodules/TelegramUI/Sources/SharedMediaPlayer.swift",
            ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift",
            ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerEliteQuickActions.swift",
            ROOT / "submodules/TelegramUI/Sources/EliteChatQuickActionsPanelNode.swift",
            ROOT / "submodules/TelegramUI/Sources/ChatControllerNode.swift",
            ROOT / "submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode/Sources/StringForMessageTimestampStatus.swift",
            ROOT / "submodules/TelegramUI/Components/Chat/ChatMessageItemCommon/Sources/ChatMessageEditing.swift",
            ROOT / "submodules/TelegramUI/Components/Chat/ChatMessageItemCommon/Sources/ChatMessageItemCommon.swift",
            ROOT / "submodules/TelegramStringFormatting/Sources/ServiceMessageStrings.swift",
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
        integration.extend([
            *sorted((CORE / 'TelegramEngine').glob('EliteAutomation*.swift')),
            ROOT / 'submodules/TelegramUI/Sources/EliteAutomationMessageComposer.swift',
            ROOT / 'submodules/TelegramUI/Sources/EliteAutomationApplicationBridge.swift',
            ROOT / 'submodules/TelegramUI/Sources/AccountContext.swift',
            CORE / 'State/ApplyUpdateMessage.swift',
            ROOT / 'submodules/AccountContext/Sources/AccountContext.swift',
            ROOT / 'submodules/AccountContext/Sources/PeerSelectionController.swift',
            ROOT / 'submodules/AttachmentUI/Sources/AttachmentController.swift',
            ROOT / 'submodules/AttachmentUI/Sources/AttachmentPanel.swift',
            ROOT / 'submodules/AvatarNode/Sources/AvatarNode.swift',
            ROOT / 'submodules/AvatarNode/Sources/EliteAvatarImage.swift',
            ROOT / 'submodules/AvatarNode/Sources/PeerAvatar.swift',
            ROOT / 'submodules/ChatSendMessageActionUI/Sources/ChatSendMessageContextScreen.swift',
            ROOT / 'submodules/ChatSendMessageActionUI/Sources/ChatSendMessageActionSheetController.swift',
            ROOT / 'submodules/ChatSendMessageActionUI/Sources/EliteTextSequenceController.swift',
            ROOT / 'submodules/ChatSendMessageActionUI/Sources/EliteTextSequenceSession.swift',
            ROOT / 'submodules/EliteTools/Sources/EliteAvatarController.swift',
            ROOT / 'submodules/EliteTools/Sources/EliteListController.swift',
            ROOT / 'submodules/EliteTools/Sources/EliteMessageExportController.swift',
            ROOT / 'submodules/EliteTools/Sources/EliteReplyQueueController.swift',
            ROOT / 'submodules/EliteTools/Sources/EliteToolsController.swift',
            ROOT / 'submodules/TelegramCore/Sources/TelegramEngine/Messages/EliteReadMessage.swift',
            ROOT / 'submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift',
            ROOT / 'submodules/TelegramUI/Sources/ChatHistoryListNode.swift',
            ROOT / 'submodules/MediaPickerUI/Sources/MediaPickerScreen.swift',
            ROOT / 'submodules/Postbox/Sources/Message.swift',
            ROOT / 'submodules/Postbox/Sources/Postbox.swift',
            ROOT / 'submodules/SettingsUI/Sources/Themes/ThemeSettingsAppIconItem.swift',
            ROOT / 'submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift',
            ROOT / 'submodules/TelegramCore/Sources/Account/Account.swift',
            ROOT / 'submodules/TelegramCore/Sources/Account/AccountManager.swift',
            ROOT / 'submodules/TelegramCore/Sources/Network/EliteReadReceiptSettings.swift',
            ROOT / 'submodules/TelegramCore/Sources/Network/FetchedMediaResource.swift',
            ROOT / 'submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift',
            ROOT / 'submodules/TelegramCore/Sources/Settings/EliteAvatarStyle.swift',
            ROOT / 'submodules/TelegramCore/Sources/Settings/EliteReplyQueueState.swift',
            ROOT / 'submodules/TelegramCore/Sources/State/Sync/StateReplay+Messages.swift',
            ROOT / 'submodules/TelegramCore/Sources/State/ManagedRecentStickers.swift',
            ROOT / 'submodules/TelegramCore/Sources/State/PendingMessageManager.swift',
            ROOT / 'submodules/TelegramCore/Sources/State/SynchronizeSavedGifsOperation.swift',
            ROOT / 'submodules/TelegramCore/Sources/State/SynchronizeSavedStickersOperation.swift',
            ROOT / 'submodules/TelegramCore/Sources/SyncCore/SyncCore_Namespaces.swift',
            ROOT / 'submodules/TelegramCore/Sources/TelegramEngine/Messages/EliteReplyQueue.swift',
            ROOT / 'submodules/TelegramCore/Sources/TelegramEngine/Stickers/SavedStickers.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode/Sources/StringForMessageTimestampStatus.swift',
            ROOT / 'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoAvatarTransformContainerNode.swift',
            ROOT / 'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift',
            ROOT / 'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoProfileItems.swift',
            ROOT / 'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift',
            ROOT / 'submodules/TelegramUI/Components/PeerSelectionController/Sources/PeerSelectionControllerNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Settings/BirthdayPickerScreen/Sources/BirthdayPickerComponent.swift',
            ROOT / 'submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift',
            ROOT / 'submodules/TelegramUI/Sources/ChatController.swift',
            ROOT / 'submodules/TelegramUI/Sources/ChatControllerForwardMessages.swift',
            ROOT / 'submodules/TelegramUI/Sources/ChatControllerNode.swift',
            ROOT / 'submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift',
            ROOT / 'submodules/TelegramUI/Sources/ContactSelectionController.swift',
        ])
        # Local copy/capture policy spans renderers, gallery and export consumers.
        integration.extend([
            ROOT / 'submodules/ChatPresentationInterfaceState/Sources/ChatPresentationInterfaceState.swift',
            ROOT / 'submodules/GalleryUI/Sources/ChatItemGalleryFooterContentNode.swift',
            ROOT / 'submodules/GalleryUI/Sources/GalleryController.swift',
            ROOT / 'submodules/GalleryUI/Sources/Items/ChatImageGalleryItem.swift',
            ROOT / 'submodules/GalleryUI/Sources/Items/UniversalVideoGalleryItem.swift',
            ROOT / 'submodules/PeerAvatarGalleryUI/Sources/AvatarGalleryItemFooterContentNode.swift',
            ROOT / 'submodules/TelegramCore/Sources/Utils/MessageUtils.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageAnimatedStickerItemNode/Sources/ChatMessageAnimatedStickerItemNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageGiftBubbleContentNode/Sources/ChatMessageGiftBubbleContentNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageInstantVideoItemNode/Sources/ChatMessageInstantVideoItemNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageInteractiveFileNode/Sources/ChatMessageInteractiveFileNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageInteractiveInstantVideoNode/Sources/ChatMessageInteractiveInstantVideoNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageInteractiveMediaNode/Sources/ChatMessageInteractiveMediaNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageReplyInfoNode/Sources/ChatMessageReplyInfoNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageRichDataBubbleContentNode/Sources/ChatMessageRichDataBubbleContentNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageStickerItemNode/Sources/ChatMessageStickerItemNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode/Sources/ChatMessageTextBubbleContentNode.swift',
            ROOT / 'submodules/TelegramUI/Components/Gifts/GiftViewScreen/Sources/GiftViewScreen.swift',
            ROOT / 'submodules/TelegramUI/Components/MediaManager/PeerMessagesMediaPlaylist/Sources/PeerMessagesMediaPlaylist.swift',
            ROOT / 'submodules/TelegramUI/Components/PeerInfo/PeerInfoData/Sources/PeerInfoData.swift',
            ROOT / 'submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreen.swift',
            ROOT / 'submodules/TelegramUI/Sources/Chat/ChatControllerOpenPollContextMenu.swift',
            ROOT / 'submodules/TelegramUI/Sources/Chat/ChatControllerOpenTodoContextMenu.swift',
            ROOT / 'submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift',
            ROOT / 'submodules/TelegramUI/Sources/ChatPinnedMessageTitlePanelNode.swift',
            ROOT / 'submodules/TelegramUI/Sources/OpenChatMessage.swift',
            ROOT / 'submodules/TelegramUI/Sources/OverlayAudioPlayerControllerNode.swift',
            ROOT / 'submodules/TelegramUI/Sources/StoreDownloadedMedia.swift',
        ])
        integration.extend([
            ROOT / 'submodules/TelegramCore/Sources/Settings/EliteLocalPresentation.swift',
            ROOT / 'submodules/AvatarNode/Sources/EliteAvatarGradientView.swift',
            ROOT / 'submodules/AvatarNode/Sources/EliteAvatarImage.swift',
            ROOT / 'submodules/AvatarNode/Sources/AvatarNode.swift',
            ROOT / 'submodules/AvatarNode/Sources/PeerAvatar.swift',
            ROOT / 'submodules/LocalizedPeerData/Sources/PeerTitle.swift',
            ROOT / 'submodules/ContactsPeerItem/Sources/ContactsPeerItem.swift',
            ROOT / 'submodules/ChatListUI/Sources/Node/ChatListItem.swift',
            ROOT / 'submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleView.swift',
            ROOT / 'submodules/TelegramUI/Components/AvatarEditorScreen/Sources/AvatarBackgroundPickerController.swift',
            CORE / 'PendingMessages/StandaloneSendMessage.swift',
            ROOT / 'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoAvatarTransformContainerNode.swift',
            ROOT / 'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift',
            ROOT / 'submodules/TelegramUI/Components/PeerNameTextComponent/Sources/PeerNameTextComponent.swift',
        ])
        integration.extend([
            ROOT / "Telegram/Tests/Sources/UITests.swift",
            ROOT / "submodules/Display/Source/TabBarLiveIcon.swift",
            ROOT / "submodules/TabBarUI/Sources/TabBarNode.swift",
            ROOT / "submodules/TelegramUI/Components/TabBarComponent/Sources/TabBarComponent.swift",
            ROOT / "submodules/TelegramUI/Components/PeerInfo/AccountPeerContextItem/Sources/AccountPeerContextItem.swift",
            ROOT / "submodules/AuthorizationUI/Sources/AuthorizationSequenceController.swift",
            ROOT / "submodules/AuthorizationUI/Sources/AuthorizationSequencePhoneEntryController.swift",
            ROOT / "submodules/AuthorizationUI/Sources/AuthorizationSequencePhoneEntryControllerNode.swift",
            ROOT / "submodules/TelegramUI/Sources/ApplicationContext.swift",
            ROOT / "submodules/TelegramUI/Sources/EliteLoginTabController.swift",
            ROOT / "submodules/TelegramUI/Sources/EliteAutomationApplicationBridge.swift",
        ])
        integration.append(ROOT / "submodules/AccountContext/Sources/ChatController.swift")
        if parse_sources(integration, ["xcrun", "swiftc"]):
            raise SystemExit("Swift integration syntax checks failed")
        print("PASS native Elite receipt/content/archive tests, real Postbox persistence and integration syntax checks (UIKit typechecking requires full Bazel build)")


if __name__ == "__main__":
    if sys.argv[1:] == ["--check-sources"]:
        check_sources()
    else:
        main()
