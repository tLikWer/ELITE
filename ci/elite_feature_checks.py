"""Source audit for receipt paths; runtime behavior is tested separately on macOS.

Treat new TL read methods/call sites as a required review, not implicit coverage.
This does not prove server behavior or replace the two-device acceptance checks.
"""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
CORE = Path("submodules/TelegramCore/Sources")
POLICY = CORE / "Network/EliteReadReceiptSettings.swift"
ACCOUNT_INTEGRATION = [
    CORE / "TelegramEngine/Messages/MarkMessageContentAsConsumedInteractively.swift",
    CORE / "TelegramEngine/Messages/TelegramEngineMessages.swift",
    CORE / "State/ManagedAccountPresence.swift",
    CORE / "State/ManagedLocalInputActivities.swift",
    Path("submodules/TelegramUI/Sources/ChatController.swift"),
    Path("submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift"),
    Path("submodules/TelegramCallsUI/Sources/PresentationCallManager.swift"),
]
REVIEWED_CALLS = {
    "State/AccountViewTracker.swift": 2,
    "State/ManagedConsumePersonalMessagesActions.swift": 4,
    "State/ManagedSynchronizeConsumeMessageContentsOperations.swift": 2,
    "State/ManagedSynchronizeMarkAllUnseenPersonalMessagesOperations.swift": 4,
    "State/SynchronizePeerReadState.swift": 3,
    "TelegramEngine/Messages/ApplyMaxReadIndexInteractively.swift": 6,
    "TelegramEngine/Messages/MarkAllChatsAsRead.swift": 2,
    "TelegramEngine/Messages/ReplyThreadHistory.swift": 2,
    "TelegramEngine/Messages/EliteReadMessage.swift": 5,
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
        require(source.count("protectedMethods: EliteReadReceiptSettings.protectedMethods") == 2,
                f"Activity suppression missing in transport: {file}")
        require("EliteReadReceiptSettings.shouldSuppress" not in source and
                source.count("eliteSettings.shouldSuppress(method: data.0.name") >= 4,
                f"Transport must use its own account policy: {file}")
    network = read(CORE / "Network/Network.swift")
    require("EliteReadReceiptSettings(accountId: accountId.int64)" in network and
            "MultiplexedRequestManager(eliteSettings: self.eliteSettings," in network,
            "Network and workers must share the stable account record identity")
    require("eliteExplicitHistoryRead: Bool = false" in network and
            network.count("explicitHistoryRead: eliteExplicitHistoryRead") == 2,
            "Manual history permission must be opt-in and checked at both transport guards")
    explicit_policy = policy.split("static let explicitHistoryMethods", 1)[1].split("func shouldSuppress", 1)[0]
    require(set(re.findall(r'"((?:messages|channels)\.read\w+)"', explicit_policy)) == {
        "messages.readHistory", "channels.readHistory", "messages.readDiscussion",
        "messages.readSavedHistory", "messages.readEncryptedHistory"
    }, "Manual read permission must not release content/listen receipts or unrelated activity")
    manual = read(CORE / "TelegramEngine/Messages/EliteReadMessage.swift")
    require(manual.count("eliteExplicitHistoryRead: explicit") == 5 and
            "getPeerReadStates" not in manual and "maxIncomingReadId" not in manual and
            manual.count("maxId: id.id") == 3 and "readMaxId: id.id" in manual and "maxDate: message.timestamp" in manual and
            "peerKeepsReadState(peer)" in manual and "message.flags.contains(.Incoming)" in manual,
            "Explicit reads must resolve the incoming message and send only its boundary")
    sync = read(CORE / "State/SynchronizePeerReadState.swift")
    require("if !keepsReadState || network.eliteSettings.isEnabled" in sync, "Suppressed read pushes must retire using their own account without server validation loops")
    secret = read(CORE / "State/ManagedSecretChatOutgoingOperations.swift")
    require("if case .readMessagesContent = operation, readReceiptSettings?.isEnabled ?? true" in secret, "Secret receipt must be suppressed for its account before sequence allocation")
    require("operation.mutable || suppressedReceipt" in secret, "Old queued secret receipts must be rewritten durably")
    require('eliteReadReceiptGatedSignal(method: "messages.readEncryptedHistory"' in secret, "Pending encrypted receipts must also support cancellation")
    require(secret.count("network.eliteSettings.isEnabled") == 3,
            "All queued secret receipt paths must consult their own network account")
    consumption = read(ACCOUNT_INTEGRATION[0])
    require(consumption.count("readReceiptSettings: eliteSettings") == 3,
            "All secret content receipt producers must pass the account policy")
    require("eliteSettings: self.account.network.eliteSettings" in read(ACCOUNT_INTEGRATION[1]),
            "Content receipts must originate from the owning account")
    presence = read(ACCOUNT_INTEGRATION[2])
    require("network.eliteSettings.activityModeSignal" in presence and
            "isOnline && self.network.eliteSettings.activityMode != .hidden" in presence,
            "Presence must react to hidden mode and check it again before refreshing online")
    activity = read(ACCOUNT_INTEGRATION[3])
    require("mode == .hidden ? [:] : activities" in activity and
            "actionFromActivity(activity, mode: network.eliteSettings.activityMode)" in activity,
            "Chat activity must respect the owning account mode")
    chat = read(ACCOUNT_INTEGRATION[4])
    require("self.eliteChatVisible.set(false)" in chat and
            "self.eliteActivityDisposable?.dispose()" in chat and
            "self.computedCanReadHistoryPromise.get()," in chat,
            "Persistent activity must stop outside the visible foreground chat")
    ui = read(ACCOUNT_INTEGRATION[5])
    require("let eliteSettings = context.account.network.eliteSettings" in ui and
            "EliteReadReceiptSettings.isEnabled" not in ui,
            "Settings UI must edit only its account")
    calls_source = read(ACCOUNT_INTEGRATION[6])
    require("context.account.network.eliteSettings.confirmCalls && !eliteConfirmed" in calls_source,
            "Call confirmation must use the caller's account preference")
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
