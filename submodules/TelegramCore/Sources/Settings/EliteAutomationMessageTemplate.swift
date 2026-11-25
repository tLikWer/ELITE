import Foundation

public struct EliteAutomationMessageTemplate: Codable {
    public struct Item: Codable {
        public let id: Int32
        public var text: String
        public var content: Data
        public var groupingKey: Int64?
        public var assets: [String]
    }
    public let id: String
    public var name: String
    public var messages: [Item]
    public var version: Int = 1
    var nextId: Int32 = 1

    func validate(expectedId: String) throws {
        guard UUID(uuidString: expectedId) != nil, self.id == expectedId.lowercased(), self.version == 1,
            Set(self.messages.map(\.id)).count == self.messages.count,
            self.nextId > (self.messages.map(\.id).max() ?? 0),
            self.messages.allSatisfy({ $0.id > 0 && $0.assets.allSatisfy { UUID(uuidString: $0) != nil } }) else {
            throw EliteAutomationTemplateError.invalid
        }
    }
}

public enum EliteAutomationTemplateError: Error, LocalizedError {
    case invalid, missing, unsupported, unavailableMedia, storage(String)
    public var errorDescription: String? {
        switch self {
        case .invalid: return "This message template is invalid or uses a newer format."
        case .missing: return "The message template is no longer on this device."
        case .unsupported: return "This message cannot be prepared as a local template."
        case .unavailableMedia: return "The attachment could not be saved locally. Download it and try again."
        case let .storage(value): return value
        }
    }
}
