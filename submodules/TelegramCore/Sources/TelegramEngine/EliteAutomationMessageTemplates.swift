import Foundation
import Postbox
import SwiftSignalKit

/// Templates are not Postbox messages and never enter PendingMessageManager while being composed.
/// Metadata uses the real Postbox media/attribute codings, with asset copies beside the account cache.
public final class EliteAutomationMessageTemplateStore {
    private let account: Account
    private let directory: URL
    private let lock = NSRecursiveLock()
    private let queue = Queue(name: "EliteMessageTemplates")
    private let changesPipe = ValuePipe<String>()
    public var changes: Signal<String, NoError> { self.changesPipe.signal() }

    public init(account: Account) {
        self.account = account
        self.directory = eliteMessageTemplatesDirectory(accountBasePath: account.basePath)
    }

    private func file(_ id: String) throws -> URL {
        guard let uuid = UUID(uuidString: id) else { throw EliteAutomationTemplateError.invalid }
        return self.directory.appendingPathComponent(uuid.uuidString.lowercased() + ".json")
    }
    private func assets(_ id: String) throws -> URL {
        guard let uuid = UUID(uuidString: id) else { throw EliteAutomationTemplateError.invalid }
        return self.directory.appendingPathComponent(uuid.uuidString.lowercased(), isDirectory: true)
    }
    private func write(_ template: EliteAutomationMessageTemplate) throws {
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(template).write(to: try self.file(template.id), options: .atomic)
        self.changesPipe.putNext(template.id)
    }
    public func templates() throws -> [EliteAutomationMessageTemplate] {
        self.lock.lock(); defer { self.lock.unlock() }
        guard FileManager.default.fileExists(atPath: self.directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { try self.load(id: $0.deletingPathExtension().lastPathComponent) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    public func create(name: String) throws -> EliteAutomationMessageTemplate {
        self.lock.lock(); defer { self.lock.unlock() }
        let template = EliteAutomationMessageTemplate(id: UUID().uuidString.lowercased(), name: name, messages: [])
        try self.write(template)
        return template
    }
    public func load(id: String) throws -> EliteAutomationMessageTemplate {
        self.lock.lock(); defer { self.lock.unlock() }
        let url = try self.file(id)
        guard FileManager.default.fileExists(atPath: url.path) else { throw EliteAutomationTemplateError.missing }
        let value = try JSONDecoder().decode(EliteAutomationMessageTemplate.self, from: Data(contentsOf: url))
        try value.validate(expectedId: id)
        return value
    }
    public func rename(id: String, name: String) throws {
        self.lock.lock(); defer { self.lock.unlock() }
        var value = try self.load(id: id); value.name = name; try self.write(value)
    }
    public func delete(id: String) throws {
        self.lock.lock(); defer { self.lock.unlock() }
        try FileManager.default.removeItem(at: self.file(id))
        let assets = try self.assets(id)
        if FileManager.default.fileExists(atPath: assets.path) { try FileManager.default.removeItem(at: assets) }
        self.changesPipe.putNext(id)
    }
    public func removeMessages(id: String, messageIds: [Int32]) throws {
        self.lock.lock(); defer { self.lock.unlock() }
        var value = try self.load(id: id)
        let removed = value.messages.filter { messageIds.contains($0.id) }
        value.messages.removeAll { messageIds.contains($0.id) }
        try self.write(value)
        self.removeAssets(templateId: id, items: removed)
    }
    public func reorder(id: String, messageIds: [Int32]) throws {
        self.lock.lock(); defer { self.lock.unlock() }
        var value = try self.load(id: id)
        guard Set(messageIds) == Set(value.messages.map(\.id)), messageIds.count == value.messages.count else { throw EliteAutomationTemplateError.invalid }
        let byId = Dictionary(uniqueKeysWithValues: value.messages.map { ($0.id, $0) })
        value.messages = messageIds.compactMap { byId[$0] }
        try self.write(value)
    }

    private func removeAssets(templateId: String, items: [EliteAutomationMessageTemplate.Item]) {
        guard let directory = try? self.assets(templateId) else { return }
        for name in Set(items.flatMap(\.assets)) where UUID(uuidString: name) != nil {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Materializes local photo-library/video resources through Telegram's existing conversion path.
    /// That path only fetches/converts bytes; this method never invokes uploads or enqueueMessages.
    public func append(id: String, messages: [EnqueueMessage], replacingMessageId: Int32? = nil) -> Signal<EliteAutomationMessageTemplate, EliteAutomationTemplateError> {
        guard !messages.isEmpty else { return .fail(.invalid) }
        let prepared = messages.map(self.materialize)
        return (combineLatest(prepared) |> castError(EliteAutomationTemplateError.self) |> deliverOn(self.queue))
        |> mapToSignal { prepared -> Signal<EliteAutomationMessageTemplate, EliteAutomationTemplateError> in
            self.lock.lock(); defer { self.lock.unlock() }
            var created: [EliteAutomationMessageTemplate.Item] = []
            do {
                guard prepared.allSatisfy({ $0 != nil }), replacingMessageId == nil || prepared.count == 1 else { throw EliteAutomationTemplateError.unsupported }
                var value = try self.load(id: id)
                let oldItems = value.messages.filter { $0.id == replacingMessageId }
                if replacingMessageId != nil && oldItems.isEmpty { throw EliteAutomationTemplateError.missing }
                for case let message? in prepared {
                    let itemId = replacingMessageId ?? value.nextId
                    guard itemId > 0, itemId < Int32.max - 1000 else { throw EliteAutomationTemplateError.invalid }
                    let item = try self.capture(message, id: itemId, templateId: id)
                    created.append(item)
                    if let index = value.messages.firstIndex(where: { $0.id == itemId }) { value.messages[index] = item } else { value.messages.append(item); value.nextId += 1 }
                }
                try self.write(value)
                self.removeAssets(templateId: id, items: oldItems)
                return .single(value)
            } catch {
                self.removeAssets(templateId: id, items: created)
                return .fail((error as? EliteAutomationTemplateError) ?? .storage(error.localizedDescription))
            }
        }
    }

    private func materialize(_ message: EnqueueMessage) -> Signal<EnqueueMessage?, NoError> {
        guard case let .message(text, attributes, inlineStickers, media, _, _, _, groupingKey, _, _) = message,
            !attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) else { return .single(nil) }
        var references: [MediaId: AnyMediaReference] = [:]
        func collect(_ value: Media, reference: AnyMediaReference? = nil) {
            if (value is TelegramMediaImage || value is TelegramMediaFile), let id = value.id {
                references[id] = reference ?? .standalone(media: value)
            }
        }
        if let media { collect(media.media, reference: media) }
        for value in inlineStickers.values { collect(value) }
        for case let rich as RichTextMessageAttribute in attributes {
            for value in rich.instantPage.rawMedia.values { collect(value) }
            if let full = rich.fullInstantPage { for value in full.rawMedia.values { collect(value) } }
        }
        let keys = Array(references.keys)
        let converted: [Signal<AnyMediaReference?, NoError>] = keys.compactMap { key in
            guard let media = references[key] else { return nil }
            guard let transform = self.account.transformOutgoingMessageMedia else { return .single(media) }
            return Signal<AnyMediaReference?, NoError> { subscriber in
                var emitted = false
                return transform(self.account.postbox, self.account.network, media, false).start(next: { value in
                    // nil means that native conversion did not need to replace the media.
                    emitted = true; subscriber.putNext(value ?? media)
                }, completed: {
                    if !emitted { subscriber.putNext(media) }; subscriber.putCompletion()
                })
            } |> take(1) |> timeout(120, queue: self.queue, alternate: .single(nil))
        }
        let signal: Signal<[AnyMediaReference?], NoError> = converted.isEmpty ? .single([]) : combineLatest(converted)
        return signal |> map { results -> EnqueueMessage? in
            guard results.allSatisfy({ $0 != nil }) else { return nil }
            var resolved: [MediaId: Media] = [:]
            for (index, value) in results.enumerated() { resolved[keys[index]] = value?.media }
            func updated(_ value: Media) -> Media { value.id.flatMap { resolved[$0] } ?? value }
            func page(_ value: InstantPage) -> InstantPage {
                InstantPage(blocks: value.blocks, rawMedia: value.rawMedia.mapValues(updated), isComplete: value.isComplete, rtl: value.rtl, url: value.url, views: value.views, noAnimatePaths: value.noAnimatePaths)
            }
            let updatedAttributes: [MessageAttribute] = attributes.map { attribute in
                if let rich = attribute as? RichTextMessageAttribute { return RichTextMessageAttribute(instantPage: page(rich.instantPage), fullInstantPage: rich.fullInstantPage.map(page)) }
                return attribute
            }
            return .message(text: text, attributes: updatedAttributes, inlineStickers: inlineStickers.mapValues(updated), mediaReference: media.map { $0.withUpdatedMedia(updated($0.media)) }, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: groupingKey, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        }
    }

    private func capture(_ message: EnqueueMessage, id: Int32, templateId: String) throws -> EliteAutomationMessageTemplate.Item {
        guard case let .message(text, inputAttributes, inlineStickers, mediaReference, _, _, _, groupingKey, _, _) = message else { throw EliteAutomationTemplateError.unsupported }
        let directory = try self.assets(templateId)
        var paths: [String] = []
        func copy(_ media: Media) throws -> Media {
            if media is TelegramMediaImage || media is TelegramMediaFile {
                let copied = try eliteCopyPreservedMedia(media: [media], mediaBox: self.account.postbox.mediaBox, destinationDirectory: directory.path, preserveMediaIds: true)
                paths.append(contentsOf: copied.paths)
                guard let result = copied.media.first else { throw EliteAutomationTemplateError.unavailableMedia }
                return result
            }
            if media is TelegramMediaContact { return media }
            if let map = media as? TelegramMediaMap, map.liveBroadcastingTimeout == nil { return map }
            throw EliteAutomationTemplateError.unsupported
        }
        func page(_ value: InstantPage) throws -> InstantPage {
            let media = try value.rawMedia.mapValues(copy)
            return InstantPage(blocks: value.blocks, rawMedia: media, isComplete: value.isComplete, rtl: value.rtl, url: value.url, views: value.views, noAnimatePaths: value.noAnimatePaths)
        }
        do {
            var attributes: [MessageAttribute] = []
            for attribute in inputAttributes {
                if let rich = attribute as? RichTextMessageAttribute {
                    attributes.append(RichTextMessageAttribute(instantPage: try page(rich.instantPage), fullInstantPage: try rich.fullInstantPage.map(page)))
                } else if attribute is TextEntitiesMessageAttribute || attribute is MediaSpoilerMessageAttribute || attribute is InvertMediaMessageAttribute || attribute is WebpagePreviewMessageAttribute {
                    attributes.append(attribute)
                }
            }
            let media = try mediaReference.map { try copy($0.media) }
            let encoder = PostboxEncoder()
            encoder.encodeGenericObjectArray(attributes, forKey: "attributes")
            encoder.encodeGenericObjectArray(media.map { [$0] } ?? [], forKey: "media")
            encoder.encodeGenericObjectArray(try inlineStickers.values.map(copy), forKey: "emoji")
            return .init(id: id, text: text, content: encoder.makeData(), groupingKey: groupingKey, assets: paths.map { URL(fileURLWithPath: $0).lastPathComponent })
        } catch {
            for path in paths { try? FileManager.default.removeItem(atPath: path) }
            throw error
        }
    }

    private func contents(_ item: EliteAutomationMessageTemplate.Item) -> (attributes: [MessageAttribute], media: [Media], emoji: [MediaId: Media]) {
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: item.content))
        let attributes = decoder.decodeObjectArrayForKey("attributes").compactMap { $0 as? MessageAttribute }
        let media = decoder.decodeObjectArrayForKey("media").compactMap { $0 as? Media }
        let emoji = decoder.decodeObjectArrayForKey("emoji").compactMap { $0 as? TelegramMediaFile }
        return (attributes, media, Dictionary(uniqueKeysWithValues: emoji.map { ($0.fileId, $0 as Media) }))
    }

    public func history(id: String) -> Signal<EngineRawMessageHistoryView, EliteAutomationTemplateError> {
        let template: EliteAutomationMessageTemplate
        do { template = try self.load(id: id) } catch { return .fail((error as? EliteAutomationTemplateError) ?? .storage(error.localizedDescription)) }
        return self.account.postbox.transaction { transaction -> MessageHistoryView in
            let author = transaction.getPeer(self.account.peerId)
            var peers = SimpleDictionary<PeerId, Peer>()
            if let author { peers[author.id] = author }
            let entries = template.messages.enumerated().map { index, item -> MessageHistoryEntry in
                let content = self.contents(item)
                var messagePeers = peers
                for id in Set(content.attributes.flatMap(\.associatedPeerIds) + content.media.flatMap(\.peerIds)) {
                    if let peer = transaction.getPeer(id) { messagePeers[id] = peer }
                }
                var version = Hasher(); version.combine(item.content); version.combine(item.text); version.combine(index)
                let message = Message(stableId: UInt32(item.id), stableVersion: UInt32(truncatingIfNeeded: version.finalize()), id: MessageId(peerId: self.account.peerId, namespace: Namespaces.Message.Local, id: item.id), globallyUniqueId: nil, groupingKey: item.groupingKey, groupInfo: nil, threadId: nil, timestamp: Int32(clamping: Int(Date().timeIntervalSince1970) - template.messages.count + index), flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: item.text, attributes: content.attributes, media: content.media, peers: messagePeers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: content.emoji, associatedThreadInfo: nil, associatedStories: [:])
                return MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: true))
            }
            return MessageHistoryView(tag: nil, namespaces: .just([Namespaces.Message.Local]), entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
        } |> castError(EliteAutomationTemplateError.self)
    }

    /// The only method here that sends. Native pending-message handling owns permissions, media upload,
    /// FLOOD_WAIT and delivery. Returning ids means queued, not delivered. The runtime owns deduplication.
    public func send(id: String, peerId: EnginePeer.Id, onEnqueued: (([EngineMessage.Id]) -> Bool)? = nil) -> Signal<[EngineMessage.Id], EliteAutomationTemplateError> {
        let template: EliteAutomationMessageTemplate
        do { template = try self.load(id: id) } catch { return .fail((error as? EliteAutomationTemplateError) ?? .storage(error.localizedDescription)) }
        guard !template.messages.isEmpty, peerId.namespace != Namespaces.Peer.SecretChat,
            self.account.network.eliteSettings.nextDelivery(peerId: peerId.toInt64()) == "normal" else { return .fail(.unsupported) }
        guard let assets = try? self.assets(id), template.messages.flatMap(\.assets).allSatisfy({ FileManager.default.fileExists(atPath: assets.appendingPathComponent($0).path) }) else { return .fail(.unavailableMedia) }
        var groups: [Int64: Int64] = [:]
        let messages = template.messages.map { item -> EnqueueMessage in
            let content = self.contents(item)
            let groupingKey = item.groupingKey.map { key -> Int64 in
                if let value = groups[key] { return value }; let value = Int64.random(in: 1 ... Int64.max); groups[key] = value; return value
            }
            return .message(text: item.text, attributes: content.attributes, inlineStickers: content.emoji, mediaReference: content.media.first.map { .standalone(media: $0) }, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: groupingKey, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        }
        return self.account.postbox.transaction { transaction -> [MessageId]? in
            guard transaction.getPeer(peerId) != nil else { return nil }
            let cached = transaction.getPeerCachedData(peerId: peerId)
            guard (cached as? CachedUserData)?.sendPaidMessageStars == nil, (cached as? CachedChannelData)?.sendPaidMessageStars == nil else { return nil }
            let ids = enqueueMessages(transaction: transaction, account: self.account, peerId: peerId, messages: messages.map { (false, $0) }).compactMap { $0 }
            guard ids.count == messages.count else { transaction.deleteMessages(ids, forEachMedia: nil); return nil }
            guard onEnqueued?(ids) != false else { transaction.deleteMessages(ids, forEachMedia: nil); return nil }
            return ids
        } |> castError(EliteAutomationTemplateError.self) |> mapToSignal { ids -> Signal<[EngineMessage.Id], EliteAutomationTemplateError> in
            guard let ids, ids.count == messages.count else { return .fail(.unsupported) }
            return .single(ids)
        }
    }
}
