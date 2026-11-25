import Foundation
import SwiftSignalKit

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

@main
struct EliteReadReceiptTests {
    static func main() {
        testEliteLocalPresentation()
        testEliteDeviceIdentity()
        var reads = EliteVisibleReadTracker<Int, Int>()
        expect(reads.update(namespace: 0, index: 100, canRead: true, suppressed: true), "Initial local read applies")
        expect(!reads.update(namespace: 0, index: 100, canRead: true, suppressed: true), "Duplicate local read is deduplicated")
        expect(reads.update(namespace: 0, index: 100, canRead: true, suppressed: false), "Turning suppression off reapplies the same visible boundary")
        expect(!reads.update(namespace: 0, index: 100, canRead: true, suppressed: false), "Duplicate repair is deduplicated")
        expect(!reads.update(namespace: 0, index: 100, canRead: false, suppressed: false), "Background/held sender reads do not apply")
        expect(reads.update(namespace: 0, index: 100, canRead: true, suppressed: false), "Returning to the chat repairs a previously cancelled read")
        expect(reads.update(namespace: 0, index: 101, canRead: true, suppressed: false), "Scrolling forward advances")
        expect(!reads.update(namespace: 0, index: 99, canRead: true, suppressed: false), "Scrolling backward does not duplicate RPCs")
        expect(reads.update(namespace: 1, index: 1, canRead: true, suppressed: false), "Namespaces remain independent")
        var reopened = EliteVisibleReadTracker<Int, Int>()
        expect(reopened.update(namespace: 0, index: 100, canRead: true, suppressed: false), "Reopening repairs even an old-version local read")
        print("PASS visible read transitions, foreground return, reopen and namespace isolation")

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

        let accountA = EliteReadReceiptSettings(accountId: 101, defaults: defaults)
        let accountB = EliteReadReceiptSettings(accountId: -202, defaults: defaults)
        let extensionA = EliteReadReceiptSettings(accountId: 101, defaults: UserDefaults(suiteName: suite))
        expect(accountA.chatQuickActions == EliteChatQuickAction.allCases, "All four private-chat buttons start enabled")
        var quickActionEmissions: [[EliteChatQuickAction]] = []
        let quickActionsSubscription = accountA.chatQuickActionsSignal.start(next: { quickActionEmissions.append($0) })
        accountA.chatQuickActions = [.toggleBlock, .deleteOutgoing, .deleteOutgoing]
        expect(extensionA.chatQuickActions == [.deleteOutgoing, .toggleBlock], "Button selection persists, deduplicates and keeps canonical order")
        expect(accountB.chatQuickActions == EliteChatQuickAction.allCases, "Button preferences belong to one account")
        accountA.chatQuickActions = []
        expect(extensionA.chatQuickActions.isEmpty, "Hiding every button survives a fresh settings reader")
        expect(quickActionEmissions == [EliteChatQuickAction.allCases, [.deleteOutgoing, .toggleBlock], []], "Open chats receive each button selection change")
        quickActionsSubscription.dispose()
        expect(!accountA.filterEnabled && accountA.filterWords.isEmpty && accountA.cleanLinks && accountA.stopAfterVoice, "Tools defaults")
        accountA.filterWords = "  SALE  \n\n lottery \n"
        accountA.filterEnabled = true
        accountA.cleanLinks = false
        accountA.stopAfterVoice = false
        expect(extensionA.filterWords == "SALE\nlottery" && extensionA.filterEnabled, "Filter rules persist in this account's shared domain")
        expect(!extensionA.cleanLinks && !extensionA.stopAfterVoice, "Behavior persists in this account")
        expect(!accountB.filterEnabled && accountB.filterWords.isEmpty && accountB.cleanLinks && accountB.stopAfterVoice, "Other accounts remain independent")
        var filterEmissions: [String] = []
        let filterSubscription = accountA.filterSignal.start(next: { filterEmissions.append($0) })
        accountA.filterEnabled = false
        expect(filterEmissions == ["SALE\nlottery", ""], "Open histories receive on/off changes")
        filterSubscription.dispose()
        print("PASS per-account tools settings and live filter updates")
        expect(accountA.isEnabled && accountB.isEnabled, "Accounts inherit the old on preference")
        accountA.isEnabled = false
        expect(!extensionA.isEnabled && accountB.isEnabled, "A's extension sees A's setting; B stays on")
        accountB.isEnabled = false
        accountA.isEnabled = true
        expect(extensionA.isEnabled && !accountB.isEnabled, "Changing A does not enable B")
        expect(defaults.bool(forKey: EliteReadReceiptSettings.key), "Account writes cannot mutate the legacy preference")
        defaults.set(false, forKey: EliteReadReceiptSettings.key)
        let migrated = EliteReadReceiptSettings(accountId: 303, defaults: defaults)
        expect(!migrated.isEnabled, "Preserve an existing global off preference until this account is changed")
        migrated.isEnabled = true
        expect(!accountB.isEnabled, "Migration stays independent")
        defaults.set("invalid", forKey: "elite.account.303.suppressReadReceipts")
        expect(migrated.isEnabled, "A corrupt account value fails closed even with legacy off")
        expect(EliteReadReceiptSettings(accountId: 404, defaults: nil).isEnabled, "Missing per-account store fails closed")
        expect(accountA.activityMode == .normal && !accountA.confirmCalls, "New features do not change existing behavior by default")
        accountA.confirmCalls = true
        for mode in EliteActivityMode.allCases {
            accountA.activityMode = mode
            expect(extensionA.activityMode == mode, "Every mode persists across app/extension stores")
            expect(accountB.activityMode == .normal && !accountB.confirmCalls, "Other accounts keep their mode and calls preference")
            for method in EliteReadReceiptSettings.activityMethods {
                expect(accountA.shouldSuppress(method: method) == (mode == .hidden), "Only hidden mode blocks activity RPCs")
            }
            expect(accountA.shouldSuppress(method: "messages.readHistory"), "Changing mode cannot disable A's receipt choice")
            expect(!accountB.shouldSuppress(method: "messages.readHistory"), "Changing A cannot suppress B's receipts")
            expect(!accountA.shouldSuppress(method: "messages.sendMessage"), "Messages are always real, never blocked by activity mode")
        }
        expect(extensionA.confirmCalls, "Call confirmation survives a new instance")
        var avatarStyle = EliteAvatarStyle(); avatarStyle.enabled = true; avatarStyle.background = 0
        accountA.avatarStyle = avatarStyle
        expect(extensionA.avatarStyle == avatarStyle && !accountB.avatarStyle.enabled, "Avatar settings persist per account")
        accountA.setNextDelivery(peerId: 123, mode: "reply")
        expect(extensionA.nextDelivery(peerId: 123) == "reply", "One-shot delivery survives restart")
        expect(accountB.nextDelivery(peerId: 123) == "normal" && accountA.nextDelivery(peerId: 124) == "normal", "Delivery mode is isolated by account and chat")
        accountA.setNextDelivery(peerId: 123, mode: "normal")

        accountA.activityMode = .hidden
        var receiptModes: [Bool] = []
        let receiptModesSubscription = accountA.readReceiptsSuppressedSignal.start(next: { receiptModes.append($0) })
        accountA.isEnabled = false
        accountB.isEnabled = true
        accountA.isEnabled = true
        expect(receiptModes == [true, false, true], "Visible-read repair observes only its own account's suppression changes")
        receiptModesSubscription.dispose()
        for method in EliteReadReceiptSettings.receiptMethods {
            expect(accountA.shouldSuppress(method: method), "Normal receipts remain blocked before a manual read")
            expect(accountA.shouldSuppress(method: method, explicitHistoryRead: true) == !EliteReadReceiptSettings.explicitHistoryMethods.contains(method), "Only explicit history RPCs may bypass suppression")
        }
        expect(accountA.shouldSuppress(method: "messages.setTyping", explicitHistoryRead: true), "Manual reading cannot release hidden typing")
        var manualStarts = 0
        var automaticStarts = 0
        let manualRead = eliteReadReceiptGatedSignal(method: "messages.readHistory", suppressedError: "blocked", signal: Signal<Int, String> { subscriber in
            manualStarts += 1; subscriber.putNext(1); subscriber.putCompletion(); return EmptyDisposable
        }, isEnabled: { accountA.shouldSuppress(method: "messages.readHistory", explicitHistoryRead: true) }).start()
        let automaticRead = eliteReadReceiptGatedSignal(method: "messages.readHistory", suppressedError: "blocked", signal: Signal<Int, String> { _ in
            automaticStarts += 1; return EmptyDisposable
        }, isEnabled: { accountA.shouldSuppress(method: "messages.readHistory") }).start()
        expect(manualStarts == 1 && automaticStarts == 0 && extensionA.isEnabled, "Explicit read starts once without opening an account-wide window for concurrent reads")
        manualRead.dispose(); automaticRead.dispose()
        accountB.isEnabled = false
        print("PASS explicit history scope, concurrent automatic suppression and account-specific live mode changes")
        var activityStarts = 0
        let activityTransport = Signal<Int, String> { subscriber in
            activityStarts += 1
            subscriber.putNext(1)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        for method in EliteReadReceiptSettings.activityMethods {
            let signal = eliteReadReceiptGatedSignal(method: method, suppressedError: "hidden", signal: activityTransport,
                isEnabled: { accountA.shouldSuppress(method: method) }, protectedMethods: EliteReadReceiptSettings.protectedMethods)
            let disposable = signal.start()
            expect(activityStarts == 0, "Hidden mode blocks both cloud and encrypted typing before transport")
            disposable.dispose()
        }
        var cancelledB = 0
        let pendingB = eliteReadReceiptGatedSignal(method: "messages.readHistory", suppressedError: "hidden",
            signal: Signal<Int, String> { _ in ActionDisposable { cancelledB += 1 } },
            isEnabled: { accountB.isEnabled }).start()
        accountA.isEnabled = false
        accountA.isEnabled = true
        expect(cancelledB == 0, "A's notifications must not cancel B's pending request")
        accountB.isEnabled = true
        expect(cancelledB == 1, "B's own change cancels its pending request")
        pendingB.dispose()
        var modes: [EliteActivityMode] = []
        let modeSubscription = accountB.activityModeSignal.start(next: { modes.append($0) })
        accountA.activityMode = .normal
        expect(modes == [.normal], "Other account changes do not restart activity subscriptions")
        accountB.activityMode = .hidden
        expect(modes == [.normal, .hidden], "Own mode changes reach live subscribers")
        modeSubscription.dispose()
        print("PASS account isolation, legacy migration, extension persistence, activity gates and live changes")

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
