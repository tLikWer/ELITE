import Foundation
import MtProtoKit

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

@main struct EliteDeviceEnvironmentTests {
    static func main() {
        var base = MTApiEnvironment(deviceModelName: "Real device")
        base.apiId = 12345
        base.appVersion = "Real app 1"
        base.layer = NSNumber(value: 232)
        base.langPack = "ios"
        base.disableUpdates = true
        base = base.withUpdatedLangPackCode("en")
        let identity = ["deviceModel": "Custom 📱", "systemVersion": "Custom OS 7", "appVersion": "Custom app 9", "systemLangCode": "uz", "langCode": "ru"]
        let custom = base.withUpdatedDeviceIdentity(identity)
        expect(custom.apiInitializationHash != base.apiInitializationHash, "Custom metadata must reinitialize the connection")
        expect(base.deviceModel == "Real device" && base.appVersion == "Real app 1", "The original environment remains unchanged")

        let proxy = MTSocksProxySettings(ip: "127.0.0.1", port: 1080, username: nil, password: nil, secret: nil)
        let systemCode = Data([1, 2, 3])
        let copies = [
            custom.copy() as! MTApiEnvironment,
            custom.withUpdatedLangPackCode("de"),
            custom.withUpdatedSocksProxySettings(proxy),
            custom.withUpdatedNetworkSettings(MTNetworkSettings(reducedBackupDiscoveryTimeout: true)),
            custom.withUpdatedSystemCode(systemCode)
        ]
        for (index, copy) in copies.enumerated() {
            expect(copy.deviceModel == identity["deviceModel"], "Device override survives every environment copy")
            expect(copy.systemVersion == identity["systemVersion"], "System override survives every environment copy")
            expect(copy.appVersion == identity["appVersion"], "App override survives every environment copy")
            expect(copy.systemLangCode == identity["systemLangCode"], "System language survives every environment copy")
            expect(copy.langPackCode == identity["langCode"], "Connection language survives UI language changes")
            expect(copy.apiId == 12345 && copy.layer?.intValue == 232 && copy.langPack == "ios" && copy.disableUpdates, "Preserve unrelated API configuration")
            let reset = copy.withUpdatedDeviceIdentity(nil)
            expect(reset.deviceModel == "Real device" && reset.systemVersion == base.systemVersion, "Reset restores real device and OS")
            expect(reset.appVersion == "Real app 1" && reset.systemLangCode == base.systemLangCode, "Reset restores real version and system language")
            expect(reset.langPackCode == (index == 1 ? "de" : "en"), "Reset restores the latest automatic language, not the old override")
        }
        expect(copies[2].socksProxySettings?.isEqual(proxy) == true, "Proxy update still applies")
        expect(copies[3].networkSettings?.reducedBackupDiscoveryTimeout == true, "Network update still applies")
        expect(copies[4].systemCode == systemCode, "App data update still applies")
        let automatic = custom.withUpdatedDeviceIdentity([:])
        expect(automatic.apiInitializationHash == base.apiInitializationHash, "Reset restores the initial hash")
        expect(automatic.deviceIdentity.isEmpty, "Reset removes overrides, not just effective values")
        let sameLanguage = base.withUpdatedDeviceIdentity(["langCode": "en"])
        expect(sameLanguage.apiInitializationHash == base.apiInitializationHash && sameLanguage.deviceIdentity != base.deviceIdentity, "Automatic and explicit equal values are different settings")
        expect(sameLanguage.withUpdatedLangPackCode("de").langPackCode == "en", "Explicit current language stays pinned")
        expect(sameLanguage.withUpdatedDeviceIdentity(nil).withUpdatedLangPackCode("de").langPackCode == "de", "Reset of an equal value follows future language changes")
        custom.appVersion = "Real app 2"
        expect(custom.appVersion == "Custom app 9", "Changing the real version keeps the custom version")
        expect(custom.withUpdatedDeviceIdentity(nil).appVersion == "Real app 2", "Reset restores the latest real app version")
        let partial = custom.withUpdatedDeviceIdentity(["deviceModel": "Only model", "appVersion": "", "ignored": "ignored"])
        expect(partial.deviceModel == "Only model" && partial.systemVersion == base.systemVersion && partial.appVersion == "Real app 2", "Replacing a profile removes old fields, ignores empty/unknown overrides")
        print("PASS real MTApiEnvironment Swift bridge, hashes, every copy path, language/proxy/app-data changes and automatic reset")
    }
}
