import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import EliteAutomation
import AvatarEditorScreen

public func elitePrivateChatButtonsController(context: AccountContext) -> ViewController {
    EliteAutomationButtonsController(context: context)
}

extension EliteListController {
    fileprivate func buttonStateTitle(_ state: EAButtonState) -> String {
        switch state {
        case .normal: return self.l("Обычное", "Normal")
        case .active: return self.l("Активно", "Active")
        case .disabled: return self.l("Выключено", "Disabled")
        case .loading: return self.l("Загрузка", "Loading")
        case .success: return self.l("Успех", "Success")
        case .error: return self.l("Ошибка", "Error")
        }
    }
    func gestureTitle(_ gesture: String) -> String {
        switch gesture {
        case "long": return self.l("Долгое нажатие", "Long Press")
        case "double": return self.l("Двойное нажатие", "Double Tap")
        default: return self.l("Обычное нажатие", "Tap")
        }
    }
}

public func eliteAutomationButtonMenuController(context: AccountContext, buttons: [EAButton], perform: @escaping (String, String) -> Void) -> ViewController {
    EliteAutomationButtonMenuController(context: context, buttons: buttons, perform: perform)
}

private final class EliteAutomationButtonMenuController: EliteListController {
    private let buttons: [EAButton]
    private let perform: (String, String) -> Void
    private var query = ""
    init(context: AccountContext, buttons: [EAButton], perform: @escaping (String, String) -> Void) {
        self.buttons = buttons; self.perform = perform
        super.init(context: context, title: eliteText(context, "Мои кнопки", "My Buttons"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Готово", "Done")), style: .regular, enabled: true, action: { [weak self] in self?.dismiss() })
    }
    override func sections() -> [[EliteRow]] {
        [[.input(self.l("Поиск кнопок", "Search buttons"), self.query, { [weak self] in self?.query = $0; self?.reloadEntries() })], self.buttons.filter { self.query.isEmpty || $0.title.localizedCaseInsensitiveContains(self.query) }.map { button in
            let enabled = button.enabled && button.state != .disabled && button.state != .loading
            return .custom { [weak self] data in
                ItemListActionItem(presentationData: data, title: button.title + (button.badge.isEmpty ? "" : " · " + button.badge), kind: enabled ? .generic : .disabled, alignment: .natural, sectionId: 1, style: .blocks, action: { [weak self] in
                    guard let self, enabled else { return }; self.dismiss(); self.perform(button.id, "tap")
                }, longTapAction: { [weak self] in
                    guard let self, enabled else { return }
                    var actions: [(String, Bool, () -> Void)] = []
                    let run: (String) -> Void = { [weak self] gesture in guard let self else { return }; self.dismiss(); self.perform(button.id, gesture) }
                    actions.append((self.l("Нажатие", "Tap"), false, { run("tap") }))
                    if button.longPressAutomationId != nil { actions.append((self.l("Долгое нажатие", "Long Press"), false, { run("long") })) }
                    if button.doublePressAutomationId != nil { actions.append((self.l("Двойное нажатие", "Double Tap"), false, { run("double") })) }
                    eliteActions(self, context: self.context, title: button.title, actions: actions)
                })
            }
        }]
    }
}

final class EliteAutomationButtonsController: EliteListController {
    private let store: EAStore?
    private var changes: Disposable?
    init(context: AccountContext, store: EAStore? = nil) {
        self.store = store ?? context.engine.automations.store
        super.init(context: context, title: elitePrivateButtonsTitle(context))
        self.changes = (context.engine.automations.changes |> deliverOnMainQueue).start(next: { [weak self] in self?.reloadEntries() })
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.changes?.dispose() }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Создать кнопку", "Create Button")), style: .bold, enabled: self.store != nil, action: { [weak self] in self?.create() })
    }
    override func sections() -> [[EliteRow]] {
        let settings = self.context.account.network.eliteSettings
        var result: [[EliteRow]] = []
        if let store = self.store {
            let state = store.snapshot()
            let buttons = state.buttons.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
            let enabledWorkflows = Set(state.automations.filter(\.enabled).map(\.id))
            if !buttons.isEmpty {
                result.append(buttons.map { button in
                    let appearance = button.resolvingAppearance(variables: ["anonymous": .bool(settings.isEnabled)])
                    let status: String
                    if button.appearance["editorDraft"]?.bool == true {
                        status = self.l("Черновик", "Draft")
                    } else if !appearance.visible {
                        status = self.l("Скрыта", "Hidden")
                    } else if !appearance.enabled || appearance.state == .disabled {
                        status = self.l("Выключена", "Disabled")
                    } else if appearance.state == .loading {
                        status = self.l("Загрузка", "Loading")
                    } else if [button.automationId, button.longPressAutomationId, button.doublePressAutomationId].compactMap({ $0 }).allSatisfy({ !enabledWorkflows.contains($0) }) {
                        status = self.l("Действия выключены", "Actions Disabled")
                    } else {
                        status = ""
                    }
                    return .custom { [weak self] data in
                        ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: appearance.icon, color: eaColor(appearance.color)), title: appearance.title, label: status, sectionId: 0, style: .blocks, action: { [weak self] in
                            guard let self else { return }
                            self.push(EliteAutomationButtonController(context: self.context, store: store, buttonId: button.id))
                        })
                    }
                })
            } else {
                result.append([.info(self.l("Здесь появятся ваши кнопки для панели над чатом.", "Your custom chat toolbar buttons will appear here."))])
            }
        } else {
            result.append([.info(self.context.engine.automations.storageError ?? self.l("Не удалось открыть локальное хранилище кнопок", "Could not open local button storage"))])
        }
        let builtIn: [(EliteChatQuickAction, String)] = [
            (.deleteIncoming, self.l("Удалить последнее входящее", "Delete last incoming message")),
            (.deleteOutgoing, self.l("Удалить последнее своё", "Delete my last message")),
            (.clearForEveryone, self.l("Очистить чат для всех", "Clear chat for everyone")),
            (.toggleBlock, self.l("Блокировка собеседника", "Block or unblock contact"))
        ]
        result.append([.header(self.l("Встроенные кнопки", "Built-in Buttons"))] + builtIn.map { action, title in
            .toggle(title, settings.chatQuickActions.contains(action), { enabled in
                var actions = settings.chatQuickActions.filter { $0 != action }
                if enabled { actions.append(action) }
                settings.chatQuickActions = actions
            })
        })
        return result
    }
    private func create() {
        guard let store = self.store else { return }
        let button = EAButton(title: self.l("Новая кнопка", "New Button"), automationId: UUID().uuidString, appearance: ["editorDraft": .bool(true)])
        self.push(EliteAutomationButtonController(context: self.context, store: store, buttonId: button.id, newButton: EliteNewButton(button)))
    }
}

