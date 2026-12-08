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

    /// Used before the first MTProto context of a new login exists. No device lookup is needed.
    static let loginDefault = EliteDeviceIdentity(values: [
        "deviceModel": "iPhone", "systemVersion": "18.0", "appVersion": "13.5",
        "systemLangCode": "en", "langCode": "en"
    ])

    /// Missing data is a new login. An existing empty dictionary means the user chose Automatic.
    static func loginIdentity(stored: Any?) -> Self {
        guard let fields = stored as? [String: String] else { return .loginDefault }
        var profile = Self(values: fields)
        for field in Field.allCases where fields[field.rawValue] != nil && profile.value(for: field) == nil {
            // A corrupt custom value must not silently become a real device value during login.
            profile.values[field.rawValue] = Self.loginDefault.value(for: field)
        }
        return profile
    }

    public static func presets(for field: Field, automatic: String?) -> [String] {
        var values: [String]
        switch field {
        case .deviceModel:
            values = ["iPhone", "iPhone 18 Pro Max", "iPhone 18 Pro", "iPhone 18", "iPhone 17 Pro Max", "iPhone 17 Pro", "iPhone 17", "iPhone Air",
                      "iPhone 16 Pro Max", "iPhone 16 Pro", "iPhone 16 Plus", "iPhone 16", "iPhone 16e",
                      "iPhone 15 Pro Max", "iPhone 15 Pro", "iPhone 15 Plus", "iPhone 15",
                      "iPhone 14 Pro Max", "iPhone 14 Pro", "iPhone 14 Plus", "iPhone 14",
                      "iPhone 13 Pro Max", "iPhone 13 Pro", "iPhone 13 mini", "iPhone 13",
                      "iPhone 12 Pro Max", "iPhone 12 Pro", "iPhone 12 mini", "iPhone 12",
                      "iPhone 11 Pro Max", "iPhone 11 Pro", "iPhone 11", "iPhone XS Max", "iPhone XS", "iPhone XR", "iPhone X",
                      "iPhone 8 Plus", "iPhone 8", "iPhone SE (3rd generation)", "iPhone SE (2nd generation)", "iPhone SE",
                      "iPad Pro", "iPad Air", "iPad mini", "iPad", "MacBook Pro", "MacBook Air", "iMac", "Samsung Galaxy", "Google Pixel", "Android", "Desktop"]
        case .systemVersion: values = ["27.0", "26.5", "26.0", "18.0", "17.0", "16.0", "15.0"]
        case .appVersion: values = ["13.5", "13.4", "13.3", "13.2", "13.1", "13.0", "12.9", "12.8"]
        case .systemLangCode, .langCode: values = ["ru", "en", "uz", "uk", "kk", "de", "fr", "es", "it", "pt", "tr", "ar", "zh", "ja", "ko"]
        }
        if let automatic, !automatic.isEmpty, !values.contains(automatic) { values.insert(automatic, at: 0) }
        return values
    }

    public mutating func randomize(_ field: Field, automatic: String?) {
        let current = self.value(for: field) ?? automatic
        let candidates = Self.presets(for: field, automatic: nil).filter { $0 != current }
        if let next = candidates.randomElement() { self.set(next, for: field) }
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
        if field == .systemVersion || field == .appVersion {
            // Preserve display forms such as "13.2 (412)" or "iOS 18.0" while validating
            // the leading version component, never the optional build number.
            guard let range = value.range(of: #"^[^0-9.+−-]*[0-9]+"#, options: .regularExpression),
                  value[range].contains(where: { "123456789".contains($0) }) else { return false }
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

/// The app and extensions read the same account's committed profile. Only login initializes a missing record.
struct EliteDeviceIdentityStore {
    let defaults: UserDefaults?
    let accountPrefix: String
    let didWrite: () -> Void

    private var key: String { self.accountPrefix + "deviceIdentity.v2" }

    var current: EliteDeviceIdentity {
        self.defaults?.synchronize()
        return EliteDeviceIdentity(values: self.defaults?.dictionary(forKey: self.key) as? [String: String] ?? [:])
    }

    var legacyDraft: EliteDeviceIdentity? {
        self.defaults?.synchronize()
        guard self.defaults?.object(forKey: self.key) == nil,
              let values = self.defaults?.dictionary(forKey: self.accountPrefix + "deviceIdentity.v1") as? [String: String],
              !values.isEmpty else { return nil }
        return EliteDeviceIdentity(values: values)
    }

    func save(_ identity: EliteDeviceIdentity) {
        guard let defaults else { return }
        defaults.set(identity.values, forKey: self.key)
        defaults.synchronize()
        self.didWrite()
    }

    func profileForLogin() -> EliteDeviceIdentity {
        self.defaults?.synchronize()
        let stored = self.defaults?.object(forKey: self.key)
        let identity = EliteDeviceIdentity.loginIdentity(stored: stored)
        if (stored as? [String: String]) != identity.values {
            self.save(identity)
        }
        return identity
    }
}
