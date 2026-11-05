import Foundation
import Postbox
import SwiftSignalKit

public enum EliteTextSequenceError {
    case unavailable, deliveryMode, sendFailed, editFailed, timeout
}

public struct EliteTextSequenceProgress {
    public let completed: Int
    public let total: Int
    public let text: String
}

public extension TelegramEngine.Messages {
    /// One acknowledged send at a time; animations edit that same server ID.
    /// Disposing stops future work and removes only this job's unsent local row.
    func runEliteTextSequence(peerId: EnginePeer.Id, threadId: Int64?, replyToMessageId: EngineMessageReplySubject?, text: String, entities: [MessageTextEntity], configuration: EliteTextSequenceConfiguration) -> Signal<EliteTextSequenceProgress, EliteTextSequenceError> {
        let account = self.account
        return Signal { subscriber in
            let job = EliteTextSequenceJob(account: account, peerId: peerId, threadId: threadId, replyToMessageId: replyToMessageId, text: text, entities: entities, configuration: configuration, progress: subscriber.putNext, failed: subscriber.putError, completed: subscriber.putCompletion)
            Queue.mainQueue().async { job.start() }
            return ActionDisposable { job.cancel() }
        }
    }
}

private final class EliteTextSequenceJob {
    private let account: Account
    private let peerId: PeerId
    private let threadId: Int64?
    private let replyToMessageId: EngineMessageReplySubject?
    private let entities: [MessageTextEntity]
    private let text: String
    private let configuration: EliteTextSequenceConfiguration
    private let progress: (EliteTextSequenceProgress) -> Void
    private let failed: (EliteTextSequenceError) -> Void
    private let completed: () -> Void
    private let cancelled = Atomic(value: false)
    private let pendingId = Atomic<MessageId?>(value: nil)
    private let request = MetaDisposable()
    private let status = MetaDisposable()
    private var timer: SwiftSignalKit.Timer?
    private var frames: [String] = []
    private var position = 0
    private var sentId: MessageId?
    private var total: Int { self.configuration.animation == nil ? self.configuration.count : 1 + self.frames.count }

    init(account: Account, peerId: PeerId, threadId: Int64?, replyToMessageId: EngineMessageReplySubject?, text: String, entities: [MessageTextEntity], configuration: EliteTextSequenceConfiguration, progress: @escaping (EliteTextSequenceProgress) -> Void, failed: @escaping (EliteTextSequenceError) -> Void, completed: @escaping () -> Void) {
        self.account = account; self.peerId = peerId; self.threadId = threadId
        self.text = text; self.configuration = configuration
        self.replyToMessageId = replyToMessageId; self.entities = entities
        self.progress = progress; self.failed = failed; self.completed = completed
        if let animation = configuration.animation {
            self.frames = Array(repeating: animation.frames(text: text), count: configuration.count).flatMap { $0 }
        }
    }

    func cancel() {
        guard !self.cancelled.swap(true) else { return }
        self.request.dispose(); self.status.dispose()
        Queue.mainQueue().async { [self] in self.timer?.invalidate(); self.timer = nil }
        // Queued after any enqueue transaction. This also covers cancellation
        // before its result reached the UI, without touching delivered messages.
        let pendingId = self.pendingId
        let account = self.account
        let _ = account.postbox.transaction { transaction in
            if let id = pendingId.swap(nil), id.namespace == Namespaces.Message.Local,
               let message = transaction.getMessage(id), message.flags.contains(.Unsent) || message.flags.contains(.Failed) {
                _internal_deleteMessages(transaction: transaction, mediaBox: account.postbox.mediaBox, ids: [id], deleteMedia: true, manualAddMessageThreadStatsDifference: nil)
            }
        }.start()
    }

    func start() {
        guard !self.cancelled.with({ $0 }) else { return }
        guard !self.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, self.text.utf16.count <= 4096,
              self.peerId.namespace != Namespaces.Peer.SecretChat else { self.fail(.unavailable); return }
        self.send()
    }

    private func fail(_ error: EliteTextSequenceError) {
        guard !self.cancelled.with({ $0 }) else { return }
        self.failed(error)
        self.cancel()
    }

    private func later(_ delay: Double, _ action: @escaping () -> Void) {
        self.timer?.invalidate()
        self.timer = SwiftSignalKit.Timer(timeout: max(0.001, delay), repeat: false, completion: { [weak self] in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            action()
        }, queue: Queue.mainQueue())
        self.timer?.start()
    }

