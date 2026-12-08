import Foundation
import Postbox
import SwiftSignalKit

struct EliteMessageArchiveCaptureState {
    var value: EliteMessageArchive?
    var changed = false

    func save(transaction: Transaction) {
        if self.changed, let value = self.value {
            transaction.updatePreferencesEntry(key: PreferencesKeys.eliteMessageArchive, { _ in PreferencesEntry(value) })
        }
    }
}

/// A local tombstone: the server no longer has this ordinary cloud message.
public final class EliteDeletedMessageAttribute: MessageAttribute {
    public let deletedAt: Int32
    public let isHidden: Bool
    public init(deletedAt: Int32, isHidden: Bool = false) {
        self.deletedAt = deletedAt
        self.isHidden = isHidden
    }
    public init(decoder: PostboxDecoder) {
        self.deletedAt = decoder.decodeInt32ForKey("at", orElse: 0)
        self.isHidden = decoder.decodeInt32ForKey("h", orElse: 0) != 0
    }
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.deletedAt, forKey: "at")
        encoder.encodeInt32(self.isHidden ? 1 : 0, forKey: "h")
    }
}

private func eliteArchivedResourceIds(_ media: Media, into ids: inout Set<MediaResourceId>, depth: Int = 0) {
    guard depth < 8 else { return }
    if let image = media as? TelegramMediaImage {
        for representation in image.representations { ids.insert(representation.resource.id) }
    } else if let file = media as? TelegramMediaFile {
        ids.insert(file.resource.id)
        for preview in file.previewRepresentations { ids.insert(preview.resource.id) }
        for thumbnail in file.videoThumbnails { ids.insert(thumbnail.resource.id) }
        for alternative in file.alternativeRepresentations { eliteArchivedResourceIds(alternative, into: &ids, depth: depth + 1) }
    } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
        if let image = content.image { eliteArchivedResourceIds(image, into: &ids, depth: depth + 1) }
        if let file = content.file { eliteArchivedResourceIds(file, into: &ids, depth: depth + 1) }
    } else if let game = media as? TelegramMediaGame {
        if let image = game.image { eliteArchivedResourceIds(image, into: &ids, depth: depth + 1) }
        if let file = game.file { eliteArchivedResourceIds(file, into: &ids, depth: depth + 1) }
    }
}

/// Protect already downloaded archive attachments from automatic cache eviction.
/// Recreate the leases on account startup; release them when records are cleared or evicted.
func managedEliteArchiveResources(postbox: Postbox) -> Signal<Never, NoError> {
    return Signal { _ in
        let queue = Queue(name: "EliteArchiveResources")
        var leases: [MediaResourceId: Disposable] = [:]
        let disposable = (postbox.preferencesView(keys: [PreferencesKeys.eliteMessageArchive]) |> deliverOn(queue)).start(next: { view in
            let archive = view.values[PreferencesKeys.eliteMessageArchive]?.get(EliteMessageArchive.self) ?? EliteMessageArchive()
            var ids = Set<MediaResourceId>()
            for record in archive.records {
                guard let snapshot = record.snapshot else { continue }
                let decoder = PostboxDecoder(buffer: MemoryBuffer(data: snapshot))
                let media: [PostboxCoding] = decoder.decodeObjectArrayForKey("media")
                for case let item as Media in media { eliteArchivedResourceIds(item, into: &ids) }
                let attributes: [PostboxCoding] = decoder.decodeObjectArrayForKey("attributes")
                for case let rich as RichTextMessageAttribute in attributes {
                    for item in (rich.fullInstantPage ?? rich.instantPage).rawMedia.values { eliteArchivedResourceIds(item, into: &ids) }
                }
            }
            for id in Array(leases.keys) where !ids.contains(id) { leases.removeValue(forKey: id)?.dispose() }
            for id in ids where leases[id] == nil { leases[id] = postbox.mediaBox.keepResource(id: id).start() }
        })
        return ActionDisposable {
            disposable.dispose()
            queue.async {
                for lease in leases.values { lease.dispose() }
                leases.removeAll()
            }
        }
    }
}

func eliteArchiveContentAttributes(_ attributes: [MessageAttribute]) -> Data {
    let encoder = PostboxEncoder()
    encoder.encodeGenericObjectArray(attributes.filter { $0 is TextEntitiesMessageAttribute || $0 is RichTextMessageAttribute }, forKey: "attributes")
    return encoder.makeData()
}

