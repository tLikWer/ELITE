"""Source audit for receipt paths; runtime behavior is tested separately on macOS.

Treat new TL read methods/call sites as a required review, not implicit coverage.
This does not prove server behavior or replace the two-device acceptance checks.
"""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
CORE = Path("submodules/TelegramCore/Sources")
POLICY = CORE / "Network/EliteReadReceiptSettings.swift"
REVIEWED_CALLS = {
    "State/AccountViewTracker.swift": 2,
    "State/ManagedConsumePersonalMessagesActions.swift": 4,
    "State/ManagedSynchronizeConsumeMessageContentsOperations.swift": 2,
    "State/ManagedSynchronizeMarkAllUnseenPersonalMessagesOperations.swift": 4,
    "State/SynchronizePeerReadState.swift": 3,
    "TelegramEngine/Messages/ApplyMaxReadIndexInteractively.swift": 6,
    "TelegramEngine/Messages/MarkAllChatsAsRead.swift": 2,
    "TelegramEngine/Messages/ReplyThreadHistory.swift": 2,
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate(root=ROOT):
    def read(path):
        return (root / path).read_text(encoding="utf-8")

    policy = read(POLICY)
    methods = set(re.findall(r'"((?:messages|channels)\.read\w+)"', policy))
    schema = read("submodules/TelegramApi/swift_scheme.tl")
    expected = set(re.findall(r"^((?:messages|channels)\.read\w+)#", schema, re.M))
    expected.remove("messages.readFeaturedStickers")  # Catalogue badge, not a message receipt.
    require(methods == expected, f"Receipt policy differs from TL schema: missing={expected - methods}, extra={methods - expected}")

    calls = {}
    pattern = re.compile(r"Api\.functions\.((?:messages|channels)\.read\w+)\(")
    for path in (root / CORE).rglob("*.swift"):
        source = path.read_text(encoding="utf-8")
        count = 0
        for match in pattern.finditer(source):
            if match[1] == "messages.readFeaturedStickers":
                continue
            require(match[1] in methods, f"Unprotected method: {path}:{match[1]}")
            prefix = source[max(0, match.start() - 100):match.start()]
            require(re.search(r"\bnetwork\.request\(\s*$", prefix), f"Receipt bypasses guarded Network.request: {path}")
            count += 1
        if count:
            calls[path.relative_to(root / CORE).as_posix()] = count
    require(calls == REVIEWED_CALLS, "Receipt call sites changed; review error cleanup, retries, and the source inventory")

    for file in ["Network/Network.swift", "Network/MultiplexedRequestManager.swift"]:
        source = read(CORE / file)
        require(source.count("return eliteReadReceiptGatedSignal(method: data.0.name,") == 2, f"Missing transport gate: {file}")
    sync = read(CORE / "State/SynchronizePeerReadState.swift")
    require("if !keepsReadState || EliteReadReceiptSettings.isEnabled" in sync, "Suppressed read pushes must retire without server validation loops")
    secret = read(CORE / "State/ManagedSecretChatOutgoingOperations.swift")
    require("if case .readMessagesContent = operation, EliteReadReceiptSettings.isEnabled" in secret, "Secret receipt must be suppressed before sequence allocation")
    require("operation.mutable || suppressedReceipt" in secret, "Old queued secret receipts must be rewritten durably")
    require('eliteReadReceiptGatedSignal(method: "messages.readEncryptedHistory"' in secret, "Pending encrypted receipts must also support cancellation")
    # The integration-only compiler failure from build 8 must be caught even on
    # Windows. Native preflight additionally compiles the conversion against the
    # actual production layer enums, not look-alike test definitions.
    secret_regions = (
        secret.split("private func takenImmutableOperation(", 1)[1].split("enum ManagedSecretChatOutgoingOperationsMode", 1)[0]
        + secret.split("private func sendServiceActionMessage(", 1)[1].split("private enum SendBoxedDecryptedMessageError", 1)[0]
    )
    require(".noop(layer: layer," not in secret_regions, "SecretChatLayer cannot be passed directly to a sequence-based noop")
    require(secret_regions.count("guard let sequenceLayer = eliteSecretChatNoopLayer(layer) else") == 3,
            "All three persisted/serializing/pending secret receipt paths need a checked layer conversion")
    require(secret_regions.count(".noop(layer: sequenceLayer,") == 5,
            "All five secret receipt noop constructors must use the converted sequence layer")
    require("if removeLegacyReceipt" in secret_regions,
            "Queued layer-8 receipts must be removed without allocating or replaying a noop")
    accounts = read("submodules/AccountUtils/Sources/AccountUtils.swift")
    require("maximumNumberOfAccounts = Int.max" in accounts and "maximumPremiumNumberOfAccounts = Int.max" in accounts, "Account cap restored")
    for file in [
        "submodules/SettingsUI/Sources/LogoutOptionsController.swift",
        "submodules/SettingsUI/Sources/DeleteAccountOptionsController.swift",
        "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreenSettingsActions.swift",
    ]:
        source = read(file)
        require("maximumAvailableAccounts" not in source and "subject: .accounts" not in source, f"Account paywall restored: {file}")
    return {"receipt_methods": len(methods), "reviewed_receipt_calls": sum(calls.values()), "reviewed_files": len(calls)}


if __name__ == "__main__":
    print(validate())
