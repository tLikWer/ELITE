import Foundation
import SwiftSignalKit

func testEliteDeviceIdentity() {
    func expect(_ value: @autoclosure () -> Bool, _ message: String) {
        if !value() { fatalError(message) }
    }

    let suite = "elite.device.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let account = EliteReadReceiptSettings(accountId: 101, defaults: defaults)
    let other = EliteReadReceiptSettings(accountId: -202, defaults: defaults)
    let extensionAccount = EliteReadReceiptSettings(accountId: 101, defaults: UserDefaults(suiteName: suite))
    expect(account.deviceIdentity.values.isEmpty, "Existing installs use their real device by default")
    var value = EliteDeviceIdentity()
    expect(value.set("  My 📱  ", for: .deviceModel), "Unicode custom device")
    expect(value.value(for: .deviceModel) == "My 📱", "Trim surrounding whitespace")
    expect(value.set("18.5", for: .systemVersion), "System version")
    expect(value.set("Elite custom 42", for: .appVersion), "Custom app version")
    expect(value.set("uz-Latn", for: .systemLangCode), "Language subtags")
    expect(value.set("custom-language", for: .langCode), "Custom Telegram language pack")
    let valid = value
    for invalid in ["a\nb", "a\0b", String(repeating: "x", count: 129), String(repeating: "📱", count: 65)] {
        expect(!value.set(invalid, for: .deviceModel), "Reject multiline, control and oversized input")
        expect(value == valid, "Invalid input preserves the previous value")
    }
    expect(!value.set("not a language", for: .systemLangCode), "Reject invalid system language")
    expect(!value.set("../en", for: .langCode), "Reject invalid language pack")
    expect(value.set(String(repeating: "é", count: 128), for: .deviceModel), "Allow exactly 256 UTF-8 bytes")
    value = valid

    var notifications = 0
    let signal = account.deviceIdentitySignal.start(next: { _ in notifications += 1 })
    defer { signal.dispose() }
    account.deviceIdentity = value
    expect(account.deviceIdentity == value, "Persist every custom field together")
    expect(extensionAccount.deviceIdentity == value, "Extensions share this account's identity")
    expect(other.deviceIdentity.values.isEmpty, "Another account keeps its real identity")
    expect(notifications == 2, "Initial value plus live update")
    account.deviceIdentity = value
    expect(notifications == 2, "Identical values do not reconnect")
    account.confirmCalls = true
    expect(notifications == 2, "Unrelated settings do not reconnect")
    expect(value.set(" \n ", for: .systemVersion), "Blank restores automatic")
    expect(value.value(for: .systemVersion) == nil && value.value(for: .deviceModel) != nil, "Reset only one field")
    other.deviceIdentity = EliteDeviceIdentity(values: ["deviceModel": "Other device"])
    account.deviceIdentity = EliteDeviceIdentity()
    expect(extensionAccount.deviceIdentity.values.isEmpty, "Reset reaches extensions and survives reload")
    expect(other.deviceIdentity.value(for: .deviceModel) == "Other device", "Reset is account-scoped")

    defaults.set(["deviceModel": "Valid model", "systemVersion": "bad\nvalue", "unknown": "ignored"], forKey: "elite.account.101.deviceIdentity.v2")
    expect(account.deviceIdentity.values == ["deviceModel": "Valid model"], "Sanitize corrupt persisted fields independently")
    defaults.set("invalid", forKey: "elite.account.101.deviceIdentity.v2")
    expect(account.deviceIdentity.values.isEmpty, "Invalid storage restores automatic values")
    expect(EliteReadReceiptSettings(accountId: 101, defaults: nil).deviceIdentity.values.isEmpty, "Missing store stays automatic")
    let legacy = ["deviceModel": "None", "systemVersion": "0", "appVersion": "0"]
    defaults.set(legacy, forKey: "elite.account.303.deviceIdentity.v1")
    let recovered = EliteReadReceiptSettings(accountId: 303, defaults: defaults)
    expect(recovered.deviceIdentity.values.isEmpty, "Unverified legacy metadata must not block the upgraded app's first connection")
    expect(recovered.legacyDeviceIdentityDraft?.values == ["deviceModel": "None"], "Offer only valid legacy fields in the editor")
    expect(defaults.dictionary(forKey: "elite.account.303.deviceIdentity.v1") as? [String: String] == legacy, "Recovery does not delete old settings")
    expect(other.deviceIdentity.value(for: .deviceModel) == "Other device", "Recovery leaves another account's verified metadata intact")
    recovered.deviceIdentity = EliteDeviceIdentity()
    expect(recovered.legacyDeviceIdentityDraft == nil, "Explicit reset dismisses the recovery draft offer")
    expect(recovered.deviceIdentity.values.isEmpty, "Legacy values cannot reappear after restart or database cleanup")
    let pending = EliteReadReceiptSettings(accountId: 404, defaults: defaults)
    let initial = pending.deviceIdentityForLogin()
    expect(initial == .loginDefault && initial.values.count == EliteDeviceIdentity.Field.allCases.count, "Seed all five fields before creating a pending connection")
    let resumed = EliteReadReceiptSettings(accountId: 404, defaults: UserDefaults(suiteName: suite))
    expect(resumed.deviceIdentityForLogin() == initial, "Relaunch keeps the pending profile")
    pending.deviceIdentity = valid
    expect(resumed.deviceIdentityForLogin() == valid && resumed.deviceIdentity == valid, "Pending, migrated DC and authorized connections read the same saved account ID")
    expect(other.deviceIdentity.value(for: .deviceModel) == "Other device", "Preparing a login cannot change a signed-in account")
    pending.deviceIdentity = EliteDeviceIdentity()
    expect(resumed.deviceIdentityForLogin().values.isEmpty, "Keep an explicit automatic profile when resuming login")
    print("PASS device identity validation, account isolation, extension persistence, live updates and reset")
}
