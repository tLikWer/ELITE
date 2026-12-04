import XCTest
@testable import EliteAutomation

final class EAAudienceTests: XCTestCase {
    private func matches(_ audience: EAAudience, chats: Bool, values: [String: EAValue], users: Set<String> = []) throws -> Bool {
        guard let condition = audience.condition(forChats: chats, userIds: users) else { return true }
        let event = EAEvent(kind: "test", accountId: "a", values: values)
        return try EAEvaluator(registry: EARegistry()).evaluate(condition, context: EAExecutionContext(accountId: "a", event: event))
    }

    func testButtonForPeopleOutsideContactsOnlyAppearsForKnownNonContactPeople() throws {
        let person: [String: EAValue] = ["chatType": .text("private"), "isContact": .bool(false), "isBot": .bool(false)]
        XCTAssertTrue(try matches(.nonContacts, chats: true, values: person))
        for change: [String: EAValue] in [
            ["isContact": .bool(true)], ["isBot": .bool(true)], ["isContact": .null],
            ["chatType": .text("savedMessages")], ["chatType": .text("group")], ["chatType": .text("channel")],
            ["chatType": .text("secretChat")], ["chatType": .text("community")]
        ] {
            XCTAssertFalse(try matches(.nonContacts, chats: true, values: person.merging(change) { _, new in new }))
        }
    }

    func testIncomingAudienceUsesAuthorWhileButtonVisibilityUsesChat() throws {
        let values: [String: EAValue] = ["chatType": .text("group"), "chat": .reference(type: .chat, id: "group"),
                                         "sender": .reference(type: .user, id: "123"), "senderIsBot": .bool(false), "isContact": .bool(false)]
        XCTAssertTrue(try matches(.nonContacts, chats: false, values: values))
        XCTAssertFalse(try matches(.nonContacts, chats: true, values: values))
        XCTAssertTrue(try matches(.selected(["123"]), chats: false, values: values, users: ["123"]))
        XCTAssertFalse(try matches(.selected(["123"]), chats: true, values: values, users: ["123"]))
        XCTAssertFalse(try matches(.except(["group"]), chats: true, values: values))
    }

    func testPresetsCanBeReopenedWithoutExpandingTheirImplementation() {
        let presets: [EAAudience] = [.everyone, .contacts, .nonContacts, .bots, .privateChats, .groups, .channels, .communities,
                                    .savedMessages, .secretChats, .selected(["1", "2"]), .except(["1", "2"])]
        for preset in presets {
            for chats in [true, false] {
                XCTAssertEqual(EAAudience.recognize(preset.condition(forChats: chats, userIds: ["1"])), preset)
            }
        }
        let missingContact = EACondition.compare(.event("isContact"), .equal, .literal(.bool(false)), caseSensitive: false)
        let hasPerson = EACondition.any(["sender", "user"].map { .compare(.event($0), .notEqual, .literal(.null), caseSensitive: false) })
        let legacy = EACondition.all([missingContact, hasPerson])
        XCTAssertEqual(EAAudience.recognize(.all([missingContact, hasPerson, .all([legacy]), legacy])), .nonContacts)
        let specificTime = EACondition.compare(.variable("currentTime"), .greater, .literal(.date(123)), caseSensitive: false)
        XCTAssertNil(EAAudience.recognize(.all([legacy, specificTime])))
        XCTAssertNil(EAAudience.recognize(.any([])))
    }
}
