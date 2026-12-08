"""Integration boundary checks for the native, device-only automation composer.

These catch accidental routing into Telegram pending messages while preparing a
template. They complement native manifest tests and do not replace iOS UI tests.
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def source(path):
    return (ROOT / path).read_text(encoding="utf-8")


class LocalMessageTemplates(unittest.TestCase):
    def test_custom_composer_routes_before_server_send(self):
        text = source("submodules/TelegramUI/Sources/ChatController.swift")
        body = text[text.index("    func sendMessages("):]
        self.assertLess(body.index("customChatContents.enqueueMessages"), body.index("enqueueMessages(account:"))
        self.assertIn("customChatContents.enqueueMessages(messages: messages)\n            return", body)

    def test_real_editor_replaces_local_message_before_pending_manager(self):
        text = source("submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift")
        body = text[text.index("}, editMessage: { [weak self]"):]
        self.assertIn("messageInCurrentHistoryView(editMessage.messageId)", body)
        self.assertLess(body.index("local.replaceMessage"), body.index("pendingUpdateMessageManager.add"))
        self.assertIn("attributes.append(richText)", body)

    def test_local_contents_have_no_server_mutation(self):
        text = source("submodules/TelegramUI/Sources/EliteAutomationMessageComposer.swift")
        for forbidden in ("enqueueMessages(account:", "requestEditMessage(", "deleteMessagesInteractively", "quickReplyMessagesView", "enqueueWelcomeMessages"):
            self.assertNotIn(forbidden, text)
        self.assertIn("store.append(id: self.id", text)
        self.assertIn("var hasPendingMessages", text)
        self.assertIn("guard !self.saving", text)

    def test_media_preupload_is_disabled_for_local_template(self):
        text = source("submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift")
        self.assertIn("case .automationTemplate = contents.kind {\n                        allowLiveUpload = false", text)
        text = source("submodules/TelegramUI/Sources/ChatControllerNode.swift")
        body = text[text.index("private func updateRichMediaPreuploadNeeds"):]
        self.assertIn("guard let peerId = self.chatLocation.peerId else {\n            return", body)
        text = source("submodules/TelegramUI/Sources/Chat/UpdateChatPresentationInterfaceState.swift")
        self.assertIn("case .businessLinkSetup, .automationTemplate:\n            canHaveUrlPreview = false", text)

    def test_send_is_only_store_network_boundary(self):
        text = source("submodules/TelegramCore/Sources/TelegramEngine/EliteAutomationMessageTemplates.swift")
        prepare, send = text.split("    public func send(", 1)
        self.assertNotIn("enqueueMessages(transaction:", prepare)
        self.assertIn("enqueueMessages(transaction:", send)
        self.assertIn("onEnqueued?(ids)", send)
        self.assertIn('nextDelivery(peerId: peerId.toInt64()) == "normal"', send)
        self.assertIn("sendPaidMessageStars == nil", send)
        self.assertIn("transaction.deleteMessages(ids, forEachMedia: nil)", send)

    def test_durable_media_includes_rich_pages_and_custom_emoji(self):
        text = source("submodules/TelegramCore/Sources/TelegramEngine/EliteAutomationMessageTemplates.swift")
        self.assertIn("eliteMessageTemplatesDirectory(accountBasePath: account.basePath)", text)
        self.assertIn("options: .atomic", text)
        self.assertIn("destinationDirectory: directory.path", text)
        self.assertIn("rich.instantPage.rawMedia.values", text)
        self.assertIn("inlineStickers.values.map(copy)", text)
        self.assertIn("AutoclearTimeoutMessageAttribute", text)
        self.assertIn("map.liveBroadcastingTimeout == nil", text)

    def test_media_replacement_preserves_rich_block_animation_settings(self):
        text = source("submodules/TelegramCore/Sources/TelegramEngine/EliteAutomationMessageTemplates.swift")
        copies = [line for line in text.splitlines() if "InstantPage(blocks: value.blocks" in line]
        self.assertEqual(len(copies), 2)
        for line in copies:
            self.assertIn("noAnimatePaths: value.noAnimatePaths", line)

    def test_protected_assets_use_account_key_after_cache_eviction(self):
        account = source("submodules/TelegramCore/Sources/Account/Account.swift")
        assets = source("submodules/TelegramCore/Sources/TelegramEngine/Messages/EliteExpiringMessages.swift")
        fetch = source("submodules/TelegramCore/Sources/State/Fetch.swift")
        self.assertIn("eliteRegisterMediaDirectories(postbox: postbox, accountBasePath: basePath)", account)
        self.assertIn("protect(directory: eliteMessageTemplatesDirectory(accountBasePath: accountBasePath).path)", assets)
        self.assertIn("protect(directory: elitePreservedMediaDirectory(postbox.mediaBox))", assets)
        self.assertIn("MediaBoxContent.contentSize(path: path)", assets)
        self.assertIn("mediaBox.encryption.encryptFile(from: source, to: destination, cipher: cipher)", assets)
        self.assertIn("MediaBoxContent.copyItem(atPath: self.path, toPath: url.path)", fetch)


if __name__ == "__main__":
    unittest.main()