func eliteMessageContentWasEdited(_ previous: Message, _ updated: StoreMessage) -> Bool {
    // A server refresh still contains the remote author's revision while a local override is visible.
    if previous.attributes.contains(where: { $0 is EliteLocalRevisionAttribute }) { return false }
    if previous.text != updated.text || eliteArchiveContentAttributes(previous.attributes) != eliteArchiveContentAttributes(updated.attributes) { return true }
    if previous.media.map({ $0.id }) != updated.media.map({ $0.id }) { return true }
    let before = previous.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first
    let after = updated.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first
    // Poll votes, view counters and refreshed file references aren't user edits.
    return after != nil && after != before && !areMediaArraysSemanticallyEqual(previous.media, updated.media)
}

@discardableResult
func eliteCaptureMessage(_ message: Message?, kind: EliteArchivedMessage.Kind, transaction: Transaction, archive: inout EliteMessageArchiveCaptureState, explicitLocalEdit: Bool = false, deduplicateServerRevision: Bool = false) -> Bool {
    guard let message, message.id.namespace == Namespaces.Message.Cloud,
        message.id.peerId.namespace != Namespaces.Peer.SecretChat,
        !message.isCopyProtectedLocally(),
        !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }),
        !message.media.contains(where: {
            if let action = $0 as? TelegramMediaAction, case .historyCleared = action.action { return true }
            return $0 is TelegramMediaExpiredContent || $0 is TelegramMediaPaidContent
        }) else { return false }
    if let peer = transaction.getPeer(message.id.peerId), EliteContentAccess.restrictsCopying(peer.isCopyProtectionEnabled) { return false }
    if let cached = transaction.getPeerCachedData(peerId: message.id.peerId) as? CachedUserData,
        EliteContentAccess.restrictsCopying(cached.flags.contains(.copyProtectionEnabled) || cached.flags.contains(.myCopyProtectionEnabled)) { return false }
    if !explicitLocalEdit && message.attributes.contains(where: { $0 is EliteDeletedMessageAttribute }) { return kind == .deleted }
    if message.attributes.contains(where: { $0 is ElitePreservedMessageAttribute }) { return kind == .deleted }
    // Avoid decoding megabytes of history for ordinary incoming/typing/presence updates.
    if archive.value == nil {
        archive.value = transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive()
    }
    guard explicitLocalEdit || (kind == .edited ? archive.value?.saveEdits : archive.value?.saveDeleted) == true else { return false }
    let snapshot = PostboxEncoder()
    snapshot.encodeGenericObjectArray(message.media, forKey: "media")
    snapshot.encodeGenericObjectArray(message.attributes.filter { $0 is TextEntitiesMessageAttribute || $0 is RichTextMessageAttribute }, forKey: "attributes")
    let record = EliteArchivedMessage(
        peerId: message.id.peerId.toInt64(), namespace: message.id.namespace, messageId: message.id.id,
        sentAt: message.timestamp, capturedAt: Int32(Date().timeIntervalSince1970),
        chat: transaction.getPeer(message.id.peerId).map { EnginePeer($0).debugDisplayTitle } ?? "",
        author: message.author.map { EnginePeer($0).debugDisplayTitle } ?? "",
        text: message.text, kind: kind, authorId: message.author?.id.toInt64(), threadId: message.threadId, snapshot: snapshot.makeData(),
        versionAt: message.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first ?? message.timestamp,
        incoming: message.flags.contains(.Incoming)
    )
    guard !record.text.isEmpty || record.snapshot != nil else { return false }
    if deduplicateServerRevision, archive.value?.records.contains(where: {
        $0.peerId == record.peerId && $0.namespace == record.namespace && $0.messageId == record.messageId &&
        $0.versionAt == record.versionAt && $0.kind == record.kind && $0.text == record.text && $0.snapshot == record.snapshot
    }) == true { return true }
    if archive.value?.append(record, explicitLocalEdit: explicitLocalEdit) == true { archive.changed = true }
    return true
}

/// Preserve a newly received author revision while the device keeps showing its chosen local version.
func eliteCaptureShadowedServerEdit(_ previous: Message, updated: StoreMessage, transaction: Transaction, archive: inout EliteMessageArchiveCaptureState) {
    guard previous.attributes.contains(where: { $0 is EliteLocalRevisionAttribute }),
          !updated.attributes.contains(where: { $0 is EliteLocalRevisionAttribute }),
          updated.attributes.contains(where: { $0 is EditedMessageAttribute }) else { return }
    let remote = previous.withUpdatedText(updated.text).withUpdatedAttributes(updated.attributes).withUpdatedMedia(updated.media).withUpdatedFlags(MessageFlags(updated.flags))
    guard eliteCanOverlayMessage(remote) else { return }
    eliteCaptureMessage(remote, kind: .edited, transaction: transaction, archive: &archive, deduplicateServerRevision: true)
}