// The editor can be opened, inspected and dismissed without adding a blank button.
// Its first actual edit stores the definition and any gesture draft together.
private final class EliteNewButton {
    private(set) var initial: EAButton?
    init(_ button: EAButton) { self.initial = button }

    func resolve(_ stored: EAButton?) -> EAButton? {
        if stored != nil { self.initial = nil }
        return stored ?? self.initial
    }

    func insertIfNeeded(in state: inout EAState) {
        guard var button = self.initial, !state.buttons.contains(where: { $0.id == button.id }) else { return }
        let last = state.buttons.map(\.order).max() ?? -1
        button.order = last == Int.max ? last : last + 1
        state.buttons.append(button)
    }
}

private class EliteButtonPage: EliteListController {
    let store: EAStore
    let buttonId: String
    let newButton: EliteNewButton?
    var button: EAButton? {
        let stored = self.store.snapshot().buttons.first { $0.id == self.buttonId }
        return self.newButton?.resolve(stored) ?? stored
    }

    init(context: AccountContext, store: EAStore, buttonId: String, title: String, newButton: EliteNewButton? = nil) {
        self.newButton = newButton
        self.store = store
        self.buttonId = buttonId
        super.init(context: context, title: title)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(clearing overrides: [String] = [], _ change: (inout EAButton) -> Void) {
        do {
            try self.store.update { state in
                self.newButton?.insertIfNeeded(in: &state)
                guard let index = state.buttons.firstIndex(where: { $0.id == self.buttonId }) else { throw EAError.invalid(self.l("Кнопка удалена", "Button removed")) }
                state.buttons[index].editBaseAppearance(replacing: overrides, change)
            }
            self.reloadEntries()
        }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить кнопку", "Could not save button"), text: error.localizedDescription) }
    }
    func appearance(of button: EAButton) -> EAButton {
        button.resolvingAppearance(variables: ["anonymous": .bool(self.context.account.network.eliteSettings.isEnabled)])
    }
}

private final class EliteAutomationButtonController: EliteButtonPage {
    private var nameInput: String?
    private var activeGesture = "tap"
    private var sessions: [String: EliteAutomationEditorSession] = [:]
    private var editors: [String: EliteAutomationWorkflowEditor] = [:]
    private var workflowOffset = 0
    private var session: EliteAutomationEditorSession? { self.sessions[self.activeGesture] }
    private var workflow: EliteAutomationWorkflowEditor? { self.editors[self.activeGesture] }

