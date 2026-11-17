import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("elite_tools_checks", ROOT / "ci/elite_tools_checks.py")
checks = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checks)


class OverlayPath:
    """Read production files except a single deliberately broken source."""
    def __init__(self, replacement, text, path=Path()):
        self.replacement, self.text, self.path = replacement, text, path

    def __truediv__(self, path):
        return OverlayPath(self.replacement, self.text, self.path / path)

    def read_text(self, **kwargs):
        return self.text if self.path.as_posix() == self.replacement else (ROOT / self.path).read_text(**kwargs)


class ToolsBoundaryTests(unittest.TestCase):
    def test_production_wiring(self):
        checks.validate(ROOT)

    def test_rejects_removed_protection(self):
        for engine in ["EliteMessageArchiveEngine.swift", "EliteMessageExportEngine.swift"]:
            path = f"submodules/TelegramCore/Sources/TelegramEngine/Messages/{engine}"
            source = (ROOT / path).read_text(encoding="utf-8")
            for guard in ["Namespaces.Peer.SecretChat", "AutoclearTimeoutMessageAttribute", "isCopyProtectedLocally()", "myCopyProtectionEnabled"]:
                with self.subTest(engine=engine, guard=guard), self.assertRaises(ValueError):
                    checks.validate(OverlayPath(path, source.replace(guard, "REMOVED")))

    def test_rejects_capture_after_delete(self):
        path = "submodules/TelegramCore/Sources/State/Sync/StateReplay+Messages.swift"
        source = (ROOT / path).read_text(encoding="utf-8")
        # A deletion before the first snapshot destroys the only locally available text.
        original = source
        source = source.replace("func applyDeleteMessages(_ ids: [MessageId]) {", "func applyDeleteMessages(_ ids: [MessageId]) {\n        _internal_deleteMessages()")
        self.assertNotEqual(original, source)
        with self.assertRaises(ValueError):
            checks.validate(OverlayPath(path, source))

    def test_rejects_confirmation_deletion_bypassing_retention(self):
        path = "submodules/TelegramCore/Sources/State/StoredMessageConfirmation.swift"
        source = (ROOT / path).read_text(encoding="utf-8")
        with self.assertRaises(ValueError):
            checks.validate(OverlayPath(path, source.replace("eliteDeleteMessagesFromServer(", "unprotectedDelete(")))

    def test_rejects_reopening_holes_over_retained_messages(self):
        for filename in ["Holes.swift", "HistoryFillReconciliation.swift"]:
            path = "submodules/TelegramCore/Sources/State/" + filename
            source = (ROOT / path).read_text(encoding="utf-8")
            with self.subTest(filename=filename), self.assertRaises(ValueError):
                checks.validate(OverlayPath(path, source.replace("$0 is EliteDeletedMessageAttribute", "false")))

    def test_rejects_music_stop_regression(self):
        path = "submodules/TelegramUI/Sources/SharedMediaPlayer.swift"
        source = (ROOT / path).read_text(encoding="utf-8").replace("strongSelf.type == .voice", "strongSelf.type == .music")
        with self.assertRaises(ValueError):
            checks.validate(OverlayPath(path, source))

    def test_rejects_push_deletion_bypassing_retention(self):
        path = "Telegram/NotificationService/Sources/NotificationService.swift"
        source = (ROOT / path).read_text(encoding="utf-8")
        shared = "eliteDeleteMessagesFromServer(ids, transaction: transaction, mediaBox: mediaBox)"
        raw = "_internal_deleteMessages(transaction: transaction, mediaBox: mediaBox, ids: ids, deleteMedia: true)"
        self.assertIn(shared, source)
        for broken in [source.replace(shared, raw), source.replace(shared, shared + "\n" + raw)]:
            with self.subTest(broken=broken == source.replace(shared, raw)), self.assertRaises(ValueError):
                checks.validate(OverlayPath(path, broken))

    def test_rejects_private_push_deletion_handler(self):
        path = "submodules/TelegramCore/Sources/TelegramEngine/Messages/EliteMessageArchiveEngine.swift"
        source = (ROOT / path).read_text(encoding="utf-8")
        with self.assertRaises(ValueError):
            checks.validate(OverlayPath(path, source.replace("public func eliteDeleteMessagesFromServer(", "func eliteDeleteMessagesFromServer(")))

    def test_rejects_leaving_deleted_push_notifications(self):
        path = "Telegram/NotificationService/Sources/NotificationService.swift"
        source = (ROOT / path).read_text(encoding="utf-8")
        with self.assertRaises(ValueError):
            checks.validate(OverlayPath(path, source.replace("removeDeliveredNotifications(withIdentifiers: removeIdentifiers)", "REMOVED()")))

    def test_rejects_expiry_paths_without_preservation(self):
        cases = [
            ("submodules/TelegramCore/Sources/State/ManagedAutoremoveMessageOperations.swift", "elitePreserveExpiringMessage(", "REMOVED("),
            ("submodules/TelegramCore/Sources/TelegramEngine/Messages/MarkMessageContentAsConsumedInteractively.swift", "consumeOnSave: true", "consumeOnSave: false"),
            ("submodules/TelegramCore/Sources/SyncCore/SyncCore_StandaloneAccountTransaction.swift", "eliteMergePreservedMessageAttributes(", "REMOVED("),
            ("submodules/TelegramCore/Sources/Account/Account.swift", "managedEliteExpiringMessages(account: self).start()", "REMOVED()"),
            ("ci/release.sh", "python3 ci/test_elite_storage.py", ""),
        ]
        for path, before, after in cases:
            source = (ROOT / path).read_text(encoding="utf-8")
            self.assertIn(before, source)
            with self.subTest(path=path), self.assertRaises(ValueError):
                checks.validate(OverlayPath(path, source.replace(before, after)))

    def test_rejects_consume_before_copying_media(self):
        path = "submodules/TelegramCore/Sources/TelegramEngine/Messages/EliteExpiringMessages.swift"
        source = (ROOT / path).read_text(encoding="utf-8")
        source = source.replace("return eliteFetchPreservedMedia(account:", "markMessageContentAsConsumedInteractively()\n        return eliteFetchPreservedMedia(account:")
        with self.assertRaises(ValueError):
            checks.validate(OverlayPath(path, source))

    def test_rejects_missing_native_input(self):
        path = "ci/test_elite_swift.py"
        source = (ROOT / path).read_text(encoding="utf-8").replace("EliteContentTools.swift", "REMOVED.swift")
        with self.assertRaises(ValueError):
            checks.validate(OverlayPath(path, source))

    def test_rejects_archive_enum_coding_crash(self):
        path = "submodules/TelegramCore/Sources/Settings/EliteMessageArchive.swift"
        source = (ROOT / path).read_text(encoding="utf-8")
        for before, after in [
            ("self.kind.rawValue, forKey: .kind", "self.kind, forKey: .kind"),
            ("decode(String.self, forKey: .kind)", "decode(Kind.self, forKey: .kind)"),
            ("enum Kind: String", "enum Kind: String, Codable"),
        ]:
            with self.subTest(before=before), self.assertRaises(ValueError):
                checks.validate(OverlayPath(path, source.replace(before, after)))

    def test_rejects_missing_postbox_comparator_dependency(self):
        path = "ci/test_elite_swift.py"
        source = (ROOT / path).read_text(encoding="utf-8")
        with self.assertRaises(ValueError):
            checks.validate(OverlayPath(path, source.replace("ValueBoxKey.swift", "REMOVED.swift")))

    def test_rejects_json_only_archive_preflight(self):
        path = "ci/test_elite_swift.py"
        source = (ROOT / path).read_text(encoding="utf-8")
        with self.assertRaises(ValueError):
            checks.validate(OverlayPath(path, source.replace("EliteArchivePostboxTests.swift", "REMOVED.swift")))


if __name__ == "__main__":
    unittest.main()
