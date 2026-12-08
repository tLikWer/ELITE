import Foundation
import Postbox
import SwiftSignalKit

private func elitePreservedSnapshot(media: [Media], attributes: [MessageAttribute]) -> Data {
    let encoder = PostboxEncoder()
    encoder.encodeGenericObjectArray(media, forKey: "media")
    encoder.encodeGenericObjectArray(attributes.filter { $0 is TextEntitiesMessageAttribute || $0 is RichTextMessageAttribute }, forKey: "attributes")
    return encoder.makeData()
}

final class ElitePreservedMessageAttribute: MessageContentOverrideAttribute {
    let state: ElitePreservedMessageState
    let media: [Media]
    let contentAttributes: [MessageAttribute]

    init(state: ElitePreservedMessageState) {
        self.state = state
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: state.snapshot))
        self.media = decoder.decodeObjectArrayForKey("media").compactMap { $0 as? Media }
        self.contentAttributes = decoder.decodeObjectArrayForKey("attributes").compactMap { $0 as? MessageAttribute }
    }

    convenience init(decoder: PostboxDecoder) {
        self.init(state: decoder.decode(ElitePreservedMessageState.self, forKey: "s") ?? ElitePreservedMessageState(
            token: 0, text: "", snapshot: elitePreservedSnapshot(media: [], attributes: []), mediaTags: 0,
            pendingSave: false, consumeOnSave: false))
    }

    func encode(_ encoder: PostboxEncoder) { encoder.encode(self.state, forKey: "s") }

    var storedContent: (text: String, media: [Media], tags: MessageTags) {
        return (self.state.text, self.media, MessageTags(rawValue: UInt32(bitPattern: self.state.mediaTags)))
    }
}

/// Runs for every Postbox rewrite, including history pages and server expiry updates.
func eliteMergePreservedMessageAttributes(previous: [MessageAttribute], updated: inout [MessageAttribute]) {
    if let deleted = previous.first(where: { $0 is EliteDeletedMessageAttribute }), !updated.contains(where: { $0 is EliteDeletedMessageAttribute }) {
        updated.append(deleted)
    }
    guard let preserved = (updated.first { $0 is ElitePreservedMessageAttribute }
        ?? previous.first { $0 is ElitePreservedMessageAttribute }) as? ElitePreservedMessageAttribute else { return }
    updated.removeAll { $0 is ElitePreservedMessageAttribute || $0 is AutoremoveTimeoutMessageAttribute
        || $0 is AutoclearTimeoutMessageAttribute || $0 is TextEntitiesMessageAttribute || $0 is RichTextMessageAttribute }
    updated.append(preserved)
    updated.append(contentsOf: preserved.contentAttributes)
}

private extension EliteExpiringMessageQueue.Entry {
    var messageId: MessageId { MessageId(peerId: PeerId(self.peer), namespace: self.namespace, id: self.id) }
}

private func eliteUpdateExpiringQueue(_ transaction: Transaction, _ update: (inout EliteExpiringMessageQueue) -> Void) {
    var queue = transaction.getPreferencesEntry(key: PreferencesKeys.eliteExpiringMessageQueue)?.get(EliteExpiringMessageQueue.self) ?? EliteExpiringMessageQueue()
    let previous = queue
    update(&queue)
    if queue != previous {
        transaction.updatePreferencesEntry(key: PreferencesKeys.eliteExpiringMessageQueue, { _ in PreferencesEntry(queue) })
    }
}

private func eliteStorePreservedMessage(_ message: Message, attribute: ElitePreservedMessageAttribute, transaction: Transaction) {
    var attributes = message.attributes.filter { !($0 is ElitePreservedMessageAttribute)
        && !($0 is AutoremoveTimeoutMessageAttribute) && !($0 is AutoclearTimeoutMessageAttribute) }
    attributes.append(attribute)
    transaction.updateMessage(message.id, update: { current in
        return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId,
            groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp,
            flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags,
            forwardInfo: current.forwardInfo.map { StoreMessageForwardInfo(authorId: $0.author?.id, sourceId: $0.source?.id,
                sourceMessageId: $0.sourceMessageId, date: $0.date, authorSignature: $0.authorSignature, psaType: $0.psaType, flags: $0.flags) },
            authorId: current.author?.id, text: attribute.state.text, attributes: attributes, media: attribute.media))
    })
}

