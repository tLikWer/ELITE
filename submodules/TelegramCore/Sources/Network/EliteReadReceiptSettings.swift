import Foundation
#if canImport(Darwin)
import CoreFoundation
#endif

/// Account record identity is stable across the app and its extensions. Never use
/// the currently selected UI account to decide another account's network policy.
public final class EliteReadReceiptSettings {
    static let key = "elite.suppressReadReceipts.v1"
    private static let changed = Notification.Name("EliteReadReceiptSettingsChanged")
    private static let broadcast = "org.elite.read-receipts-changed"
    private static let installObserver: Void = {
        #if canImport(Darwin)
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            NotificationCenter.default.post(name: EliteReadReceiptSettings.changed, object: nil)
        }, broadcast as CFString, nil, .deliverImmediately)
        #endif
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
    private let localAvatarDirectory: URL?
    private static let clipboardLock = NSLock()
    private static let profileClipboardKey = "elite.profileClipboard.v1"
    private let chatHeaderGradientLock = NSLock()
    private var chatHeaderGradients: [Int64: EliteAvatarGradientAnimation] = [:]

    public convenience init(accountId: Int64) {
        self.init(accountId: accountId, defaults: Self.sharedDefaults)
    }

    init(accountId: Int64, defaults: UserDefaults?, localAvatarDirectory: URL? = nil) {
        self.defaults = defaults
        self.prefix = "elite.account.\(accountId)."
        var avatarRoot = localAvatarDirectory
        #if os(iOS) || os(macOS)
        if avatarRoot == nil, let identifier = Bundle.main.bundleIdentifier {
            let suite = Self.defaultsSuite(bundleIdentifier: identifier, isExtension: Bundle.main.bundleURL.pathExtension == "appex")
            avatarRoot = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suite)?.appendingPathComponent("elite-local-avatars", isDirectory: true)
        }
        #endif
        self.localAvatarDirectory = avatarRoot?.appendingPathComponent("account-\(accountId)", isDirectory: true)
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

    private var deviceIdentities: EliteDeviceIdentityStore {
        return EliteDeviceIdentityStore(defaults: self.defaults, accountPrefix: self.prefix, didWrite: self.notifyChanges)
    }

    public var deviceIdentity: EliteDeviceIdentity {
        get { self.deviceIdentities.current }
        set { self.deviceIdentities.save(newValue) }
    }

    public func deviceIdentityForLogin() -> EliteDeviceIdentity {
        return self.deviceIdentities.profileForLogin()
    }

    public var legacyDeviceIdentityDraft: EliteDeviceIdentity? {
        return self.deviceIdentities.legacyDraft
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

    /// The account record namespace also isolates local presentation across extensions/accounts.
    /// Keeping a separate key per peer avoids decoding the full collection while scrolling.
    public func localPresentationOverride(peerId: Int64) -> EliteLocalPresentationOverride? {
        guard let data = self.defaults?.data(forKey: self.prefix + "presentation.v1.\(peerId)"),
              let value = try? JSONDecoder().decode(EliteLocalPresentationOverride.self, from: data),
              value.version == 1 else { return nil }
        return value
    }

    public func setLocalPresentationOverride(peerId: Int64, value: EliteLocalPresentationOverride?) {
        let key = "presentation.v1.\(peerId)"
        let removedImages = (self.localPresentationOverride(peerId: peerId)?.imageIds ?? []).subtracting(value?.imageIds ?? [])
        if let value, value != EliteLocalPresentationOverride() {
            guard value.version == 1, let data = try? JSONEncoder().encode(value) else { return }
            self.set(data, key: key)
        } else {
            self.defaults?.removeObject(forKey: self.prefix + key)
            self.notifyChanges()
        }
        if !removedImages.isEmpty {
            let used = Set(self.localPresentationPeerIds.flatMap { self.localPresentationOverride(peerId: $0)?.imageIds ?? [] })
            for id in removedImages.subtracting(used) {
                if let url = self.localAvatarURL(imageId: id) { try? FileManager.default.removeItem(at: url) }
            }
        }
    }

    /// Data is picked/resized locally. The only accepted payloads are bounded PNG/JPEG files.
    /// Write the durable asset before publishing its reference so observers never see a missing file.
    public func setLocalAvatarImage(peerId: Int64, data: Data) throws {
        let imageId = try self.writeAvatarImage(data, directory: self.localAvatarDirectory)
        var value = self.localPresentationOverride(peerId: peerId) ?? EliteLocalPresentationOverride()
        value.avatarImageId = imageId
        self.setLocalPresentationOverride(peerId: peerId, value: value)
    }

    private func writeAvatarImage(_ data: Data, directory: URL?) throws -> String {
        guard data.count <= 5 * 1024 * 1024,
              data.starts(with: [0xff, 0xd8, 0xff]) || data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) else { throw EliteLocalAvatarError.invalidImage }
        guard self.defaults != nil, let directory else { throw EliteLocalAvatarError.storageUnavailable }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let imageId = UUID().uuidString.lowercased()
        let url = directory.appendingPathComponent(imageId + ".image")
        try data.write(to: url, options: .atomic)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
        return imageId
    }

    private var clipboardDirectory: URL? {
        return self.localAvatarDirectory?.deletingLastPathComponent().appendingPathComponent("profile-clipboard", isDirectory: true)
    }

    public var copiedProfile: EliteProfileSnapshot? {
        guard let data = self.defaults?.data(forKey: Self.profileClipboardKey) else { return nil }
        return try? JSONDecoder().decode(EliteProfileSnapshot.self, from: data)
    }

    private func clipboardImage(_ id: String) -> URL? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        return self.clipboardDirectory?.appendingPathComponent(uuid.uuidString.lowercased() + ".image")
    }

    public func copyProfile(_ profile: EliteProfileSnapshot, avatarData: Data?) throws {
        guard let defaults = self.defaults else { throw EliteLocalAvatarError.storageUnavailable }
        Self.clipboardLock.lock()
        defer { Self.clipboardLock.unlock() }
        let previous = self.copiedProfile?.imageId
        var snapshot = profile
        snapshot.imageId = try avatarData.map { try self.writeAvatarImage($0, directory: self.clipboardDirectory) }
        defaults.set(try JSONEncoder().encode(snapshot), forKey: Self.profileClipboardKey)
        if let previous, let url = self.clipboardImage(previous) { try? FileManager.default.removeItem(at: url) }
    }

    public func pasteProfile(peerId: Int64) throws {
        let snapshot: EliteProfileSnapshot = try {
            Self.clipboardLock.lock()
            defer { Self.clipboardLock.unlock() }
            guard var profile = self.copiedProfile else { throw EliteLocalAvatarError.storageUnavailable }
            if let id = profile.imageId {
                guard let url = self.clipboardImage(id) else { throw EliteLocalAvatarError.invalidImage }
                profile.imageId = try self.writeAvatarImage(Data(contentsOf: url), directory: self.localAvatarDirectory)
            }
            return profile
        }()
        var value = self.localPresentationOverride(peerId: peerId) ?? .init()
        value.pastedProfile = snapshot
        self.setLocalPresentationOverride(peerId: peerId, value: value)
    }

    public func pastedProfile(peerId: Int64) -> EliteProfileSnapshot? {
        return self.localPresentationOverride(peerId: peerId)?.pastedProfile
    }

    public func localAvatarImageId(peerId: Int64) -> String? {
        guard let value = self.localPresentationOverride(peerId: peerId) else { return nil }
        if let pasted = value.pastedProfile { return pasted.imageId }
        return value.avatarImageId
    }

    public func removePastedProfile(peerId: Int64) {
        guard var value = self.localPresentationOverride(peerId: peerId), value.pastedProfile != nil else { return }
        value.pastedProfile = nil
        self.setLocalPresentationOverride(peerId: peerId, value: value)
    }

    public func removeLocalAvatarImage(peerId: Int64) {
        guard var value = self.localPresentationOverride(peerId: peerId) else { return }
        value.avatarImageId = nil
        self.setLocalPresentationOverride(peerId: peerId, value: value)
    }

    public func localAvatarURL(imageId: String) -> URL? {
        // Stored/imported metadata cannot escape the account's asset directory.
        guard let uuid = UUID(uuidString: imageId) else { return nil }
        return self.localAvatarDirectory?.appendingPathComponent(uuid.uuidString.lowercased() + ".image", isDirectory: false)
    }

    public func resetLocalPresentation() {
        let imageIds = Set(self.localPresentationPeerIds.flatMap { self.localPresentationOverride(peerId: $0)?.imageIds ?? [] })
        let prefix = self.prefix + "presentation.v1."
        for key in self.defaults?.dictionaryRepresentation().keys ?? Dictionary<String, Any>().keys where key.hasPrefix(prefix) {
            self.defaults?.removeObject(forKey: key)
        }
        for imageId in imageIds {
            if let url = self.localAvatarURL(imageId: imageId) { try? FileManager.default.removeItem(at: url) }
        }
        self.notifyChanges()
    }

    public var localPresentationPeerIds: [Int64] {
        let prefix = self.prefix + "presentation.v1."
        return (self.defaults?.dictionaryRepresentation().keys ?? Dictionary<String, Any>().keys)
            .filter { $0.hasPrefix(prefix) }.compactMap { Int64($0.dropFirst(prefix.count)) }.filter {
                guard let stored = self.localPresentationOverride(peerId: $0) else { return false }
                return stored != EliteLocalPresentationOverride()
            }.sorted()
    }

    /// Ephemeral account-instance state: no preferences, asset files or Darwin notification writes.
    public func chatHeaderGradient(peerId: Int64) -> EliteAvatarGradientAnimation? {
        self.chatHeaderGradientLock.lock(); defer { self.chatHeaderGradientLock.unlock() }
        return self.chatHeaderGradients[peerId]
    }

    public func setChatHeaderGradient(peerId: Int64, value: EliteAvatarGradientAnimation?) {
        self.chatHeaderGradientLock.lock()
        let changed = self.chatHeaderGradients[peerId] != value
        self.chatHeaderGradients[peerId] = value
        self.chatHeaderGradientLock.unlock()
        if changed { NotificationCenter.default.post(name: Self.changed, object: nil) }
    }

    public func avatarPresentationOverride(peerId: Int64, hasPhoto: Bool, surface: EliteAvatarPresentationSurface = .standard) -> EliteLocalPresentationOverride? {
        var value = self.localPresentationOverride(peerId: peerId)?.visibleAppearance
        if value?.gradientAnimation == nil, value?.avatarStyle == nil, value?.avatarImageId == nil,
           let gradient = self.defaultPresentationMask.gradientAnimation, self.avatarStyle.applies(to: peerId, hasPhoto: hasPhoto) {
            var inherited = value ?? EliteLocalPresentationOverride()
            inherited.gradientAnimation = gradient
            value = inherited
        }
        guard surface == .chatHeader, let gradient = self.chatHeaderGradient(peerId: peerId), !hasPhoto, value?.avatarImageId == nil else { return value }
        return (value ?? EliteLocalPresentationOverride()).applyingChatHeaderGradient(gradient, fallback: self.avatarStyle, hasPhoto: hasPhoto)
    }

    public func resolvedAvatarStyle(peerId: Int64, hasPhoto: Bool, surface: EliteAvatarPresentationSurface = .standard) -> EliteAvatarStyle? {
        let fallback = self.avatarStyle
        if let value = self.avatarPresentationOverride(peerId: peerId, hasPhoto: hasPhoto, surface: surface) {
            return value.resolvedAvatarStyle(fallback: fallback, peerId: peerId, hasPhoto: hasPhoto)
        }
        return fallback.applies(to: peerId, hasPhoto: hasPhoto) ? fallback : nil
    }

    public var defaultPresentationMask: EliteLocalPresentationOverride {
        get {
            guard let data = self.defaults?.data(forKey: self.prefix + "presentationMask"),
                  let value = try? JSONDecoder().decode(EliteLocalPresentationOverride.self, from: data) else { return .init() }
            return value
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { self.set(data, key: "presentationMask") }
        }
    }

    public func presentationMask(peerId: Int64) -> EliteLocalPresentationOverride {
        return (self.localPresentationOverride(peerId: peerId)?.visibleAppearance ?? .init()).inheritingMask(self.defaultPresentationMask)
    }

    public func localDisplayTitle(peerId: Int64, original: String, first: String = "", last: String = "", lastNameFirst: Bool = false) -> String {
        let mask = self.presentationMask(peerId: peerId)
        return mask.displayTitle(original: original, first: first, last: last, lastNameFirst: lastNameFirst)
    }

    public func nextDelivery(peerId: Int64) -> String {
        return self.defaults?.string(forKey: self.prefix + "nextDelivery.\(peerId)") ?? "normal"
    }
    public func setNextDelivery(peerId: Int64, mode: String) {
        self.set(mode, key: "nextDelivery.\(peerId)")
    }

    private func set(_ value: Any, key: String) {
        self.defaults?.set(value, forKey: self.prefix + key)
        self.notifyChanges()
    }

    private func notifyChanges() {
        self.defaults?.synchronize()
        NotificationCenter.default.post(name: Self.changed, object: nil)
        // Extensions are separate processes. Wake their pending request guards
        // after the shared defaults have been flushed, without sending any data.
        #if canImport(Darwin)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: Self.broadcast as CFString), nil, nil, true)
        #endif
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
