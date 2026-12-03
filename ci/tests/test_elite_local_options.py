"""Portable integration guards. Native behavior tests run separately on macOS."""
from pathlib import Path
import importlib.util
import re
import unittest

REPO = Path(__file__).resolve().parents[2]
ROOT = REPO / "ci"
CORE = REPO / "submodules/TelegramCore/Sources"

_spec = importlib.util.spec_from_file_location("avatar_swift_scanner", REPO / "build-system/Make/PostboxImportCheck.py")
_scanner = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_scanner)


def avatar_resize_contract(source):
    """Check lexical ownership, not just whether a method name occurs in the file."""
    code = _scanner.strip_comments_and_strings(source)

    def body(text, declaration):
        start = text.index("{", text.index(declaration))
        depth = 1
        for index in range(start + 1, len(text)):
            depth += (text[index] == "{") - (text[index] == "}")
            if depth == 0:
                return start, index + 1, text[start + 1:index]
        raise AssertionError("Unclosed Swift declaration")

    _, _, avatar = body(code, "class AvatarNode:")
    start, end, content = body(avatar, "class ContentNode:")
    outer = avatar[:start] + "{}" + avatar[end:]
    _, _, resize = body(outer, "func updateSize(size: CGSize)")
    if "layoutEliteAvatar" in content:
        raise AssertionError("ContentNode cannot access AvatarNode's overlay layout")
    if "self.layoutEliteAvatar(size: size)" not in resize:
        raise AssertionError("AvatarNode must resize its own overlay")
    if "self.contentNode.updateSize(size: size)" not in resize:
        raise AssertionError("Original content must still resize")


