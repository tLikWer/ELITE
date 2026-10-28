import Foundation

/// JSON in the account's App Group preferences, not Postbox's adapted Codable format.
public struct EliteAvatarStyle: Codable, Equatable {
    public var enabled = false
    public var scope = "all"
    public var peerIds: [Int64] = []
    public var text = "initials"
    public var customText = "★"
    public var foreground: UInt32 = 0xffffff
    public var background: UInt32 = 0x2481cc
    public var secondary: UInt32 = 0x6a5acd
    public var gradient = false
    public var onlyMissingPhotos = false
    public var uppercase = true
    public var fontScale = 1.0
    public init() {}
    public func applies(to peerId: Int64, hasPhoto: Bool) -> Bool {
        guard self.enabled, !self.onlyMissingPhotos || !hasPhoto else { return false }
        switch self.scope {
        case "selected": return self.peerIds.contains(peerId)
        case "except": return !self.peerIds.contains(peerId)
        default: return true
        }
    }
    public func label(first: String, last: String, title: String) -> String {
        let first = first.isEmpty ? title : first
        let result: String
        switch self.text {
        case "firstLetter": result = String(first.prefix(1))
        case "full": result = title
        case "first": result = first
        case "last": result = last.isEmpty ? first : last
        case "custom": result = self.customText
        case "none": result = ""
        default: result = String(first.prefix(1)) + String(last.prefix(1))
        }
        let limited = String(result.prefix(80))
        return self.uppercase ? limited.uppercased() : limited
    }
}
