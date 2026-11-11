import Foundation

/// Optional connection metadata. An absent value uses the real device/app value.
public struct EliteDeviceIdentity: Equatable {
    public enum Field: String, CaseIterable {
        case deviceModel
        case systemVersion
        case appVersion
        case systemLangCode
        case langCode

        public var isLanguageCode: Bool {
            return self == .systemLangCode || self == .langCode
        }
    }

    public private(set) var values: [String: String]

    public init(values: [String: String] = [:]) {
        self.values = [:]
        for field in Field.allCases {
            if let value = values[field.rawValue] {
                self.set(value, for: field)
            }
        }
    }

    public func value(for field: Field) -> String? {
        return self.values[field.rawValue]
    }

    /// Reject invalid input instead of silently truncating a user-selected value.
    /// Empty input removes the override. Unknown persisted fields are ignored.
    @discardableResult
    public mutating func set(_ text: String, for field: Field) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            self.values.removeValue(forKey: field.rawValue)
            return true
        }
        guard value.count <= 128, value.utf8.count <= 256,
              value.rangeOfCharacter(from: .controlCharacters) == nil,
              value.rangeOfCharacter(from: .newlines) == nil else {
            return false
        }
        if field.isLanguageCode {
            let pattern = field == .systemLangCode
                ? "^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$"
                : "^[A-Za-z][A-Za-z0-9-]{0,63}$"
            guard value.range(of: pattern, options: .regularExpression) != nil else {
                return false
            }
        }
        self.values[field.rawValue] = value
        return true
    }
}
