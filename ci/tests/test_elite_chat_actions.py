"""Source integration guards. Real animation/codec behavior runs in Swift on macOS."""
from pathlib import Path
import importlib.util
import contextlib
import io
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CORE = ROOT / "submodules/TelegramCore/Sources"


class EliteChatActionsTests(unittest.TestCase):
    def test_revision_buttons_follow_the_active_telegram_language(self):
        menu = (ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift").read_text(encoding="utf-8")
        history = (ROOT / "submodules/EliteTools/Sources/EliteHistoryController.swift").read_text(encoding="utf-8")
        catalog = (ROOT / "Telegram/Telegram-iOS/en.lproj/Localizable.strings").read_text(encoding="utf-8")
        for source, key in [(menu, "Conversation.MessageDialogEdit"), (menu, "Story.ContextPrivacy.LabelOnlyMe"),
                            (history, "TextProcessing.ActionApply")]:
            self.assertIn(".strings." + key.replace(".", "_"), source)
            self.assertIn('"' + key + '"', catalog)
        self.assertNotIn("Edit on This Device", menu)
        self.assertNotIn("Apply this version locally", history)

    def test_context_history_is_scoped_and_conditional(self):
        source = (ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift").read_text(encoding="utf-8")
        self.assertNotIn('"Elite tools"', source)
        self.assertNotIn('"export messages"', source.lower())
        self.assertIn("if !eliteHistory.isEmpty", source)
        self.assertIn("messageId: topMessage.id", source)
        engine = (CORE / "TelegramEngine/Messages/EliteMessageArchiveEngine.swift").read_text(encoding="utf-8")
        for scope in ["record.peerId == peerId.toInt64()", "record.messageId == messageId.id", "record.namespace == messageId.namespace", "record.threadId == threadId"]:
            self.assertIn(scope, engine)

    def test_native_history_opens_snapshot_not_current_database_message(self):
        ui = (ROOT / "submodules/EliteTools/Sources/EliteHistoryController.swift").read_text(encoding="utf-8")
        for required in ["makeChatMessagePreviewItem", "gallerySource: .standaloneMessage(raw, nil)", "neighborDescriptor: AnyEquatable", "var selectable: Bool { true }"]:
            self.assertIn(required, ui)
        self.assertNotIn("Deleted Message:", ui)
        engine = (CORE / "TelegramEngine/Messages/EliteMessageArchiveEngine.swift").read_text(encoding="utf-8")
        self.assertIn("encodeGenericObjectArray(message.media", engine)
        self.assertIn("eliteMessageContentWasEdited", engine)
        replay = (CORE / "State/Sync/StateReplay+Messages.swift").read_text(encoding="utf-8")
        self.assertIn("eliteMessageContentWasEdited(previous, message)", replay)

    def test_history_uses_peer_chat_wallpaper_and_positions_the_native_bubble_on_scroll(self):
        ui = (ROOT / "submodules/EliteTools/Sources/EliteHistoryController.swift").read_text(encoding="utf-8")
        self.assertIn("chatPresentationForPeer(context: self.context, peerId: self.peerId)", ui)
        self.assertIn("backgroundNode: self.wallpaperNode", ui)
        self.assertIn("self.container.addSubnode(shadow)", ui)
        self.assertIn("messageNode.updateAbsoluteRect(nativeRect, within: containerSize)", ui)

    def test_past_version_is_applied_only_via_the_local_engine(self):
        ui = (ROOT / "submodules/EliteTools/Sources/EliteHistoryController.swift").read_text(encoding="utf-8")
        selection = ui.split("private func select(_ item: EliteMessageHistoryItem)", 1)[1].split("private func open(", 1)[0]
        self.assertIn("guard self.revisions, item.canApplyLocally", selection)
        self.assertIn("eliteApplyLocalRevision(item)", selection)
        self.assertIn("eliteAlert(self, context: self.context", selection)
        self.assertNotIn("requestEditMessage", selection)
        self.assertNotIn("enqueueMessages", selection)

    def test_sequence_keeps_scope_and_only_animations_need_confirmed_id(self):
        source = (CORE / "TelegramEngine/Messages/EliteTextSequenceEngine.swift").read_text(encoding="utf-8")
        for required in ["account: self.account, peerId: self.peerId", "threadId: self.threadId", "replyToMessageId: self.replyToMessageId", "synchronouslyLookupCorrelationId(correlationId: correlationId)", "transaction.getMessage(id)", "self.sentId = id", "messageId: id, text: text, media: .keep", "sendPaidMessageStars == nil", "view.message?.flags.contains(.Failed)"]:
            self.assertIn(required, source)
        edit = source.split("private func edit(index:", 1)[1]
        self.assertNotIn("enqueueMessages", edit)
        self.assertNotIn("automaticFloodWait: false", source)
        cancel = source.split("func cancel()", 1)[1].split("func start()", 1)[0]
        for required in ["cancelled.swap(true)", "request.dispose()", "Namespaces.Message.Local", "pendingIds.swap([:])", "completedNormally"]:
            self.assertIn(required, cancel)
        send = source.split("private func send()", 1)[1].split("private func checkDelivery()", 1)[0]
        self.assertIn("self.configuration.animation == nil && self.queuedCount < self.configuration.count", send)
        self.assertIn("self.later(Double(self.configuration.intervalMilliseconds)", send)
        self.assertIn("self.text : self.frames[0]", send)
        delivery = source.split("private func checkDelivery()", 1)[1].split("private func scheduleEdit()", 1)[0]
        self.assertNotIn("self?.send()", delivery)
        self.assertNotIn("waitForDelivery", source)

    def test_ui_is_explicit_stoppable_and_keyboard_free(self):
        ui = (ROOT / "submodules/ChatSendMessageActionUI/Sources/EliteTextSequenceController.swift").read_text(encoding="utf-8")
        for required in ["UISlider()", "viewDidDisappear", "self.started = true", "self.dismiss()", "EliteTextSequenceSession.start", "self.delaySlider.maximumValue = 5000"]:
            self.assertIn(required, ui)
        self.assertNotIn("runEliteTextSequence", ui)
        self.assertNotIn("Waiting for Telegram", ui)
        self.assertNotIn("request.dispose()", ui)
        self.assertNotIn("UITextField", ui)
        menu = (ROOT / "submodules/ChatSendMessageActionUI/Sources/ChatSendMessageContextScreen.swift").read_text(encoding="utf-8")
        self.assertIn("sendMessage.allowsTextSequences", menu)
        self.assertIn("guard sendMessage.canSendWhenOnline else", menu)
        self.assertLess(menu.index('AnyHashable("whenReply")'), menu.index('AnyHashable("whenOnline")'))

    def test_native_preflight_really_schedules_new_tests_and_parser_inputs(self):
        spec = importlib.util.spec_from_file_location("elite_swift_chat_actions", ROOT / "ci/test_elite_swift.py")
        preflight = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(preflight)
        with patch.object(preflight.platform, "system", return_value="Darwin"), patch.object(preflight.subprocess, "run") as run, contextlib.redirect_stdout(io.StringIO()):
            preflight.main()
        commands = [call.args[0] for call in run.call_args_list]
        compiles = [c for c in commands if c[:2] == ["xcrun", "swiftc"]]
        sequence = next(c for c in compiles if str(ROOT / "ci/tests/EliteTextSequenceTests.swift") in c)
        self.assertIn(str(CORE / "Settings/EliteTextSequence.swift"), sequence)
        self.assertIn([sequence[-1]], commands)
        parser = next(c for c in compiles if "-parse" in c)
        for name in ["EliteHistoryController.swift", "EliteTextSequenceController.swift", "EliteTextSequenceSession.swift", "EliteTextSequenceEngine.swift", "PendingMessageManager.swift", "ChatSendMessageActionSheetController.swift"]:
            self.assertTrue(any(Path(arg).name == name for arg in parser), name)
        for command in compiles:
            for arg in command:
                if arg.endswith(".swift"):
                    self.assertTrue(Path(arg).is_file(), arg)

    def test_short_text_acknowledgement_registers_cloud_id(self):
        manager = (CORE / "State/PendingMessageManager.swift").read_text(encoding="utf-8")
        short = manager.split("if case let .updateShortSentMessage(sent) = result", 1)[1].split("return applyUpdateMessage", 1)[0]
        for required in ["message.id.namespace == Namespaces.Message.Local", "OutgoingMessageInfoAttribute", "value.mapping[correlationId]", "namespace: Namespaces.Message.Cloud, id: sent.id"]:
            self.assertIn(required, short)

    def test_session_survives_editor_and_scopes_stop_to_account_chat_topic(self):
        session = (ROOT / "submodules/ChatSendMessageActionUI/Sources/EliteTextSequenceSession.swift").read_text(encoding="utf-8")
        for required in ["accountId: AccountRecordId", "peerId: EnginePeer.Id", "threadId: Int64?", "self.sessions[session.key] = session", "Self.sessions[self.key] === self", "applicationInForeground", "session.request.set", "case .undo = action"]:
            self.assertIn(required, session)
        for file in ["submodules/ChatSendMessageActionUI/Sources/ChatSendMessageContextScreen.swift", "submodules/TelegramUI/Sources/ChatController.swift"]:
            source = (ROOT / file).read_text(encoding="utf-8")
            self.assertIn("eliteTextSequenceIsRunning", source)
            self.assertIn("eliteStopTextSequence", source)

    def test_sequence_navigation_waits_for_global_menu_dismissal(self):
        menu = (ROOT / "submodules/ChatSendMessageActionUI/Sources/ChatSendMessageContextScreen.swift").read_text(encoding="utf-8")
        helper = menu.split("private func openScreenFromMenu(", 1)[1].split("private func requestUpdateOverlay", 1)[0]
        self.assertIn("guard case .animatedIn = self.presentationAnimationState", helper)
        self.assertIn("let openScreen = component.openPremiumPaywall", helper)
        self.assertIn("menu.dismiss(completion: {\n                openScreen(screen)", helper)
        self.assertNotIn(".after(", helper)
        actions = menu.split("for animation in [false, true]", 1)[1].split("if canSchedule {", 1)[0]
        self.assertIn("self.openScreenFromMenu(controller)", actions)
        self.assertNotIn(".present(", actions)
        host = (ROOT / "submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift").read_text(encoding="utf-8")
        # Both edit/send hosts must still navigate from the chat, not the menu.
        for callback in host.split("openPremiumPaywall:")[1:]:
            self.assertIn("selfController.push(c)", callback.split("reactionItems:", 1)[0])

    def test_online_unavailable_alert_stays_above_the_menu(self):
        menu = (ROOT / "submodules/ChatSendMessageActionUI/Sources/ChatSendMessageContextScreen.swift").read_text(encoding="utf-8")
        unavailable = menu.split("guard sendMessage.canSendWhenOnline else {", 1)[1].split("self.animateOutToEmpty", 1)[0]
        self.assertIn("standardTextAlertController", unavailable)
        self.assertIn("in: .current)", unavailable)
        self.assertNotIn(".window(.root)", unavailable)


if __name__ == "__main__":
    unittest.main()
