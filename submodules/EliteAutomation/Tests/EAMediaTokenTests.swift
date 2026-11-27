import Foundation
import XCTest
@testable import EliteAutomation

final class EAMediaTokenTests: XCTestCase {
    func testMessageMediaRoundTripKeepsExactIdentifiersAndAccount() throws {
        let token = EAMediaToken(accountId: "account-7", peerId: Int64.max, messageNamespace: 0, messageId: Int32.max, mediaIndex: 2, mediaNamespace: 1, mediaId: Int64.min)
        let value = try token.value()
        XCTAssertEqual(try EAMediaToken.decode(value, accountId: "account-7"), token)
        XCTAssertThrowsError(try EAMediaToken.decode(value, accountId: "account-8"))
        XCTAssertEqual(try JSONDecoder().decode(EAValue.self, from: JSONEncoder().encode(value)), value)
    }

    func testProfilePhotoIsAnIdentityNotAFilePath() throws {
        let token = EAMediaToken(accountId: "a", peerId: 42, profilePhotoResourceId: "cloud-peer-photo-4-17-full")
        let decoded = try EAMediaToken.decode(token.value(), accountId: "a")
        XCTAssertEqual(decoded.source, .profilePhoto)
        XCTAssertEqual(decoded.resourceId, "cloud-peer-photo-4-17-full")
        XCTAssertNil(decoded.messageId)
        XCTAssertThrowsError(try EAMediaToken.decode(.text("/private/photo.jpg"), accountId: "a"))
        XCTAssertThrowsError(try EAMediaToken.decode(.reference(type: .message, id: "elite-media-v1:e30="), accountId: "a"))
    }

    func testMalformedAndFutureReferencesFailBeforeResolution() throws {
        let valid = EAMediaToken(accountId: "a", peerId: 42, messageNamespace: 0, messageId: 10, mediaIndex: 0, mediaNamespace: 1, mediaId: 99)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(valid)) as? [String: Any])
        func reference(_ fields: [String: Any]) throws -> EAValue {
            return .reference(type: .media, id: "elite-media-v1:" + (try JSONSerialization.data(withJSONObject: fields)).base64EncodedString())
        }
        fields["version"] = 2
        XCTAssertThrowsError(try EAMediaToken.decode(reference(fields), accountId: "a"))
        fields["version"] = 1; fields["mediaIndex"] = -1
        XCTAssertThrowsError(try EAMediaToken.decode(reference(fields), accountId: "a"))
        fields["mediaIndex"] = 0; fields["resourceId"] = "ambiguous-profile-photo"
        XCTAssertThrowsError(try EAMediaToken.decode(reference(fields), accountId: "a"))
        XCTAssertThrowsError(try EAMediaToken.decode(.reference(type: .media, id: "elite-media-v1:" + String(repeating: "A", count: 8192)), accountId: "a"))
    }

    func testMinuteOfDayUsesLocalCalendarAndDropsSeconds() throws {
        let registry = EARegistry(), evaluator = EAEvaluator(registry: registry)
        let context = EAExecutionContext(accountId: "a", event: EAEvent(kind: "manual", accountId: "a"))
        let calendar = Calendar.current
        let morning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 6, minute: 25, second: 59)))
        let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 0, minute: 0)))
        func evaluate(_ date: Date) throws -> EAValue { try evaluator.evaluate(.transform(.literal(.date(date.timeIntervalSince1970)), "date.minuteOfDay", []), context: context) }
        XCTAssertEqual(try evaluate(morning), .number(385))
        XCTAssertEqual(try evaluate(midnight), .number(0))
        XCTAssertEqual(registry.descriptor(id: "date.minuteOfDay")?.inputTypes, [.date])
        XCTAssertThrowsError(try evaluator.evaluate(.transform(.literal(.text("06:25")), "date.minuteOfDay", []), context: context))
    }
}
