import Foundation
import EliteAutomation
import Postbox
import SwiftSignalKit

public struct EliteAutomationAdapterError: Error, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { self.message }
}

private final class EliteAutomationHost: EAActionHost {
    weak var service: EliteAutomationService?
    func values(for context: EAExecutionContext) -> [String: EAValue] {
        return self.service?.liveValues() ?? [:]
    }
    func didFinish(context: EAExecutionContext, status: EARunStatus) {
        Queue.mainQueue().async { [weak self] in
            self?.service?.avatarScopes.finish(runId: context.runId, succeeded: status == .succeeded)
        }
    }
    func networkCost(for request: EAActionRequest) -> Int {
        if request.action == "telegram.sendTemplate" {
            guard let service = self.service, let id = request.parameters["templateId"]?.string, let template = try? service.messageTemplates.load(id: id) else { return Int.max }
            return template.messages.count
        }
        if request.action == "elite.spam" {
            let value = request.parameters["count"]?.number ?? 1
            return value.isFinite ? Int(min(20, max(1, value))) : Int.max
        }
        if request.action == "elite.editAnimation" {
            let value = request.parameters["style"]?.number ?? 0
            guard value.isFinite, let style = EliteTextAnimationStyle(rawValue: Int(min(4, max(0, value)))) else { return Int.max }
            return style.frames(text: request.parameters["text"]?.string ?? "").count
        }
        return 1
    }
    func execute(_ request: EAActionRequest, completion: @escaping (Result<EAValue, Error>) -> Void) -> EACancellation? {
        guard let service = self.service else {
            completion(.failure(EliteAutomationAdapterError("Account is no longer available")))
            return nil
        }
        return service.execute(request, completion: completion)
    }
}

/// One service per TelegramEngine/account. It is dormant in extensions: only the main app starts it.
/// Telegram continues to own network policy, sending, account sessions and receipt suppression.
public final class EliteAutomationService {
    unowned let engine: TelegramEngine
    public let store: EAStore?
    public let registry: EARegistry
    public let messageTemplates: EliteAutomationMessageTemplateStore
    public var editMessageTemplate: ((String, ((Bool) -> Void)?) -> Void)?
    public private(set) var runtime: EARuntime?
    public private(set) var storageError: String?
    private let host = EliteAutomationHost()
    let subscriptions = DisposableSet()
    private let chatContextSubscription = MetaDisposable()
    private var settingsObserver: NSObjectProtocol?
    private var started = false
    private var foreground = false
    private var accountSelected = false
    private var currentChat: PeerId?
    private var currentChatOwner: String?
    private var previousChat: PeerId?
    private let navigationSnapshot = Atomic<(current: PeerId?, previous: PeerId?)>(value: (nil, nil))
    private let currentChatSnapshot = Atomic<[String: EAValue]>(value: [:])
    private var lastAnonymous: Bool
    private var settingsCausation: [String] = []
    private var featureSnapshot: [String: EAValue] = [:]
    private var scheduleTimer: SwiftSignalKit.Timer?
    private let anonymousLeases = EASettingLeaseManager<Bool>()
    let avatarScopes: EliteAutomationAvatarScopes
    private var typingPeers: [PeerActivitySpace: Set<PeerId>] = [:]
    private var expectedEvents: [String: (causation: [String], expires: Date, owner: String, values: [String: EAValue])] = [:]
    private let contextChangesPipe = ValuePipe<Void>()
    private var presenceExpirationTimer: SwiftSignalKit.Timer?
    public var uiAction: ((EAActionRequest, @escaping (Result<EAValue, Error>) -> Void) -> EACancellation?)?

    init(engine: TelegramEngine) {
        self.engine = engine
        self.avatarScopes = EliteAutomationAvatarScopes(settings: engine.account.network.eliteSettings)
        self.registry = EARegistry()
        self.messageTemplates = EliteAutomationMessageTemplateStore(account: engine.account)
        self.lastAnonymous = engine.account.network.eliteSettings.isEnabled
        do {
            self.store = try EAStore(directory: URL(fileURLWithPath: engine.account.basePath).appendingPathComponent("elite-automations", isDirectory: true), accountId: String(engine.account.id.int64))
        } catch {
            self.store = nil
            self.storageError = error.localizedDescription
        }
        self.host.service = self
        self.registerComponents()
        if let store = self.store {
            self.runtime = EARuntime(store: store, registry: self.registry, host: self.host)
        }
    }

    deinit {
        let avatarScopes = self.avatarScopes
        Queue.mainQueue().justDispatch { avatarScopes.releaseAll() }
        self.subscriptions.dispose()
        self.chatContextSubscription.dispose()
        self.scheduleTimer?.invalidate()
        self.presenceExpirationTimer?.invalidate()
        if let observer = self.settingsObserver { NotificationCenter.default.removeObserver(observer) }
    }

    public var changes: Signal<Void, NoError> {
        return Signal { [weak self] subscriber in
            let token = self?.store?.observe { subscriber.putNext(()) }
            let contextDisposable = self?.contextChangesPipe.signal().start(next: { subscriber.putNext(()) })
            subscriber.putNext(())
            return ActionDisposable { token?.cancel(); contextDisposable?.dispose() }
        }
    }

