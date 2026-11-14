import Foundation
import CoreFoundation

/// Account record identity is stable across the app and its extensions. Never use
/// the currently selected UI account to decide another account's network policy.
public final class EliteReadReceiptSettings {
    static let key = "elite.suppressReadReceipts.v1"
    private static let changed = Notification.Name("EliteReadReceiptSettingsChanged")
    private static let broadcast = "org.elite.read-receipts-changed"
    private static let installObserver: Void = {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            NotificationCenter.default.post(name: EliteReadReceiptSettings.changed, object: nil)
        }, broadcast as CFString, nil, .deliverImmediately)
    }()

    public static func observeChanges(_ action: @escaping () -> Void) -> NSObjectProtocol {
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

    private let defaults: UserDefaults?
    private let prefix: String

    public convenience init(accountId: Int64) {
        self.init(accountId: accountId, defaults: Self.sharedDefaults)
    }

    init(accountId: Int64, defaults: UserDefaults?) {
        self.defaults = defaults
        self.prefix = "elite.account.\(accountId)."
    }

    public var isEnabled: Bool {
        get {
            self.defaults?.synchronize()
            // The old global value is a migration fallback only. Account writes
            // never mutate it, so changing A cannot change B (including extensions).
            if let value = self.defaults?.object(forKey: self.prefix + "suppressReadReceipts") {
                return value as? Bool ?? true
            }
            return Self.isEnabled(in: self.defaults)
        }
        set {
            self.set(newValue, key: "suppressReadReceipts")
        }
    }

    public var activityMode: EliteActivityMode {
        get {
            self.defaults?.synchronize()
            return (self.defaults?.string(forKey: self.prefix + "activityMode")).flatMap(EliteActivityMode.init(rawValue:)) ?? .normal
        }
        set { self.set(newValue.rawValue, key: "activityMode") }
    }

    public var deviceIdentity: EliteDeviceIdentity {
        get {
            self.defaults?.synchronize()
            // v1 saved arbitrary metadata before checking whether Telegram accepted it.
            // Keep it as a recoverable draft, but start upgraded installs with real metadata.
            let values = self.defaults?.dictionary(forKey: self.prefix + "deviceIdentity.v2") as? [String: String] ?? [:]
            return EliteDeviceIdentity(values: values)
        }
        set { self.set(newValue.values, key: "deviceIdentity.v2") }
    }

    public var legacyDeviceIdentityDraft: EliteDeviceIdentity? {
        self.defaults?.synchronize()
        guard self.defaults?.object(forKey: self.prefix + "deviceIdentity.v2") == nil,
              let values = self.defaults?.dictionary(forKey: self.prefix + "deviceIdentity.v1") as? [String: String],
              !values.isEmpty else { return nil }
        return EliteDeviceIdentity(values: values)
    }

    public var confirmCalls: Bool {
        get {
            self.defaults?.synchronize()
            return self.defaults?.object(forKey: self.prefix + "confirmCalls") as? Bool ?? false
        }
        set { self.set(newValue, key: "confirmCalls") }
    }

    public var filterWords: String {
        get { self.defaults?.synchronize(); return self.defaults?.string(forKey: self.prefix + "filterWords") ?? "" }
        set { self.set(EliteContentTools.filterPhrases(newValue).joined(separator: "\n"), key: "filterWords") }
    }

    public var filterEnabled: Bool {
        get { self.defaults?.synchronize(); return self.defaults?.object(forKey: self.prefix + "filterEnabled") as? Bool ?? false }
        set { self.set(newValue, key: "filterEnabled") }
    }

    public var cleanLinks: Bool {
        get { self.defaults?.synchronize(); return self.defaults?.object(forKey: self.prefix + "cleanLinks") as? Bool ?? true }
        set { self.set(newValue, key: "cleanLinks") }
    }

    public var stopAfterVoice: Bool {
        get { self.defaults?.synchronize(); return self.defaults?.object(forKey: self.prefix + "stopAfterVoice") as? Bool ?? true }
        set { self.set(newValue, key: "stopAfterVoice") }
    }

    public var chatQuickActions: [EliteChatQuickAction] {
        get {
            self.defaults?.synchronize()
            guard let values = self.defaults?.stringArray(forKey: self.prefix + "chatQuickActions") else { return EliteChatQuickAction.allCases }
            return EliteChatQuickAction.allCases.filter { values.contains($0.rawValue) }
        }
        set { self.set(EliteChatQuickAction.allCases.filter { newValue.contains($0) }.map(\.rawValue), key: "chatQuickActions") }
    }

    public var avatarStyle: EliteAvatarStyle {
        get {
            guard let data = self.defaults?.data(forKey: self.prefix + "avatars"), let value = try? JSONDecoder().decode(EliteAvatarStyle.self, from: data) else { return EliteAvatarStyle() }
            return value
        }
        set { if let data = try? JSONEncoder().encode(newValue) { self.set(data, key: "avatars") } }
    }

    public func nextDelivery(peerId: Int64) -> String {
        return self.defaults?.string(forKey: self.prefix + "nextDelivery.\(peerId)") ?? "normal"
    }
    public func setNextDelivery(peerId: Int64, mode: String) {
        self.set(mode, key: "nextDelivery.\(peerId)")
    }

    private func set(_ value: Any, key: String) {
        self.defaults?.set(value, forKey: self.prefix + key)
        self.defaults?.synchronize()
        NotificationCenter.default.post(name: Self.changed, object: nil)
        // Extensions are separate processes. Wake their pending request guards
        // after the shared defaults have been flushed, without sending any data.
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: Self.broadcast as CFString), nil, nil, true)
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

    static let activityMethods: Set<String> = ["messages.setTyping", "messages.setEncryptedTyping"]
    static let protectedMethods = receiptMethods.union(activityMethods)

    // Only a deliberately selected history boundary may bypass suppression.
    // Content/listen receipts, typing and all unrelated traffic remain guarded.
    static let explicitHistoryMethods: Set<String> = [
        "messages.readHistory", "channels.readHistory", "messages.readDiscussion",
        "messages.readSavedHistory", "messages.readEncryptedHistory"
    ]

    func shouldSuppress(method: String, explicitHistoryRead: Bool = false) -> Bool {
        if explicitHistoryRead && Self.explicitHistoryMethods.contains(method) {
            return false
        }
        return (Self.receiptMethods.contains(method) && self.isEnabled)
            || (Self.activityMethods.contains(method) && self.activityMode == .hidden)
    }
}

public enum EliteActivityMode: String, CaseIterable {
    case normal, hidden, typing, recordingVoice, uploadingPhoto, uploadingVideo
    case uploadingFile, playingGame, recordingVideoMessage, uploadingVideoMessage, choosingSticker
}

public enum EliteChatQuickAction: String, CaseIterable {
    case deleteIncoming, deleteOutgoing, clearForEveryone, toggleBlock
}