/// Freeze the locally received content before any timer/consume/delete path can discard it.
/// The durable queue finishes file copying and Saved Messages independently of the viewer.
@discardableResult
func elitePreserveExpiringMessage(_ message: Message, transaction: Transaction, consumeOnSave: Bool = false) -> Bool {
    guard message.id.namespace == Namespaces.Message.Cloud,
        message.id.peerId.namespace != Namespaces.Peer.SecretChat else { return false }
    if let attribute = message.attributes.first(where: { $0 is ElitePreservedMessageAttribute }) as? ElitePreservedMessageAttribute {
        guard attribute.state.pendingSave else { return true }
        if consumeOnSave && !attribute.state.consumeOnSave {
            var state = attribute.state
            state.consumeOnSave = true
            eliteStorePreservedMessage(message, attribute: ElitePreservedMessageAttribute(state: state), transaction: transaction)
        }
    } else {
        guard message.attributes.contains(where: { $0 is AutoclearTimeoutMessageAttribute || $0 is AutoremoveTimeoutMessageAttribute }),
            !message.media.contains(where: { $0 is TelegramMediaExpiredContent || $0 is TelegramMediaPaidContent || $0 is TelegramMediaAction }),
            !message.text.isEmpty || !message.media.isEmpty else { return false }
        let mediaTags: MessageTags = [.photo, .video, .gif, .music, .voiceOrInstantVideo, .file, .webPage]
        let state = ElitePreservedMessageState(token: Int64.random(in: 1 ... Int64.max), text: message.text,
            snapshot: elitePreservedSnapshot(media: message.media, attributes: message.attributes),
            mediaTags: Int32(bitPattern: message.tags.intersection(mediaTags).rawValue), pendingSave: true, consumeOnSave: consumeOnSave)
        eliteStorePreservedMessage(message, attribute: ElitePreservedMessageAttribute(state: state), transaction: transaction)
    }
    eliteUpdateExpiringQueue(transaction) { queue in
        queue.add(peer: message.id.peerId.toInt64(), namespace: message.id.namespace, id: message.id.id)
    }
    return true
}

private func eliteRequiredResources(_ media: Media) -> [TelegramMediaResource] {
    if let image = media as? TelegramMediaImage {
        var resources = largestImageRepresentation(image.representations).map { [$0.resource] } ?? []
        if let video = image.video { resources.append(video.resource) }
        return resources
    } else if let file = media as? TelegramMediaFile {
        return [file.resource]
    }
    return []
}

private func eliteFetchPreservedMedia(account: Account, message: Message, media: [Media]) -> Signal<Bool, NoError> {
    var signals: [Signal<Bool, NoError>] = []
    for item in media {
        for resource in eliteRequiredResources(item) {
            if account.postbox.mediaBox.completedResourceStoragePath(resource) != nil { continue }
            signals.append(fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .peer(message.id.peerId),
                userContentType: .other, reference: .media(media: .message(message: MessageReference(message), media: item), resource: resource),
                reportResultStatus: true, continueInBackground: true)
                |> map { _ in true }
                |> `catch` { _ -> Signal<Bool, NoError> in .single(false) })
        }
    }
    if signals.isEmpty { return .single(true) }
    return combineLatest(signals) |> map { !$0.contains(false) } |> take(1)
        |> timeout(120.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(false))
}

private func elitePreservedMediaDirectory(_ mediaBox: MediaBox) -> String {
    URL(fileURLWithPath: mediaBox.basePath).deletingLastPathComponent().appendingPathComponent("elite-preserved-media").path
}

func eliteMessageTemplatesDirectory(accountBasePath: String) -> URL {
    URL(fileURLWithPath: accountBasePath).appendingPathComponent("elite-message-templates", isDirectory: true)
}

func eliteRegisterMediaDirectories(postbox: Postbox, accountBasePath: String) {
    postbox.mediaBox.protect(directory: elitePreservedMediaDirectory(postbox.mediaBox))
    postbox.mediaBox.protect(directory: eliteMessageTemplatesDirectory(accountBasePath: accountBasePath).path)
}

