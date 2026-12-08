import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

@main
struct EliteContentToolsTests {
    static func main() throws {
        let unchanged = [
            "tg://resolve?domain=test&utm_source=x", "https://t.me/example?utm_source=x",
            "https://example.com/a?token=secret&utm_source=x", "https://example.com/a?X-Amz-Signature=secret&gclid=x",
            "https://example.com/a?signature=s&utm_source=x", "https://example.com/a?code=123&fbclid=x",
            "https://name:password@example.com/?utm_source=x", "https://example.com/?si=essential&ref=123",
            "https://example.com/path#utm_source=x", "not a URL", "file:///tmp/x?utm_source=x",
            "https://example.com/?utm_source=x&%74oken=s", "https://example.com/?oauth_nonce=n&gclid=x"
        ]
        for url in unchanged { expect(EliteContentTools.cleanURL(url) == url, "Must preserve authenticated, deep, unknown or invalid URL: \(url)") }
        let cases = [
            ("https://example.com/?utm_source=x&q=a%2Bb&q=two#chapter", "https://example.com/?q=a%2Bb&q=two#chapter"),
            ("https://example.com/?UTM_Campaign=x&fbclid=abc&item=7", "https://example.com/?item=7"),
            ("https://youtu.be/abc?si=tracker&t=32", "https://youtu.be/abc?t=32"),
            ("https://example.com/path?gclid=x", "https://example.com/path"),
            ("https://example.com/?utm_source=a%26token%3Db&item=7", "https://example.com/?item=7")
        ]
        for (input, output) in cases {
            expect(EliteContentTools.cleanURL(input) == output, "Clean only known tracking keys")
            expect(EliteContentTools.cleanURL(output) == output, "Cleaning must be idempotent")
        }
        let text = "🙂 https://example.com/?utm_source=x&a=1\nтекст https://youtu.be/abc?si=x&t=3"
        expect(EliteContentTools.cleanLinks(in: text) == "🙂 https://example.com/?a=1\nтекст https://youtu.be/abc?t=3", "UTF16 ranges and multiple links")
        expect(EliteContentTools.links(in: text).count == 2, "Link extraction")
        let phrases = EliteContentTools.filterPhrases("  РЕКЛАМА \n\n café\r\nhello world ")
        expect(phrases == ["РЕКЛАМА", "café", "hello world"], "Trim, CRLF and empty lines")
        expect(EliteContentTools.matches("Это реклама!", phrases: phrases), "Cyrillic matching")
        expect(EliteContentTools.matches("CAFE", phrases: phrases), "Diacritics and case")
        expect(!EliteContentTools.matches("hello, world", phrases: phrases), "Literal phrases, not a regex")
        expect(!EliteContentTools.matches("text", phrases: []), "Empty filter hides nothing")
        expect(EliteContentTools.filterPhrases(String(repeating: "x\n", count: 110)).count == 100, "Bound rule count")
        expect(EliteContentTools.filterPhrases(String(repeating: "🙂", count: 300))[0].count == 256, "Bound Unicode rule length")
        print("PASS URL preservation, idempotence, Unicode batches, extraction and phrase filtering")

        func record(_ id: Int32, peer: Int64 = 1, text: String = "old", kind: EliteArchivedMessage.Kind = .edited) -> EliteArchivedMessage {
            return EliteArchivedMessage(peerId: peer, namespace: 0, messageId: id, sentAt: 1, capturedAt: 2, chat: "chat", author: "author", text: text, kind: kind)
        }
        var archive = EliteMessageArchive()
        archive.append(record(1)); archive.append(record(1))
        expect(archive.records.count == 1, "Duplicate update does not duplicate a revision")
        archive.append(record(1, text: "new")); archive.append(record(1, text: "old"))
        expect(archive.records.count == 3, "Returning to an earlier value is a new revision")
        archive.append(record(1, kind: .deleted)); archive.append(record(1, peer: 2, kind: .deleted))
        expect(archive.records.count == 5, "Deletion and peer-local IDs stay distinct")
        archive.saveEdits = false; archive.append(record(2))
        archive.saveDeleted = false; archive.append(record(2, kind: .deleted))
        expect(archive.records.count == 5, "Both capture toggles are honored")
        let decoded = try JSONDecoder().decode(EliteMessageArchive.self, from: JSONEncoder().encode(archive))
        expect(decoded == archive, "JSON archive round trip (Postbox is tested separately)")
        var otherAccount = EliteMessageArchive(); otherAccount.append(record(5))
        expect(archive.records.count == 5 && otherAccount.records.count == 1, "Independent archive values")
        var manual = archive
        expect(manual.append(record(2), explicitLocalEdit: true), "Manual editing keeps an undoable version when automatic collection is off")
        expect(!manual.append(record(3)) && !manual.saveEdits && !manual.saveDeleted, "An explicit edit cannot change automatic collection settings")
        var bounded = EliteMessageArchive()
        for i in 0 ... 2000 { bounded.append(record(Int32(i))) }
        expect(bounded.records.count == 2000 && bounded.records.first?.messageId == 1, "Keep most recent 2000 records")
        bounded = EliteMessageArchive()
        for i in 0 ... 200 { bounded.append(record(Int32(i), text: String(repeating: "🙂", count: 16384))) }
        let bytes = bounded.records.reduce(0) { $0 + $1.text.utf8.count + $1.author.utf8.count + $1.chat.utf8.count + 128 }
        expect(bytes <= 4 * 1024 * 1024 && bounded.records.last?.messageId == 200 && bounded.records.count < 200, "Bound payload bytes, evict oldest")
        expect(record(1, text: String(repeating: "a", count: 20000)).text.count == 16384, "Bound a single record")
        print("PASS archive JSON round trip, duplicates, revisions, toggles, account values and retention limits")
    }
}
