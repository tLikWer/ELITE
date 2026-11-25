import Foundation
import EliteAutomation
import Postbox
import SwiftSignalKit

private func eliteAutomationMessageKey(_ id: EngineMessage.Id) -> String { "\(id.peerId.toInt64()):\(id.namespace):\(id.id)" }

extension EliteAutomationService {
    /// Called before a sequence's enqueue transaction commits; also used by forwarded/template messages.
    func registerAutomationMessageOrigins(_ ids: [EngineMessage.Id], causation: [String]) -> Bool {
        guard let store = self.store else { return false }
        do {
            try store.recordMessageOrigins(ids: ids.map(eliteAutomationMessageKey), causation: causation)
            return true
        }
        catch {
            Logger.shared.log("EliteAutomation", "Could not persist outgoing causation; rejecting the enqueue transaction")
            return false
        }
    }

    func startMessageEventAdapters(isForeground: @escaping () -> Bool) -> Disposable {
        let disposables = DisposableSet()
        self.registry.register(.init(id: "message.sent", title: "Message sent from this device", category: "Messages", kind: .trigger))
        self.registry.register(.init(id: "typing.local.started", title: "I start typing", category: "Chats", kind: .trigger))
        self.registry.register(.init(id: "typing.local.stopped", title: "I stop typing", category: "Chats", kind: .trigger))
        let account = self.engine.account
        // Delivery callbacks may run while the send transaction finishes. Queue a read behind it;
        // no automation executes in the transaction and no history scan produces delivery events.
        disposables.add((account.pendingMessageManager.eliteDeliveredMessages
        |> mapToSignal { events -> Signal<[(PeerPendingMessageDelivered, Message)], NoError> in
            return account.postbox.transaction { transaction in events.compactMap { event in
                guard event.id.namespace == Namespaces.Message.Cloud, event.id.peerId.namespace != Namespaces.Peer.SecretChat, let message = transaction.getMessage(event.id) else { return nil }
                return (event, message)
            } }
        } |> deliverOnMainQueue).start(next: { [weak self] messages in
            guard let self = self, isForeground() else { return }
            for (delivery, message) in messages where self.canCaptureMessage(message) {
                var event = self.event(kind: "message.sent", values: self.messageValues(message))
                event.id = "sent:\(eliteAutomationMessageKey(delivery.id))"
                event.date = Date(timeIntervalSince1970: Double(message.timestamp))
                if let localId = delivery.localId { event.causation = self.store?.messageOrigin(id: eliteAutomationMessageKey(localId)) ?? [] }
                self.runtime?.dispatch(event: event)
            }
        }))
        var previousTyping: Set<PeerActivitySpace>?
        disposables.add((account.allLocalInputActivities() |> deliverOnMainQueue).start(next: { [weak self] activities in
            guard let self = self else { return }
            let current = Set(activities.compactMap { space, entries -> PeerActivitySpace? in entries.contains(where: { if case .typingText = $0.1 { return true }; return false }) ? space : nil })
            defer { previousTyping = current }
            guard let previous = previousTyping, isForeground() else { return }
            for space in current.subtracting(previous) { self.dispatch(kind: "typing.local.started", values: ["chat": .reference(type: .chat, id: String(space.peerId.toInt64()))]) }
            for space in previous.subtracting(current) { self.dispatch(kind: "typing.local.stopped", values: ["chat": .reference(type: .chat, id: String(space.peerId.toInt64()))]) }
        }))
        return disposables
    }
}
