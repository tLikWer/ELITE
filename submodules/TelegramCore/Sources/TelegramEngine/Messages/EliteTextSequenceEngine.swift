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
    /// Owned by the session, not its configuration screen. Repeats enter the
    /// native queue on a timer; only animation needs a confirmed cloud ID.
    func runEliteTextSequence(peerId: EnginePeer.Id, threadId: Int64?, replyToMessageId: EngineMessageReplySubject?, text: String, entities: [MessageTextEntity], configuration: EliteTextSequenceConfiguration, onEnqueued: ((EngineMessage.Id) -> Bool)? = nil) -> Signal<EliteTextSequenceProgress, EliteTextSequenceError> {
        let account = self.account
        return Signal { subscriber in
            let job = EliteTextSequenceJob(account: account, peerId: peerId, threadId: threadId, replyToMessageId: replyToMessageId, text: text, entities: entities, configuration: configuration, onEnqueued: onEnqueued, progress: subscriber.putNext, failed: subscriber.putError, completed: subscriber.putCompletion)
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
    private let onEnqueued: ((EngineMessage.Id) -> Bool)?
    private let progress: (EliteTextSequenceProgress) -> Void
    private let failed: (EliteTextSequenceError) -> Void
    private let completed: () -> Void
    private let cancelled = Atomic(value: false)
    private let completedNormally = Atomic(value: false)
    private let pendingIds = Atomic<[MessageId: Int64]>(value: [:])
    private let request = MetaDisposable()
    private let deliveryRequest = MetaDisposable()
    private let statuses = DisposableSet()
    private var timer: SwiftSignalKit.Timer?
    private var deliveryTimer: SwiftSignalKit.Timer?
    private var checkingDelivery = false
    private let frames: [String]
    private var queuedCount = 0
    private var frameIndex = 0
    private var sentId: MessageId?
    private var animationStartedAt: Double = 0
    private var lastDeliveryProgressTime: Double = 0
    private var total: Int { self.configuration.animation == nil ? self.configuration.count : self.frames.count }

    init(account: Account, peerId: PeerId, threadId: Int64?, replyToMessageId: EngineMessageReplySubject?, text: String, entities: [MessageTextEntity], configuration: EliteTextSequenceConfiguration, onEnqueued: ((EngineMessage.Id) -> Bool)?, progress: @escaping (EliteTextSequenceProgress) -> Void, failed: @escaping (EliteTextSequenceError) -> Void, completed: @escaping () -> Void) {
        self.account = account; self.peerId = peerId; self.threadId = threadId
        self.text = text; self.configuration = configuration
        self.onEnqueued = onEnqueued
        self.replyToMessageId = replyToMessageId; self.entities = entities
        self.progress = progress; self.failed = failed; self.completed = completed
        self.frames = configuration.animation.map { animation in
            Array(repeating: animation.frames(text: text), count: configuration.count).flatMap { $0 }
        } ?? []
    }

    func cancel() {
        guard !self.cancelled.swap(true) else { return }
        self.request.dispose(); self.deliveryRequest.dispose(); self.statuses.dispose()
        Queue.mainQueue().async { [self] in
            self.timer?.invalidate(); self.timer = nil
            self.deliveryTimer?.invalidate(); self.deliveryTimer = nil
        }
        guard !self.completedNormally.with({ $0 }) else { return }
        // Ordered after any enqueue already in flight. Never remove a cloud ID
        // or a pending message that belongs to another session/manual send.
        let pendingIds = self.pendingIds
        let account = self.account
        let _ = account.postbox.transaction { transaction in
            let ids = pendingIds.swap([:]).keys.filter { id in
                guard id.namespace == Namespaces.Message.Local, let message = transaction.getMessage(id) else { return false }
                return message.flags.contains(.Unsent) || message.flags.contains(.Failed)
            }
            if !ids.isEmpty {
                _internal_deleteMessages(transaction: transaction, mediaBox: account.postbox.mediaBox, ids: Array(ids), deleteMedia: true, manualAddMessageThreadStatsDifference: nil)
            }
        }.start()
    }

    func start() {
        guard !self.cancelled.with({ $0 }) else { return }
        guard !self.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, self.text.utf16.count <= 4096,
              self.peerId.namespace != Namespaces.Peer.SecretChat,
              self.configuration.animation == nil || !self.frames.isEmpty else { self.fail(.unavailable); return }
        self.lastDeliveryProgressTime = ProcessInfo.processInfo.systemUptime
        self.deliveryTimer = SwiftSignalKit.Timer(timeout: 0.2, repeat: true, completion: { [weak self] in self?.checkDelivery() }, queue: Queue.mainQueue())
        self.deliveryTimer?.start()
        self.send()
    }

    private func finish() {
        guard !self.cancelled.with({ $0 }) else { return }
        let _ = self.completedNormally.swap(true)
        self.completed(); self.cancel()
    }

    private func fail(_ error: EliteTextSequenceError) {
        guard !self.cancelled.with({ $0 }) else { return }
        self.failed(error); self.cancel()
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
        let initialText = self.configuration.animation == nil ? self.text : self.frames[0]
        self.request.set((self.account.postbox.transaction { [self] transaction -> (MessageId?, EliteTextSequenceError?) in
            guard !self.cancelled.with({ $0 }) else { return (nil, nil) }
            guard self.account.network.eliteSettings.nextDelivery(peerId: self.peerId.toInt64()) == "normal" else { return (nil, .deliveryMode) }
            let cached = transaction.getPeerCachedData(peerId: self.peerId)
            guard transaction.getPeer(self.peerId) != nil,
                  (cached as? CachedUserData)?.sendPaidMessageStars == nil,
                  (cached as? CachedChannelData)?.sendPaidMessageStars == nil else { return (nil, .unavailable) }
            let attributes: [MessageAttribute] = initialText == self.text ? [TextEntitiesMessageAttribute(entities: self.entities)] : []
            let message = EnqueueMessage.message(text: initialText, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: self.threadId, replyToMessageId: self.replyToMessageId, replyToStoryId: nil, localGroupingKey: nil, correlationId: correlationId, bubbleUpEmojiOrStickersets: [])
            let id = enqueueMessages(transaction: transaction, account: self.account, peerId: self.peerId, messages: [(false, message)]).compactMap { $0 }.first
            if let id {
                // Local bookkeeping only, before this transaction commits and native sending can observe the row.
                guard self.onEnqueued?(id) != false else {
                    transaction.deleteMessages([id], forEachMedia: nil)
                    return (nil, .sendFailed)
                }
                let _ = self.pendingIds.modify { previous in
                    var ids = previous; ids[id] = correlationId; return ids
                }
            }
            return (id, id == nil ? .sendFailed : nil)
        } |> deliverOnMainQueue).start(next: { [weak self] id, error in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            if let error { self.fail(error); return }
            guard let id else { self.fail(.sendFailed); return }
            self.statuses.add((combineLatest(self.account.pendingMessageManager.pendingMessageStatus(id), self.account.postbox.messageView(id)) |> deliverOnMainQueue).start(next: { [weak self] status, view in
                if status.1 != nil || view.message?.flags.contains(.Failed) == true { self?.fail(.sendFailed) }
            }))
            self.queuedCount += 1
            self.progress(EliteTextSequenceProgress(completed: self.queuedCount, total: self.total, text: initialText))
            if self.configuration.animation == nil && self.queuedCount < self.configuration.count {
                // No delivery dependency: native pending-message logic owns sending.
                self.later(Double(self.configuration.intervalMilliseconds) / 1000.0, { [weak self] in self?.send() })
            }
            self.checkDelivery()
        }))
    }

    private func checkDelivery() {
        guard !self.cancelled.with({ $0 }), !self.checkingDelivery else { return }
        let pending = self.pendingIds.with { $0 }
        guard !pending.isEmpty else { return }
        if ProcessInfo.processInfo.systemUptime - self.lastDeliveryProgressTime > 300 { self.fail(.timeout); return }
        self.checkingDelivery = true
        let account = self.account
        self.deliveryRequest.set((account.postbox.transaction { transaction -> [MessageId: MessageId] in
            var delivered: [MessageId: MessageId] = [:]
            for (localId, correlationId) in pending {
                // The correlation can arrive before the database commit.
                if let id = account.pendingMessageManager.synchronouslyLookupCorrelationId(correlationId: correlationId),
                   id.namespace == Namespaces.Message.Cloud, let message = transaction.getMessage(id),
                   !message.flags.contains(.Unsent), !message.flags.contains(.Failed) {
                    delivered[localId] = id
                }
            }
            return delivered
        } |> deliverOnMainQueue).start(next: { [weak self] delivered in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            self.checkingDelivery = false
            guard !delivered.isEmpty else { return }
            self.lastDeliveryProgressTime = ProcessInfo.processInfo.systemUptime
            let _ = self.pendingIds.modify { previous in
                var ids = previous
                for id in delivered.keys { ids.removeValue(forKey: id) }
                return ids
            }
            if self.configuration.animation != nil, self.sentId == nil, let id = delivered.values.first {
                self.sentId = id
                self.deliveryTimer?.invalidate(); self.deliveryTimer = nil
                self.animationStartedAt = ProcessInfo.processInfo.systemUptime
                self.scheduleEdit()
            } else if self.configuration.animation == nil, self.queuedCount == self.configuration.count, self.pendingIds.with({ $0.isEmpty }) {
                self.finish()
            }
        }))
    }

    private func scheduleEdit() {
        guard !self.cancelled.with({ $0 }) else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - self.animationStartedAt
        guard let next = EliteTextSequenceTimeline.next(completedIndex: self.frameIndex, frameCount: self.frames.count, elapsed: elapsed, intervalMilliseconds: self.configuration.intervalMilliseconds) else { self.finish(); return }
        self.later(next.delay, { [weak self] in self?.edit(index: next.index) })
    }

    private func edit(index: Int) {
        guard !self.cancelled.with({ $0 }), let id = self.sentId else { return }
        let text = self.frames[index]
        if text == self.frames[self.frameIndex] {
            // Catch-up can skip a whole erase/retype loop. The desired version
            // already exists; do not fail with MESSAGE_NOT_MODIFIED.
            self.frameIndex = index
            self.scheduleEdit()
            return
        }
        self.request.set((_internal_requestEditMessage(account: self.account, messageId: id, text: text, media: .keep, entities: text == self.text ? TextEntitiesMessageAttribute(entities: self.entities) : nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: nil, disableUrlPreview: true, scheduleInfoAttribute: nil, invertMediaAttribute: nil) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            if case let .done(success) = result {
                if success {
                    self.frameIndex = index
                    self.progress(EliteTextSequenceProgress(completed: index + 1, total: self.total, text: text))
                    self.scheduleEdit()
                } else { self.fail(.editFailed) }
            }
        }, error: { [weak self] _ in self?.fail(.editFailed) }))
    }
}
