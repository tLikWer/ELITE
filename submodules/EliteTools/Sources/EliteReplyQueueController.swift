import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit

final class EliteReplyQueueController: EliteListController {
    private let peerId: EnginePeer.Id
    private let request = MetaDisposable()
    private let actions = DisposableSet()
    private var messages: [EngineMessage] = []
    init(context: AccountContext, peerId: EnginePeer.Id) {
        self.peerId = peerId
        super.init(context: context, title: eliteText(context, "Ждут ответа", "Waiting for reply"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose(); self.actions.dispose() }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); self.reload() }
    private func reload() {
        self.request.set((self.context.engine.messages.eliteReplyQueue(peerId: self.peerId) |> deliverOnMainQueue).start(next: { [weak self] messages in self?.messages = messages; self?.reloadEntries() }))
    }
    override func sections() -> [[EliteRow]] {
        if self.messages.isEmpty { return [[.info(self.l("Очередь пуста", "Queue is empty"))]] }
        return [self.messages.map { message in
            .action(message.text.isEmpty ? self.l("Вложение", "Attachment") : String(message.text.prefix(160)), self.l("После нового сообщения собеседника", "After a new message from this person"), { [weak self] in self?.select(message) })
        }]
    }
    private func select(_ message: EngineMessage) {
        let ids = self.messages.filter { $0.id == message.id || (message.groupingKey != nil && $0.groupingKey == message.groupingKey) }.map { $0.id }
        eliteActions(self, context: self.context, title: self.l("Ожидающее сообщение", "Queued message"), actions: [
            (self.l("Отправить сейчас", "Send now"), false, { [weak self] in
                guard let self else { return }
                self.actions.add((self.context.engine.messages.eliteSendReplyQueueNow(ids: ids) |> deliverOnMainQueue).start(completed: { [weak self] in self?.reload() }))
            }),
            (self.l("Удалить из очереди", "Delete queued message"), true, { [weak self] in
                guard let self else { return }
                self.actions.add((self.context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forLocalPeer, deleteAllInGroup: true) |> deliverOnMainQueue).start(completed: { [weak self] in self?.reload() }))
            })
        ])
    }
}