    public func event(kind: String, values: [String: EAValue] = [:]) -> EAEvent {
        var values = values
        let navigation = self.navigationSnapshot.with { $0 }
        if let currentChat = navigation.current, values["chat"] == nil {
            values["chat"] = .reference(type: .chat, id: String(currentChat.toInt64()))
        }
        if let currentChat = navigation.current { values["currentChat"] = .reference(type: .chat, id: String(currentChat.toInt64())) }
        let currentValues = self.currentChatSnapshot.with { $0 }
        values["currentChatType"] = currentValues["chatType"]
        values["currentChatUser"] = currentValues["user"]
        if let previousChat = navigation.previous { values["previousChat"] = .reference(type: .chat, id: String(previousChat.toInt64())) }
        values["account"] = .text(String(self.engine.account.id.int64))
        values["currentUser"] = .reference(type: .user, id: String(self.engine.account.peerId.toInt64()))
        values["savedMessages"] = .reference(type: .chat, id: String(self.engine.account.peerId.toInt64()))
        values["anonymous"] = .bool(self.engine.account.network.eliteSettings.isEnabled)
        return EAEvent(kind: kind, accountId: String(self.engine.account.id.int64), values: values)
    }

    @discardableResult public func run(automationId: String, dryRun: Bool, values: [String: EAValue] = [:], completion: @escaping (EARunRecord) -> Void) -> EACancellation? {
        return self.runtime?.run(automationId: automationId, event: self.event(kind: "manual", values: values), dryRun: dryRun, completion: completion)
    }

    public func dispatch(kind: String, values: [String: EAValue] = [:]) {
        guard Queue.mainQueue().isCurrent() else {
            Queue.mainQueue().async { [weak self] in self?.dispatch(kind: kind, values: values) }
            return
        }
        var event = self.event(kind: kind, values: values)
        let key = kind + ":" + (event.values["chat"]?.string ?? "")
        if let expected = self.expectedEvents[key] {
            if expected.expires <= Date() { self.expectedEvents.removeValue(forKey: key) }
            else if expected.values.allSatisfy({ event.values[$0.key] == $0.value }) {
                self.expectedEvents.removeValue(forKey: key)
                event.causation = expected.causation
            }
        }
        self.runtime?.dispatch(event: event)
    }

    public func profileVisibilityChanged(peerId: EnginePeer.Id, visible: Bool) {
        self.dispatch(kind: visible ? "profile.opened" : "profile.closed", values: ["chat": .reference(type: .chat, id: String(peerId.toInt64()))])
    }

    public func setAccountSelected(_ selected: Bool) {
        assert(Queue.mainQueue().isCurrent())
        self.accountSelected = selected
        if !selected { self.avatarScopes.releaseAll() }
    }

    public func setForeground(_ value: Bool) {
        assert(Queue.mainQueue().isCurrent())
        if !self.started {
            self.started = true
            self.startObserving()
            self.dispatch(kind: "app.launched")
        }
        guard self.foreground != value else { return }
        self.foreground = value
        if !value {
            self.runtime?.cancelAll()
            self.avatarScopes.releaseAll()
            let settings = self.engine.account.network.eliteSettings
            if let restored = self.anonymousLeases.releaseAll(current: settings.isEnabled) { settings.isEnabled = restored }
        }
        self.dispatch(kind: value ? "app.foreground" : "app.background")
        self.scheduleTimer?.invalidate()
        self.scheduleTimer = nil
        if value {
            self.checkSchedules()
            self.scheduleTimer = SwiftSignalKit.Timer(timeout: 15, repeat: true, completion: { [weak self] in self?.checkSchedules() }, queue: Queue.mainQueue())
            self.scheduleTimer?.start()
        }
    }