/// Used before server pages and successful local edits overwrite a stored version.
func eliteCaptureMessageUpdates(_ messages: [StoreMessage], transaction: Transaction) {
    var archive = EliteMessageArchiveCaptureState()
    for message in messages {
        if case let .Id(id) = message.id, let previous = transaction.getMessage(id) {
            if eliteMessageContentWasEdited(previous, message) {
                eliteCaptureMessage(previous, kind: .edited, transaction: transaction, archive: &archive)
            } else {
                eliteCaptureShadowedServerEdit(previous, updated: message, transaction: transaction, archive: &archive)
            }
        }
    }
    archive.save(transaction: transaction)
}

/// Returns true only when deletion can be represented by a retained local copy.
/// TTL expiry and explicit removal of the local copy do not call this function.
func eliteRetainDeletedMessage(_ id: MessageId, transaction: Transaction, archive: inout EliteMessageArchiveCaptureState) -> Bool {
    if let message = transaction.getMessage(id) {
        elitePreserveExpiringMessage(message, transaction: transaction)
    }
    guard eliteCaptureMessage(transaction.getMessage(id), kind: .deleted, transaction: transaction, archive: &archive) else { return false }
    transaction.updateMessage(id, update: { message in
        if message.attributes.contains(where: { $0 is EliteDeletedMessageAttribute }) { return .skip }
        var attributes = message.attributes.filter { !($0 is ReplyMarkupMessageAttribute) && !($0 is ReactionsMessageAttribute) }
        attributes.append(EliteDeletedMessageAttribute(deletedAt: Int32(Date().timeIntervalSince1970)))
        var tags = message.tags
        tags.remove(.pinned)
        return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.map { StoreMessageForwardInfo(authorId: $0.author?.id, sourceId: $0.source?.id, sourceMessageId: $0.sourceMessageId, date: $0.date, authorSignature: $0.authorSignature, psaType: $0.psaType, flags: $0.flags) }, authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media))
    })
    return true
}

/// Handles remote deletion from both the app and the notification service extension.
/// The extension can receive the deletion push before the app replays account updates.
/// Returns only physically removed ids; retained messages keep their content and marker.
@discardableResult
public func eliteDeleteMessagesFromServer(_ ids: [MessageId], transaction: Transaction, mediaBox: MediaBox) -> [MessageId] {
    var archive = EliteMessageArchiveCaptureState()
    let removedIds = ids.filter { id in
        let previous = transaction.getMessage(id)
        guard eliteRetainDeletedMessage(id, transaction: transaction, archive: &archive) else { return true }
        if let previous, !previous.attributes.contains(where: { $0 is EliteDeletedMessageAttribute }),
           id.peerId.namespace == Namespaces.Peer.CloudChannel, let threadId = previous.threadId {
            updateMessageThreadStats(transaction: transaction, threadKey: MessageThreadKey(peerId: id.peerId, threadId: threadId), removedCount: 1, addedMessagePeers: [])
        }
        return false
    }
    archive.save(transaction: transaction)
    _internal_deleteMessages(transaction: transaction, mediaBox: mediaBox, ids: removedIds)
    return removedIds
}

public extension TelegramEngine.Messages {
    enum RetainedMessageAction { case hide, show, purge }

