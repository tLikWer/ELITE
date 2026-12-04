import Foundation

@main struct EliteDeviceIdentityValuesTests {
    static func main() {
        var profile = EliteDeviceIdentity.loginDefault
        precondition(profile.values.count == EliteDeviceIdentity.Field.allCases.count)
        precondition(EliteDeviceIdentity.loginIdentity(stored: nil) == profile)
        precondition(EliteDeviceIdentity.loginIdentity(stored: "not a profile") == profile)
        precondition(EliteDeviceIdentity.loginIdentity(stored: [String: String]()).values.isEmpty)
        let partial = EliteDeviceIdentity.loginIdentity(stored: ["deviceModel": "iPhone 12", "appVersion": "0"])
        precondition(partial.value(for: .appVersion) == profile.value(for: .appVersion))
        precondition(partial.value(for: .deviceModel) == "iPhone 12" && partial.value(for: .langCode) == nil)

        for field in [EliteDeviceIdentity.Field.appVersion, .systemVersion] {
            for version in ["0", "00.9", "0.0 (122)", "-1", ".9", "iOS 0.98"] {
                let previous = profile
                precondition(!profile.set(version, for: field) && profile == previous)
            }
            for version in ["1", "1.0", "13.2 (124)", "iOS 18.5", "Elite custom 42"] {
                precondition(profile.set(version, for: field))
            }
        }
        for field in EliteDeviceIdentity.Field.allCases {
            let choices = EliteDeviceIdentity.presets(for: field, automatic: nil)
            precondition(Set(choices).count == choices.count)
            for choice in choices { precondition(profile.set(choice, for: field)) }
            for _ in 0 ..< 20 {
                let before = profile
                profile.randomize(field, automatic: "automatic")
                precondition(before.value(for: field) != profile.value(for: field))
                precondition(choices.contains(profile.value(for: field)!))
                for other in EliteDeviceIdentity.Field.allCases where other != field {
                    precondition(before.value(for: other) == profile.value(for: other))
                }
            }
        }
        let suite = "elite.login-device." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let existing = EliteDeviceIdentityStore(defaults: defaults, accountPrefix: "elite.account.7.", didWrite: {})
        let pending = EliteDeviceIdentityStore(defaults: defaults, accountPrefix: "elite.account.8.", didWrite: {})
        let freshRead = EliteDeviceIdentityStore(defaults: UserDefaults(suiteName: suite), accountPrefix: "elite.account.8.", didWrite: {})
        precondition(existing.current.values.isEmpty)
        precondition(pending.profileForLogin() == .loginDefault && freshRead.current == .loginDefault)
        precondition(defaults.object(forKey: "elite.account.7.deviceIdentity.v2") == nil)
        existing.save(EliteDeviceIdentity(values: ["deviceModel": "Existing"]))
        pending.save(profile)
        precondition(freshRead.profileForLogin() == profile && freshRead.current == profile)
        precondition(existing.current.value(for: .deviceModel) == "Existing")
        pending.save(EliteDeviceIdentity())
        precondition(freshRead.profileForLogin().values.isEmpty)
        print("PASS device version boundaries, per-field randomization, persisted login/automatic and account isolation")
    }
}
