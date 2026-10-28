import Foundation

struct EliteReplyQueue: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let peer: Int64
        let id: Int32
    }
    var entries: [Entry] = []
}

enum EliteReplyTrigger {
    static func matches(incomingId: Int32, incomingTimestamp: Int32, afterId: Int32, createdAt: Int32) -> Bool {
        return incomingId > afterId && incomingTimestamp >= createdAt
    }
}
