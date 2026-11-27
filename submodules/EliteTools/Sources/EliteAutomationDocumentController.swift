import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import ItemListUI
import EliteAutomation

/// Shared by ordinary automations and each private-button gesture.
func eaSaveAutomation(_ presenter: EliteListController, session: EliteAutomationEditorSession, completion: @escaping () -> Void) {
    guard !session.document.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        eliteAlert(presenter, context: session.context, title: presenter.l("Назовите автоматизацию", "Give It a Name"), text: "")
        return
    }
    let save = { [weak presenter] in
        guard let presenter else { return }
        do { try session.save(); presenter.reloadEntries(); completion() }
        catch { eliteAlert(presenter, context: session.context, title: presenter.l("Проверьте автоматизацию", "Check the Automation"), text: error.localizedDescription) }
    }
    let missing = session.requiredPermissions().subtracting(session.document.permissions)
    if missing.isEmpty { save() }
    else {
        eliteActions(presenter, context: session.context, title: presenter.l("Разрешить эти действия?\n", "Allow These Actions?\n") + missing.sorted().map { eaPermissionTitle($0, context: session.context) }.joined(separator: "\n"), actions: [
            (presenter.l("Разрешить и сохранить", "Allow and Save"), false, { session.change { $0.permissions.formUnion(missing) }; save() })
        ])
    }
}

final class EliteAutomationDocumentController: EliteListController {
    let session: EliteAutomationEditorSession
    private let workflow: EliteAutomationWorkflowEditor
    private var showsAppearance = false
    private var showsExecution = false
    private var workflowOffset = 0