    private func send() {
        guard !self.cancelled.with({ $0 }) else { return }
        let correlationId = Int64.random(in: Int64.min ... Int64.max)
        self.request.set((self.account.postbox.transaction { [self] transaction -> (MessageId?, EliteTextSequenceError?) in
            guard !self.cancelled.with({ $0 }) else { return (nil, nil) }
            guard self.account.network.eliteSettings.nextDelivery(peerId: self.peerId.toInt64()) == "normal" else { return (nil, .deliveryMode) }
            let cached = transaction.getPeerCachedData(peerId: self.peerId)
            guard transaction.getPeer(self.peerId) != nil,
                  (cached as? CachedUserData)?.sendPaidMessageStars == nil,
                  (cached as? CachedChannelData)?.sendPaidMessageStars == nil else { return (nil, .unavailable) }
            let message = EnqueueMessage.message(text: self.text, attributes: [TextEntitiesMessageAttribute(entities: self.entities)], inlineStickers: [:], mediaReference: nil, threadId: self.threadId, replyToMessageId: self.replyToMessageId, replyToStoryId: nil, localGroupingKey: nil, correlationId: correlationId, bubbleUpEmojiOrStickersets: [])
            let id = enqueueMessages(transaction: transaction, account: self.account, peerId: self.peerId, messages: [(false, message)]).compactMap { $0 }.first
            let _ = self.pendingId.swap(id)
            return (id, id == nil ? .sendFailed : nil)
        } |> deliverOnMainQueue).start(next: { [weak self] id, error in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            if let error { self.fail(error); return }
            guard let id else { self.fail(.sendFailed); return }
            self.status.set((combineLatest(self.account.pendingMessageManager.pendingMessageStatus(id), self.account.postbox.messageView(id)) |> deliverOnMainQueue).start(next: { [weak self] status, view in
                guard let self else { return }
                if status.1 != nil || view.message?.flags.contains(.Failed) == true { self.fail(.sendFailed); return }
            }))
            self.waitForDelivery(correlationId: correlationId, deadline: Date().addingTimeInterval(300))
        }))
    }

    private func waitForDelivery(correlationId: Int64, deadline: Date) {
        guard !self.cancelled.with({ $0 }) else { return }
        // The manager publishes its correlation before applyUpdateMessage commits
        // the cloud row. Editing in that window would fail to find the message.
        if Date() >= deadline {
            self.fail(.timeout)
        } else if let id = self.account.pendingMessageManager.synchronouslyLookupCorrelationId(correlationId: correlationId) {
            self.request.set((self.account.postbox.transaction { transaction -> Bool in
                guard let message = transaction.getMessage(id) else { return false }
                return id.namespace == Namespaces.Message.Cloud && !message.flags.contains(.Unsent) && !message.flags.contains(.Failed)
            } |> deliverOnMainQueue).start(next: { [weak self] committed in
                guard let self, !self.cancelled.with({ $0 }) else { return }
                if committed {
                    let _ = self.pendingId.swap(nil)
                    self.status.set(nil)
                    self.sentId = id
                    self.advance(text: self.text)
                } else {
                    self.later(0.1, { [weak self] in self?.waitForDelivery(correlationId: correlationId, deadline: deadline) })
                }
            }))
        } else {
            self.later(0.1, { [weak self] in self?.waitForDelivery(correlationId: correlationId, deadline: deadline) })
        }
    }

    private func advance(text: String) {
        guard !self.cancelled.with({ $0 }) else { return }
        self.position += 1
        self.progress(EliteTextSequenceProgress(completed: self.position, total: self.total, text: text))
        if self.position >= self.total { self.completed(); self.cancel(); return }
        self.later(Double(self.configuration.intervalMilliseconds) / 1000.0, { [weak self] in
            guard let self else { return }
            if self.configuration.animation == nil { self.send() } else { self.edit() }
        })
    }

    private func edit() {
        guard !self.cancelled.with({ $0 }), let id = self.sentId else { return }
        let text = self.frames[self.position - 1]
        self.request.set((_internal_requestEditMessage(account: self.account, messageId: id, text: text, media: .keep, entities: text == self.text ? TextEntitiesMessageAttribute(entities: self.entities) : nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: nil, disableUrlPreview: true, scheduleInfoAttribute: nil, invertMediaAttribute: nil) |> deliverOnMainQueue).start(next: { [weak self] result in
            if case let .done(success) = result {
                if success { self?.advance(text: text) } else { self?.fail(.editFailed) }
            }
        }, error: { [weak self] _ in self?.fail(.editFailed) }))
    }
}
