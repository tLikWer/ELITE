import Foundation

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

/// Compile with the actual production Postbox codecs, not a JSON encoder or mock.
/// This is the same keyed payload path used by PreferencesEntry.init/get.
private func persisted(_ archive: EliteMessageArchive) -> EliteMessageArchive {
    let encoder = PostboxEncoder()
    encoder.encode(archive, forKey: "_")
    let data = encoder.makeData()
    let decoder = PostboxDecoder(buffer: MemoryBuffer(data: data))
    guard let decoded = decoder.decode(EliteMessageArchive.self, forKey: "_") else {
        fatalError("Archive could not be read from real Postbox bytes")
    }
    expect(decoded == archive, "Postbox must preserve every archive field")
    return decoded
}

private struct LegacyArchiveSettings: Codable {
    let saveEdits: Bool
    let saveDeleted: Bool
    let records: [EliteArchivedMessage]
}

@main
struct EliteArchivePostboxTests {
    static func main() throws {
        let oneDay = EliteRetainedMessageFilter(incoming: true, since: 86400)
        expect(oneDay.matches(incoming: true, deletedAt: 86400), "Deletion exactly at the time boundary is included")
        expect(!oneDay.matches(incoming: true, deletedAt: 86399), "Older deletion is excluded")
        expect(!oneDay.matches(incoming: false, deletedAt: 86401), "Incoming filter excludes my messages")
        expect(EliteRetainedMessageFilter(incoming: false, since: nil).matches(incoming: false, deletedAt: 0), "Mine over all time includes old messages")
        expect(EliteRetainedMessageFilter(incoming: nil, since: nil).matches(incoming: true, deletedAt: 0), "No direction or time restriction")
        // Exercise the real comparison dependency as well as Codable persistence.
        let prefix = MemoryBuffer(data: Data([1]))
        let longer = MemoryBuffer(data: Data([1, 2]))
        let higher = MemoryBuffer(data: Data([2]))
        expect(prefix < longer && longer < higher, "MemoryBuffer compares prefixes and bytes")
        expect(!(prefix < prefix) && !(higher < longer), "MemoryBuffer comparison is strict")
        expect(ValueBoxKey(prefix) < ValueBoxKey(longer), "ValueBoxKey shares the production comparator")
        func record(_ id: Int32, text: String, kind: EliteArchivedMessage.Kind) -> EliteArchivedMessage {
            return EliteArchivedMessage(peerId: -1234567890123, namespace: 0, messageId: id, sentAt: 1780000000, capturedAt: 1780000010, chat: "Чат 🙂", author: "Автор", text: text, kind: kind)
        }
        for kind in [EliteArchivedMessage.Kind.edited, .deleted] {
            var first = EliteMessageArchive()
            first.append(record(1, text: "First saved record", kind: kind))
            expect(persisted(first).records.first?.kind == kind, "First edit and first deletion both persist")
        }
        var archive = persisted(EliteMessageArchive())
        expect(archive.saveEdits && archive.saveDeleted, "Retention is enabled on first launch")
        let legacyEncoder = PostboxEncoder()
        legacyEncoder.encode(LegacyArchiveSettings(saveEdits: false, saveDeleted: false, records: [record(42, text: "keep legacy history", kind: .edited)]), forKey: "_")
        let migrated = PostboxDecoder(buffer: MemoryBuffer(data: legacyEncoder.makeData())).decode(EliteMessageArchive.self, forKey: "_")!
        expect(migrated.saveEdits && migrated.saveDeleted && migrated.records.count == 1, "Upgrade enables retention once without dropping saved history")
        let emptySettings = try JSONDecoder().decode(EliteMessageArchive.self, from: Data("{}".utf8))
        expect(emptySettings.saveEdits && emptySettings.saveDeleted && emptySettings.records.isEmpty, "Missing settings migrate to enabled")
        archive.append(record(1, text: "Before first edit", kind: .edited))
        archive = persisted(archive) // First nonempty save crashed in the old implementation.
        archive.append(record(1, text: "Before second edit\n🙂 e\u{301}", kind: .edited))
        archive = persisted(archive)
        archive.append(record(1, text: "Deleted text", kind: .deleted))
        archive = persisted(archive)
        expect(archive.records.map { $0.kind } == [.edited, .edited, .deleted], "Both kinds survive storage")
        archive.saveEdits = false; archive.saveDeleted = false
        archive = persisted(archive)
        archive.records.removeAll()
        archive = persisted(archive)
        expect(!archive.saveEdits && !archive.saveDeleted && archive.records.isEmpty, "Clear and disabled preferences survive storage")

        let queue = EliteReplyQueue(entries: [.init(peer: 123, id: 7), .init(peer: -456, id: 8)])
        let encoder = PostboxEncoder()
        encoder.encode(queue, forKey: "_")
        let restored = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())).decode(EliteReplyQueue.self, forKey: "_")
        expect(restored == queue, "Reply queue survives the actual Postbox persistence codec")

        var accountB = EliteMessageArchive()
        for i in 0 ..< 2000 { accountB.append(record(Int32(i), text: "Message \(i)", kind: i % 2 == 0 ? .edited : .deleted)) }
        accountB = persisted(accountB)
        expect(accountB.records.count == 2000 && archive.records.isEmpty, "Full independent archives survive storage")

        // Preserve the previous field names and the literal strings used by JSON.
        let fixture = Data(#"{"peerId":1,"namespace":0,"messageId":2,"sentAt":3,"capturedAt":4,"chat":"c","author":"a","text":"t","kind":"deleted"}"#.utf8)
        let fromJSON = try JSONDecoder().decode(EliteArchivedMessage.self, from: fixture)
        expect(fromJSON.kind == .deleted, "Existing field schema stays compatible")
        expect(fromJSON.snapshot == nil && fromJSON.authorId == nil && fromJSON.threadId == nil, "Old records migrate without new fields")
        var mediaArchive = EliteMessageArchive()
        let snapshot = Data([0, 1, 2, 128, 255])
        let attachment = EliteArchivedMessage(peerId: 123, namespace: 0, messageId: 10, sentAt: 20, capturedAt: 30, chat: "Group", author: "Author", text: "", kind: .deleted, authorId: 456, threadId: 789, snapshot: snapshot, versionAt: 25, incoming: false)
        expect(mediaArchive.append(attachment), "A captionless attachment is retained")
        mediaArchive = persisted(mediaArchive)
        expect(mediaArchive.records.first?.versionAt == 25 && mediaArchive.records.first?.incoming == false, "Own versions retain their actual date and bubble direction")
        expect(mediaArchive.records.first?.snapshot == snapshot && mediaArchive.records.first?.threadId == 789, "Real Postbox preserves media snapshot bytes and topic routing")
        expect(!mediaArchive.append(attachment), "Repeated media deletion update is deduplicated")
        let changed = EliteArchivedMessage(peerId: 123, namespace: 0, messageId: 10, sentAt: 20, capturedAt: 31, chat: "Group", author: "Author", text: "", kind: .deleted, snapshot: Data([5]))
        expect(mediaArchive.append(changed), "Different media with unchanged caption is a different snapshot")
        var boundedMedia = EliteMessageArchive()
        for id in 0 ..< 6 {
            boundedMedia.append(EliteArchivedMessage(peerId: 1, namespace: 0, messageId: Int32(id), sentAt: 1, capturedAt: 2, chat: "", author: "", text: "", kind: .deleted, snapshot: Data(repeating: UInt8(id), count: 1024 * 1024)))
        }
        expect(boundedMedia.records.count == 3 && boundedMedia.records.last?.messageId == 5, "Media snapshots participate in the 4 MiB retention bound")
        expect(persisted(boundedMedia).records.count == 3, "Bounded media archive survives the real codec")
        let invalid = Data(String(decoding: fixture, as: UTF8.self).replacingOccurrences(of: "deleted", with: "unknown").utf8)
        expect((try? JSONDecoder().decode(EliteArchivedMessage.self, from: invalid)) == nil, "Invalid kind is rejected without a trap")
        print("PASS real Postbox archive codec: empty, first edit, repeated edits, deletion, clear, disabled settings, 2000 records and schema compatibility")
    }
}
