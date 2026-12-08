"""Source/build integration boundaries; JSON behavior is covered by the real Swift test."""
import contextlib
import importlib.util
import io
from pathlib import Path
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CORE = ROOT / "submodules/TelegramCore/Sources"


class MessageMetadataIntegrationTests(unittest.TestCase):
    def test_metadata_uses_selected_album_item_and_finishes_dismissal(self):
        source = (ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift").read_text(encoding="utf-8")
        self.assertLess(source.index("updatedMessages.insert(message, at: 0)"), source.index("let topMessage = updatedMessages.first"))
        self.assertIn("eliteMessageMetadataMenuItems(message: EngineMessage(topMessage), existingItems: itemList)", source)
        action = source.split('ContextMenuActionItem(text: "Metadata"', 1)[1].split("return items", 1)[0]
        self.assertIn("menu.dismiss(completion: open)", action)
        self.assertNotIn(".after(", action)
        self.assertNotIn("if itemList.isEmpty", source)

    def test_signature_is_literal_and_never_infers_anonymous_identity(self):
        source = (CORE / "TelegramEngine/Messages/EliteMessageMetadata.swift").read_text(encoding="utf-8")
        signature = source.split("var eliteAuthorSignature:", 1)[1].split("func eliteMetadataJSON", 1)[0]
        self.assertIn("message.authorSignatureAttribute?.signature", signature)
        self.assertIn("message.forwardInfo?.authorSignature", signature)
        self.assertNotIn("message.author?", signature)
        menu = (ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift").read_text(encoding="utf-8")
        self.assertIn("UIPasteboard.general.string = signature", menu)

    def test_metadata_is_local_and_preserves_original_protection_flags(self):
        source = (CORE / "TelegramEngine/Messages/EliteMessageMetadata.swift").read_text(encoding="utf-8")
        self.assertIn('"message": snapshot.value(message)', source)
        self.assertIn('"messageOrChatRequested": message.isCopyProtected()', source)
        self.assertNotIn("network.request", source)
        raw = (CORE / "Utils/MessageUtils.swift").read_text(encoding="utf-8")
        raw = raw.split("func isCopyProtected()", 1)[1].split("func isSensitiveContent", 1)[0]
        self.assertIn("self.flags.contains(.CopyProtected)", raw)
        self.assertIn("group.flags.contains(.copyProtectionEnabled)", raw)
        self.assertIn("channel.flags.contains(.copyProtectionEnabled)", raw)
        transport = (ROOT / "submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreenSendCoordinator.swift").read_text(encoding="utf-8")
        self.assertIn("if message.isCopyProtected() { return true }", transport)

    def test_copy_policy_covers_rendering_and_gallery_without_editing_storage(self):
        associated = (ROOT / "submodules/AccountContext/Sources/ChatController.swift").read_text(encoding="utf-8")
        self.assertIn("self.isCopyProtectionEnabled = EliteContentAccess.restrictsCopying", associated)
        gallery = (ROOT / "submodules/GalleryUI/Sources/GalleryController.swift").read_text(encoding="utf-8")
        self.assertIn("return EliteContentAccess.restrictsCopying(peerIsCopyProtected)", gallery)
        text = (ROOT / "submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode/Sources/ChatMessageTextBubbleContentNode.swift").read_text(encoding="utf-8")
        self.assertIn("!item.message.isCopyProtectedLocally()", text)
        for name in ["ChatImageGalleryItem.swift", "UniversalVideoGalleryItem.swift"]:
            source = (ROOT / "submodules/GalleryUI/Sources/Items" / name).read_text(encoding="utf-8")
            self.assertIn("!message.isCopyProtectedLocally()", source)
            self.assertIn("message.paidContent == nil", source)

    def test_native_preflight_compiles_and_runs_production_snapshot(self):
        spec = importlib.util.spec_from_file_location("elite_metadata_preflight", ROOT / "ci/test_elite_swift.py")
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
        with patch.object(runner.platform, "system", return_value="Darwin"), patch.object(runner.subprocess, "run") as run, contextlib.redirect_stdout(io.StringIO()):
            runner.main()
        commands = [call.args[0] for call in run.call_args_list]
        compile_command = next(c for c in commands if str(ROOT / "ci/tests/EliteMessageMetadataTests.swift") in c)
        self.assertIn(str(CORE / "Settings/EliteJSONSnapshot.swift"), compile_command)
        self.assertIn(str(CORE / "Settings/EliteContentAccess.swift"), compile_command)
        self.assertIn([compile_command[-1]], commands)
        parser = next(c for c in commands if "-parse" in c)
        for command in commands:
            if "-parse" in command:
                names = [Path(arg).name for arg in command if arg.endswith(".swift")]
                self.assertEqual(len(names), len(set(names)), "Swift rejects duplicate basenames in one parser invocation")
        for name in ["EliteMessageMetadata.swift", "EliteMessageMetadataController.swift", "ChatImageGalleryItem.swift", "UniversalVideoGalleryItem.swift", "MessageUtils.swift"]:
            self.assertTrue(any(Path(arg).name == name for arg in parser), name)


if __name__ == "__main__":
    unittest.main()
