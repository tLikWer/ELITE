import Foundation
import Postbox
import SwiftSignalKit

private func eliteRevisionContentAllowed(_ flags: StoreMessageFlags, _ attributes: [MessageAttribute], _ media: [Media]) -> Bool {
    return !flags.contains(.CopyProtected) &&
        !attributes.contains { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute || $0 is ElitePreservedMessageAttribute } &&
        media.allSatisfy { $0 is TelegramMediaImage || $0 is TelegramMediaFile || $0 is TelegramMediaWebpage }
}

func eliteCanOverlayMessage(_ message: Message) -> Bool {
    return message.id.namespace == Namespaces.Message.Cloud && message.id.peerId.namespace != Namespaces.Peer.SecretChat &&
        message.peers[message.id.peerId]?.isCopyProtectionEnabled != true &&
        eliteRevisionContentAllowed(StoreMessageFlags(message.flags), message.attributes, message.media)
}

private func editorAttribute(_ attribute: MessageAttribute) -> Bool {
    return attribute is TextEntitiesMessageAttribute || attribute is RichTextMessageAttribute
}

/// The device's chosen revision. Postbox retains the message identity and server-owned attributes.
final class EliteLocalRevisionAttribute: MessageContentOverrideAttribute {
    let text: String
    let date: Int32
    let media: [Media]
    let formatting: [MessageAttribute]

    init(text: String, date: Int32, media: [Media], formatting: [MessageAttribute]) {
        self.text = text
        self.date = date
        self.media = media
        self.formatting = formatting.filter(editorAttribute)
    }

    convenience init(decoder: PostboxDecoder) {
        let media: [PostboxCoding] = decoder.decodeObjectArrayForKey("m")
        let attributes: [PostboxCoding] = decoder.decodeObjectArrayForKey("a")
        self.init(text: decoder.decodeStringForKey("t", orElse: ""), date: decoder.decodeInt32ForKey("d", orElse: 0), media: media.compactMap { $0 as? Media }, formatting: attributes.compactMap { $0 as? MessageAttribute })
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.text, forKey: "t")
        encoder.encodeInt32(self.date, forKey: "d")
        encoder.encodeGenericObjectArray(self.media, forKey: "m")
        encoder.encodeGenericObjectArray(self.formatting, forKey: "a")
    }

    func permitsContentOverride(flags: StoreMessageFlags, attributes: [MessageAttribute], media: [Media]) -> Bool {
        return eliteRevisionContentAllowed(flags, attributes, media)
    }

    var storedContent: (text: String, media: [Media], tags: MessageTags) {
        let entities = self.formatting.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities
        return (self.text, self.media, tagsForStoreMessage(incoming: false, attributes: self.formatting, media: self.media, textEntities: entities, isPinned: false).0)
    }

    func mergedContentTags(_ tags: MessageTags) -> MessageTags {
        let contentTags: MessageTags = [.photoOrVideo, .photo, .video, .file, .music, .gif, .voice, .voiceOrInstantVideo, .roundVideo, .webPage]
        return tags.subtracting(contentTags).union(self.storedContent.tags)
    }
}

func eliteMergeLocalRevision(previous: [MessageAttribute], updated: inout [MessageAttribute]) {
    guard let revision = (updated.first { $0 is EliteLocalRevisionAttribute } ?? previous.first { $0 is EliteLocalRevisionAttribute }) as? EliteLocalRevisionAttribute else { return }
    updated.removeAll { editorAttribute($0) || $0 is EditedMessageAttribute || $0 is EliteLocalRevisionAttribute }
    updated.append(revision)
    updated.append(contentsOf: revision.formatting)
    updated.append(EditedMessageAttribute(date: revision.date, isHidden: false))
}

func applyEliteRevision(transaction: Transaction, message: Message, text: String, formatting: [MessageAttribute], media: [Media]) -> Bool {
    guard eliteCanOverlayMessage(message), transaction.getPeer(message.id.peerId)?.isCopyProtectionEnabled != true else { return false }
    if let cached = transaction.getPeerCachedData(peerId: message.id.peerId) as? CachedUserData,
       cached.flags.contains(.copyProtectionEnabled) || cached.flags.contains(.myCopyProtectionEnabled) { return false }
    var history = EliteMessageArchiveCaptureState()
    guard eliteCaptureMessage(message, kind: .edited, transaction: transaction, archive: &history, explicitLocalEdit: true) else { return false }
    let revision = EliteLocalRevisionAttribute(text: text, date: Int32(Date().timeIntervalSince1970), media: media, formatting: formatting)
    transaction.updateMessage(message.id, update: { current in
        let attributes = current.attributes.filter { !($0 is EliteLocalRevisionAttribute) } + [revision]
        return .update(storeMessageRewritingCurrent(current).withUpdatedAttributes(attributes))
    })
    history.save(transaction: transaction)
    return true
}

public extension EngineMessage {
    var eliteCanEditLocally: Bool { eliteCanOverlayMessage(self._asMessage()) }
}

public extension TelegramEngine.Messages {
    func eliteEditLocally(id: EngineMessage.Id, text: String, entities: [MessageTextEntity], richText: RichTextMessageAttribute?, inlineStickers: [Int64: TelegramMediaFile]) -> Signal<Bool, NoError> {
        return self.account.postbox.transaction { transaction in
            guard let message = transaction.getMessage(id), message.flags.contains(.Incoming), eliteCanOverlayMessage(message) else { return false }
            var formatting: [MessageAttribute] = []
            if let richText { formatting.append(richText) }
            else if !entities.isEmpty { formatting.append(TextEntitiesMessageAttribute(entities: entities)) }
            if message.text == text && eliteArchiveContentAttributes(message.attributes) == eliteArchiveContentAttributes(formatting) { return true }
            let media = message.media.filter { attachment in
                guard let webpage = attachment as? TelegramMediaWebpage, message.text != text else { return true }
                guard case let .Loaded(content) = webpage.content else { return false }
                return text.contains(content.url) || entities.contains { entity in
                    if case let .TextUrl(url) = entity.type { return url == content.url }
                    return false
                }
            }
            let applied = applyEliteRevision(transaction: transaction, message: message, text: text, formatting: formatting, media: media)
            if applied {
                for file in inlineStickers.values { transaction.storeMediaIfNotPresent(media: file) }
            }
            return applied
        }
    }

    func eliteReplaceLocalAttachment(id: EngineMessage.Id, with replacement: EngineMedia) -> Signal<Bool, NoError> {
        return self.account.postbox.transaction { transaction in
            let media = replacement._asMedia()
            guard media is TelegramMediaFile || media is TelegramMediaImage,
                  let current = transaction.getMessage(id), current.flags.contains(.Incoming),
                  current.media.count == 1, current.media[0] is TelegramMediaImage || current.media[0] is TelegramMediaFile else { return false }
            return applyEliteRevision(transaction: transaction, message: current, text: current.text, formatting: current.attributes.filter(editorAttribute), media: [media])
        }
    }

    func eliteApplyLocalRevision(_ item: EliteMessageHistoryItem) -> Signal<Bool, NoError> {
        return self.account.postbox.transaction { transaction in
            guard item.sourceAccount == self.account.id, item.canApplyLocally, let record = item.record, record.kind == .edited,
                  let archive = transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self),
                  archive.records.contains(record), let message = transaction.getMessage(item.message.id),
                  record.snapshot != nil || message.media.isEmpty else { return false }
            let snapshot = item.message._asMessage()
            return applyEliteRevision(transaction: transaction, message: message, text: snapshot.text, formatting: snapshot.attributes.filter(editorAttribute), media: snapshot.media)
        }
    }
}