class EliteLocalOptionsWiringTests(unittest.TestCase):
    def test_original_photo_cache_yields_to_overrides_and_rejects_stale_loads(self):
        source = (REPO / "submodules/AvatarNode/Sources/AvatarNode.swift").read_text(encoding="utf-8")
        content = source.split("class ContentNode:", 1)[1]
        direct = content.split("func setPeerV2(", 1)[1].split("public func setPeer(", 1)[0]
        # A Ghost override on an already cached peer must go through the icon
        # renderer, even when the peer and photo resource ids have not changed.
        guard = direct.index("guard overrideImage == nil")
        fallback = direct.index("useStandardRenderer()", guard)
        cache_hit = direct.index("if self.params == params")
        self.assertLess(fallback, cache_hit)
        self.assertIn("overrideImage: overrideImage", direct[:guard])
        late = direct.split("if let loadSignal = result.loadSignal", 1)[1]
        self.assertLess(late.index("self.params == params"), late.index("self.imageNode.contents ="))
        leave = content.split("private func leaveDirectMedia()", 1)[1].split("fileprivate func", 1)[0]
        for required in ("self.params = nil", "self.loadDisposable.set(nil)", "self.imageNode.clearContents()"):
            self.assertIn(required, leave)
        for ordinary in content.split("public func setPeer(", 2)[1:]:
            self.assertLess(ordinary.index("self.leaveDirectMedia()"), ordinary.index("let updatedState"))

    def test_avatar_replacement_shares_profile_clip_and_stays_below_badges(self):
        source = (REPO / "submodules/AvatarNode/Sources/AvatarNode.swift").read_text(encoding="utf-8")
        replacement = source.split("private func updateEliteAvatar(", 1)[1].split("private func layoutEliteAvatar", 1)[0]
        self.assertIn("self.contentNode.addSubnode(imageNode)", replacement)
        self.assertNotIn("self.addSubnode(imageNode)", replacement)
        self.assertNotIn("self.contentNode.isHidden = true", source)
        profile = (REPO / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoAvatarTransformContainerNode.swift").read_text(encoding="utf-8")
        self.assertIn("self.avatarNode.contentNode.layer.cornerRadius = avatarCornerRadius", profile)
        chat = (REPO / "submodules/ChatListUI/Sources/Node/ChatListItem.swift").read_text(encoding="utf-8")
        self.assertIn("self.avatarNode.addSubnode(self.onlineNode)", chat)
        prepare = source.split("fileprivate func prepareEliteImage(", 1)[1].split("public func setCustomLetters", 1)[0]
        for required in ("self.params = nil", "self.state = .empty", "self.loadDisposable.set(nil)", "self.imageNode.setSignal(.single(nil))", "self.contents = nil"):
            self.assertIn(required, prepare)

    def test_tools_use_native_lists_and_no_video_tool_entry(self):
        sources = REPO / "submodules/EliteTools/Sources"
        for path in sources.glob("*.swift"):
            source = path.read_text(encoding="utf-8")
            for removed in ("UITableView", "UIAlertController", "EliteMediaTool", "EliteMediaKind"):
                self.assertNotIn(removed, source, str(path))
        native = (sources / "EliteListController.swift").read_text(encoding="utf-8")
        for item in ("ItemListSwitchItem", "ItemListDisclosureItem", "ItemListCheckboxItem", "ActionSheetController"):
            self.assertIn(item, native)
        self.assertIn('"//submodules/ItemListUI"', (REPO / "submodules/EliteTools/BUILD").read_text(encoding="utf-8"))

    def test_avatar_resize_belongs_to_overlay_owner(self):
        source = (REPO / "submodules/AvatarNode/Sources/AvatarNode.swift").read_text(encoding="utf-8")
        avatar_resize_contract(source)

    def test_avatar_resize_rejects_build_15_regression_and_missing_layout(self):
        source = (REPO / "submodules/AvatarNode/Sources/AvatarNode.swift").read_text(encoding="utf-8")
        missing = source.replace("        self.layoutEliteAvatar(size: size)\n", "")
        broken = missing.replace("        public func updateSize(size: CGSize) {", "        public func updateSize(size: CGSize) {\n            self.layoutEliteAvatar(size: size)", 1)
        for mutation in (missing, broken):
            with self.subTest(mutation=mutation == broken), self.assertRaises(AssertionError):
                avatar_resize_contract(mutation)

    def test_reply_is_blocked_at_both_dispatch_layers(self):
        account = (CORE / "Account/Account.swift").read_text(encoding="utf-8")
        manager = (CORE / "State/PendingMessageManager.swift").read_text(encoding="utf-8")
        for source in (account, manager):
            self.assertIn("!$0.attributes.contains(where: { $0 is EliteAwaitReplyMessageAttribute })" if source == manager else "!message.attributes.contains(where: { $0 is EliteAwaitReplyMessageAttribute })", source)
        self.assertIn("postbox.preferencesView(keys: [PreferencesKeys.eliteReplyQueue])", account)
        enqueue = (CORE / "PendingMessages/EnqueueMessage.swift").read_text(encoding="utf-8")
        self.assertIn("attributes.filter { !($0 is OutgoingScheduleInfoMessageAttribute) }", enqueue)
        self.assertIn("createdAt: Int32(account.network.context.globalTime())", enqueue)

    def test_old_pending_messages_survive_restart(self):
        postbox = (REPO / "submodules/Postbox/Sources/Postbox.swift").read_text(encoding="utf-8")
        check = postbox.index("message.attributes.contains(where: { $0.keepsMessagePending })")
        self.assertLess(check, postbox.index("flags.remove(.Unsent)", check))
        queue = (CORE / "TelegramEngine/Messages/EliteReplyQueue.swift").read_text(encoding="utf-8")
        for guard in ("incoming.flags.contains(.Incoming)", "incoming.authorId == id.peerId", "!transaction.messageExists(id: id)", "TelegramMediaAction", "entry.peer == id.peerId.toInt64()"):
            self.assertIn(guard, queue)
        release = queue[queue.index("func eliteReleaseReplyMessage"):queue.index("func eliteProcessReply")]
        self.assertIn("globallyUniqueId: message.globallyUniqueId", release)
        self.assertNotIn("arc4random", release)

    def test_persistent_namespace_allocations_are_unique(self):
        source = (CORE / "SyncCore/SyncCore_Namespaces.swift").read_text(encoding="utf-8")
        section = source.split("public struct OrderedItemList {")[1].split("public struct CachedItemCollection")[0]
        values = re.findall(r"public static let (\w+): Int32 = (\d+)", section)
        self.assertEqual(len(values), len({value for _, value in values}))

    def test_favorites_survive_sync_and_explicit_removal(self):
        sync = (CORE / "State/ManagedRecentStickers.swift").read_text(encoding="utf-8")
        for name in ("EliteSavedStickers", "EliteRemovedStickers", "EliteSavedGifs", "EliteRemovedGifs"):
            self.assertIn(name, sync)
        self.assertIn("!removed.contains($0.id.makeData())", sync)
        self.assertIn("local + existing + items", sync)
        for path in ("State/SynchronizeSavedStickersOperation.swift", "State/SynchronizeSavedGifsOperation.swift"):
            source = (CORE / path).read_text(encoding="utf-8")
            self.assertNotIn("removeTailIfCountExceeds: limit", source)
            self.assertIn("removeTailIfCountExceeds: Int.max", source)

    def test_every_online_routing_site_has_reply_routing(self):
        paths = [
            "AttachmentUI/Sources/AttachmentPanel.swift", "AttachmentUI/Sources/AttachmentController.swift",
            "MediaPickerUI/Sources/MediaPickerScreen.swift", "TelegramUI/Sources/ContactSelectionController.swift",
            "TelegramUI/Sources/ChatControllerForwardMessages.swift", "TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift",
            "TelegramUI/Sources/ChatControllerNode.swift", "TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift",
            "TelegramUI/Components/PeerSelectionController/Sources/PeerSelectionControllerNode.swift",
        ]
        for path in paths:
            source = (REPO / "submodules" / path).read_text(encoding="utf-8")
            self.assertIn(".whenReply", source, path)

    def test_birthday_uses_server_age_window(self):
        source = (REPO / "submodules/TelegramUI/Components/Settings/BirthdayPickerScreen/Sources/BirthdayPickerComponent.swift").read_text(encoding="utf-8")
        self.assertIn("self.maxYear - 150", source)
        self.assertNotIn("minYear: Int32 = 1900", source)
        self.assertNotIn("minYear: Int32 = 1000", source)

    def test_native_tests_include_new_models(self):
        runner = (ROOT / "test_elite_swift.py").read_text(encoding="utf-8")
        for name in ("EliteAvatarStyle.swift", "EliteReplyQueueState.swift", "EliteLocalOptionsTests.swift"):
            self.assertIn(name, runner)
        postbox_tests = (ROOT / "tests/EliteArchivePostboxTests.swift").read_text(encoding="utf-8")
        self.assertIn("encoder.encode(queue", postbox_tests)
        build = (REPO / "submodules/EliteTools/BUILD").read_text(encoding="utf-8")
        self.assertIn('"//submodules/AvatarNode"', build)
        self.assertIn('"//submodules/TelegramUI/Components/Settings/WallpaperGalleryScreen"', build)


if __name__ == "__main__":
    unittest.main()