    func manageRetainedMessages(peerId: PeerId, action: RetainedMessageAction, incoming: Bool?, since: Int32?) -> Signal<Int, NoError> {
        let namespace = Namespaces.Message.Cloud
        let end = MessageIndex.lowerBound(peerId: peerId, namespace: namespace)
        let filter = EliteRetainedMessageFilter(incoming: incoming, since: since)
        func page(_ cursor: MessageIndex, _ count: Int) -> Signal<Int, NoError> {
            return self.account.postbox.transaction { transaction -> (MessageIndex?, Int) in
                let batch = transaction.getMessages(peerId: peerId, namespace: namespace, from: cursor, includeFrom: false, to: end, limit: 128)
                var affected = 0
                var purge = Set<Int32>()
                for message in batch {
                    guard let marker = message.attributes.compactMap({ $0 as? EliteDeletedMessageAttribute }).first,
                          filter.matches(incoming: message.flags.contains(.Incoming), deletedAt: marker.deletedAt) else { continue }
                    if action == .purge {
                        purge.insert(message.id.id)
                    } else {
                        guard marker.isHidden != (action == .hide) else { continue }
                        transaction.updateMessage(message.id, update: { message in
                            let attributes = message.attributes.filter { !($0 is EliteDeletedMessageAttribute) } + [EliteDeletedMessageAttribute(deletedAt: marker.deletedAt, isHidden: action == .hide)]
                            return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.map { StoreMessageForwardInfo(authorId: $0.author?.id, sourceId: $0.source?.id, sourceMessageId: $0.sourceMessageId, date: $0.date, authorSignature: $0.authorSignature, psaType: $0.psaType, flags: $0.flags) }, authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media))
                        })
                    }
                    affected += 1
                }
                if action == .purge && (!purge.isEmpty || batch.count < 128) {
                    transaction.deleteMessages(purge.map { MessageId(peerId: peerId, namespace: namespace, id: $0) }, forEachMedia: nil)
                    var archive = transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive()
                    if batch.count < 128 {
                        for record in archive.records where record.peerId == peerId.toInt64() && record.namespace == namespace && record.kind == .deleted && filter.matches(incoming: record.incoming, deletedAt: record.capturedAt) {
                            if purge.insert(record.messageId).inserted { affected += 1 }
                        }
                    }
                    let before = archive.records.count
                    archive.records.removeAll { $0.peerId == peerId.toInt64() && $0.namespace == namespace && purge.contains($0.messageId) }
                    if archive.records.count != before {
                        transaction.updatePreferencesEntry(key: PreferencesKeys.eliteMessageArchive, { _ in PreferencesEntry(archive) })
                    }
                }
                return (batch.count == 128 ? batch.last?.index : nil, count + affected)
            } |> mapToSignal { next, count in
                if let next { return page(next, count) }
                return .single(count)
            }
        }
        return page(.upperBound(peerId: peerId, namespace: namespace), 0)
    }

    func eliteRemoveDeletedMessage(id: EngineMessage.Id) -> Signal<Void, NoError> {
        return self.account.postbox.transaction { transaction in
            guard let message = transaction.getMessage(id), message.attributes.contains(where: { $0 is EliteDeletedMessageAttribute }) else { return }
            // Local removal only; the server has already deleted this message.
            transaction.deleteMessages([id], forEachMedia: nil)
            var archive = transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive()
            archive.records.removeAll { $0.peerId == id.peerId.toInt64() && $0.namespace == id.namespace && $0.messageId == id.id }
            transaction.updatePreferencesEntry(key: PreferencesKeys.eliteMessageArchive, { _ in PreferencesEntry(archive) })
        }
    }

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
                    if let messageId { return record.namespace == messageId.namespace && record.messageId == messageId.id }
                    return record.kind == .deleted && (threadId == nil || record.threadId == threadId)
                }
                let current = messageId.flatMap { transaction.getMessage($0) }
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
                    let message = Message(stableId: UInt32(index + 1), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: record.threadId, timestamp: record.versionAt ?? record.sentAt, flags: record.incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: record.text, attributes: attributes, media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                    return EliteMessageHistoryItem(message: EngineMessage(message), date: record.kind == .deleted ? record.capturedAt : (record.versionAt ?? record.sentAt), author: record.author, isCurrent: false, isDeleted: record.kind == .deleted, sourceAccount: self.account.id, record: record, canApplyLocally: record.kind == .edited && current.map { eliteCanOverlayMessage($0) && (record.snapshot != nil || $0.media.isEmpty) } == true)
                }
                if let messageId, let message = transaction.getMessage(messageId), !message.isCopyProtectedLocally(),
                   !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) {
                    let deletedAt = message.attributes.compactMap { ($0 as? EliteDeletedMessageAttribute)?.deletedAt }.first
                    // The history's size bound may evict a snapshot, but a retained
                    // chat message must still be openable from its history menu.
                    if (!items.isEmpty || deletedAt != nil) && (deletedAt == nil || !records.contains(where: { $0.kind == .deleted })) {
                        let date = deletedAt ?? message.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first ?? message.timestamp
                        items.append(EliteMessageHistoryItem(message: EngineMessage(message), date: date, author: message.author.map { EnginePeer($0).debugDisplayTitle } ?? "", isCurrent: deletedAt == nil, isDeleted: deletedAt != nil, sourceAccount: self.account.id, record: nil, canApplyLocally: false))
                    }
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
    public let isDeleted: Bool
    let sourceAccount: AccountRecordId
    let record: EliteArchivedMessage?
    public let canApplyLocally: Bool
}
