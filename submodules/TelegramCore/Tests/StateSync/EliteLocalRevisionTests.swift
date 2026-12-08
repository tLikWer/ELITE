import XCTest
import Postbox
@testable import TelegramCore

final class EliteLocalRevisionTests: StateSyncTestCase {
    func testRefreshKeepsLocalContentAndRealMessageIdentity() {
        let peer = self.seedUserChat(200)
        let id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 21)
        self.fixture.storeMessage(peerId: peer, id: id.id, timestamp: self.baseDate, authorId: peer, text: "remote")
        self.fixture.transaction { transaction -> Void in
            guard let message = transaction.getMessage(id) else { return XCTFail("missing fixture") }
            var archive = EliteMessageArchive()
            archive.saveEdits = false
            transaction.updatePreferencesEntry(key: PreferencesKeys.eliteMessageArchive, { _ in PreferencesEntry(archive) })
            XCTAssertTrue(applyEliteRevision(transaction: transaction, message: message, text: "local", formatting: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 5, type: .Bold)])], media: []))
        }
        self.fixture.storeMessage(peerId: peer, id: id.id, timestamp: self.baseDate, authorId: peer, text: "remote refresh")
        self.fixture.transaction { transaction -> Void in
            guard let message = transaction.getMessage(id) else { return XCTFail("missing edited message") }
            XCTAssertEqual(message.text, "local")
            XCTAssertEqual(message.author?.id, peer)
            XCTAssertTrue(message.flags.contains(.Incoming))
            XCTAssertEqual(message.timestamp, self.baseDate)
            XCTAssertNotNil(message.editedTime)
            XCTAssertTrue(message.attributes.contains { $0 is TextEntitiesMessageAttribute })
            let archive = transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self)
            XCTAssertEqual(archive?.records.map(\.text), ["remote"])
            XCTAssertEqual(archive?.saveEdits, false)
            XCTAssertTrue(applyEliteRevision(transaction: transaction, message: message, text: "remote", formatting: [], media: []))
        }
        XCTAssertEqual(self.fixture.message(id)?.text, "remote")
        self.fixture.transaction { transaction -> Void in
            XCTAssertEqual(transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self)?.records.map(\.text), ["remote", "local"])
            guard let current = transaction.getMessage(id) else { return XCTFail("missing fixture") }
            // A server change to protected content must retire the persisted local overlay.
            let remote = storeMessageRewritingCurrent(current.withUpdatedText("protected")).withUpdatedFlags([.Incoming, .CopyProtected]).withUpdatedAttributes([])
            let _ = transaction.addMessages([remote], location: .Random)
        }
        XCTAssertEqual(self.fixture.message(id)?.text, "protected")
        XCTAssertFalse(self.fixture.message(id)?.attributes.contains { $0 is EliteLocalRevisionAttribute } ?? true)
    }
}
