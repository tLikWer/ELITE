"""Regression checks for source integration; not iOS or network acceptance tests."""
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from elite_feature_checks import ACCOUNT_INTEGRATION, CORE, POLICY, ROOT, REVIEWED_CALLS, validate


class EliteFeatureAuditTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.result = validate()

    def fixture(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        paths = {CORE / name for name in REVIEWED_CALLS}
        paths.update(ACCOUNT_INTEGRATION)
        paths.update({
            POLICY, CORE / "Network/Network.swift", CORE / "Network/MultiplexedRequestManager.swift",
            CORE / "State/ManagedSecretChatOutgoingOperations.swift",
            Path("submodules/TelegramApi/swift_scheme.tl"), Path("submodules/AccountUtils/Sources/AccountUtils.swift"),
            Path("submodules/SettingsUI/Sources/LogoutOptionsController.swift"),
            Path("submodules/SettingsUI/Sources/DeleteAccountOptionsController.swift"),
            Path("submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreenSettingsActions.swift"),
        })
        for path in paths:
            (root / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / path, root / path)
        return root

    def mutate(self, root, path, old, new):
        file = root / path
        source = file.read_text(encoding="utf-8")
        self.assertIn(old, source)
        file.write_text(source.replace(old, new), encoding="utf-8")

    def test_current_schema_and_every_reviewed_call_are_covered(self):
        self.assertEqual(self.result, {"receipt_methods": 10, "reviewed_receipt_calls": 30, "reviewed_files": 9})

    def test_manual_read_cannot_become_transport_default(self):
        root = self.fixture()
        self.mutate(root, CORE / "Network/Network.swift", "eliteExplicitHistoryRead: Bool = false", "eliteExplicitHistoryRead: Bool = true")
        with self.assertRaisesRegex(ValueError, "opt-in"):
            validate(root)

    def test_manual_read_cannot_advance_to_all_messages(self):
        root = self.fixture()
        self.mutate(root, CORE / "TelegramEngine/Messages/EliteReadMessage.swift", "readMaxId: id.id", "readMaxId: Int32.max")
        with self.assertRaisesRegex(ValueError, "only its boundary"):
            validate(root)

    def test_manual_read_cannot_release_listen_receipts(self):
        root = self.fixture()
        self.mutate(root, POLICY, 'static let explicitHistoryMethods: Set<String> = [', 'static let explicitHistoryMethods: Set<String> = ["messages.readMessageContents",')
        with self.assertRaisesRegex(ValueError, "must not release"):
            validate(root)

    def test_missing_monoforum_method_fails_before_build(self):
        root = self.fixture()
        self.mutate(root, POLICY, '"messages.readSavedHistory",', '')
        with self.assertRaisesRegex(ValueError, "differs from TL schema"):
            validate(root)

    def test_new_tl_read_method_requires_review(self):
        root = self.fixture()
        with (root / "submodules/TelegramApi/swift_scheme.tl").open("a", encoding="utf-8") as file:
            file.write("\nmessages.readNewMessageKind#123456 peer:InputPeer = Bool;\n")
        with self.assertRaisesRegex(ValueError, "differs from TL schema"):
            validate(root)

    def test_alternate_request_transport_cannot_bypass_guard(self):
        root = self.fixture()
        self.mutate(root, CORE / "TelegramEngine/Messages/ApplyMaxReadIndexInteractively.swift", "network.request(Api.functions.messages.readDiscussion", "worker.request(Api.functions.messages.readDiscussion")
        with self.assertRaisesRegex(ValueError, "bypasses guarded"):
            validate(root)

    def test_missing_network_gate_is_detected(self):
        root = self.fixture()
        self.mutate(root, CORE / "Network/Network.swift", "return eliteReadReceiptGatedSignal(method: data.0.name,", "return unguardedSignal(method: data.0.name,")
        with self.assertRaisesRegex(ValueError, "Missing transport gate"):
            validate(root)

    def test_secret_pending_receipt_regression_is_detected(self):
        root = self.fixture()
        self.mutate(root, CORE / "State/ManagedSecretChatOutgoingOperations.swift", "operation.mutable || suppressedReceipt", "operation.mutable")
        with self.assertRaisesRegex(ValueError, "rewritten durably"):
            validate(root)

    def test_account_cap_regression_is_detected(self):
        root = self.fixture()
        self.mutate(root, Path("submodules/AccountUtils/Sources/AccountUtils.swift"), "maximumNumberOfAccounts = Int.max", "maximumNumberOfAccounts = 3")
        with self.assertRaisesRegex(ValueError, "Account cap restored"):
            validate(root)

    def test_build_8_secret_layer_type_mismatch_is_detected(self):
        root = self.fixture()
        self.mutate(root, CORE / "State/ManagedSecretChatOutgoingOperations.swift", ".noop(layer: sequenceLayer,", ".noop(layer: layer,")
        with self.assertRaisesRegex(ValueError, "cannot be passed directly"):
            validate(root)

    def test_missing_legacy_receipt_cleanup_is_detected(self):
        root = self.fixture()
        self.mutate(root, CORE / "State/ManagedSecretChatOutgoingOperations.swift", "if removeLegacyReceipt", "if false")
        with self.assertRaisesRegex(ValueError, "layer-8 receipts must be removed"):
            validate(root)

    def test_native_preflight_includes_the_real_layer_types_and_policy(self):
        import test_elite_swift
        from unittest.mock import patch
        calls = []
        with patch.object(test_elite_swift.platform, "system", return_value="Darwin"), \
             patch.object(test_elite_swift.subprocess, "run", side_effect=lambda args, **kwargs: calls.append(args)), \
             patch("builtins.print"):
            test_elite_swift.main()
        compile_command = next(args for args in calls if str(ROOT / "ci/tests/EliteReadReceiptTests.swift") in args)
        for path in ["SyncCore/SyncCore_SecretChatLayer.swift", "State/EliteSecretChatReceiptPolicy.swift", "Settings/EliteVisibleReadTracker.swift"]:
            self.assertIn(str(ROOT / CORE / path), compile_command)
            self.assertTrue((ROOT / CORE / path).is_file())

    def test_worker_account_binding_regression_is_detected(self):
        root = self.fixture()
        self.mutate(root, CORE / "Network/Network.swift", "MultiplexedRequestManager(eliteSettings: self.eliteSettings,", "MultiplexedRequestManager(eliteSettings: unrelatedSettings,")
        with self.assertRaisesRegex(ValueError, "stable account record"):
            validate(root)

    def test_secret_producer_missing_account_policy_is_detected(self):
        root = self.fixture()
        self.mutate(root, ACCOUNT_INTEGRATION[0], "readReceiptSettings: eliteSettings", "readReceiptSettings: nil")
        with self.assertRaisesRegex(ValueError, "producers must pass"):
            validate(root)

    def test_background_activity_regression_is_detected(self):
        root = self.fixture()
        self.mutate(root, ACCOUNT_INTEGRATION[4], "self.eliteChatVisible.set(false)", "self.eliteChatVisible.set(true)")
        with self.assertRaisesRegex(ValueError, "visible foreground chat"):
            validate(root)

    def test_hidden_activity_transport_bypass_is_detected(self):
        root = self.fixture()
        self.mutate(root, CORE / "Network/MultiplexedRequestManager.swift", "protectedMethods: EliteReadReceiptSettings.protectedMethods", "protectedMethods: EliteReadReceiptSettings.receiptMethods")
        with self.assertRaisesRegex(ValueError, "Activity suppression missing"):
            validate(root)
