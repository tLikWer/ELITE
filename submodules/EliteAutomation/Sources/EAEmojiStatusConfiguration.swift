import Foundation

/// A chosen Telegram custom emoji and a relative lifetime. The deadline is resolved at execution,
/// never when editing, so a saved morning workflow does not contain yesterday's expiration date.
public struct EAEmojiStatusConfiguration: Equatable {
    public let fileId: Int64
    public let duration: Double?

    public init(emoji: EAValue, duration: EAValue? = nil) throws {
        guard case let .reference(type: .emoji, id: id) = emoji, let fileId = Int64(id), fileId != 0 else {
            throw EAError.invalid("Choose a custom emoji for the status")
        }
        self.fileId = fileId
        let seconds: Double?
        switch duration {
        case nil, .null?: seconds = nil
        case let .number(value)?: seconds = value
        case let .reference(type: .duration, id: value)?:
            guard let value = Double(value) else { throw EAError.invalid("Choose a valid status duration") }
            seconds = value
        default: throw EAError.invalid("Status duration must be a number of seconds")
        }
        if let seconds {
            guard seconds.isFinite, seconds >= 0 else { throw EAError.invalid("Status duration must be zero or a positive finite number") }
        }
        self.duration = seconds == 0 ? nil : seconds
    }

    public func expirationDate(now: TimeInterval) throws -> Int32? {
        guard let duration = self.duration else { return nil }
        let deadline = ceil(now + duration)
        guard now.isFinite, now >= 0, deadline.isFinite, deadline > now, deadline <= Double(Int32.max) else {
            throw EAError.invalid("This status expiration is outside Telegram's supported date range")
        }
        return Int32(deadline)
    }
}
