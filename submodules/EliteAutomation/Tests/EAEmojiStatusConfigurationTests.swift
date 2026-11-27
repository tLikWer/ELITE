import XCTest
@testable import EliteAutomation

final class EAEmojiStatusConfigurationTests: XCTestCase {
    private let emoji = EAValue.reference(type: .emoji, id: "1234567890123456789")

    func testNativeEmojiIdentityDoesNotLoseInt64Precision() throws {
        let value = try EAEmojiStatusConfiguration(emoji: self.emoji)
        XCTAssertEqual(value.fileId, 1_234_567_890_123_456_789)
        XCTAssertNil(try value.expirationDate(now: 1_800_000_000))
    }

    func testWrongMediaAndManualTextAreRejected() {
        let values: [EAValue] = [.reference(type: .media, id: "12"), .text("12"), .number(12), .null, .reference(type: .emoji, id: "0"), .reference(type: .emoji, id: "invalid")]
        for value in values {
            XCTAssertThrowsError(try EAEmojiStatusConfiguration(emoji: value))
        }
    }

    func testExpirationIsRelativeToEachExecution() throws {
        let value = try EAEmojiStatusConfiguration(emoji: self.emoji, duration: .number(3600))
        XCTAssertEqual(try value.expirationDate(now: 1_800_000_000), 1_800_003_600)
        XCTAssertEqual(try value.expirationDate(now: 1_800_086_400), 1_800_090_000)
    }

    func testZeroAndMissingDurationMeanUntilChanged() throws {
        let durations: [EAValue?] = [nil, .null, .number(0)]
        for duration in durations {
            XCTAssertNil(try EAEmojiStatusConfiguration(emoji: self.emoji, duration: duration).expirationDate(now: 1_800_000_000))
        }
    }

    func testDurationDoesNotRoundDownToAlreadyExpiredSecond() throws {
        let value = try EAEmojiStatusConfiguration(emoji: self.emoji, duration: .number(0.1))
        XCTAssertEqual(try value.expirationDate(now: 1_800_000_000.25), 1_800_000_001)
    }

    func testInvalidAndOverflowingDurationsAreRejected() throws {
        for duration in [-1.0, Double.infinity, Double.nan] {
            XCTAssertThrowsError(try EAEmojiStatusConfiguration(emoji: self.emoji, duration: .number(duration)))
        }
        let value = try EAEmojiStatusConfiguration(emoji: self.emoji, duration: .number(Double.greatestFiniteMagnitude))
        XCTAssertThrowsError(try value.expirationDate(now: 1_800_000_000))
        XCTAssertThrowsError(try EAEmojiStatusConfiguration(emoji: self.emoji, duration: .text("3600")))
    }

    func testTelegramTimestampBoundaryDoesNotTrap() throws {
        let value = try EAEmojiStatusConfiguration(emoji: self.emoji, duration: .number(1))
        XCTAssertEqual(try value.expirationDate(now: Double(Int32.max) - 1), Int32.max)
        XCTAssertThrowsError(try value.expirationDate(now: Double(Int32.max)))
        XCTAssertThrowsError(try value.expirationDate(now: Double.infinity))
    }

    func testTypedDurationVariableIsAccepted() throws {
        let value = try EAEmojiStatusConfiguration(emoji: self.emoji, duration: .reference(type: .duration, id: "1800"))
        XCTAssertEqual(try value.expirationDate(now: 1_800_000_000), 1_800_001_800)
    }
}
