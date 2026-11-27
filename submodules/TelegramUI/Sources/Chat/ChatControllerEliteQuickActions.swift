import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import EliteTools
import EliteAutomation

extension ChatControllerImpl {
    func performEliteAutomationButton(_ id: String, gesture: String) {
        guard let peer = self.presentationInterfaceState.renderedPeer?.peer else { return }
        self.context.engine.automations.pressButton(id, gesture: gesture, peer: EnginePeer(peer), completion: { [weak self] record in
            guard let error = record.error, record.status == .failed else { return }
            Queue.mainQueue().async {
                guard let self = self else { return }
                self.present(textAlertController(context: self.context, title: eliteText(self.context, "Автоматизация остановлена", "Automation stopped"), text: error, actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            }
        })
    }

    func showEliteAutomationButtons(_ buttons: [EAButton]) {
        self.push(eliteAutomationButtonMenuController(context: self.context, buttons: buttons, perform: { [weak self] id, gesture in
            self?.performEliteAutomationButton(id, gesture: gesture)
        }))
    }

    func performEliteChatQuickAction(_ action: EliteChatQuickAction, completion: @escaping () -> Void) {
        guard case let .peer(peerId) = self.chatLocation,
              let user = self.presentationInterfaceState.renderedPeer?.peer as? TelegramUser,
              user.id == peerId, peerId.namespace == Namespaces.Peer.CloudUser,
              peerId != self.context.account.peerId, peerId.id._internalGetInt64Value() != 777000,
              !peerId.isVerificationCodes, user.botInfo == nil,
              !self.presentAccountFrozenInfoIfNeeded(delay: true) else { completion(); return }
        switch action {
        case .deleteIncoming, .deleteOutgoing:
            let incoming = action == .deleteIncoming
            let history = self.chatDisplayNode.historyNode
            func eligible(_ message: EngineMessage) -> Bool {
                return message.id.peerId == peerId && message.id.namespace == Namespaces.Message.Cloud
                    && message.flags.contains(.Incoming) == incoming
                    && message.flags.intersection([.Unsent, .Sending, .Failed]).isEmpty
                    && !history.pendingRemovedMessages.contains(message.id)
                    && !message.media.contains(where: { $0 is TelegramMediaAction || $0 is TelegramMediaExpiredContent })
                    && !message.attributes.contains(where: { $0 is EliteDeletedMessageAttribute || $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute })
            }
            // Read the already loaded newest edge first. When scrolled into older history,
            // Postbox can resolve the newest locally stored message without a network search.
            let lookup: Signal<EngineMessage?, NoError>
            if let view = history.originalHistoryView, view.laterId == nil,
               let message = view.entries.map({ EngineMessage($0.message) }).filter(eligible).max(by: { $0.index < $1.index }) {
                lookup = .single(message)
            } else {
                lookup = self.context.engine.messages.latestEliteLocalMessage(peerId: peerId, incoming: incoming)
            }
            self.eliteQuickActionDisposable.set((lookup |> take(1) |> deliverOnMainQueue).start(next: { [weak self] message in
                completion()
                guard let self else { return }
                guard let message, eligible(message) else {
                    self.present(textAlertController(context: self.context, title: nil, text: eliteText(self.context, "Подходящего сообщения нет в локальной истории этого чата.", "No matching message is available in this chat's local history."), actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                    return
                }
                let title = incoming ? eliteText(self.context, "Удалить сообщение собеседника?", "Delete contact's message?") : eliteText(self.context, "Удалить своё сообщение?", "Delete your message?")
                let preview = message.text.isEmpty ? eliteText(self.context, "Вложение", "Attachment") : String(message.text.prefix(160))
                self.confirmEliteQuickAction(title: title, text: preview + "\n\n" + eliteText(self.context, "Сообщение будет удалено у обоих участников.", "This message will be deleted for both participants."), button: eliteText(self.context, "Удалить у обоих", "Delete for both"), destructive: true, action: { [weak self] in
                    guard let self else { return }
                    self.eliteQuickActionDisposable.set(self.context.engine.messages.deleteMessagesInteractively(messageIds: [message.id], type: .forEveryone).start())
                })
            }))
        case .clearForEveryone:
            completion()
            self.confirmEliteQuickAction(title: eliteText(self.context, "Очистить чат для всех?", "Clear chat for everyone?"), text: eliteText(self.context, "Все сообщения в этом чате будут удалены у вас и собеседника. Отменить это действие нельзя.", "All messages in this chat will be deleted for you and your contact. This cannot be undone."), button: eliteText(self.context, "Удалить все сообщения", "Delete all messages"), destructive: true, action: { [weak self] in
                guard let self else { return }
                self.eliteQuickActionDisposable.set(self.context.engine.messages.clearHistoryInteractively(peerId: peerId, threadId: nil, type: .forEveryone).start())
            })
        case .toggleBlock:
            completion()
            let block = !self.presentationInterfaceState.peerIsBlocked
            let label = block ? eliteText(self.context, "Заблокировать", "Block") : eliteText(self.context, "Разблокировать", "Unblock")
            self.confirmEliteQuickAction(title: label + "?", text: EnginePeer(user).debugDisplayTitle, button: label, destructive: block, action: { [weak self] in
                guard let self else { return }
                self.eliteQuickActionDisposable.set((self.context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peerId, isBlocked: block)
                |> deliverOnMainQueue).start(completed: { [weak self] in
                    guard let self else { return }
                    self.eliteQuickActionDisposable.set((self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.IsBlocked(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] status in
                        guard let self else { return }
                        if case let .known(value) = status, value == block { return }
                        self.present(textAlertController(context: self.context, title: nil, text: eliteText(self.context, "Telegram не подтвердил изменение. Попробуйте ещё раз.", "Telegram did not confirm the change. Please try again."), actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                    }))
                }))
            })
        }
    }

    private func confirmEliteQuickAction(title: String, text: String, button: String, destructive: Bool, action: @escaping () -> Void) {
        self.present(textAlertController(context: self.context, title: title, text: text, actions: [
            TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: destructive ? .destructiveAction : .defaultAction, title: button, action: action)
        ]), in: .window(.root))
    }
}
