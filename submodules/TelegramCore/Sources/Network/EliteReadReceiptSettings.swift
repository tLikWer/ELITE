import Foundation
import CoreFoundation

/// Shared by every account and every extension. Never use the extension's own defaults
/// domain here: replying from a notification must obey the same choice as the app.
public enum EliteReadReceiptSettings {
    static let key = "elite.suppressReadReceipts.v1"
    private static let changed = Notification.Name("EliteReadReceiptSettingsChanged")
    private static let broadcast = "org.elite.read-receipts-changed"
    private static let installObserver: Void = {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            NotificationCenter.default.post(name: EliteReadReceiptSettings.changed, object: nil)
        }, broadcast as CFString, nil, .deliverImmediately)
    }()

    static func observeChanges(_ action: @escaping () -> Void) -> NSObjectProtocol {
        let _ = installObserver
        return NotificationCenter.default.addObserver(forName: changed, object: nil, queue: nil, using: { _ in action() })
    }

    static func defaultsSuite(bundleIdentifier: String, isExtension: Bool) -> String {
        let identifier = isExtension
            ? String(bundleIdentifier.split(separator: ".").dropLast().joined(separator: "."))
            : bundleIdentifier
        return "group.\(identifier)"
    }

    private static let sharedDefaults: UserDefaults? = {
        guard let identifier = Bundle.main.bundleIdentifier else {
            return nil
        }
        return UserDefaults(suiteName: defaultsSuite(
            bundleIdentifier: identifier,
            isExtension: Bundle.main.bundleURL.pathExtension == "appex"
        ))
    }()

    static func isEnabled(in defaults: UserDefaults?) -> Bool {
        // Refresh the shared domain, including changes made by the containing app
        // while an extension was alive. Missing/invalid settings fail closed.
        defaults?.synchronize()
        return defaults?.object(forKey: key) as? Bool ?? true
    }

    public static var isEnabled: Bool {
        get {
            return isEnabled(in: sharedDefaults)
        }
        set {
            sharedDefaults?.set(newValue, forKey: key)
            sharedDefaults?.synchronize()
            NotificationCenter.default.post(name: changed, object: nil)
            // Extensions are separate processes. Wake their pending request guards
            // after the shared defaults have been flushed, without sending any data.
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: broadcast as CFString), nil, nil, true)
        }
    }

    // Only message receipts, not transport acknowledgements, typing, presence,
    // story views, outgoing messages, or incoming read updates from other clients.
    static let receiptMethods: Set<String> = [
        "messages.readHistory",
        "channels.readHistory",
        "messages.readDiscussion",
        "messages.readSavedHistory",
        "messages.readEncryptedHistory",
        "messages.readMessageContents",
        "channels.readMessageContents",
        "messages.readMentions",
        "messages.readReactions",
        "messages.readPollVotes"
    ]

    static func shouldSuppress(method: String) -> Bool {
        return receiptMethods.contains(method) && isEnabled
    }
}
