"""Persisted key compatibility and upstream integration regressions (source checks)."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
CORE = ROOT / "submodules/TelegramCore/Sources"


class UpgradeCompatibilityTests(unittest.TestCase):
    def test_automation_profile_lookup_discards_task_and_rechecks_cancellation(self):
        source = (ROOT / "submodules/TelegramUI/Sources/EliteAutomationApplicationBridge.swift").read_text(encoding="utf-8")
        lookup = source.split('case "ui.openChat", "ui.openProfile":', 1)[1].split("return EACancellation", 1)[0]
        before, after = lookup.split("await context.sharedContext.makePeerInfoController(", 1)
        # Signal.start(next:) expects Void. A bare Task closure here is ambiguous in Swift 6.4.
        self.assertRegex(before, r"_\s*=\s*Task(?:<Void,\s*Never>)?\s*\{\s*@MainActor")
        self.assertIn("guard !cancelled.with", before)
        presentation = after.split("context.sharedContext.presentGlobalController(", 1)
        self.assertEqual(len(presentation), 2)
        self.assertIn("guard !cancelled.with", presentation[0])
        self.assertIn("primaryAccount == context.account.id.int64", presentation[0])

    def test_elite_list_callbacks_match_telegram_protocol(self):
        protocol = (ROOT / "submodules/Display/Source/ListViewItem.swift").read_text(encoding="utf-8")
        items = ROOT / "submodules/EliteTools/Sources"
        for method in ("nodeConfiguredForParams", "updateNode"):
            # Compare the callback type, including the return type of the outer closure.
            declaration = re.search(rf"func {method}\(async: .*?completion: (.+)\)\s*$", protocol, re.M)
            self.assertIsNotNone(declaration, method)
            expected = "".join(declaration[1].split())
            checked = 0
            for path in items.rglob("*.swift"):
                source = path.read_text(encoding="utf-8")
                for callback in re.findall(rf"func {method}\(async: [^{{]*?completion: ([^{{]+?)\)\s*\{{", source):
                    with self.subTest(file=path.name, method=method):
                        self.assertEqual("".join(callback.split()), expected)
                    checked += 1
            self.assertGreater(checked, 0)

    def test_profile_copy_has_themed_overlay_dependency(self):
        common = ROOT / "submodules/TelegramUI/Components/PeerInfo/PeerInfoCommon"
        source = (common / "Sources/EliteProfileAppearanceMenu.swift").read_text(encoding="utf-8")
        if "OverlayStatusController(theme:" in source:
            self.assertIn("import PresentationDataUtils", source)
            self.assertIn('"//submodules/PresentationDataUtils"', (common / "BUILD").read_text(encoding="utf-8"))

    def test_new_settings_screen_routes_to_elite_tools_and_account_login(self):
        settings = ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/Settings"
        rows = (settings / "SettingsRowViews.swift").read_text(encoding="utf-8")
        actions = (settings / "SettingsActions.swift").read_text(encoding="utf-8")
        self.assertIn("destination: .eliteTools", rows)
        self.assertIn("eliteToolsController(context: self.context)", actions)
        add_account = actions.split("func addAccount()", 1)[1].split("\n    }", 1)[0]
        self.assertIn("sharedContext.beginNewAuth(", add_account)
        self.assertNotIn("maximumAvailableAccounts", add_account)
        tab = (settings / "SettingsTabItem.swift").read_text(encoding="utf-8")
        self.assertIn("settingsTabAvatarImage(", tab)

    def test_profile_screens_share_each_lifecycle_override_with_upstream(self):
        root = ROOT / "submodules/TelegramUI/Components/PeerInfo"
        for module, controller in (("ProfileScreen", "ProfileScreen"), ("PeerInfoScreen", "PeerInfoScreenImpl")):
            source = (root / module / "Sources" / f"{module}.swift").read_text(encoding="utf-8")
            screen = source.split(f"class {controller}:", 1)[1].split("\n}", 1)[0]
            for method, visible in (("viewDidAppear", "true"), ("viewDidDisappear", "false")):
                with self.subTest(controller=controller, method=method):
                    bodies = re.findall(rf"^    [^\n]*\bfunc {method}\(.*?\n    \}}", screen, re.M | re.S)
                    self.assertEqual(len(bodies), 1)
                    self.assertEqual(bodies[0].count(f"super.{method}("), 1)
                    self.assertEqual(bodies[0].count(f"profileVisibilityChanged(peerId: self.peerId, visible: {visible})"), 1)
                    if controller == "PeerInfoScreenImpl" and method == "viewDidDisappear":
                        self.assertIn("self.controllerNode.resetHeaderExpansion()", bodies[0])

    def test_installed_archive_and_queue_keys_are_unchanged_and_unique(self):
        source = (CORE / "SyncCore/SyncCore_Namespaces.swift").read_text(encoding="utf-8")
        enum = source.split("private enum PreferencesKeyValues: Int32 {", 1)[1].split("\n}", 1)[0]
        keys = {name: int(value) for name, value in re.findall(r"case (\w+) = (\d+)", enum)}
        self.assertEqual({name: keys[name] for name in ["eliteMessageArchive", "eliteReplyQueue", "eliteExpiringMessageQueue"]},
                         {"eliteMessageArchive": 52, "eliteReplyQueue": 53, "eliteExpiringMessageQueue": 54})
        self.assertEqual(len(keys), len(set(keys.values())), "A new Telegram preference must not reuse an installed Elite key")
        self.assertEqual([keys[name] for name in ("stateSyncDebugSettings", "pendingForumThreadInfos", "pendingThreadReads")],
                         [10052, 10053, 10054])

    def test_installed_local_favorite_collections_are_unchanged_and_unique(self):
        source = (CORE / "SyncCore/SyncCore_Namespaces.swift").read_text(encoding="utf-8")
        block = source.split("public struct OrderedItemList {", 1)[1].split("\n    }", 1)[0]
        keys = {name: int(value) for name, value in re.findall(r"static let (\w+): Int32 = (\d+)", block)}
        for name, value in {"EliteSavedStickers": 32, "EliteRemovedStickers": 33, "EliteSavedGifs": 34, "EliteRemovedGifs": 35}.items():
            self.assertEqual(keys[name], value)
        self.assertEqual(len(keys), len(set(keys.values())))

    def test_new_sticker_undo_path_preserves_unbounded_local_favorites(self):
        source = (CORE / "TelegramEngine/Stickers/SavedStickers.swift").read_text(encoding="utf-8")
        self.assertIn("return _internal_saveStickerWithResult(", source)
        self.assertIn("file: file, limit: Int.max)", source)
        self.assertIn("SavedStickerUpdateResult(result: .generic, locallyApplied: locallyApplied)", source)
        self.assertNotIn("result = .limitExceeded", source)

    def test_read_tracking_keeps_account_policy_after_upstream_sender_gate_removal(self):
        source = (ROOT / "submodules/TelegramUI/Sources/ChatHistoryListNode.swift").read_text(encoding="utf-8")
        self.assertIn("readReceiptsSuppressedSignal", source)
        self.assertIn("EliteVisibleReadTracker", source)
        self.assertNotIn("holdsReadsForSender", source)

    def test_replay_split_keeps_reply_processing_and_history_refresh_capture(self):
        source = (CORE / "State/Sync/StateReplay+Messages.swift").read_text(encoding="utf-8")
        self.assertLess(source.index("eliteProcessReply("), source.index("transaction.addMessages(messages, location: location)"))
        self.assertLess(source.index("eliteCaptureMessage("), source.index("transaction.addMessages(messages, location: location)"))
        for filename, messages in [("Sync/SyncResolve.swift", "storeMessages"), ("Holes.swift", "answerToStore"), ("StoredMessageConfirmation.swift", "refreshed")]:
            source = (CORE / "State" / filename).read_text(encoding="utf-8")
            self.assertLess(source.index(f"eliteCaptureMessageUpdates({messages},"), source.index(f"transaction.addMessages({messages},"))
