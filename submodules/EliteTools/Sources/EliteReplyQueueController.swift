import Foundation
import UIKit
import AccountContext
import TelegramCore
import SwiftSignalKit

final class EliteReplyQueueController: EliteTableController {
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
        self.request.set((self.context.engine.messages.eliteReplyQueue(peerId: self.peerId) |> deliverOnMainQueue).start(next: { [weak self] messages in self?.messages = messages; self?.table.reloadData() }))
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { max(1, self.messages.count) }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard !self.messages.isEmpty else { return self.cell(self.l("Очередь пуста", "Queue is empty")) }
        let message = self.messages[indexPath.row]
        return self.cell(message.text.isEmpty ? self.l("Вложение", "Attachment") : String(message.text.prefix(160)), detail: self.l("После нового сообщения собеседника, когда Elite получит обновления", "After a new message from this person, when Elite receives updates"))
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        super.tableView(tableView, didSelectRowAt: indexPath)
        guard self.messages.indices.contains(indexPath.row) else { return }
        let message = self.messages[indexPath.row]
        let ids = self.messages.filter { $0.id == message.id || (message.groupingKey != nil && $0.groupingKey == message.groupingKey) }.map { $0.id }
        let sheet = UIAlertController(title: self.l("Ожидающее сообщение", "Queued message"), message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: self.l("Отправить сейчас", "Send now"), style: .default, handler: { [weak self] _ in
            guard let self else { return }
            self.actions.add((self.context.engine.messages.eliteSendReplyQueueNow(ids: ids) |> deliverOnMainQueue).start(completed: { [weak self] in self?.reload() }))
        }))
        sheet.addAction(UIAlertAction(title: self.l("Удалить из очереди", "Delete queued message"), style: .destructive, handler: { [weak self] _ in
            guard let self else { return }
            self.actions.add((self.context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forLocalPeer, deleteAllInGroup: true) |> deliverOnMainQueue).start(completed: { [weak self] in self?.reload() }))
        }))
        sheet.addAction(UIAlertAction(title: self.l("Отмена", "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = self.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
        self.present(sheet, animated: true)
    }
}