    init(context: AccountContext, store: EAStore, buttonId: String, newButton: EliteNewButton? = nil) {
        super.init(context: context, store: store, buttonId: buttonId, title: eliteText(context, "Кнопка", "Button"), newButton: newButton)
        let state = store.snapshot()
        let configured = self.button.flatMap { button in
            ["tap", "long", "double"].first { gesture in
                self.gestureDocument(gesture, button: button, state: state)?.blocks.isEmpty == false
            }
        }
        self.openGesture(configured ?? "tap")
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func listTitle() -> String { self.button?.title ?? self.l("Кнопка", "Button") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Сохранить", "Save")), style: .bold, enabled: self.button != nil, action: { [weak self] in self?.save() })
    }
    override func secondaryNavigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Ещё", "More")), style: .regular, enabled: self.button != nil, action: { [weak self] in self?.options() })
    }
    override func sections() -> [[EliteRow]] {
        guard let button = self.button else { return [[.info(self.l("Кнопка удалена", "Button removed"))]] }
        let appearance = self.appearance(of: button)
        var result: [[EliteRow]] = [[
            .custom { [weak self] data in
                ItemListSingleLineInputItem(presentationData: data, title: NSAttributedString(string: self?.l("Название", "Name") ?? ""), text: self?.nameInput ?? button.title, placeholder: self?.l("Имя кнопки", "Button name") ?? "", returnKeyType: .done, clearType: .onFocus, sectionId: 0, textUpdated: { [weak self] text in
                    guard let self else { return }
                    self.nameInput = text
                    let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { self.update(clearing: ["title"]) { $0.title = name } }
                }, action: { [weak self] in self?.view.endEditing(true) })
            },
            .custom { [weak self] data in
                ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: appearance.icon, color: eaColor(appearance.color)), title: self?.l("Внешний вид", "Appearance") ?? "", label: "", sectionId: 0, style: .blocks, action: { [weak self] in self?.openOptions(.appearance) })
            }
        ], [.action(self.l("Показывать в чатах", "Show in Chats"), eaAudienceTitle(button.visibility, context: self.context, forChats: true) ?? self.l("Своё условие", "Custom Condition"), { [weak self] in
            self?.chooseVisibility()
        })], [.action(self.l("Редактировать жест", "Edit Gesture"), self.gestureTitle(self.activeGesture) + (self.session?.document.enabled == false ? self.l(" · Выключен", " · Off") : ""), { [weak self] in self?.chooseGesture() })]]
        if self.session?.document.blocks.isEmpty == true {
            result.append([.action(self.l("Переключать настройку", "Toggle a Setting"), "", { [weak self] in self?.buildToggle() })])
        }
        self.workflowOffset = result.reduce(0) { $0 + $1.count }
        if let workflow { result.append(contentsOf: workflow.sections(presenter: self, includeTrigger: false)) }
        if let session, !session.document.blocks.isEmpty {
            result.append([.action(self.l("Проверить без отправки", "Test Without Sending"), "", { [weak self] in
                guard let self, let button = self.button else { return }
                let appearance = self.appearance(of: button)
                let inputs = appearance.pressValues(gesture: self.activeGesture)
                eaRun(self, session: session, dryRun: true, buttonInputs: inputs)
            })])
        }
        if let error = self.session?.error { result.append([.info(error)]) }
        return result
    }
    private func chooseVisibility() {
        guard let button, let session else { return }
        let title = self.l("Показывать в чатах", "Show in Chats")
        eaChooseAudience(self, title: title, condition: button.visibility, forChats: true, custom: { [weak self] in
            guard let self else { return }
            self.push(EliteAutomationConditionController(context: self.context, session: session, condition: button.visibility ?? .all([]), forChats: true) { [weak self] value in
                self?.update { $0.visibility = value == .all([]) ? nil : value }
            })
        }) { [weak self] value in
            self?.update { $0.visibility = value }
        }
    }
    private func openOptions(_ page: EliteButtonOptionsController.Page) {
        self.push(EliteButtonOptionsController(context: self.context, store: self.store, buttonId: self.buttonId, page: page, newButton: self.newButton))
    }
    private func options() {
        guard let button else { return }
        var actions: [(String, Bool, () -> Void)] = [
            (self.l("Настройки кнопки", "Button Settings"), false, { [weak self] in self?.openOptions(.settings) })
        ]
        if let session {
            if session.document.condition == nil {
                actions.append((self.l("Добавить условие для жеста", "Add Gesture Condition"), false, { [weak self] in
                    guard let self else { return }; self.workflow?.editCondition(from: self, forChats: true)
                }))
            }
            if !session.document.blocks.isEmpty {
                let title = session.document.enabled ? self.l("Выключить этот жест", "Turn Off This Gesture") : self.l("Включить этот жест", "Turn On This Gesture")
                actions.append((title, false, { [weak self] in session.change { $0.enabled.toggle() }; self?.reloadEntries() }))
            }
            if session.canUndo { actions.append((self.l("Отменить изменение", "Undo Edit"), false, { [weak self] in session.undo(); self?.reloadEntries() })) }
            if session.canRedo { actions.append((self.l("Повторить изменение", "Redo Edit"), false, { [weak self] in session.redo(); self?.reloadEntries() })) }
        }
        if button.appearance["editorDraft"]?.bool != true {
            actions.append((self.l("Экспортировать сохранённую кнопку", "Export Saved Button"), false, { [weak self] in
                guard let self else { return }
                eaShareAutomationPackage(self, store: self.store, buttonIds: [self.buttonId])
            }))
        }
        actions.append((self.l("Удалить кнопку", "Delete Button"), true, { [weak self] in self?.confirmRemoval() }))
        eliteActions(self, context: self.context, title: button.title, actions: actions)
    }
    private func finishInlineEditing() {
        self.view.endEditing(true)
        for session in self.sessions.values { session.finishInlineEditing() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.finishInlineEditing()
    }
    private func confirmRemoval() {
        guard let button else { return }
        let isDraft = button.appearance["editorDraft"]?.bool == true
        var question = self.l("Удалить кнопку «", "Delete “") + button.title + self.l("»?", "”?")
        if !isDraft {
            question += self.l(" Сохранённые сценарии останутся в разделе «Автоматизации».", " Saved workflows will stay in Automations.")
        }
        eliteActions(self, context: self.context, title: question, actions: [(self.l("Удалить кнопку", "Delete Button"), true, { [weak self] in
            guard let self else { return }
            do {
                self.finishInlineEditing()
                try self.store.update { state in
                    state.buttons.removeAll { $0.id == self.buttonId }
                    let linked = EAAutomationLibrary.buttonAutomationIds(in: state)
                    let ids = [button.automationId, self.draftId("tap"), self.draftId("long"), self.draftId("double")]
                    for id in ids where !linked.contains(id) && !state.automations.contains(where: { $0.id == id }) {
                        state.drafts.removeValue(forKey: id)
                    }
                }
                (self.navigationController as? NavigationController)?.filterController(self, animated: true)
            } catch {
                eliteAlert(self, context: self.context, title: self.l("Не удалось удалить", "Could not delete"), text: error.localizedDescription)
            }
        })])
    }
    private func buildToggle() {
        guard let session = self.session else { return }
        let settings = eaToggleSettings(context: self.context)
        self.choices(self.l("Что переключать?", "Which setting?"), labels: settings.map { $0.1 }) { [weak self] index in
            guard let self else { return }
            let key = settings[index].0
            session.change { $0.blocks.append(EABlock.settingToggle(key: key)) }
            if let button = self.button, button.appearance["editorDraft"]?.bool == true, self.nameInput == nil, button.title == self.l("Новая кнопка", "New Button") {
                self.update { $0.title = settings[index].1 }
            }
            self.reloadEntries()
        }
    }
    override func reorderEntries(from: Int, to: Int) -> Bool {
        self.workflow?.reorder(from: from, to: to, offset: self.workflowOffset) ?? false
    }
    private func chooseGesture() {
        guard let button else { return }
        let state = self.store.snapshot()
        let gestures = ["tap", "long", "double"]
        let labels = gestures.map { gesture -> String in
            let title = self.gestureTitle(gesture)
            guard let document = self.gestureDocument(gesture, button: button, state: state), !document.blocks.isEmpty else {
                return title + self.l(" · Добавить действия", " · Add Actions")
            }
            return document.enabled ? title : title + self.l(" · Выключен", " · Off")
        }
        self.choices(self.l("Для какого жеста настроить действия?", "Which gesture do you want to edit?"), labels: labels) { [weak self] index in self?.openGesture(gestures[index]) }
    }
    private func gestureDocument(_ gesture: String, button: EAButton, state: EAState) -> EAAutomation? {
        let id = self.linkedId(gesture, button: button) ?? self.draftId(gesture)
        return self.sessions[gesture]?.document ?? state.drafts[id] ?? state.automations.first { $0.id == id }
    }
    private func linkedId(_ gesture: String, button: EAButton) -> String? {
        switch gesture {
        case "long": return button.longPressAutomationId
        case "double": return button.doublePressAutomationId
        default: return button.automationId.isEmpty ? nil : button.automationId
        }
    }
    private func draftId(_ gesture: String) -> String {
        "button-gesture." + self.buttonId + "." + gesture
    }
    private func openGesture(_ gesture: String) {
        guard let button else { return }
        self.activeGesture = gesture
        if self.sessions[gesture] == nil {
            let state = self.store.snapshot()
            let id = self.linkedId(gesture, button: button) ?? self.draftId(gesture)
            let saved = state.automations.first { $0.id == id }
            let document = saved ?? EAAutomation(id: id, name: button.title + " — " + self.gestureTitle(gesture), trigger: "button.pressed", enabled: true)
            let session = self.sessions.values.first { $0.document.id == id } ?? EliteAutomationEditorSession(context: self.context, store: self.store, document: document)
            if let newButton { session.prepareDraft = { state in newButton.insertIfNeeded(in: &state) } }
            self.sessions[gesture] = session
            self.editors[gesture] = EliteAutomationWorkflowEditor(context: self.context, session: session)
        }
        self.reloadEntries()
    }
    private func save() {
        self.finishInlineEditing()
        guard let button else { return }
        let name = (self.nameInput ?? button.title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            eliteAlert(self, context: self.context, title: self.l("Введите название кнопки", "Enter a button name"), text: "")
            return
        }
        let state = self.store.snapshot()
        var pending: [(gesture: String, session: EliteAutomationEditorSession, document: EAAutomation)] = []
        var seen = Set<String>()
        for gesture in ["tap", "long", "double"] {
            let linked = self.linkedId(gesture, button: button)
            let id = linked ?? self.draftId(gesture)
            let session = self.sessions[gesture] ?? state.drafts[id].map { EliteAutomationEditorSession(context: self.context, store: self.store, document: $0) }
            guard let session, seen.insert(id).inserted else { continue }
            var document = session.document
            if linked == nil && document.blocks.isEmpty { continue }
            if button.appearance["editorDraft"]?.bool == true || linked == nil {
                document.name = gesture == "tap" ? name : name + " — " + self.gestureTitle(gesture)
            }
            if linked != nil, state.drafts[id] == nil, state.automations.contains(document), button.appearance["editorDraft"]?.bool != true { continue }
            pending.append((gesture, session, document))
        }

        let documents = pending.map { $0.document }
        let permissions = pending.map { $0.session.requiredPermissions(editing: documents).subtracting($0.document.permissions) }
        let missing = permissions.reduce(into: Set<String>()) { $0.formUnion($1) }
        let save = { [weak self] in
            guard let self else { return }
            do {
                try self.store.update { current in
                    self.newButton?.insertIfNeeded(in: &current)
                    guard let index = current.buttons.firstIndex(where: { $0.id == self.buttonId }) else {
                        throw EAError.invalid(self.l("Кнопка удалена", "Button removed"))
                    }
                    for (offset, entry) in pending.enumerated() {
                        var document = entry.document
                        guard self.linkedId(entry.gesture, button: current.buttons[index]) == self.linkedId(entry.gesture, button: button),
                              current.drafts[document.id] == state.drafts[document.id],
                              current.automations.first(where: { $0.id == document.id }) == state.automations.first(where: { $0.id == document.id }) else {
                            throw EAError.invalid(self.l("Сценарий изменился. Откройте кнопку снова.", "The workflow changed. Reopen the button."))
                        }
                        document.permissions.formUnion(permissions[offset])
                        try entry.session.save(document: document, in: &current)
                        switch entry.gesture {
                        case "long": current.buttons[index].longPressAutomationId = document.id
                        case "double": current.buttons[index].doublePressAutomationId = document.id
                        default: current.buttons[index].automationId = document.id
                        }
                    }
                    current.buttons[index].appearance.removeValue(forKey: "editorDraft")
                }
                (self.navigationController as? NavigationController)?.filterController(self, animated: true)
            } catch {
                eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить кнопку", "Could Not Save Button"), text: error.localizedDescription)
            }
        }
        if missing.isEmpty { save() }
        else {
            let permissionsText = missing.sorted().map { eaPermissionTitle($0, context: self.context) }.joined(separator: "\n")
            eliteActions(self, context: self.context, title: self.l("Разрешить эти действия?\n", "Allow These Actions?\n") + permissionsText, actions: [
                (self.l("Разрешить и сохранить", "Allow and Save"), false, save)
            ])
        }
    }
}

