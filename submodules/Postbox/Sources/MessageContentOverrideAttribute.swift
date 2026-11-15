import Foundation

/// Content owned by the client that a later server refresh cannot replace.
/// The owning module merges the attribute and decides which message kinds use it.
public protocol MessageContentOverrideAttribute: MessageAttribute {
    var storedContent: (text: String, media: [Media], tags: MessageTags) { get }
}

func messageWithContentOverride(_ message: InternalStoreMessage, attributes: [MessageAttribute]) -> InternalStoreMessage {
    guard let attribute = attributes.first(where: { $0 is MessageContentOverrideAttribute }) as? MessageContentOverrideAttribute else {
        return message
    }
    let content = attribute.storedContent
    return InternalStoreMessage(id: message.id, customStableId: message.customStableId, timestamp: message.timestamp,
        globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId,
        flags: message.flags, tags: message.tags.union(content.tags), globalTags: message.globalTags,
        localTags: message.localTags, customTags: message.customTags, forwardInfo: message.forwardInfo,
        authorId: message.authorId, text: content.text, attributes: attributes, media: content.media)
}
