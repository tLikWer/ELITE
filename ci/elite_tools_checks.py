"""Fast wiring/retention-boundary audit, not a substitute for Swift/device tests."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = Path("submodules/TelegramCore/Sources")


def validate(root=ROOT):
    def read(path):
        return (root / path).read_text(encoding="utf-8")

    def require(value, message):
        if not value:
            raise ValueError(message)

    for filename in ["EliteMessageArchiveEngine.swift", "EliteMessageExportEngine.swift"]:
        source = read(CORE / "TelegramEngine/Messages" / filename)
        for guard in ["Namespaces.Peer.SecretChat", "isCopyProtectedLocally()", "AutoremoveTimeoutMessageAttribute",
                      "AutoclearTimeoutMessageAttribute", "TelegramMediaExpiredContent",
                      "isCopyProtectionEnabled", "cached.flags.contains(.copyProtectionEnabled)",
                      "cached.flags.contains(.myCopyProtectionEnabled)"]:
            require(guard in source, f"Retention/export boundary missing in {filename}: {guard}")
        require("self.account.postbox.transaction" in source, f"Archive/export must use the owning account: {filename}")

    context = read(CORE / "State/Sync/StateReplay.swift")
    require("var eliteArchive = EliteMessageArchiveCaptureState()" in context and
            context.index("context.eliteArchive.save(transaction: transaction)") < context.index("return context.buildResult()"),
            "Replay must persist the archive in the same transaction")
    replay = read(CORE / "State/Sync/StateReplay+Messages.swift")
    for branch in ["func applyDeleteMessagesWithGlobalIds(", "func applyDeleteMessages(", "func applyUpdateMinAvailableMessage(", "func applyEditMessage("]:
        block = replay.split(branch, 1)[1].split("\n    func ", 1)[0]
        capture = block.find("eliteCaptureMessage(" if "applyEditMessage(" in branch else "eliteRetainDeletedMessage(")
        mutations = [block.find(token) for token in ["_internal_deleteMessages(", "transaction.deleteMessagesWithGlobalIds(", "transaction.updateMessage("] if token in block]
        if "applyUpdateMinAvailableMessage(" in branch:
            mutations.append(block.index("transaction.deleteMessages("))
        require(capture >= 0 and mutations and capture < min(mutations), f"Snapshot must precede mutation: {branch}")
        if "applyEditMessage(" not in branch:
            require("ids: removedIds" in block or "deleteMessagesWithGlobalIds(removedIds" in block or "transaction.deleteMessages(removedIds" in block,
                    f"Retained messages must not enter the physical deletion batch: {branch}")
    confirmation = read(CORE / "State/StoredMessageConfirmation.swift")
    require("let deletedIds = eliteDeleteMessagesFromServer(orderedIds, transaction: transaction, mediaBox: mediaBox)" in confirmation,
            "History confirmation and account reset must preserve received deletions")
    require(confirmation.index("eliteCaptureMessageUpdates(refreshed, transaction: transaction)") <
            confirmation.index("transaction.addMessages(refreshed, location: .Random)"),
            "Confirmed refreshes must capture the previous version before overwrite")
    for path in ["State/Holes.swift", "State/HistoryFillReconciliation.swift"]:
        require("$0 is EliteDeletedMessageAttribute" in read(CORE / path),
                f"Retained tombstones must not keep reopening confirmation holes: {path}")
    retention = read(CORE / "TelegramEngine/Messages/EliteMessageArchiveEngine.swift")
    retain = retention.split("func eliteRetainDeletedMessage(", 1)[1].split("\nfunc ", 1)[0]
    require(retain.index("eliteCaptureMessage(") < retain.index("transaction.updateMessage("),
            "Snapshot must precede marking a retained message")
    notification = read("Telegram/NotificationService/Sources/NotificationService.swift")
    push_delete = notification.split("case let .deleteMessage(ids):", 1)[1].split("case let .readReactions(ids):", 1)[0]
    require("eliteDeleteMessagesFromServer(ids, transaction: transaction, mediaBox: mediaBox)" in push_delete,
            "Deletion pushes must use the same retention path as account updates")
    require("_internal_deleteMessages(" not in push_delete and "transaction.deleteMessages(" not in push_delete,
            "Notification extension must not physically delete retained incoming messages")
    require("public func eliteDeleteMessagesFromServer(" in retention,
            "Shared deletion handler must be accessible from the notification extension")
    require("removeDeliveredNotifications(withIdentifiers: removeIdentifiers)" in push_delete,
            "Retaining local history must still dismiss deleted-message notifications")

    expiring = read(CORE / "TelegramEngine/Messages/EliteExpiringMessages.swift")
    for token in ["AutoclearTimeoutMessageAttribute", "AutoremoveTimeoutMessageAttribute", "Namespaces.Peer.SecretChat",
                  "TelegramMediaExpiredContent", "TelegramMediaPaidContent", "pendingSave", "consumeOnSave",
                  "peerId: account.peerId", "disableAutoremove: true", "ElitePersistentMediaStore.copy",
                  'appendingPathComponent("elite-preserved-media")']:
        require(token in expiring, f"Expiring-message preservation missing: {token}")
    finish = expiring.split("private func eliteFinishPreserving(", 1)[1]
    require(finish.index("eliteCopyPreservedMedia(") < finish.index("enqueueMessages(transaction:")
            < finish.index("state.pendingSave = false") < finish.index("markMessageContentAsConsumedInteractively("),
            "Copy and enqueue atomically before acknowledging ViewOnce consumption")
    consume = read(CORE / "TelegramEngine/Messages/MarkMessageContentAsConsumedInteractively.swift")
    require("consumeOnSave: true" in consume and "preserved.state.pendingSave" in consume,
            "Viewer consumption must wait for the durable media save")
    remote_consume = consume.split("func markMessageContentAsConsumedRemotely(", 1)[1]
    require("elitePreserveExpiringMessage(message, transaction: transaction)" in remote_consume,
            "Remote consume updates must preserve the original content")
    expiry = read(CORE / "State/ManagedAutoremoveMessageOperations.swift")
    require(expiry.index("elitePreserveExpiringMessage(") < expiry.index("_internal_deleteMessages("),
            "Both timer kinds must preserve content before deleting/replacing it")
    require("elitePreserveExpiringMessage(message, transaction: transaction)" in retain,
            "Deletion pushes must freeze timed messages too")
    require("managedEliteExpiringMessages(account: self).start()" in read(CORE / "Account/Account.swift"),
            "Preservation queue must resume with its owning account")
    require("declareEncodable(ElitePreservedMessageAttribute.self" in read(CORE / "Account/AccountManager.swift"),
            "Preserved content marker must survive database decoding")
    require("eliteMergePreservedMessageAttributes(previous: previous, updated: &updated)" in read(CORE / "SyncCore/SyncCore_StandaloneAccountTransaction.swift"),
            "History refreshes must preserve the local content marker and remove expiry attributes")
    storage = read("submodules/Postbox/Sources/MessageHistoryTable.swift").split("private func justUpdate(", 1)[1]
    require(storage.index("messageWithContentOverride(message, attributes: updatedAttributes)") < storage.index("var updatedMediaIds:"),
            "Content override must precede media-reference accounting")
    require("python3 ci/test_elite_storage.py" in read("ci/release.sh"), "Release must run real storage regression tests")

    for path in ["submodules/TelegramUI/BUILD", "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/BUILD"]:
        require('"//submodules/EliteTools"' in read(path), f"Missing tools Bazel dependency in {path}")
    media = read(CORE / "TelegramEngine/Messages/EliteMediaEngine.swift")
    require("return enqueueMessages(account: self.account" in media, "Converted media must use the real account send pipeline")
    require("synchronous: true" in media and "completedResourceStoragePath(resource)" in media, "Verify local media before enqueue")
    ui = read("submodules/EliteTools/Sources/EliteToolsController.swift")
    require("EliteMediaTool" not in ui and "EliteMediaKind" not in ui, "Removed video tools must not reappear in settings")
    voice = read("submodules/TelegramUI/Sources/SharedMediaPlayer.swift")
    require("if strongSelf.type == .voice, strongSelf.engine.account.network.eliteSettings.stopAfterVoice" in voice, "Stop-next must be account-bound and voice-only")
    history = read("submodules/TelegramUI/Sources/ChatHistoryListNode.swift")
    require("eliteSettings.filterSignal" in history, "Open chats must update when rules change")
    native = read("ci/test_elite_swift.py")
    for name in ["EliteContentTools.swift", "EliteMessageArchive.swift", "EliteContentToolsTests.swift", "EliteArchivePostboxTests.swift", "EliteExpiringMessageState.swift", "EliteExpiringMessageTests.swift", "Coding.swift", "ValueBoxKey.swift", "Utils/Encoder", "Utils/Decoder", "MurMurHash32.m", "test_archive_postbox(out)"]:
        require(name in native, f"Native preflight misses {name}")
    archive = read(CORE / "Settings/EliteMessageArchive.swift")
    require("container.encode(self.kind.rawValue, forKey: .kind)" in archive and
            "container.decode(String.self, forKey: .kind)" in archive,
            "Archive kind must use primitive keyed String coding: Postbox traps on raw-enum Codable")
    require("enum Kind: String, Codable" not in archive, "Prevent accidentally sending a Codable raw enum into Postbox")
    return "archive/export protection, capture order, account-bound behavior and Bazel/native wiring"


if __name__ == "__main__":
    print("PASS source tools audit: " + validate())
