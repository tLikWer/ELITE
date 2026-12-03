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
func eaSaveAutomation(_ presenter: EliteListController, session: EliteAutomationEditorSession, onSave: @escaping (inout EAState) throws -> Void = { _ in }, completion: @escaping () -> Void) {
    guard !session.document.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        eliteAlert(presenter, context: session.context, title: presenter.l("Назовите автоматизацию", "Give It a Name"), text: "")
        return
    }
    let save = { [weak presenter] in
        guard let presenter else { return }
        do { try session.save(onSave: onSave); presenter.reloadEntries(); completion() }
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
    private var workflowOffset = 0

    init(context: AccountContext, session: EliteAutomationEditorSession) {
        self.session = session
        self.workflow = EliteAutomationWorkflowEditor(context: context, session: session)
        super.init(context: context, title: session.document.name)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func listTitle() -> String { self.session.document.name }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Сохранить", "Save")), style: .bold, enabled: true, action: { [weak self] in
            guard let self else { return }
            eaSaveAutomation(self, session: self.session) { [weak self] in
                guard let self else { return }
                (self.navigationController as? NavigationController)?.filterController(self, animated: true)
            }
        })
    }
    override func secondaryNavigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Ещё", "More")), style: .regular, enabled: true, action: { [weak self] in self?.more() })
    }
    override func sections() -> [[EliteRow]] {
        let document = self.session.document
        var result: [[EliteRow]] = [[.custom { [weak self] data in
            ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: document.icon, color: eaColor(document.color)), title: self?.l("Название и оформление", "Name and Appearance") ?? document.name, label: document.name, labelStyle: .multilineDetailText, sectionId: 0, style: .blocks, action: { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationOptionsController(session: self.session, page: .appearance))
            })
        }, .toggle(self.l("Включена", "Enabled"), document.enabled, { [weak self] value in self?.session.change { $0.enabled = value } })]]
        if let error = self.session.error { result.append([.info(error)]) }
        self.workflowOffset = result.reduce(0) { $0 + $1.count }
        result += self.workflow.sections(presenter: self)
        if !document.blocks.isEmpty {
            result.append([.action(self.l("Проверить без отправки", "Test Without Sending"), "", { [weak self] in
                guard let self else { return }
                eaRun(self, session: self.session, dryRun: true)
            })])
        }
        return result
    }
    override func reorderEntries(from: Int, to: Int) -> Bool { self.workflow.reorder(from: from, to: to, offset: self.workflowOffset) }

    private func more() {
        var actions: [(String, Bool, () -> Void)] = []
        if !self.session.document.blocks.isEmpty {
            actions.append((self.l("Запуск вручную", "Manual Run"), false, { [weak self] in
                guard let self else { return }
                eaRun(self, session: self.session, dryRun: false)
            }))
        }
        actions.append((self.l("Параметры выполнения", "Execution Settings"), false, { [weak self] in
            guard let self else { return }
            self.push(EliteAutomationOptionsController(session: self.session, page: .execution))
        }))
        if self.session.canUndo { actions.append((self.l("Отменить изменение", "Undo"), false, { [weak self] in self?.session.undo(); self?.reloadEntries() })) }
        if self.session.canRedo { actions.append((self.l("Повторить изменение", "Redo"), false, { [weak self] in self?.session.redo(); self?.reloadEntries() })) }
        actions += [
            (self.l("История выполнения", "Execution History"), false, { [weak self] in guard let self else { return }; self.push(EliteAutomationHistoryController(context: self.context, store: self.session.store, automationId: self.session.document.id)) }),
            (self.l("Дублировать", "Duplicate"), false, { [weak self] in self?.duplicate() }),
            (self.l("Экспортировать", "Export"), false, { [weak self] in self?.export() }),
            (self.l("Удалить", "Delete"), true, { [weak self] in self?.remove() })
        ]
        eliteActions(self, context: self.context, title: self.session.document.name, actions: actions)
    }
    private func duplicate() {
        var copy = self.session.document
        copy.id = UUID().uuidString; copy.name += self.l(" — копия", " — Copy"); copy.enabled = false; copy.blocks = eaCloneBlocks(copy.blocks)
        do { try self.session.store.update { $0.automations.append(copy) }; self.push(EliteAutomationDocumentController(context: self.context, session: .init(context: self.context, store: self.session.store, document: copy))) }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось скопировать", "Could Not Duplicate"), text: error.localizedDescription) }
    }
    private func export() {
        do {
            let data = try self.session.store.export(automationIds: [self.session.document.id], editing: self.session.document)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Elite-" + UUID().uuidString + ".eliteautomation")
            try data.write(to: file, options: .atomic)
            eliteShare(self, items: [file]) { try? FileManager.default.removeItem(at: file) }
        } catch { eliteAlert(self, context: self.context, title: self.l("Экспорт не выполнен", "Export Failed"), text: error.localizedDescription) }
    }
    private func remove() {
        let id = self.session.document.id
        let buttons = self.session.store.snapshot().buttons
        var title = self.l("Удалить «", "Delete “") + self.session.document.name + self.l("»?", "”?")
        if buttons.contains(where: { $0.automationId == id }) {
            title += self.l("\nКнопки, запускающие её обычным нажатием, тоже будут удалены.", "\nButtons that run it on tap will also be deleted.")
        }
        if buttons.contains(where: { $0.automationId != id && ($0.longPressAutomationId == id || $0.doublePressAutomationId == id) }) {
            title += self.l("\nВ остальных кнопках привязанные к ней жесты перестанут запускать сценарий.", "\nOther buttons will lose any gesture linked to this workflow.")
        }
        eliteActions(self, context: self.context, title: title, actions: [(self.l("Удалить", "Delete"), true, { [weak self] in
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

private final class EliteAutomationOptionsController: EliteListController {
    enum Page { case appearance, execution }
    private let page: Page
    private let session: EliteAutomationEditorSession

    init(session: EliteAutomationEditorSession, page: Page) {
        self.session = session
        self.page = page
        let title = page == .appearance ? eliteText(session.context, "Название и оформление", "Name and Appearance") : eliteText(session.context, "Параметры выполнения", "Execution Settings")
        super.init(context: session.context, title: title)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [[EliteRow]] {
        let document = self.session.document
        switch self.page {
        case .appearance:
            return [[.namedInput(self.l("Название", "Name"), self.l("Название автоматизации", "Automation name"), document.name, { [weak self] value in self?.session.change { $0.name = value } }),
                .action(self.l("Описание", "Description"), document.description.isEmpty ? self.l("Добавить", "Add") : document.description, { [weak self] in guard let self else { return }; eliteAutomationEditText(self, context: self.context, title: self.l("Описание", "Description"), value: self.session.document.description) { [weak self] value in self?.session.change { $0.description = value }; self?.reloadEntries() } }),
                .action(self.l("Значок", "Icon"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationIconController(context: self.context) { [weak self] value in self?.session.change { $0.icon = value }; self?.reloadEntries() }) }),
                .action(self.l("Цвет", "Color"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationColorController(context: self.context, color: eaColor(document.color)) { [weak self] value in self?.session.change { $0.color = eaColorText(value) }; self?.reloadEntries() }) }),
                .namedInput(self.l("Папка", "Folder"), self.l("Без папки", "No folder"), document.folder, { [weak self] value in self?.session.change { $0.folder = value } })]]
        case .execution:
            return [[
                .action(self.l("Приоритет", "Priority"), "\(document.priority)", { [weak self] in guard let self else { return }; self.number(self.l("Приоритет", "Priority"), value: Double(document.priority)) { $1.priority = Int($0) } }),
                .action(self.l("Пауза между запусками", "Cooldown"), eaValueTitle(.number(document.cooldown)) + self.l(" сек.", " sec"), { [weak self] in guard let self else { return }; self.number(self.l("Секунды", "Seconds"), value: document.cooldown) { $1.cooldown = max(0, $0) } }),
                .action(self.l("Пропускать старые события через", "Ignore Events Older Than"), eaValueTitle(.number(document.maximumEventAge)) + self.l(" сек.", " sec"), { [weak self] in guard let self else { return }; self.number(self.l("Секунды", "Seconds"), value: document.maximumEventAge) { $1.maximumEventAge = max(1, $0) } }),
                .info(self.l("Автоматизация работает, пока Elite открыт. Возможность выполнения в фоне зависит от события и ограничений iOS.", "Automation runs while Elite is open. Background availability depends on the event and iOS."))]]
        }
    }
    private func number(_ title: String, value: Double, update: @escaping (Double, inout EAAutomation) -> Void) {
        eliteAutomationEditText(self, context: self.context, title: title, value: eaValueTitle(.number(value))) { [weak self] text in
            guard let self else { return }
            guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite, abs(value) < Double(Int.max) else { eliteAlert(self, context: self.context, title: self.l("Введите число", "Enter a Number"), text: ""); return }
            self.session.change { update(value, &$0) }; self.reloadEntries()
        }
    }
}
