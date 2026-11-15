import Foundation
import XCTest
@testable import Postbox

private final class RetainedContentAttribute: MessageContentOverrideAttribute {
    let text: String
    let media: [Media]
    init(text: String, media: [Media]) { self.text = text; self.media = media }
    init(decoder: PostboxDecoder) {
        self.text = decoder.decodeStringForKey("t", orElse: "")
        self.media = decoder.decodeObjectArrayForKey("m").compactMap { $0 as? Media }
    }
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.text, forKey: "t")
        encoder.encodeGenericObjectArray(self.media, forKey: "m")
    }
    var storedContent: (text: String, media: [Media], tags: MessageTags) { (self.text, self.media, MessageTags(rawValue: 1)) }
}

final class MessageContentOverrideTests: XCTestCase {
    func testServerExpiryAndHistoryReloadKeepStoredMediaAndReferences() {
        declareEncodable(RetainedContentAttribute.self, f: { RetainedContentAttribute(decoder: $0) })
        let fixture = MessageHistoryTableFixture(name: "MessageContentOverrideTests", mergeAttributes: { previous, updated in
            if !updated.contains(where: { $0 is RetainedContentAttribute }), let saved = previous.first(where: { $0 is RetainedContentAttribute }) {
                updated.append(saved)
            }
        })
        defer { fixture.close() }
        let id = MessageHistoryTableFixture.messageId(peer: 100, id: 42)
        let otherId = MessageHistoryTableFixture.messageId(peer: 100, id: 43)
        let media = FixtureMedia(id: MediaId(namespace: 7, id: 901), label: "downloaded photo")
        let saved = RetainedContentAttribute(text: "caption", media: [media])
        let message = MessageHistoryTableFixture.storeMessage(id: id, timestamp: 1000, text: "caption", media: [media], flags: [.Incoming])
            .withUpdatedAttributes([saved])
        fixture.addMessages([message, MessageHistoryTableFixture.storeMessage(id: otherId, timestamp: 1001, media: [media])])
        XCTAssertEqual(fixture.referenceCount(media.id!), 2)
        let expired = MessageHistoryTableFixture.storeMessage(id: id, timestamp: 1000, text: "", media: [], flags: [.Incoming])
        fixture.updateMessage(id, message: expired)
        // A subsequent history fetch must not recreate the expired media either.
        fixture.addMessages([expired])
        fixture.transaction { table, _ in
            let stored = table.getMessage(MessageIndex(id: id, timestamp: 1000))!
            XCTAssertEqual(stored.text, "caption")
            XCTAssertTrue(stored.tags.contains(MessageTags(rawValue: 1)))
            XCTAssertTrue(stored.flags.contains(.Incoming))
            let actual = table.renderMessageMedia(referencedMedia: stored.referencedMedia, embeddedMediaData: stored.embeddedMediaData)
            XCTAssertEqual(actual.count, 1)
            XCTAssertTrue(actual[0].isEqual(to: media))
        }
        XCTAssertEqual(fixture.referenceCount(media.id!), 2, "The preserved media must not be unreferenced or referenced twice")
        fixture.removeMessages([id, otherId])
        XCTAssertNil(fixture.mediaEntry(media.id!), "Explicit local removal must still release storage references")
    }

    func testOrdinaryMessagesStillAcceptServerContent() {
        let fixture = MessageHistoryTableFixture(name: "OrdinaryMessageRefreshTests")
        defer { fixture.close() }
        let id = MessageHistoryTableFixture.messageId(peer: 100, id: 42)
        fixture.addMessages([MessageHistoryTableFixture.storeMessage(id: id, timestamp: 1000, text: "old")])
        fixture.addMessages([MessageHistoryTableFixture.storeMessage(id: id, timestamp: 1000, text: "new")])
        fixture.transaction { table, _ in XCTAssertEqual(table.getMessage(MessageIndex(id: id, timestamp: 1000))?.text, "new") }
    }
}
