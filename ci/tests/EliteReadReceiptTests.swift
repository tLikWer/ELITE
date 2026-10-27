import Foundation
import SwiftSignalKit

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

@main
struct EliteReadReceiptTests {
    static func main() {
        let layerCases: [(SecretChatLayer, SecretChatSequenceBasedLayer?)] = [
            (.layer8, nil), (.layer46, .layer46), (.layer73, .layer73),
            (.layer101, .layer101), (.layer144, .layer144)
        ]
        for (receiptLayer, expectedNoopLayer) in layerCases {
            let actual: SecretChatSequenceBasedLayer? = eliteSecretChatNoopLayer(receiptLayer)
            expect(actual == expectedNoopLayer, "Receipt must use its own layer, or no noop for layer 8")
            if let actual {
                expect(actual.secretChatLayer == receiptLayer, "Sequence layer must round-trip without a protocol upgrade")
            }
        }
        print("PASS all 5 real secret-chat layers, typed noop conversion and legacy removal decision")

        let suite = "elite.receipt.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        expect(EliteReadReceiptSettings.isEnabled(in: nil), "Missing store must fail closed")
        expect(EliteReadReceiptSettings.isEnabled(in: defaults), "First launch must suppress receipts")
        defaults.set("invalid", forKey: EliteReadReceiptSettings.key)
        expect(EliteReadReceiptSettings.isEnabled(in: defaults), "Invalid value must fail closed")
        defaults.set(false, forKey: EliteReadReceiptSettings.key)
        defaults.synchronize()
        expect(!EliteReadReceiptSettings.isEnabled(in: UserDefaults(suiteName: suite)), "Off must survive a new defaults instance")
        defaults.set(true, forKey: EliteReadReceiptSettings.key)
        expect(EliteReadReceiptSettings.isEnabled(in: defaults), "On must be restored")

        let bundle = "org.elite.messenger.a9f47c2e6b10"
        let group = "group.\(bundle)"
        expect(EliteReadReceiptSettings.defaultsSuite(bundleIdentifier: bundle, isExtension: false) == group, "Main app domain")
        for suffix in ["Share", "NotificationContent", "NotificationService", "SiriIntents", "Widget", "BroadcastUpload"] {
            expect(EliteReadReceiptSettings.defaultsSuite(bundleIdentifier: "\(bundle).\(suffix)", isExtension: true) == group, "Extension must share policy: \(suffix)")
        }
        print("PASS defaults, persistence, and all 7 bundle domains")

        let changed = Notification.Name("EliteTestPolicyChanged.\(UUID().uuidString)")
        let observe: (@escaping () -> Void) -> NSObjectProtocol = { action in
            return NotificationCenter.default.addObserver(forName: changed, object: nil, queue: nil, using: { _ in action() })
        }
        for method in EliteReadReceiptSettings.receiptMethods.sorted() {
            var starts = 0
            var errors = 0
            var values: [Int] = []
            let transport = Signal<Int, String> { subscriber in
                starts += 1
                subscriber.putNext(42)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let blocked = eliteReadReceiptGatedSignal(method: method, suppressedError: "suppressed", signal: transport, isEnabled: { true }, observeChanges: observe)
            let first = blocked.start(next: { values.append($0) }, error: { error in
                expect(error == "suppressed", "Explicit suppression error")
                errors += 1
            })
            expect(starts == 0 && errors == 1 && values.isEmpty, "No transport or fabricated response: \(method)")
            first.dispose()
            let allowed = eliteReadReceiptGatedSignal(method: method, suppressedError: "suppressed", signal: transport, isEnabled: { false }, observeChanges: observe)
            let second = allowed.start(next: { values.append($0) })
            expect(starts == 1 && values == [42], "Off preserves real API response: \(method)")
            second.dispose()
        }
        print("PASS enabled/disabled transport behavior for \(EliteReadReceiptSettings.receiptMethods.count) receipt methods")

        for method in ["messages.sendMessage", "messages.sendMedia", "messages.sendEncrypted", "messages.getHistory", "messages.setTyping", "account.updateStatus", "stories.readStories", "messages.readFeaturedStickers"] {
            var result: Int?
            let signal = eliteReadReceiptGatedSignal(method: method, suppressedError: "suppressed", signal: Signal<Int, String>.single(7), isEnabled: { true }, observeChanges: observe)
            let disposable = signal.start(next: { result = $0 })
            expect(result == 7, "Unrelated method must be untouched: \(method)")
            disposable.dispose()
        }
        print("PASS outgoing messages and unrelated API methods unchanged")

        var enabled = false
        var starts = 0
        var cancelled = 0
        var errors = 0
        var values: [Int] = []
        var waiting: Subscriber<Int, (String, Double)>?
        let transport = Signal<Int, (String, Double)> { subscriber in
            starts += 1
            waiting = subscriber
            return ActionDisposable { cancelled += 1 }
        }
        let gated = eliteReadReceiptGatedSignal(method: "messages.readHistory", suppressedError: ("suppressed", 0.0), signal: transport, isEnabled: { enabled }, observeChanges: observe)
        let pending = gated.start(next: { values.append($0) }, error: { error in
            expect(error.0 == "suppressed", "Tuple errors supported by multiplexed transport")
            errors += 1
        })
        expect(starts == 1 && cancelled == 0, "Request is pending")
        enabled = true
        NotificationCenter.default.post(name: changed, object: nil)
        expect(cancelled == 1 && errors == 1, "Toggle-on must cancel pending transport exactly once")
        waiting?.putNext(123)
        expect(values.isEmpty, "Late callback cannot leak a response after cancellation")
        enabled = false
        NotificationCenter.default.post(name: changed, object: nil)
        expect(starts == 1, "Toggle-off must not restart suppressed work")
        pending.dispose()
        expect(cancelled == 1, "Cancellation must be idempotent")
        let next = gated.start()
        expect(starts == 2, "An explicitly new request can proceed after toggle-off")
        next.dispose()
        print("PASS pending cancellation, late callback, no replay, explicit resubscription, tuple errors")

        var lateErrors = 0
        let disposed = gated.start(error: { _ in lateErrors += 1 })
        disposed.dispose()
        enabled = true
        NotificationCenter.default.post(name: changed, object: nil)
        expect(lateErrors == 0, "Disposed subscriptions must detach their observer")
        var originalError: String?
        let failing = eliteReadReceiptGatedSignal(method: "messages.readHistory", suppressedError: "suppressed", signal: Signal<Int, String>.fail("network failure"), isEnabled: { false }, observeChanges: observe)
        let failed = failing.start(error: { originalError = $0 })
        expect(originalError == "network failure", "Real network errors must be preserved")
        failed.dispose()
        print("PASS disposal and real error propagation")
    }
}
