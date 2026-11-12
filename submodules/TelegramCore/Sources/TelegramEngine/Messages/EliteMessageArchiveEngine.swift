import Foundation
import Postbox
import SwiftSignalKit

struct EliteMessageArchiveCaptureState {
    var value: EliteMessageArchive?
    var changed = false
}

private func eliteArchiveContentAttributes(_ attributes: [MessageAttribute]) -> Data {
    let encoder = PostboxEncoder()
    encoder.encodeGenericObjectArray(attributes.filter { $0 is TextEntitiesMessageAttribute || $0 is RichTextMessageAttribute }, forKey: "attributes")
    return encoder.makeData()
}

func eliteMessageContentWasEdited(_ previous: Message, _ updated: StoreMessage) -> Bool {
    if previous.text != updated.text || eliteArchiveContentAttributes(previous.attributes) != eliteArchiveContentAttributes(updated.attributes) { return true }
    if previous.media.map({ $0.id }) != updated.media.map({ $0.id }) { return true }
    let before = previous.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first
    let after = updated.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first
    // Poll votes, view counters and refreshed file references aren't user edits.
    return after != nil && after != before && !areMediaArraysSemanticallyEqual(previous.media, updated.media)
}

func eliteCaptureMessage(_ message: Message?, kind: EliteArchivedMessage.Kind, transaction: Transaction, archive: inout EliteMessageArchiveCaptureState) {
    guard let message, message.id.namespace == Namespaces.Message.Cloud,
        message.id.peerId.namespace != Namespaces.Peer.SecretChat,
        message.flags.contains(.Incoming), !message.isCopyProtectedLocally(),
        !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }),
        !message.media.contains(where: { $0 is TelegramMediaAction || $0 is TelegramMediaExpiredContent }) else { return }
    if let peer = transaction.getPeer(message.id.peerId), EliteContentAccess.restrictsCopying(peer.isCopyProtectionEnabled) { return }
    if let cached = transaction.getPeerCachedData(peerId: message.id.peerId) as? CachedUserData,
        EliteContentAccess.restrictsCopying(cached.flags.contains(.copyProtectionEnabled) || cached.flags.contains(.myCopyProtectionEnabled)) { return }
    // Avoid decoding megabytes of history for ordinary incoming/typing/presence updates.
    if archive.value == nil {
        archive.value = transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive()
    }
    let snapshot = PostboxEncoder()
    snapshot.encodeGenericObjectArray(message.media, forKey: "media")
    snapshot.encodeGenericObjectArray(message.attributes.filter { $0 is TextEntitiesMessageAttribute || $0 is RichTextMessageAttribute }, forKey: "attributes")
    if archive.value?.append(EliteArchivedMessage(
        peerId: message.id.peerId.toInt64(), namespace: message.id.namespace, messageId: message.id.id,
        sentAt: message.timestamp, capturedAt: Int32(Date().timeIntervalSince1970),
        chat: transaction.getPeer(message.id.peerId).map { EnginePeer($0).debugDisplayTitle } ?? "",
        author: message.author.map { EnginePeer($0).debugDisplayTitle } ?? "",
        text: message.text, kind: kind, authorId: message.author?.id.toInt64(), threadId: message.threadId, snapshot: snapshot.makeData()
    )) == true { archive.changed = true }
}

public extension TelegramEngine.Messages {
    func eliteMessageHistory(peerId: EnginePeer.Id, messageId: EngineMessage.Id? = nil, threadId: Int64? = nil) -> Signal<[EliteMessageHistoryItem], NoError> {
        return self.account.postbox.preferencesView(keys: [PreferencesKeys.eliteMessageArchive])
        |> mapToSignal { _ in
            return self.account.postbox.transaction { transaction -> [EliteMessageHistoryItem] in
                if EliteContentAccess.restrictsCopying(transaction.getPeer(peerId)?.isCopyProtectionEnabled == true) { return [] }
                if let cached = transaction.getPeerCachedData(peerId: peerId) as? CachedUserData,
                   EliteContentAccess.restrictsCopying(cached.flags.contains(.copyProtectionEnabled) || cached.flags.contains(.myCopyProtectionEnabled)) { return [] }
                let archive = transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive()
                let records = archive.records.filter { record in
                    guard record.peerId == peerId.toInt64() else { return false }
                    if let messageId { return record.namespace == messageId.namespace && record.messageId == messageId.id && record.kind == .edited }
                    return record.kind == .deleted && (threadId == nil || record.threadId == threadId)
                }
                var items: [EliteMessageHistoryItem] = records.enumerated().map { index, record in
                    let id = MessageId(peerId: peerId, namespace: record.namespace, id: record.messageId)
                    let decoder = record.snapshot.map { PostboxDecoder(buffer: MemoryBuffer(data: $0)) }
                    let mediaObjects: [PostboxCoding] = decoder?.decodeObjectArrayForKey("media") ?? []
                    let attributeObjects: [PostboxCoding] = decoder?.decodeObjectArrayForKey("attributes") ?? []
                    let media = mediaObjects.compactMap { $0 as? Media }
                    let attributes = attributeObjects.compactMap { $0 as? MessageAttribute }
                    let author = record.authorId.flatMap { transaction.getPeer(PeerId($0)) }
                    var peers = SimpleDictionary<PeerId, Peer>()
                    if let peer = transaction.getPeer(peerId) { peers[peerId] = peer }
                    if let author { peers[author.id] = author }
                    let message = Message(stableId: UInt32(index + 1), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: record.threadId, timestamp: record.sentAt, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: record.text, attributes: attributes, media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                    return EliteMessageHistoryItem(message: EngineMessage(message), date: record.capturedAt, author: record.author, isCurrent: false)
                }
                if let messageId, !items.isEmpty, let message = transaction.getMessage(messageId), !message.isCopyProtectedLocally() {
                    items.append(EliteMessageHistoryItem(message: EngineMessage(message), date: Int32(Date().timeIntervalSince1970), author: message.author.map { EnginePeer($0).debugDisplayTitle } ?? "", isCurrent: true))
                }
                return items
            }
        }
    }

    func eliteMessageArchive() -> Signal<EliteMessageArchive, NoError> {
        return self.account.postbox.transaction { transaction in
            transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive()
        }
    }

    func updateEliteMessageArchive(_ f: @escaping (EliteMessageArchive) -> EliteMessageArchive) -> Signal<EliteMessageArchive, NoError> {
        return self.account.postbox.transaction { transaction in
            let updated = f(transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive())
            transaction.updatePreferencesEntry(key: PreferencesKeys.eliteMessageArchive, { _ in PreferencesEntry(updated) })
            return updated
        }
    }
}

public struct EliteMessageHistoryItem {
    public let message: EngineMessage
    public let date: Int32
    public let author: String
    public let isCurrent: Bool
}