func eliteCopyPreservedMedia(media: [Media], mediaBox: MediaBox, destinationDirectory: String? = nil, preserveMediaIds: Bool = false) throws -> (media: [Media], paths: [String]) {
    let directory = destinationDirectory ?? elitePreservedMediaDirectory(mediaBox)
    var paths: [String] = []
    var resources: [MediaResourceId: TelegramMediaResource] = [:]
    func copy(_ resource: TelegramMediaResource) throws -> TelegramMediaResource {
        if let existing = resources[resource.id] { return existing }
        let localPath = (resource as? LocalFileReferenceMediaResource)?.localFilePath
        guard let source = mediaBox.completedResourceStoragePath(resource) ?? localPath.flatMap({ FileManager.default.fileExists(atPath: $0) ? $0 : nil }) else { throw CocoaError(.fileNoSuchFile) }
        let result = try ElitePersistentMediaStore.copy(source: source, directory: directory, contentSize: { path in
            guard let size = MediaBoxContent.contentSize(path: path) else { throw CocoaError(.fileReadCorruptFile) }
            return size
        }, copyFile: { source, destination in
            if !MediaBoxContent.isProtected(path: source), mediaBox.encryptWrites {
                guard let cipher = mediaBox.encryption.writeCipher(), mediaBox.encryption.encryptFile(from: source, to: destination, cipher: cipher) else { throw CocoaError(.fileWriteUnknown) }
            } else {
                try FileManager.default.copyItem(atPath: source, toPath: destination)
            }
        })
        paths.append(result.path)
        let local = LocalFileReferenceMediaResource(localFilePath: result.path, randomId: Int64.random(in: 1 ... Int64.max), size: result.size)
        mediaBox.copyResourceData(from: resource.id, to: local.id, synchronous: true)
        resources[resource.id] = local
        return local
    }
    func preview(_ value: TelegramMediaImageRepresentation) -> TelegramMediaImageRepresentation? {
        guard let resource = try? copy(value.resource) else { return nil }
        return TelegramMediaImageRepresentation(dimensions: value.dimensions, resource: resource, progressiveSizes: [],
            immediateThumbnailData: value.immediateThumbnailData, hasVideo: false, isPersonal: value.isPersonal, typeHint: value.typeHint)
    }
    func file(_ value: TelegramMediaFile) throws -> TelegramMediaFile {
        return TelegramMediaFile(fileId: preserveMediaIds ? value.fileId : MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: 1 ... Int64.max)),
            partialReference: nil, resource: try copy(value.resource), previewRepresentations: value.previewRepresentations.compactMap(preview),
            videoThumbnails: [], immediateThumbnailData: value.immediateThumbnailData, mimeType: value.mimeType,
            size: value.size, attributes: value.attributes, alternativeRepresentations: [])
    }
    do {
        let copied = try media.map { item -> Media in
            if let image = item as? TelegramMediaImage {
                guard let largest = largestImageRepresentation(image.representations) else { throw CocoaError(.fileReadCorruptFile) }
                let representation = TelegramMediaImageRepresentation(dimensions: largest.dimensions, resource: try copy(largest.resource),
                    progressiveSizes: [], immediateThumbnailData: largest.immediateThumbnailData)
                return TelegramMediaImage(imageId: preserveMediaIds ? image.imageId : MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: 1 ... Int64.max)),
                    representations: [representation], immediateThumbnailData: image.immediateThumbnailData,
                    reference: nil, partialReference: nil, flags: image.flags, video: try image.video.map(file))
            } else if let value = item as? TelegramMediaFile {
                return try file(value)
            }
            return item
        }
        return (copied, paths)
    } catch {
        for path in paths { try? FileManager.default.removeItem(atPath: path) }
        throw error
    }
}

