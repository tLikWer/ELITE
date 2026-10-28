import Foundation
import Postbox
import SwiftSignalKit

// Internal UI routing token. It must be consumed by enqueueMessages, never sent as schedule_date.
public let eliteScheduleWhenReplyTimestamp: Int32 = 0x7ffffffd

public final class EliteAwaitReplyMessageAttribute: MessageAttribute {
    public var keepsMessagePending: Bool { return true }
    public let afterId: Int32
    public let createdAt: Int32
    public init(afterId: Int32, createdAt: Int32) { self.afterId = afterId; self.createdAt = createdAt }
    public init(decoder: PostboxDecoder) {
        self.afterId = decoder.decodeInt32ForKey("after", orElse: Int32.max)
        self.createdAt = decoder.decodeInt32ForKey("at", orElse: Int32.max)
    }
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.afterId, forKey: "after")
        encoder.encodeInt32(self.createdAt, forKey: "at")
    }
}

extension EliteReplyQueue.Entry {
    var messageId: MessageId { MessageId(peerId: PeerId(self.peer), namespace: Namespaces.Message.Local, id: self.id) }
}

func eliteRegisterReplyQueue(transaction: Transaction, ids: [MessageId?]) {
    let waiting = ids.compactMap { $0 }.filter { id in
        transaction.getMessage(id)?.attributes.contains(where: { $0 is EliteAwaitReplyMessageAttribute }) == true
    }
    guard !waiting.isEmpty else { return }
    var queue = transaction.getPreferencesEntry(key: PreferencesKeys.eliteReplyQueue)?.get(EliteReplyQueue.self) ?? EliteReplyQueue()
    queue.entries.removeAll { transaction.getMessage($0.messageId) == nil }
    for id in waiting { queue.entries.append(.init(peer: id.peerId.toInt64(), id: id.id)) }
    transaction.updatePreferencesEntry(key: PreferencesKeys.eliteReplyQueue, { _ in PreferencesEntry(queue) })
}

func eliteReleaseReplyMessage(transaction: Transaction, id: MessageId) {
    transaction.updateMessage(id, update: { message in
        let attributes = message.attributes.filter { !($0 is EliteAwaitReplyMessageAttribute) }
        var flags = StoreMessageFlags(message.flags)
        flags.remove(.Failed); flags.insert(.Unsent)
        return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.map { StoreMessageForwardInfo(authorId: $0.author?.id, sourceId: $0.source?.id, sourceMessageId: $0.sourceMessageId, date: $0.date, authorSignature: $0.authorSignature, psaType: $0.psaType, flags: $0.flags) }, authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media))
    })
}

func eliteProcessReply(transaction: Transaction, incoming: StoreMessage) {
    guard case let .Id(id) = incoming.id, id.namespace == Namespaces.Message.Cloud,
        id.peerId.namespace == Namespaces.Peer.CloudUser, incoming.flags.contains(.Incoming),
        incoming.authorId == id.peerId, !transaction.messageExists(id: id),
        !incoming.media.contains(where: { $0 is TelegramMediaAction }) else { return }
    guard var queue = transaction.getPreferencesEntry(key: PreferencesKeys.eliteReplyQueue)?.get(EliteReplyQueue.self), !queue.entries.isEmpty else { return }
    let count = queue.entries.count
    queue.entries.removeAll { entry in
        guard let message = transaction.getMessage(entry.messageId) else { return true }
        guard let waiting = message.attributes.first(where: { $0 is EliteAwaitReplyMessageAttribute }) as? EliteAwaitReplyMessageAttribute else { return true }
        if entry.peer == id.peerId.toInt64(), EliteReplyTrigger.matches(incomingId: id.id, incomingTimestamp: incoming.timestamp, afterId: waiting.afterId, createdAt: waiting.createdAt) {
            eliteReleaseReplyMessage(transaction: transaction, id: entry.messageId)
            return true
        }
        return false
    }
    if count != queue.entries.count {
        transaction.updatePreferencesEntry(key: PreferencesKeys.eliteReplyQueue, { _ in PreferencesEntry(queue) })
    }
}

public extension TelegramEngine.Messages {
    func eliteReplyQueue(peerId: EnginePeer.Id) -> Signal<[EngineMessage], NoError> {
        return self.account.postbox.transaction { transaction in
            let queue = transaction.getPreferencesEntry(key: PreferencesKeys.eliteReplyQueue)?.get(EliteReplyQueue.self) ?? EliteReplyQueue()
            return queue.entries.filter { $0.peer == peerId.toInt64() }.compactMap { transaction.getMessage($0.messageId).map(EngineMessage.init) }
        }
    }
    func eliteSendReplyQueueNow(ids: [EngineMessage.Id]) -> Signal<Void, NoError> {
        return self.account.postbox.transaction { transaction in
            var queue = transaction.getPreferencesEntry(key: PreferencesKeys.eliteReplyQueue)?.get(EliteReplyQueue.self) ?? EliteReplyQueue()
            let selected = Set(ids)
            queue.entries.removeAll { entry in
                guard selected.contains(entry.messageId) else { return false }
                eliteReleaseReplyMessage(transaction: transaction, id: entry.messageId)
                return true
            }
            transaction.updatePreferencesEntry(key: PreferencesKeys.eliteReplyQueue, { _ in PreferencesEntry(queue) })
        }
    }
}
