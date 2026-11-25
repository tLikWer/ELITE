import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI

public func eliteAutomationMessageTemplatesController(context: AccountContext) -> ViewController {
    EliteAutomationMessageTemplateLibrary(context: context, selected: nil)
}

public func eliteAutomationSelectMessageTemplate(_ presenter: ViewController, context: AccountContext, selected: @escaping (String) -> Void) {
    (presenter.navigationController as? NavigationController)?.pushViewController(EliteAutomationMessageTemplateLibrary(context: context, selected: selected))
}

private final class EliteAutomationMessageTemplateLibrary: EliteListController {
    private let selected: ((String) -> Void)?
    private var changes: Disposable?
    init(context: AccountContext, selected: ((String) -> Void)?) {
        self.selected = selected
        super.init(context: context, title: context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode.hasPrefix("ru") ? "Шаблоны сообщений" : "Message Templates" })
        self.changes = (context.engine.automations.messageTemplates.changes |> deliverOnMainQueue).start(next: { [weak self] _ in self?.reloadEntries() })
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.changes?.dispose() }
    override func sections() -> [[EliteRow]] {
        var rows: [EliteRow] = []
        do {
            rows = try self.context.engine.automations.messageTemplates.templates().map { template in
                .action(template.name, "\(template.messages.count)", { [weak self] in
                    guard let self else { return }
                    if let selected = self.selected { selected(template.id); self.navigationController?.popViewController(animated: true) }
                    else { self.push(EliteAutomationMessageTemplateDetails(context: self.context, id: template.id)) }
                })
            }
        } catch { rows = [.info(error.localizedDescription)] }
        return [[.info(self.l("Настоящий редактор Telegram. Сообщения и вложения хранятся на устройстве. Получатель выбирается в действии автоматизации.", "The Telegram composer. Messages and attachments are stored on this device. Choose the recipient in the automation action.")),
                 .action(self.l("Новый шаблон", "New Template"), "", { [weak self] in self?.create() })], rows]
    }
    private func create() {
        eliteAutomationEditText(self, context: self.context, title: self.l("Название шаблона", "Template Name"), value: "") { [weak self] name in
            guard let self else { return }
            do {
                let template = try self.context.engine.automations.messageTemplates.create(name: name.isEmpty ? self.l("Сообщение", "Message") : name)
                self.push(EliteAutomationMessageTemplateDetails(context: self.context, id: template.id))
            } catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить", "Could Not Save"), text: error.localizedDescription) }
        }
    }
}

private final class EliteAutomationMessageTemplateDetails: EliteListController {
    private let id: String
    private var messageIds: [Int32] = []
    private var changes: Disposable?
    init(context: AccountContext, id: String) {
        self.id = id
        super.init(context: context, title: context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode.hasPrefix("ru") ? "Шаблон сообщения" : "Message Template" })
        self.changes = (context.engine.automations.messageTemplates.changes |> deliverOnMainQueue).start(next: { [weak self] id in guard let self, self.id == id else { return }; self.reloadEntries() })
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.changes?.dispose() }
    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить", "Could Not Save"), text: error.localizedDescription) }
    }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Открыть чат", "Open Composer")), style: .bold, enabled: true, action: { [weak self] in guard let self else { return }; self.context.engine.automations.editMessageTemplate?(self.id) })
    }
    override func sections() -> [[EliteRow]] {
        guard let value = try? self.context.engine.automations.messageTemplates.load(id: self.id) else { return [[.info(self.l("Шаблон удалён", "Template Deleted"))]] }
        self.messageIds = value.messages.map(\.id)
        let rows: [EliteRow] = value.messages.enumerated().map { index, message in
            .custom { [weak self] presentation in
                EliteAutomationBlockItem(presentation: presentation, row: EliteAutomationCanvasRow(id: String(message.id), title: "\(index + 1)", detail: message.text.isEmpty ? (self?.l("Вложение или форматированное сообщение", "Attachment or Rich Message") ?? "") : message.text, icon: "message.fill", color: 0x2481cc, depth: 0), action: { [weak self] in
                    guard let self else { return }
                    self.choices(self.l("Сообщение", "Message"), labels: [self.l("Посмотреть и изменить", "View and Edit"), self.l("Удалить", "Delete")]) { [weak self] option in
                        guard let self else { return }
                        if option == 0 { self.context.engine.automations.editMessageTemplate?(self.id) }
                        else { self.attempt { try self.context.engine.automations.messageTemplates.removeMessages(id: self.id, messageIds: [message.id]) } }
                    }
                })
            }
        }
        return [rows.isEmpty ? [.info(self.l("Откройте редактор и добавьте первое сообщение. Кнопка отправки сохраняет его в шаблон.", "Open the composer and add your first message. The send button saves it into this template."))] : rows,
                [.info(self.l("Перетаскивайте сообщения для изменения порядка. Удерживайте сообщение в редакторе для редактирования или удаления.", "Drag messages to reorder. Hold a message in the composer to edit or delete it.")),
                 .action(self.l("Название", "Name"), value.name, { [weak self] in guard let self else { return }; eliteAutomationEditText(self, context: self.context, title: self.l("Название", "Name"), value: value.name) { [weak self] name in guard let self else { return }; self.attempt { try self.context.engine.automations.messageTemplates.rename(id: self.id, name: name) } } }),
                 .action(self.l("Удалить шаблон", "Delete Template"), "", { [weak self] in guard let self else { return }; self.choices(self.l("Удалить шаблон со всеми вложениями?", "Delete this template and its attachments?"), labels: [self.l("Удалить", "Delete")]) { [weak self] _ in guard let self else { return }; self.attempt { try self.context.engine.automations.messageTemplates.delete(id: self.id); self.navigationController?.popViewController(animated: true) } } })]]
    }
    override func reorderEntries(from: Int, to: Int) -> Bool {
        guard self.messageIds.indices.contains(from), self.messageIds.indices.contains(to), from != to else { return false }
        var ids = self.messageIds; let id = ids.remove(at: from); ids.insert(id, at: to)
        do { try self.context.engine.automations.messageTemplates.reorder(id: self.id, messageIds: ids); return true }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить", "Could Not Save"), text: error.localizedDescription); return false }
    }
}