private final class EliteButtonOptionsController: EliteButtonPage {
    enum Page { case appearance, settings, order }
    private let page: Page
    private var photoPicker: EliteLocalAvatarPhotoPicker?

    init(context: AccountContext, store: EAStore, buttonId: String, page: Page, newButton: EliteNewButton? = nil) {
        self.page = page
        let title: String
        switch page {
        case .appearance: title = eliteText(context, "Внешний вид", "Appearance")
        case .settings: title = eliteText(context, "Настройки кнопки", "Button Settings")
        case .order: title = eliteText(context, "Место на панели", "Toolbar Position")
        }
        super.init(context: context, store: store, buttonId: buttonId, title: title, newButton: newButton)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [[EliteRow]] {
        guard let button else { return [[.info(self.l("Кнопка удалена", "Button removed"))]] }
        switch self.page {
        case .appearance:
            let resolved = self.appearance(of: button)
            let animations = [("", self.l("Нет", "None")), ("pulse", self.l("Пульсация", "Pulse")), ("bounce", self.l("Подпрыгивание", "Bounce")), ("shake", self.l("Покачивание", "Shake"))]
            let animation = animations.first { $0.0 == button.appearance["animation"]?.string } ?? animations[0]
            let automaticIcon = button.appearance["bindAnonymous"]?.bool == true
            var iconRows: [EliteRow] = [
                .toggle(self.l("Значок показывает режим прочтений", "Show Read Receipt Mode on Icon"), automaticIcon, { [weak self] value in self?.update { $0.appearance["bindAnonymous"] = .bool(value) } })
            ]
            if !automaticIcon {
                iconRows.append(.action(self.l("Значок", "Icon"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationIconController(context: self.context) { [weak self] value in self?.update(clearing: ["icon"]) { $0.icon = value } }) }))
                iconRows.append(.action(self.l("Своё изображение", "Choose Image"), "", { [weak self] in self?.chooseImage() }))
                if !resolved.icon.hasPrefix("elite-png:") {
                    iconRows.append(.colorSwatch(self.l("Цвет значка", "Icon Color"), eaColor(resolved.color), { [weak self] in self?.color(resolved.color, key: "color") { $0.color = $1 } }))
                }
            }
            if resolved.gradient.isEmpty {
                let title = self.l("Цвет фона", "Background Color")
                let pick: () -> Void = { [weak self] in self?.color(resolved.background, key: "background") { $0.background = $1 } }
                let hex = resolved.background.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                if hex.count == 8 && hex.hasSuffix("00") {
                    iconRows.append(.action(title, self.l("Прозрачный", "Transparent"), pick))
                } else {
                    iconRows.append(.colorSwatch(title, eaColor(resolved.background), pick))
                }
            }
            var sections: [[EliteRow]] = [[.custom { data in EliteButtonPreviewItem(button: resolved, background: data.theme.list.itemBlocksBackgroundColor) }], iconRows + [
             .action(self.l("Градиент", "Gradient"), resolved.gradient.isEmpty ? self.l("Нет", "None") : self.l("Включён", "Enabled"), { [weak self] in self?.gradient() }),
             .action(self.l("Непрозрачность", "Opacity"), eaValueTitle(.number(resolved.opacity * 100)) + "%", { [weak self] in guard let self else { return }; self.choices(self.l("Непрозрачность", "Opacity"), labels: ["25%", "50%", "75%", "100%"]) { [weak self] index in self?.update(clearing: ["opacity"]) { $0.opacity = [0.25, 0.5, 0.75, 1][index] } } }),
             .action(self.l("Анимация при появлении", "Appearance Animation"), animation.1, { [weak self] in
                 guard let self else { return }
                 self.choices(self.l("Анимация при появлении", "Appearance Animation"), labels: animations.map { $0.1 }) { [weak self] index in
                     self?.update {
                         let style = animations[index].0
                         $0.appearance["animation"] = style.isEmpty ? nil : .text(style)
                         $0.appearance.removeValue(forKey: "animationToken")
                     }
                 }
             }),
             .namedInput(self.l("Метка", "Badge"), self.l("Текст или число", "Text or number"), resolved.badge, { [weak self] value in self?.update(clearing: ["badge"]) { $0.badge = value } })]]
            if !resolved.gradient.isEmpty {
                sections[1].append(.action(self.l("Убрать градиент", "Remove Gradient"), "", { [weak self] in self?.update(clearing: ["gradient"]) { $0.gradient = [] } }))
            }
            if resolved.background != "#00000000" {
                sections[1].append(.action(self.l("Сделать фон прозрачным", "Make Background Transparent"), "", { [weak self] in self?.update(clearing: ["background", "gradient"]) { $0.background = "#00000000"; $0.gradient = [] } }))
            }
            return sections
        case .order:
            let ordered = self.orderedButtons()
            let index = ordered.firstIndex { $0.id == button.id }
            let previous = index.flatMap { $0 > 0 ? ordered[$0 - 1].id : nil }
            return [[.check(self.l("В начале панели", "First in Toolbar"), previous == nil, { [weak self] in self?.move(after: nil) })] + ordered.filter { $0.id != button.id }.map { other in
                .check(self.l("После «", "After “") + other.title + self.l("»", "”"), previous == other.id, { [weak self] in self?.move(after: other.id) })
            }]
        case .settings:
            let resolved = self.appearance(of: button)
            var sections: [[EliteRow]] = [[.header(self.l("Поведение", "Behavior")),
             .toggle(self.l("Тактильный отклик", "Haptic Feedback"), button.appearance["haptic"]?.bool ?? false, { [weak self] value in self?.update { $0.appearance["haptic"] = .bool(value) } }),
             .action(self.l("Состояние", "State"), self.buttonStateTitle(resolved.state), { [weak self] in guard let self else { return }; self.choices(self.l("Состояние", "State"), labels: EAButtonState.allCases.map(self.buttonStateTitle)) { [weak self] index in self?.update(clearing: ["state"]) { $0.state = EAButtonState.allCases[index] } } }),
             .toggle(self.l("Разрешить нажатия", "Allow Taps"), resolved.enabled, { [weak self] value in self?.update(clearing: ["enabled"]) { $0.enabled = value } }),
             .toggle(self.l("Показывать на панели", "Show in Toolbar"), resolved.visible, { [weak self] value in self?.update(clearing: ["visible"]) { $0.visible = value } })]]
            let ordered = self.orderedButtons()
            if ordered.count > 1, let index = ordered.firstIndex(where: { $0.id == button.id }) {
                sections[0].append(.action(self.l("Место на панели", "Toolbar Position"), String(index + 1) + self.l(" из ", " of ") + String(ordered.count), { [weak self] in
                    guard let self else { return }
                    self.push(EliteButtonOptionsController(context: self.context, store: self.store, buttonId: self.buttonId, page: .order, newButton: self.newButton))
                }))
            }
            return sections
        }
    }
    private func orderedButtons() -> [EAButton] {
        var state = self.store.snapshot()
        self.newButton?.insertIfNeeded(in: &state)
        return state.buttons.filter { $0.id == self.buttonId || $0.appearance["editorDraft"]?.bool != true }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }
    private func move(after predecessor: String?) {
        do {
            try self.store.update { state in
                self.newButton?.insertIfNeeded(in: &state)
                var ids = state.buttons.sorted { ($0.order, $0.id) < ($1.order, $1.id) }.map(\.id)
                guard let old = ids.firstIndex(of: self.buttonId) else { throw EAError.invalid(self.l("Кнопка удалена", "Button removed")) }
                ids.remove(at: old)
                if let predecessor {
                    guard let index = ids.firstIndex(of: predecessor) else { throw EAError.invalid(self.l("Список кнопок изменился", "The button list changed")) }
                    ids.insert(self.buttonId, at: index + 1)
                } else { ids.insert(self.buttonId, at: 0) }
                let positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
                for index in state.buttons.indices {
                    if let position = positions[state.buttons[index].id] { state.buttons[index].order = position }
                }
            }
            (self.navigationController as? NavigationController)?.filterController(self, animated: true)
        } catch {
            eliteAlert(self, context: self.context, title: self.l("Не удалось изменить порядок", "Could not reorder buttons"), text: error.localizedDescription)
        }
    }
    private func chooseImage() {
        let picker = EliteLocalAvatarPhotoPicker(presenter: self) { [weak self] image in
            guard let self else { return }
            self.photoPicker = nil
            guard let image, image.size.width > 0, image.size.height > 0 else { return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: 63, height: 63)
            let factor = min(size.width / image.size.width, size.height / image.size.height)
            let width = image.size.width * factor
            let height = image.size.height * factor
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
                image.draw(in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height))
            }
            self.update(clearing: ["icon"]) { $0.icon = "elite-png:" + data.base64EncodedString() }
        }
        self.photoPicker = picker
        self.present(picker.controller, animated: true)
    }
    private func color(_ value: String, key: String, change: @escaping (inout EAButton, String) -> Void) {
        self.push(EliteAutomationColorController(context: self.context, color: eaColor(value)) { [weak self] color in self?.update(clearing: [key]) { change(&$0, eaColorText(color)) } })
    }
    private func gradient() {
        guard let button else { return }
        let picker = AvatarBackgroundPickerController(context: self.context, title: self.l("Градиент", "Gradient"), colors: self.appearance(of: button).gradient.map(eaColor), presets: [[0x1ae0b7, 0x8958e8], [0xffbe76, 0xff7979], [0x101c3c, 0x4834d4]]) { [weak self] colors in
            self?.update(clearing: ["gradient"]) { $0.gradient = colors.map(eaColorText) }
        }
        self.present(UINavigationController(rootViewController: picker), animated: true)
    }

}

func eaToggleSettings(context: AccountContext) -> [(String, String)] {
    return [
        ("anonymous", eliteText(context, "Не отправлять прочтения", "Don’t send read receipts")),
        ("filterEnabled", eliteText(context, "Скрывать сообщения по словам", "Hide messages by keyword")),
        ("cleanLinks", eliteText(context, "Очищать ссылки", "Clean links")),
        ("confirmCalls", eliteText(context, "Подтверждать звонки", "Confirm calls")),
        ("stopAfterVoice", eliteText(context, "Не включать следующее голосовое", "Stop after voice message"))
    ]
}