    public func openChat(peer: EnginePeer, owner: String) {
        assert(Queue.mainQueue().isCurrent())
        if self.currentChat == peer.id {
            self.currentChatOwner = owner
            return
        }
        let previous = self.currentChat
        self.previousChat = previous
        let _ = self.navigationSnapshot.swap((self.currentChat, previous))
        if let previous = previous {
            self.releaseAnonymousScope(previous)
            self.avatarScopes.release(peerId: previous.toInt64())
            self.dispatch(kind: "chat.closed", values: self.currentChatSnapshot.with { $0 })
        }
        self.currentChat = peer.id
        self.currentChatOwner = owner
        let _ = self.navigationSnapshot.swap((peer.id, previous))
        let _ = self.currentChatSnapshot.swap(self.peerValues(peer))
        var previousValues: [String: EAValue]?
        self.chatContextSubscription.set((self.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.IsContact(id: peer.id),
            TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peer.id),
            TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: peer.id),
            TelegramEngine.EngineData.Item.Peer.Presence(id: peer.id)
        ) |> deliverOnMainQueue).start(next: { [weak self] isContact, unreadCount, group, presence in
            guard let self = self, self.currentChat == peer.id else { return }
            var values = self.peerValues(peer)
            values["isContact"] = .bool(isContact)
            values.merge(self.chatStateValues(unreadCount: unreadCount, group: group, presence: presence), uniquingKeysWith: { _, rhs in rhs })
            let _ = self.currentChatSnapshot.swap(values)
            self.schedulePresenceExpiration(peerId: peer.id, values: values)
            self.contextChangesPipe.putNext(())
            defer { previousValues = values }
            if let old = previousValues {
                guard self.foreground else { return }
                if old["unreadCount"] != values["unreadCount"] { self.dispatch(kind: "chat.unreadChanged", values: values) }
                if old["isArchived"] != values["isArchived"] { self.dispatch(kind: "chat.archiveChanged", values: values) }
                if old["presence"] != values["presence"] || old["presenceUntil"] != values["presenceUntil"] { self.dispatch(kind: "chat.presenceChanged", values: values) }
            } else {
                self.dispatch(kind: "chat.opened", values: values)
                if previous != nil { self.dispatch(kind: "chat.switched", values: values) }
            }
        }))
    }

    /// Called only for a removed/popped chat, not a sheet or a pushed profile.
    public func closeChat(owner: String) {
        assert(Queue.mainQueue().isCurrent())
        guard self.currentChatOwner == owner, let peer = self.currentChat else { return }
        let values = self.currentChatSnapshot.with { $0 }
        self.chatContextSubscription.set(nil)
        self.presenceExpirationTimer?.invalidate()
        self.presenceExpirationTimer = nil
        self.currentChat = nil
        self.currentChatOwner = nil
        self.previousChat = peer
        let _ = self.navigationSnapshot.swap((nil, peer))
        let _ = self.currentChatSnapshot.swap([:])
        self.contextChangesPipe.putNext(())
        self.releaseAnonymousScope(peer)
        self.avatarScopes.release(peerId: peer.toInt64())
        self.dispatch(kind: "chat.closed", values: values)
    }

    public func peerValues(_ peer: EnginePeer) -> [String: EAValue] {
        var values: [String: EAValue] = ["chat": .reference(type: .chat, id: String(peer.id.toInt64())), "chatTitle": .text(peer.debugDisplayTitle)]
        values["hasProfilePhoto"] = .bool(peer.smallProfileImage != nil)
        switch peer {
        case let .user(user):
            values["chatType"] = .text(user.id == self.engine.account.peerId ? "savedMessages" : "private")
            values["isBot"] = .bool(user.botInfo != nil)
            values["firstName"] = .text(user.firstName ?? "")
            values["lastName"] = .text(user.lastName ?? "")
            values["username"] = .text(user.username ?? "")
            values["user"] = .reference(type: .user, id: String(user.id.toInt64()))
        case .legacyGroup: values["chatType"] = .text("group")
        case .community: values["chatType"] = .text("community")
        case let .channel(channel):
            if case .broadcast = channel.info { values["chatType"] = .text("channel") } else { values["chatType"] = .text("group") }
        case .secretChat: values["chatType"] = .text("secretChat")
        }
        let settings = self.engine.account.network.eliteSettings
        values["originalName"] = .text(peer.debugDisplayTitle)
        values["localName"] = .text(settings.localDisplayTitle(peerId: peer.id.toInt64(), original: peer.debugDisplayTitle, first: values["firstName"]?.string ?? peer.debugDisplayTitle, last: values["lastName"]?.string ?? ""))
        let current = self.currentChatSnapshot.with { $0 }
        if current["chat"] == values["chat"] {
            for key in ["isContact", "unreadCount", "isArchived", "presence", "presenceUntil"] { values[key] = current[key] }
        }
        return values
    }

    private func chatStateValues(unreadCount: Int, group: EngineChatList.Group?, presence: EnginePeer.Presence?) -> [String: EAValue] {
        var values: [String: EAValue] = ["unreadCount": .number(Double(unreadCount)), "presence": .null, "presenceUntil": .null]
        if case .archive? = group { values["isArchived"] = .bool(true) } else { values["isArchived"] = .bool(false) }
        if let presence = presence {
            switch presence.status {
            case let .present(until):
                values["presence"] = .text(Double(until) > Date().timeIntervalSince1970 ? "online" : "offline")
                values["presenceUntil"] = .date(Double(until))
            case .recently: values["presence"] = .text("recently")
            case .lastWeek: values["presence"] = .text("lastWeek")
            case .lastMonth: values["presence"] = .text("lastMonth")
            case .longTimeAgo: values["presence"] = .text("longTimeAgo")
            }
        }
        return values
    }

    private func schedulePresenceExpiration(peerId: PeerId, values: [String: EAValue]) {
        self.presenceExpirationTimer?.invalidate()
        self.presenceExpirationTimer = nil
        guard values["presence"] == .text("online"), case let .date(until)? = values["presenceUntil"] else { return }
        self.presenceExpirationTimer = SwiftSignalKit.Timer(timeout: max(0.05, until - Date().timeIntervalSince1970), repeat: false, completion: { [weak self] in
            guard let self = self, self.currentChat == peerId else { return }
            var current = self.currentChatSnapshot.with { $0 }
            guard current["presenceUntil"] == .date(until), current["presence"] == .text("online") else { return }
            if Date().timeIntervalSince1970 < until { self.schedulePresenceExpiration(peerId: peerId, values: current); return }
            current["presence"] = .text("offline")
            let _ = self.currentChatSnapshot.swap(current)
            self.contextChangesPipe.putNext(())
            if self.foreground { self.dispatch(kind: "chat.presenceChanged", values: current) }
        }, queue: Queue.mainQueue())
        self.presenceExpirationTimer?.start()
    }

    private func startObserving() {
        let account = self.engine.account
        self.subscriptions.add(self.startMessageEventAdapters(isForeground: { [weak self] in self?.foreground ?? false }))
        self.subscriptions.add(self.startProfileEventAdapters(isForeground: { [weak self] in self?.foreground ?? false }))
        self.subscriptions.add((account.stateManager.eliteAutomationMessages |> mapToSignal { messages in
            account.postbox.transaction { transaction in messages.map { message in
                (message, transaction.isPeerContact(peerId: message.author?.id ?? message.id.peerId))
            } }
        } |> deliverOnMainQueue).start(next: { [weak self] messages in
            guard let self = self, self.foreground else { return }
            for (message, isContact) in messages {
                // Expiring/secret content stays in its original lifecycle, never in automation history.
                guard message.flags.contains(.Incoming), self.canCaptureMessage(message) else { continue }
                var event = self.event(kind: "message.received", values: self.messageValues(message))
                event.values["isContact"] = .bool(isContact)
                event.id = "received:\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)"
                event.date = Date(timeIntervalSince1970: Double(message.timestamp))
                self.runtime?.dispatch(event: event)
                if let type = event.values["messageType"]?.string {
                    var mediaEvent = event; mediaEvent.id += ":media"; mediaEvent.kind = "message." + type
                    self.runtime?.dispatch(event: mediaEvent)
                    if let mediaType = event.values["mediaType"]?.string, mediaType != type {
                        var subtypeEvent = event; subtypeEvent.id += ":mediaType"; subtypeEvent.kind = "message." + mediaType
                        self.runtime?.dispatch(event: subtypeEvent)
                    }
                }
                if event.values["isReply"]?.bool == true {
                    var replyEvent = event; replyEvent.id += ":reply"; replyEvent.kind = "message.replyReceived"
                    self.runtime?.dispatch(event: replyEvent)
                }
                if event.values["hasMention"]?.bool == true {
                    var mentionEvent = event; mentionEvent.id += ":mention"; mentionEvent.kind = "message.mentioned"
                    self.runtime?.dispatch(event: mentionEvent)
                }
                if event.values["hasLink"]?.bool == true {
                    var linkEvent = event; linkEvent.id += ":link"; linkEvent.kind = "message.link"
                    self.runtime?.dispatch(event: linkEvent)
                }
            }
        }))
        self.subscriptions.add((account.stateManager.reactionNotifications |> deliverOnMainQueue).start(next: { [weak self] reactions in
            guard let self = self, self.foreground else { return }
            for reaction in reactions {
                guard self.canCaptureMessage(reaction.message) else { continue }
                var event = self.event(kind: "reaction.received", values: self.messageValues(reaction.message))
                event.id = "reaction:\(reaction.message.id):\(reaction.reactionAuthor.id):\(reaction.timestamp)"
                event.date = Date(timeIntervalSince1970: Double(reaction.timestamp))
                event.values["sender"] = .reference(type: .user, id: String(reaction.reactionAuthor.id.toInt64()))
                self.runtime?.dispatch(event: event)
            }
        }))
        self.subscriptions.add((account.stateManager.appliedIncomingReadMessages |> deliverOnMainQueue).start(next: { [weak self] ids in
            guard let self = self, self.foreground else { return }
            for id in ids where id.namespace == Namespaces.Message.Cloud { self.dispatch(kind: "message.read", values: self.messageIdValues(id)) }
        }))
        self.subscriptions.add((account.stateManager.deletedMessages |> deliverOnMainQueue).start(next: { [weak self] ids in
            guard let self = self, self.foreground else { return }
            for id in ids {
                // A global deletion without a resolved peer cannot safely inherit the currently open chat.
                if case let .messageId(id) = id, id.namespace == Namespaces.Message.Cloud { self.dispatch(kind: "message.deleted", values: self.messageIdValues(id)) }
            }
        }))
        var connectionObserver = EAValueSnapshotObserver()
        self.subscriptions.add((account.network.connectionStatus |> deliverOnMainQueue).start(next: { [weak self] status in
            let value: String
            switch status { case .waitingForNetwork: value = "offline"; case .connecting: value = "connecting"; case .updating: value = "updating"; case .online: value = "online" }
            guard connectionObserver.update(["connection": .text(value)], isForeground: true) != nil else { return }
            self?.dispatch(kind: "connection.changed", values: ["connection": .text(value)])
        }))
        self.subscriptions.add((account.allPeerInputActivities() |> deliverOnMainQueue).start(next: { [weak self] spaces in
            guard let self = self else { return }
            var next: [PeerActivitySpace: Set<PeerId>] = [:]
            for (space, activities) in spaces {
                next[space] = Set(activities.compactMap { peer, activity -> PeerId? in
                    if case .typingText = activity { return peer }; return nil
                })
            }
            if self.foreground {
                for space in Set(self.typingPeers.keys).union(next.keys) {
                    let old = self.typingPeers[space] ?? []
                    let current = next[space] ?? []
                    for (kind, peers) in [("chat.typingStarted", current.subtracting(old)), ("chat.typingStopped", old.subtracting(current))] {
                        for peer in peers {
                            var values: [String: EAValue] = ["chat": .reference(type: .chat, id: String(space.peerId.toInt64())), "sender": .reference(type: .user, id: String(peer.toInt64()))]
                            if case let .thread(id) = space.category { values["threadId"] = .text(String(id)) }
                            self.dispatch(kind: kind, values: values)
                        }
                    }
                }
            }
            self.typingPeers = next
        }))
        self.featureSnapshot = self.liveValues()
        self.settingsObserver = EliteReadReceiptSettings.observeChanges { [weak self] in
            Queue.mainQueue().async { self?.settingsChanged() }
        }
    }

    private func settingsChanged() {
        let values = self.liveValues()
        guard values != self.featureSnapshot else { return }
        let anonymous = self.engine.account.network.eliteSettings.isEnabled
        if self.settingsCausation.isEmpty, anonymous != self.lastAnonymous { self.anonymousLeases.externalChange(anonymous) }
        self.featureSnapshot = values
        self.contextChangesPipe.putNext(())
        var event = self.event(kind: "elite.changed", values: values)
        event.causation = self.settingsCausation
        self.runtime?.dispatch(event: event)
        self.lastAnonymous = anonymous
    }

    private func releaseAnonymousScope(_ peer: PeerId) {
        let settings = self.engine.account.network.eliteSettings
        if let restored = self.anonymousLeases.releaseScope(String(peer.toInt64()), current: settings.isEnabled) {
            self.lastAnonymous = restored
            settings.isEnabled = restored
        }
    }

    func liveValues() -> [String: EAValue] {
        let settings = self.engine.account.network.eliteSettings
        return ["anonymous": .bool(settings.isEnabled), "elite.anonymous": .bool(settings.isEnabled), "elite.confirmCalls": .bool(settings.confirmCalls), "elite.cleanLinks": .bool(settings.cleanLinks), "elite.filterEnabled": .bool(settings.filterEnabled), "elite.filterWords": .text(settings.filterWords), "elite.stopAfterVoice": .bool(settings.stopAfterVoice), "elite.activityMode": .text(settings.activityMode.rawValue)]
    }

    private func messageIdValues(_ id: MessageId) -> [String: EAValue] {
        return ["chat": .reference(type: .chat, id: String(id.peerId.toInt64())), "message": .reference(type: .message, id: "\(id.peerId.toInt64()):\(id.namespace):\(id.id)"), "messageId": .number(Double(id.id))]
    }

    func canCaptureMessage(_ message: Message) -> Bool {
        return eliteOrdinaryLocalMessage(message)
    }

    func messageValues(_ message: Message) -> [String: EAValue] {
        var values = self.messageIdValues(message.id)
        if let peer = message.peers[message.id.peerId] { values.merge(self.peerValues(EnginePeer(peer)), uniquingKeysWith: { _, rhs in rhs }) }
        values["text"] = .text(message.text)
        values["caption"] = .text(message.media.isEmpty ? "" : message.text)
        values["hasMedia"] = .bool(!message.media.isEmpty)
        values["textLength"] = .number(Double(message.text.count))
        values["hasLink"] = .bool(!EliteContentTools.links(in: message.text).isEmpty)
        var kind = message.media.isEmpty ? "text" : "other"
        for media in message.media {
            if media is TelegramMediaWebpage, kind == "other" { kind = "text" }
            if media is TelegramMediaImage { kind = "photo" }
            if media is TelegramMediaContact { kind = "contact" }
            if media is TelegramMediaMap { kind = "location" }
            if media is TelegramMediaPoll { kind = "poll" }
            if media is TelegramMediaDice { kind = "dice" }
            if media is TelegramMediaGame { kind = "game" }
            if let file = media as? TelegramMediaFile {
                kind = file.isSticker ? "sticker" : file.isAnimated ? "gif" : file.isInstantVideo ? "videoMessage" : file.isVoice ? "voice" : file.isVideo ? "video" : file.mimeType.lowercased().hasPrefix("audio/") ? "audio" : "file"
                if let size = file.size { values["fileSize"] = .number(Double(size)) }
            }
        }
        // Existing file conditions/triggers continue to include audio documents.
        values["messageType"] = .text(kind == "audio" ? "file" : kind)
        values["mediaType"] = .text(kind)
        values.merge(self.automationMediaValues(message), uniquingKeysWith: { _, rhs in rhs })
        values["isReply"] = .bool(message.attributes.contains { $0 is ReplyMessageAttribute })
        values["hasMention"] = .bool(message.attributes.contains { $0 is ConsumablePersonalMentionMessageAttribute })
        if let author = message.author {
            values["sender"] = .reference(type: .user, id: String(author.id.toInt64()))
            if let user = author as? TelegramUser {
                values["senderFirstName"] = .text(user.firstName ?? "")
                values["senderLastName"] = .text(user.lastName ?? "")
                values["senderUsername"] = .text(user.username ?? "")
                values["senderIsBot"] = .bool(user.botInfo != nil)
            }
        }
        return values
    }

    private func checkSchedules() {
        guard self.foreground else { return }
        // The runtime claims due schedules durably before enqueueing them; no background keep-alive.
        self.runtime?.tick(now: Date())
    }

    fileprivate func execute(_ request: EAActionRequest, completion: @escaping (Result<EAValue, Error>) -> Void) -> EACancellation? {
        let disposable = MetaDisposable()
        let cancelled = Atomic(value: false)
        Queue.mainQueue().async { [weak self] in
            guard let self = self, !cancelled.with({ $0 }) else { return }
            let localBackgroundActions: Set<String> = ["anonymous.get", "anonymous.set", "anonymous.toggle", "anonymous.release", "elite.setting.get", "elite.setting.set", "presentation.set", "presentation.get", "presentation.reset", "text.cleanLinks", "telegram.emojiStatus.get"]
            guard self.foreground || localBackgroundActions.contains(request.action) else { completion(.failure(EliteAutomationAdapterError("Open Elite to run this action"))); return }
            self.perform(request, disposable: disposable, completion: completion)
        }
        return EACancellation { let _ = cancelled.swap(true); disposable.dispose() }
    }

    private func perform(_ request: EAActionRequest, disposable: MetaDisposable, completion originalCompletion: @escaping (Result<EAValue, Error>) -> Void) {
        let p = request.parameters
        let settings = self.engine.account.network.eliteSettings
        let completion: (Result<EAValue, Error>) -> Void = { [weak self] result in
            if case .failure = result {
                Queue.mainQueue().async {
                    self?.expectedEvents = self?.expectedEvents.filter { $0.value.owner != request.context.runId } ?? [:]
                    originalCompletion(result)
                }
            } else { originalCompletion(result) }
        }
        self.settingsCausation = request.context.event.causation
        defer { self.settingsCausation = [] }
        do {
            if ["telegram.sendText", "telegram.sendTemplate", "telegram.sendMedia", "telegram.reply", "telegram.forward", "elite.spam", "elite.editAnimation"].contains(request.action) {
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                if eliteBlocksOutgoing(network: self.engine.account.network, accountPeerId: self.engine.account.peerId, to: peer) {
                    throw EliteAutomationAdapterError("Outgoing messages are blocked locally for this chat")
                }
            }
            if ["ui.openChat", "ui.openProfile", "telegram.archive", "telegram.read"].contains(request.action) {
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                self.expectedEvents = self.expectedEvents.filter { $0.value.expires > Date() }
                func remember(_ kind: String, peer: PeerId, values: [String: EAValue] = [:]) {
                    self.expectedEvents[kind + ":" + String(peer.toInt64())] = (request.context.event.causation, Date().addingTimeInterval(15), request.context.runId, values)
                }
                switch request.action {
                case "ui.openChat":
                    if self.currentChat != peer {
                        remember("chat.opened", peer: peer); remember("chat.switched", peer: peer)
                        if let current = self.currentChat { remember("chat.closed", peer: current) }
                    }
                case "ui.openProfile": remember("profile.opened", peer: peer)
                case "telegram.archive":
                    let archived = EAValue.bool(p["archived"]?.bool != false)
                    if self.currentChat == peer, self.currentChatSnapshot.with({ $0["isArchived"] }) != archived { remember("chat.archiveChanged", peer: peer, values: ["isArchived": archived]) }
                case "telegram.read":
                    if self.currentChat == peer, (self.currentChatSnapshot.with({ $0["unreadCount"]?.number }) ?? 0) > 0 { remember("chat.unreadChanged", peer: peer, values: ["unreadCount": .number(0)]) }
                default: break
                }
            }
            switch request.action {
            case "telegram.sendTemplate":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                guard let id = p["templateId"]?.string else { throw EliteAutomationAdapterError("Choose a message template") }
                disposable.set(self.messageTemplates.send(id: id, peerId: peer, onEnqueued: { [weak self] ids in self?.registerAutomationMessageOrigins(ids, causation: request.context.event.causation) ?? false }).start(next: { ids in
                    completion(.success(.object(["status": .text("queued"), "messages": .list(ids.map { .reference(type: .message, id: "\($0.peerId.toInt64()):\($0.namespace):\($0.id)") })])))
                }, error: { error in completion(.failure(error)) }))
            case "anonymous.get": completion(.success(.bool(settings.isEnabled)))
            case "anonymous.set":
                guard let enabled = p["enabled"]?.bool else { throw EliteAutomationAdapterError("Choose On or Off") }
                self.anonymousLeases.externalChange(enabled)
                settings.isEnabled = enabled; completion(.success(.bool(enabled)))
            case "anonymous.toggle":
                self.anonymousLeases.externalChange(!settings.isEnabled)
                settings.isEnabled.toggle(); completion(.success(.bool(settings.isEnabled)))
            case "anonymous.scope":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                guard self.currentChat == peer, let value = p["enabled"]?.bool else { throw EliteAutomationAdapterError("This scoped action needs the currently open chat") }
                let priority = self.store?.snapshot().automations.first(where: { $0.id == request.context.automationId })?.priority ?? 0
                if let applied = self.anonymousLeases.acquire(owner: request.context.automationId, scope: String(peer.toInt64()), priority: priority, value: value, current: settings.isEnabled) { settings.isEnabled = applied }
                completion(.success(.bool(settings.isEnabled)))
            case "anonymous.release":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                self.releaseAnonymousScope(peer)
                completion(.success(.bool(settings.isEnabled)))
            case "elite.setting.get":
                guard let key = p["setting"]?.string, let value = self.liveValues()["elite." + key] else { throw EliteAutomationAdapterError("Unknown Elite setting") }
                completion(.success(value))
            case "elite.setting.set":
                guard let key = p["setting"]?.string else { throw EliteAutomationAdapterError("Choose an Elite setting") }
                if key == "filterWords", let value = p["value"]?.string { settings.filterWords = value }
                else if key == "activityMode", let value = p["value"]?.string.flatMap(EliteActivityMode.init(rawValue:)) { settings.activityMode = value }
                else {
                    guard let value = p["value"]?.bool else { throw EliteAutomationAdapterError("This setting requires On or Off") }
                    switch key { case "confirmCalls": settings.confirmCalls = value; case "cleanLinks": settings.cleanLinks = value; case "filterEnabled": settings.filterEnabled = value; case "stopAfterVoice": settings.stopAfterVoice = value; case "anonymous": self.anonymousLeases.externalChange(value); settings.isEnabled = value; default: throw EliteAutomationAdapterError("Unknown Elite setting") }
                }
                completion(.success(p["value"] ?? .null))
            case "telegram.sendText", "telegram.reply", "elite.spam", "elite.editAnimation":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                guard let text = p["text"]?.string, !text.isEmpty else { throw EliteAutomationAdapterError("Add message text") }
                let countValue = p["count"]?.number ?? 1
                let styleValue = p["style"]?.number ?? 0
                let intervalValue = p["interval"]?.number ?? 1
                guard countValue.isFinite, styleValue.isFinite, intervalValue.isFinite else { throw EliteAutomationAdapterError("Choose finite count, style and interval values") }
                let count = request.action == "elite.spam" ? Int(min(20, max(1, countValue))) : 1
                if request.action == "elite.spam", peer != self.engine.account.peerId {
                    let allowed = self.store?.snapshot().variables["system.consentedTestChats"]
                    guard case let .list(chats) = allowed, chats.contains(.reference(type: .chat, id: String(peer.toInt64()))) else { throw EliteAutomationAdapterError("Select this chat as an agreed test chat in Automations settings first") }
                }
                let animation = request.action == "elite.editAnimation" ? EliteTextAnimationStyle(rawValue: Int(min(4, max(0, styleValue)))) : nil
                let interval = Int(min(5, max(1, intervalValue)) * 1000)
                let reply: EngineMessageReplySubject? = request.action == "telegram.reply" ? try EngineMessageReplySubject(messageId: self.resolveMessage(p["message"] ?? request.context.event.values["message"]), quote: nil, innerSubject: nil) : nil
                if let reply = reply, reply.messageId.peerId != peer { throw EliteAutomationAdapterError("Reply belongs to a different chat") }
                disposable.set(self.engine.messages.runEliteTextSequence(peerId: peer, threadId: nil, replyToMessageId: reply, text: text, entities: [], configuration: EliteTextSequenceConfiguration(count: count, intervalMilliseconds: interval, animation: animation), onEnqueued: { [weak self] id in
                    self?.registerAutomationMessageOrigins([id], causation: request.context.event.causation) ?? false
                }).start(error: { error in
                    completion(.failure(EliteAutomationAdapterError("Telegram did not complete the text sequence: \(error). It will not be retried automatically.")))
                }, completed: { completion(.success(.text("delivered"))) }))
            case "telegram.archive":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                disposable.set(self.engine.peers.updatePeersGroupIdInteractively(peerIds: [peer], groupId: p["archived"]?.bool == false ? .root : .archive).start(completed: { completion(.success(.bool(true))) }))
            case "telegram.mute":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                let requestedDuration = p["duration"]?.number ?? 3600
                guard requestedDuration.isFinite else { throw EliteAutomationAdapterError("Choose a finite mute duration") }
                // Core adds an Int32 Unix timestamp. Only Int32.max is its forever sentinel.
                let maximumInterval = max(0, Double(Int32.max) - Date().timeIntervalSince1970 - 1)
                let duration = requestedDuration >= Double(Int32.max) ? Int32.max : Int32(min(maximumInterval, max(0, requestedDuration)))
                disposable.set(self.engine.peers.updatePeerMuteSetting(peerId: peer, threadId: nil, muteInterval: duration == 0 ? nil : duration).start(completed: { completion(.success(.bool(true))) }))
            case "telegram.read":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                disposable.set(self.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peer], setToValue: false).start(completed: { completion(.success(.bool(true))) }))
            case "telegram.getChat":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                disposable.set(self.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: peer),
                    TelegramEngine.EngineData.Item.Peer.IsContact(id: peer),
                    TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peer),
                    TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: peer),
                    TelegramEngine.EngineData.Item.Peer.Presence(id: peer)
                ).start(next: { [weak self] peer, isContact, unreadCount, group, presence in
                    guard let self = self, let peer = peer else { completion(.failure(EliteAutomationAdapterError("Chat is not locally available"))); return }
                    var values = self.peerValues(peer)
                    values["isContact"] = .bool(isContact)
                    values.merge(self.chatStateValues(unreadCount: unreadCount, group: group, presence: presence), uniquingKeysWith: { _, rhs in rhs })
                    completion(.success(.object(values)))
                }))
            case "presentation.set", "presentation.reset", "presentation.get", "presentation.copy":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                if request.action == "presentation.copy" {
                    let source = try self.resolvePeer(p["sourceChat"], context: request.context)
                    settings.setLocalPresentationOverride(peerId: peer.toInt64(), value: settings.localPresentationOverride(peerId: source.toInt64()))
                    completion(.success(.bool(true))); return
                }
                if request.action == "presentation.reset" { settings.setLocalPresentationOverride(peerId: peer.toInt64(), value: nil); completion(.success(.bool(true))); return }
                var value = settings.localPresentationOverride(peerId: peer.toInt64()) ?? EliteLocalPresentationOverride()
                if request.action == "presentation.get" { completion(.success(.object(["alias": value.alias.map(EAValue.text) ?? .null, "firstName": value.firstName.map(EAValue.text) ?? .null, "lastName": value.lastName.map(EAValue.text) ?? .null, "initials": value.initials.map(EAValue.text) ?? .null]))); return }
                if let name = p["alias"]?.string { value.alias = name }
                if let name = p["firstName"]?.string { value.firstName = name }
                if let name = p["lastName"]?.string { value.lastName = name }
                if let initials = p["initials"]?.string { value.initials = initials }
                if let gradient = p["gradient"]?.string, !gradient.isEmpty { value.gradientAnimation = .preset(gradient) }
                if let colors = try self.avatarColors(p["colors"]) {
                    var gradient = value.gradientAnimation ?? EliteAvatarGradientAnimation()
                    gradient.colors = colors
                    value.gradientAnimation = gradient
                }
                if let mode = p["animation"]?.string, let mode = EliteAvatarGradientAnimation.Mode(rawValue: mode) {
                    var gradient = value.gradientAnimation ?? EliteAvatarGradientAnimation()
                    gradient.mode = mode; value.gradientAnimation = gradient
                }
                if let duration = p["duration"]?.number, duration.isFinite {
                    var gradient = value.gradientAnimation ?? EliteAvatarGradientAnimation()
                    gradient.duration = duration; value.gradientAnimation = gradient
                }
                if let intensity = p["intensity"]?.number, intensity.isFinite {
                    var gradient = value.gradientAnimation ?? EliteAvatarGradientAnimation()
                    gradient.intensity = intensity; value.gradientAnimation = gradient
                }
                if let clockwise = p["clockwise"]?.bool {
                    var gradient = value.gradientAnimation ?? EliteAvatarGradientAnimation()
                    gradient.clockwise = clockwise; value.gradientAnimation = gradient
                }
                if let color = p["avatarColor"]?.string, let rgb = UInt32(color.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) {
                    var style = value.avatarStyle ?? EliteAvatarStyle()
                    style.enabled = true; style.background = rgb & 0xffffff
                    value.avatarStyle = style
                }
                settings.setLocalPresentationOverride(peerId: peer.toInt64(), value: value)
                completion(.success(.bool(true)))
            case "presentation.ghost", "presentation.deletedName", "presentation.warningLabel", "presentation.blockSending":
                let global = request.action != "presentation.blockSending" && p["allChats"]?.bool == true
                let peer = global ? nil : try self.resolvePeer(p["chat"], context: request.context)
                var mask = peer.flatMap { settings.localPresentationOverride(peerId: $0.toInt64()) } ?? (global ? settings.defaultPresentationMask : .init())
                let enabled = p["enabled"]?.bool ?? true
                switch request.action {
                case "presentation.ghost": mask.ghost = enabled
                case "presentation.deletedName": mask.deletedName = enabled
                case "presentation.warningLabel":
                    guard let label = p["label"]?.string, ["", "fake", "scam"].contains(label) else { throw EliteAutomationAdapterError("Choose a label") }
                    mask.warningLabel = label
                default:
                    guard let peer, peer.namespace == Namespaces.Peer.CloudUser, peer != self.engine.account.peerId else { throw EliteAutomationAdapterError("Choose a private chat") }
                    mask.preventSending = enabled
                }
                if let peer { settings.setLocalPresentationOverride(peerId: peer.toInt64(), value: mask) }
                else { settings.defaultPresentationMask = mask }
                completion(.success(.bool(true)))
            case "history.hideDeleted", "history.showDeleted", "history.purgeDeleted":
                let peer = try self.resolvePeer(p["chat"], context: request.context)
                let action: TelegramEngine.Messages.RetainedMessageAction = request.action == "history.purgeDeleted" ? .purge : request.action == "history.hideDeleted" ? .hide : .show
                let since = p["lastDay"]?.bool == true ? Int32(Date().timeIntervalSince1970 - 86400) : nil
                disposable.set(self.engine.messages.manageRetainedMessages(peerId: peer, action: action, incoming: p["incoming"]?.bool, since: since).start(next: { count in
                    completion(.success(.number(Double(count))))
                }))
            case "text.cleanLinks": completion(.success(.text(EliteContentTools.cleanLinks(in: p["text"]?.string ?? ""))))
            default:
                if try self.performAvatarScopeAction(request, canApply: { [weak self] peer in self?.foreground == true && self?.accountSelected == true && self?.currentChat == peer }, disposable: disposable, completion: completion) { return }
                if try self.performDataAction(request, disposable: disposable, completion: completion) { return }
                if try self.performEmojiStatusAction(request, disposable: disposable, completion: completion) { return }
                if try self.performAdditionalTelegramAction(request, disposable: disposable, completion: completion) { return }
                guard let handler = self.uiAction else { throw EliteAutomationAdapterError("This action requires the application interface") }
                let token = handler(request, completion)
                disposable.set(ActionDisposable { token?.cancel() })
            }
            self.settingsChanged()
        } catch { completion(.failure(error)) }
    }

    func resolvePeer(_ value: EAValue?, context: EAExecutionContext) throws -> PeerId {
        let value = value ?? context.event.values["chat"]
        guard case let .reference(type, text) = value, type == .chat || type == .user, let id = Int64(text) else { throw EliteAutomationAdapterError("Choose a chat or a Chat variable") }
        return PeerId(id)
    }

    func resolveMessage(_ value: EAValue?) throws -> MessageId {
        guard case let .reference(type, id) = value, type == .message else { throw EliteAutomationAdapterError("Choose a Message variable") }
        let parts = id.split(separator: ":")
        guard parts.count == 3, let peer = Int64(parts[0]), let namespace = Int32(parts[1]), let number = Int32(parts[2]) else { throw EliteAutomationAdapterError("Invalid message reference") }
        return MessageId(peerId: PeerId(peer), namespace: namespace, id: number)
    }
}
