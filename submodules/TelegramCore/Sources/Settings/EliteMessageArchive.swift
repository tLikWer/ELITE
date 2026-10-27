import Foundation

public struct EliteArchivedMessage: Codable, Equatable {
    public enum Kind: String, Codable { case edited, deleted }
    public let peerId: Int64
    public let namespace: Int32
    public let messageId: Int32
    public let sentAt: Int32
    public let capturedAt: Int32
    public let chat: String
    public let author: String
    public let text: String
    public let kind: Kind

    public init(peerId: Int64, namespace: Int32, messageId: Int32, sentAt: Int32, capturedAt: Int32, chat: String, author: String, text: String, kind: Kind) {
        self.peerId = peerId; self.namespace = namespace; self.messageId = messageId
        self.sentAt = sentAt; self.capturedAt = capturedAt
        self.chat = String(chat.prefix(256)); self.author = String(author.prefix(256))
        self.text = String(text.prefix(16_384)); self.kind = kind
    }
}

/// Stored in the owning account's Postbox preferences, not the disposable media cache.
public struct EliteMessageArchive: Codable, Equatable {
    public var saveEdits: Bool = true
    public var saveDeleted: Bool = true
    public var records: [EliteArchivedMessage] = []
    public init() {}

    @discardableResult
    public mutating func append(_ record: EliteArchivedMessage) -> Bool {
        guard !record.text.isEmpty, (record.kind == .edited ? self.saveEdits : self.saveDeleted) else { return false }
        // Duplicate delivery of the same server update must not duplicate a revision.
        if let last = self.records.last(where: { $0.peerId == record.peerId && $0.namespace == record.namespace && $0.messageId == record.messageId }),
            last.text == record.text && last.kind == record.kind { return false }
        self.records.append(record)
        var bytes = self.records.reduce(0) { $0 + $1.text.utf8.count + $1.author.utf8.count + $1.chat.utf8.count + 128 }
        var removeCount = 0
        while self.records.count - removeCount > 2_000 || bytes > 4 * 1024 * 1024 {
            let old = self.records[removeCount]
            bytes -= old.text.utf8.count + old.author.utf8.count + old.chat.utf8.count + 128
            removeCount += 1
        }
        if removeCount > 0 { self.records.removeFirst(removeCount) }
        return true
    }
}
