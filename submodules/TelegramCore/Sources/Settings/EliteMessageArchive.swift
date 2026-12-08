import Foundation

struct EliteRetainedMessageFilter {
    let incoming: Bool?
    let since: Int32?

    func matches(incoming: Bool, deletedAt: Int32) -> Bool {
        if let expected = self.incoming, expected != incoming { return false }
        if let since = self.since, deletedAt < since { return false }
        return true
    }
}

public struct EliteArchivedMessage: Codable, Equatable {
    public enum Kind: String { case edited, deleted }
    public let peerId: Int64
    public let namespace: Int32
    public let messageId: Int32
    public let sentAt: Int32
    public let capturedAt: Int32
    public let chat: String
    public let author: String
    public let text: String
    public let kind: Kind
    public let authorId: Int64?
    public let threadId: Int64?
    public let snapshot: Data?
    public let versionAt: Int32?
    public let incoming: Bool

    public init(peerId: Int64, namespace: Int32, messageId: Int32, sentAt: Int32, capturedAt: Int32, chat: String, author: String, text: String, kind: Kind, authorId: Int64? = nil, threadId: Int64? = nil, snapshot: Data? = nil, versionAt: Int32? = nil, incoming: Bool = true) {
        self.peerId = peerId; self.namespace = namespace; self.messageId = messageId
        self.sentAt = sentAt; self.capturedAt = capturedAt
        self.chat = String(chat.prefix(256)); self.author = String(author.prefix(256))
        self.text = String(text.prefix(16_384)); self.kind = kind
        self.authorId = authorId; self.threadId = threadId
        self.snapshot = snapshot.flatMap { $0.count <= 2 * 1024 * 1024 ? $0 : nil }
        self.versionAt = versionAt
        self.incoming = incoming
    }

    private enum CodingKeys: String, CodingKey {
        case peerId, namespace, messageId, sentAt, capturedAt, chat, author, text, kind, authorId, threadId, snapshot, versionAt, incoming
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = try container.decode(String.self, forKey: .kind)
        guard let kind = Kind(rawValue: rawKind) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Unknown archive record kind")
        }
        self.init(
            peerId: try container.decode(Int64.self, forKey: .peerId),
            namespace: try container.decode(Int32.self, forKey: .namespace),
            messageId: try container.decode(Int32.self, forKey: .messageId),
            sentAt: try container.decode(Int32.self, forKey: .sentAt),
            capturedAt: try container.decode(Int32.self, forKey: .capturedAt),
            chat: try container.decode(String.self, forKey: .chat),
            author: try container.decode(String.self, forKey: .author),
            text: try container.decode(String.self, forKey: .text), kind: kind,
            authorId: try container.decodeIfPresent(Int64.self, forKey: .authorId),
            threadId: try container.decodeIfPresent(Int64.self, forKey: .threadId),
            snapshot: try container.decodeIfPresent(Data.self, forKey: .snapshot),
            versionAt: try container.decodeIfPresent(Int32.self, forKey: .versionAt),
            incoming: try container.decodeIfPresent(Bool.self, forKey: .incoming) ?? true
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.peerId, forKey: .peerId)
        try container.encode(self.namespace, forKey: .namespace)
        try container.encode(self.messageId, forKey: .messageId)
        try container.encode(self.sentAt, forKey: .sentAt)
        try container.encode(self.capturedAt, forKey: .capturedAt)
        try container.encode(self.chat, forKey: .chat)
        try container.encode(self.author, forKey: .author)
        try container.encode(self.text, forKey: .text)
        // Postbox's adapted encoder/decoder deliberately traps for single-value
        // containers. Synthesized Codable for a raw-value enum uses that path.
        // Encode the primitive String through the keyed container instead.
        try container.encode(self.kind.rawValue, forKey: .kind)
        try container.encodeIfPresent(self.authorId, forKey: .authorId)
        try container.encodeIfPresent(self.threadId, forKey: .threadId)
        try container.encodeIfPresent(self.snapshot, forKey: .snapshot)
        try container.encodeIfPresent(self.versionAt, forKey: .versionAt)
        try container.encode(self.incoming, forKey: .incoming)
    }
}

/// Stored in the owning account's Postbox preferences, not the disposable media cache.
public struct EliteMessageArchive: Codable, Equatable {
    private var settingsVersion: Int32 = 1
    public var saveEdits: Bool = true
    public var saveDeleted: Bool = true
    public var records: [EliteArchivedMessage] = []
    public init() {}

    private enum CodingKeys: String, CodingKey { case settingsVersion, saveEdits, saveDeleted, records }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int32.self, forKey: .settingsVersion) ?? 0
        // Enable automatic retention once for existing installations too. A later
        // explicit opt-out is encoded with v1 and remains an opt-out after relaunch.
        self.saveEdits = version < 1 ? true : (try container.decodeIfPresent(Bool.self, forKey: .saveEdits) ?? true)
        self.saveDeleted = version < 1 ? true : (try container.decodeIfPresent(Bool.self, forKey: .saveDeleted) ?? true)
        self.records = try container.decodeIfPresent([EliteArchivedMessage].self, forKey: .records) ?? []
    }

    @discardableResult
    public mutating func append(_ record: EliteArchivedMessage, explicitLocalEdit: Bool = false) -> Bool {
        guard (!record.text.isEmpty || record.snapshot != nil), (record.kind == .edited ? (explicitLocalEdit || self.saveEdits) : self.saveDeleted) else { return false }
        // Duplicate delivery of the same server update must not duplicate a revision.
        if let last = self.records.last(where: { $0.peerId == record.peerId && $0.namespace == record.namespace && $0.messageId == record.messageId }),
            last.text == record.text && last.snapshot == record.snapshot && last.kind == record.kind { return false }
        self.records.append(record)
        var bytes = self.records.reduce(0) { $0 + $1.text.utf8.count + $1.author.utf8.count + $1.chat.utf8.count + ($1.snapshot?.count ?? 0) + 128 }
        var removeCount = 0
        while self.records.count - removeCount > 2_000 || bytes > 4 * 1024 * 1024 {
            let old = self.records[removeCount]
            bytes -= old.text.utf8.count + old.author.utf8.count + old.chat.utf8.count + (old.snapshot?.count ?? 0) + 128
            removeCount += 1
        }
        if removeCount > 0 { self.records.removeFirst(removeCount) }
        return true
    }
}