private func eliteFinishPreserving(account: Account, entry: EliteExpiringMessageQueue.Entry) -> Signal<Bool, NoError> {
    return account.postbox.transaction { $0.getMessage(entry.messageId) }
    |> deliverOn(Queue.concurrentDefaultQueue())
    |> mapToSignal { message -> Signal<Bool, NoError> in
        guard let message, let attribute = message.attributes.first(where: { $0 is ElitePreservedMessageAttribute }) as? ElitePreservedMessageAttribute,
              attribute.state.pendingSave else {
            return account.postbox.transaction { transaction in
                eliteUpdateExpiringQueue(transaction) { $0.entries.removeAll { $0.messageId == entry.messageId } }
                return true
            }
        }
        return eliteFetchPreservedMedia(account: account, message: message, media: attribute.media)
        |> deliverOn(Queue.concurrentDefaultQueue())
        |> mapToSignal { fetched -> Signal<Bool, NoError> in
            guard fetched, let copy = try? eliteCopyPreservedMedia(media: attribute.media, mediaBox: account.postbox.mediaBox) else { return .single(false) }
            return account.postbox.transaction { transaction in
                guard let current = transaction.getMessage(entry.messageId),
                    let currentAttribute = current.attributes.first(where: { $0 is ElitePreservedMessageAttribute }) as? ElitePreservedMessageAttribute,
                    currentAttribute.state.token == attribute.state.token, currentAttribute.state.pendingSave else {
                    for path in copy.paths { try? FileManager.default.removeItem(atPath: path) }
                    eliteUpdateExpiringQueue(transaction) { $0.entries.removeAll { $0.messageId == entry.messageId } }
                    return true
                }
                // Enqueue the ordinary upload and commit its deduplication marker together.
                let messages: [(Bool, EnqueueMessage)]
                if copy.media.isEmpty {
                    messages = [(false, .message(text: currentAttribute.state.text, attributes: currentAttribute.contentAttributes,
                        inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil,
                        localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))]
                } else {
                    messages = copy.media.enumerated().map { index, media in
                        (false, .message(text: index == 0 ? currentAttribute.state.text : "", attributes: index == 0 ? currentAttribute.contentAttributes : [],
                            inlineStickers: [:], mediaReference: .standalone(media: media), threadId: nil, replyToMessageId: nil,
                            replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))
                    }
                }
                let saved = enqueueMessages(transaction: transaction, account: account, peerId: account.peerId,
                    messages: messages, disableAutoremove: true)
                guard saved.count == messages.count, saved.allSatisfy({ $0 != nil }) else {
                    transaction.deleteMessages(saved.compactMap { $0 }, forEachMedia: nil)
                    for path in copy.paths { try? FileManager.default.removeItem(atPath: path) }
                    return false
                }
                var state = currentAttribute.state
                state.snapshot = elitePreservedSnapshot(media: copy.media, attributes: currentAttribute.contentAttributes)
                state.pendingSave = false
                state.consumeOnSave = false
                eliteStorePreservedMessage(current, attribute: ElitePreservedMessageAttribute(state: state), transaction: transaction)
                eliteUpdateExpiringQueue(transaction) { $0.entries.removeAll { $0.messageId == entry.messageId } }
                if currentAttribute.state.consumeOnSave {
                    markMessageContentAsConsumedInteractively(transaction: transaction, eliteSettings: account.network.eliteSettings, messageId: entry.messageId)
                }
                return true
            }
        }
    }
}

func managedEliteExpiringMessages(account: Account) -> Signal<Void, NoError> {
    let clock = (Signal<Void, NoError>.single(())
        |> then(.complete() |> delay(30.0, queue: Queue.concurrentDefaultQueue()))) |> restart
    return combineLatest(account.postbox.preferencesView(keys: [PreferencesKeys.eliteExpiringMessageQueue]), clock)
    |> map { view, _ -> EliteExpiringMessageQueue.Entry? in
        let queue = view.values[PreferencesKeys.eliteExpiringMessageQueue]?.get(EliteExpiringMessageQueue.self) ?? EliteExpiringMessageQueue()
        let now = Int32(Date().timeIntervalSince1970)
        return queue.entries.first { $0.retryAt <= now }
    }
    |> distinctUntilChanged
    |> mapToSignal { [weak account] entry -> Signal<Void, NoError> in
        guard let entry, let account else { return .complete() }
        return eliteFinishPreserving(account: account, entry: entry)
        |> mapToSignal { saved -> Signal<Void, NoError> in
            guard !saved else { return .complete() }
            return account.postbox.transaction { transaction in
                eliteUpdateExpiringQueue(transaction) { queue in
                    if let index = queue.entries.firstIndex(where: { $0.messageId == entry.messageId }) {
                        queue.entries[index].retryAt = Int32(Date().timeIntervalSince1970) + 60
                    }
                }
            }
        }
    }
}
