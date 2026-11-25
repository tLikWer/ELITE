import Foundation
import EliteAutomation
import Postbox
import SwiftSignalKit

extension EliteAutomationService {
    /// Reuses the normal TelegramEngine operations. Results explicitly distinguish queued mutations
    /// from confirmed edits; a submitted operation is never automatically resubmitted by the engine.
    func performAdditionalTelegramAction(_ request: EAActionRequest, disposable: MetaDisposable, completion: @escaping (Result<EAValue, Error>) -> Void) throws -> Bool {
        let parameters = request.parameters
        if request.action == "telegram.pin" {
            let peer = try self.resolvePeer(parameters["chat"], context: request.context)
            let pinned = parameters["pinned"]?.bool ?? true
            disposable.set((self.engine.account.postbox.transaction { transaction -> (PeerGroupId, [PinnedItemId])? in
                guard let (groupId, _) = transaction.getPeerChatListIndex(peer) else { return nil }
                return (groupId, transaction.getPinnedItemIds(groupId: groupId))
            } |> deliverOnMainQueue).start(next: { [weak self] state in
                guard let self = self else { return }
                guard let (groupId, items) = state else {
                    completion(.failure(EliteAutomationAdapterError("This chat is not in the chat list"))); return
                }
                if items.contains(.peer(peer)) == pinned { completion(.success(.bool(pinned))); return }
                disposable.set(self.engine.peers.toggleItemPinned(location: .group(groupId), itemId: .peer(peer)).start(next: { result in
                    switch result {
                    case .done: completion(.success(.bool(pinned)))
                    case .limitExceeded: completion(.failure(EliteAutomationAdapterError("Telegram's pinned chat limit was reached")))
                    }
                }))
            }))
            return true
        }
        guard ["telegram.forward", "telegram.editOwn", "telegram.deleteOwn", "telegram.react", "telegram.getMessage"].contains(request.action) else { return false }
        let id = try self.resolveMessage(parameters["message"] ?? request.context.event.values["message"])
        let target = request.action == "telegram.forward" ? try self.resolvePeer(parameters["chat"], context: request.context) : nil
        disposable.set((self.engine.account.postbox.transaction { transaction in transaction.getMessage(id) } |> deliverOnMainQueue).start(next: { [weak self] message in
            guard let self = self, let message = message, self.canCaptureMessage(message) else {
                completion(.failure(EliteAutomationAdapterError("This message is unavailable or cannot be used in automations"))); return
            }
            switch request.action {
            case "telegram.getMessage": completion(.success(.object(self.messageValues(message))))
            case "telegram.forward":
                guard let target = target, target.namespace != Namespaces.Peer.SecretChat, !message.isCopyProtected() else {
                    completion(.failure(EliteAutomationAdapterError("Telegram does not allow forwarding this message"))); return
                }
                disposable.set((self.engine.account.postbox.transaction { transaction -> [MessageId] in
                    // Revalidate against the same snapshot used to enqueue. A forward has no outgoing
                    // media transformation or ephemeral-bot routing in the public enqueue wrapper.
                    guard let source = transaction.getMessage(id), self.canCaptureMessage(source), !source.isCopyProtected(),
                          transaction.getPeer(target) != nil,
                          self.engine.account.network.eliteSettings.nextDelivery(peerId: target.toInt64()) == "normal" else { return [] }
                    let cached = transaction.getPeerCachedData(peerId: target)
                    guard (cached as? CachedUserData)?.sendPaidMessageStars == nil,
                          (cached as? CachedChannelData)?.sendPaidMessageStars == nil else { return [] }
                    let ids = enqueueMessages(transaction: transaction, account: self.engine.account, peerId: target, messages: [(false, .forward(source: id, threadId: nil, grouping: .auto, attributes: [], correlationId: nil))]).compactMap { $0 }
                    // Persist causation before commit exposes the message to PendingMessageManager.
                    guard self.registerAutomationMessageOrigins(ids, causation: request.context.event.causation) else {
                        transaction.deleteMessages(ids, forEachMedia: nil)
                        return []
                    }
                    return ids
                } |> deliverOnMainQueue).start(next: { ids in
                    if ids.isEmpty { completion(.failure(EliteAutomationAdapterError("Telegram could not queue this message. Check forwarding restrictions, paid messages and the chat's delivery mode."))) }
                    else { completion(.success(.text("queued"))) }
                }))
            case "telegram.editOwn", "telegram.deleteOwn":
                guard message.author?.id == self.engine.account.peerId, !message.flags.contains(.Incoming) else {
                    completion(.failure(EliteAutomationAdapterError("Choose one of your own messages"))); return
                }
                if request.action == "telegram.deleteOwn" {
                    disposable.set(self.engine.messages.deleteMessagesInteractively(messageIds: [id], type: .forEveryone).start(completed: { completion(.success(.text("queued"))) }))
                } else {
                    guard let text = parameters["text"]?.string, !text.isEmpty, text.utf16.count <= 4096 else { completion(.failure(EliteAutomationAdapterError("Enter valid message text"))); return }
                    disposable.set(self.engine.messages.requestEditMessage(messageId: id, text: text, media: .keep, entities: nil, richText: nil, inlineStickers: [:]).start(next: { result in
                        if case let .done(success) = result {
                            if success { completion(.success(.bool(true))) } else { completion(.failure(EliteAutomationAdapterError("Telegram did not confirm the edit"))) }
                        }
                    }, error: { error in completion(.failure(EliteAutomationAdapterError("Telegram rejected the edit: \(error)"))) }))
                }
            case "telegram.react":
                let emoji = parameters["emoji"]?.string ?? ""
                // Empty means remove. Stars are intentionally not a text reaction: no automatic purchases.
                disposable.set(updateMessageReactionsInteractively(account: self.engine.account, messageIds: [id], reactions: emoji.isEmpty ? [] : [.builtin(emoji)], isLarge: false, storeAsRecentlyUsed: false).start(completed: { completion(.success(.text("queued"))) }))
            default: completion(.failure(EliteAutomationAdapterError("Unknown message action")))
            }
        }))
        return true
    }
}