    init(context: AccountContext, session: EliteAutomationEditorSession, chooseTrigger: Bool = false) {
        self.session = session
        self.workflow = EliteAutomationWorkflowEditor(context: context, session: session, chooseTrigger: chooseTrigger)
        super.init(context: context, title: session.document.name)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func listTitle() -> String { self.session.document.name }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Сохранить", "Save")), style: .bold, enabled: true, action: { [weak self] in
            guard let self else { return }; eaSaveAutomation(self, session: self.session, completion: {})
        })
    }
    override func secondaryNavigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Ещё", "More")), style: .regular, enabled: true, action: { [weak self] in self?.more() })
    }
    override func sections() -> [[EliteRow]] {
        let document = self.session.document
        var result: [[EliteRow]] = [[.custom { [weak self] data in
            ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: document.icon, color: eaColor(document.color)), title: document.name, label: document.description, labelStyle: .multilineDetailText, sectionId: 0, style: .blocks, action: { [weak self] in
                guard let self else { return }
                eliteAutomationEditText(self, context: self.context, title: self.l("Название", "Name"), value: self.session.document.name) { [weak self] value in self?.session.change { $0.name = value }; self?.reloadEntries() }
            })
        }, .toggle(self.l("Включена", "Enabled"), document.enabled, { [weak self] value in self?.session.change { $0.enabled = value } })]]
        if self.showsAppearance {
            result.append([.header(self.l("Оформление", "Appearance")),
                .action(self.l("Описание", "Description"), document.description.isEmpty ? self.l("Добавить", "Add") : document.description, { [weak self] in guard let self else { return }; eliteAutomationEditText(self, context: self.context, title: self.l("Описание", "Description"), value: self.session.document.description) { [weak self] value in self?.session.change { $0.description = value }; self?.reloadEntries() } }),
                .action(self.l("Значок", "Icon"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationIconController(context: self.context) { [weak self] value in self?.session.change { $0.icon = value }; self?.reloadEntries() }) }),
                .action(self.l("Цвет", "Color"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationColorController(context: self.context, color: eaColor(document.color)) { [weak self] value in self?.session.change { $0.color = eaColorText(value) }; self?.reloadEntries() }) }),
                .input(self.l("Папка", "Folder"), document.folder, { [weak self] value in self?.session.change { $0.folder = value } })])
        }
        if let error = self.session.error { result.append([.info(error)]) }
        self.workflowOffset = result.reduce(0) { $0 + $1.count }
        result += self.workflow.sections(presenter: self)
        if self.showsExecution {
            result.append([.header(self.l("Параметры выполнения", "Execution Settings")),
                .action(self.l("Приоритет", "Priority"), "\(document.priority)", { [weak self] in guard let self else { return }; self.number(self.l("Приоритет", "Priority"), value: Double(document.priority)) { $1.priority = Int($0) } }),
                .action(self.l("Пауза между запусками", "Cooldown"), eaValueTitle(.number(document.cooldown)) + self.l(" сек.", " sec"), { [weak self] in guard let self else { return }; self.number(self.l("Секунды", "Seconds"), value: document.cooldown) { $1.cooldown = max(0, $0) } }),
                .action(self.l("Пропускать старые события через", "Ignore Events Older Than"), eaValueTitle(.number(document.maximumEventAge)) + self.l(" сек.", " sec"), { [weak self] in guard let self else { return }; self.number(self.l("Секунды", "Seconds"), value: document.maximumEventAge) { $1.maximumEventAge = max(1, $0) } }),
                .info(self.l("Автоматизация работает, пока Elite открыт. Возможность выполнения в фоне зависит от события и ограничений iOS.", "Automation runs while Elite is open. Background availability depends on the event and iOS."))])
        }
        return result
    }
    override func reorderEntries(from: Int, to: Int) -> Bool { self.workflow.reorder(from: from, to: to, offset: self.workflowOffset) }

    private func more() {
        eliteActions(self, context: self.context, title: self.session.document.name, actions: [
            (self.l("Запустить", "Run"), false, { [weak self] in guard let self else { return }; eaRun(self, session: self.session, dryRun: false) }),
            (self.l("Проверить без отправки", "Test Without Sending"), false, { [weak self] in guard let self else { return }; eaRun(self, session: self.session, dryRun: true) }),
            (self.l("Название, описание и оформление", "Name, Description and Appearance"), false, { [weak self] in self?.showsAppearance.toggle(); self?.reloadEntries() }),
            (self.l("Параметры выполнения", "Execution Settings"), false, { [weak self] in self?.showsExecution.toggle(); self?.reloadEntries() }),
            (self.l("Отменить изменение", "Undo"), false, { [weak self] in self?.session.undo(); self?.reloadEntries() }),
            (self.l("Повторить изменение", "Redo"), false, { [weak self] in self?.session.redo(); self?.reloadEntries() }),
            (self.l("История выполнения", "Execution History"), false, { [weak self] in guard let self else { return }; self.push(EliteAutomationHistoryController(context: self.context, store: self.session.store)) }),
            (self.l("Дублировать", "Duplicate"), false, { [weak self] in self?.duplicate() }),
            (self.l("Экспортировать", "Export"), false, { [weak self] in self?.export() }),
            (self.l("Удалить", "Delete"), true, { [weak self] in self?.remove() })
        ])
    }
    private func number(_ title: String, value: Double, update: @escaping (Double, inout EAAutomation) -> Void) {
        eliteAutomationEditText(self, context: self.context, title: title, value: eaValueTitle(.number(value))) { [weak self] text in
            guard let self else { return }
            guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite, abs(value) < Double(Int.max) else { eliteAlert(self, context: self.context, title: self.l("Введите число", "Enter a Number"), text: ""); return }
            self.session.change { update(value, &$0) }; self.reloadEntries()
        }
    }
    private func duplicate() {
        var copy = self.session.document
        copy.id = UUID().uuidString; copy.name += self.l(" — копия", " — Copy"); copy.enabled = false; copy.blocks = eaCloneBlocks(copy.blocks)
        do { try self.session.store.update { $0.automations.append(copy) }; self.push(EliteAutomationDocumentController(context: self.context, session: .init(context: self.context, store: self.session.store, document: copy))) }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось скопировать", "Could Not Duplicate"), text: error.localizedDescription) }
    }
    private func export() {
        eaSaveAutomation(self, session: self.session) { [weak self] in
            guard let self else { return }
            do {
                let data = try self.session.store.export(automationIds: [self.session.document.id])
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("Elite-" + UUID().uuidString + ".eliteautomation")
                try data.write(to: file, options: .atomic)
                let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
                sheet.popoverPresentationController?.sourceView = self.view
                sheet.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
                sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: file) }
                self.present(sheet, animated: true)
            } catch { eliteAlert(self, context: self.context, title: self.l("Экспорт не выполнен", "Export Failed"), text: error.localizedDescription) }
        }
    }
    private func remove() {
        eliteActions(self, context: self.context, title: self.l("Удалить автоматизацию и связанные кнопки?", "Delete This Automation and Its Buttons?"), actions: [(self.l("Удалить", "Delete"), true, { [weak self] in
            guard let self else { return }
            do {
                try self.session.store.update { state in
                    state.automations.removeAll { $0.id == self.session.document.id }; state.drafts.removeValue(forKey: self.session.document.id)
                    state.buttons.removeAll { $0.automationId == self.session.document.id }
                    for index in state.buttons.indices {
                        if state.buttons[index].longPressAutomationId == self.session.document.id { state.buttons[index].longPressAutomationId = nil }
                        if state.buttons[index].doublePressAutomationId == self.session.document.id { state.buttons[index].doublePressAutomationId = nil }
                    }
                    state.schedules.removeAll { $0.automationId == self.session.document.id }
                }
                (self.navigationController as? NavigationController)?.filterController(self, animated: true)
            } catch { eliteAlert(self, context: self.context, title: self.l("Не удалось удалить", "Could Not Delete"), text: error.localizedDescription) }
        })])
    }
}
