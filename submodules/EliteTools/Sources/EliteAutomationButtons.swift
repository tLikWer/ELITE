import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import EliteAutomation

public func elitePrivateChatButtonsController(context: AccountContext) -> ViewController {
    EliteAutomationButtonsController(context: context)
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
        super.init(context: context, title: "PRIVATE CHAT BUTTONS")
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
            let buttons = state.buttons.sorted { ($0.order, $0.title) < ($1.order, $1.title) }
            result.append([.header(self.l("Ваши кнопки", "Your Buttons"))] + buttons.map { button in
                let appearance = button.resolvingAppearance(variables: ["anonymous": .bool(settings.isEnabled)])
                let workflowIds = [button.automationId, button.longPressAutomationId, button.doublePressAutomationId].compactMap { $0 }
                let workflowEnabled = state.automations.contains { workflowIds.contains($0.id) && $0.enabled }
                let status = !button.visible ? self.l("Скрыта", "Hidden") : !button.enabled || button.state == .disabled ? self.l("Выключена", "Disabled") : !workflowEnabled ? self.l("Действия выключены", "Actions Disabled") : self.l("Включена", "Enabled")
                return .custom { [weak self] data in
                    ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: appearance.icon, color: eaColor(appearance.color)), title: button.title, label: status, sectionId: 0, style: .blocks, action: { [weak self] in
                        guard let self else { return }; self.push(EliteAutomationButtonController(context: self.context, store: store, buttonId: button.id))
                    })
                }
            })
            if buttons.isEmpty { result.append([.info(self.l("Создайте кнопку и добавьте действия, которые она будет выполнять в чате.", "Create a button and add the actions it will perform in a chat."))]) }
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
        let document = EAAutomation(name: self.l("Новая кнопка", "New Button"), trigger: "button.pressed")
        let button = EAButton(title: document.name, order: store.snapshot().buttons.count, automationId: document.id)
        do { try store.update { $0.automations.append(document); $0.buttons.append(button) }; self.push(EliteAutomationButtonController(context: self.context, store: store, buttonId: button.id, activateNewWorkflow: true)) }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось создать кнопку", "Could not create button"), text: error.localizedDescription) }
    }
}

final class EliteAutomationButtonController: EliteListController {
    private let store: EAStore
    private let buttonId: String
    private var activeGesture = "tap"
    private var sessions: [String: EliteAutomationEditorSession] = [:]
    private var editors: [String: EliteAutomationWorkflowEditor] = [:]
    private var photoPicker: EliteLocalAvatarPhotoPicker?
    private var showAppearance = false
    private var showSettings = false
    private var workflowOffset = 0
    private var button: EAButton? { self.store.snapshot().buttons.first { $0.id == self.buttonId } }
    private var session: EliteAutomationEditorSession? { self.sessions[self.activeGesture] }
    private var workflow: EliteAutomationWorkflowEditor? { self.editors[self.activeGesture] }
    init(context: AccountContext, store: EAStore, buttonId: String, activateNewWorkflow: Bool = false) {
        self.store = store; self.buttonId = buttonId
        super.init(context: context, title: eliteText(context, "Кнопка", "Button"))
        self.openGesture("tap", createIfMissing: false)
        // Only the draft is enabled here. Publishing still uses validation and permission review.
        if activateNewWorkflow { self.session?.change { $0.enabled = true }; self.reloadEntries() }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func listTitle() -> String { self.button?.title ?? self.l("Кнопка", "Button") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Сохранить", "Save")), style: .bold, enabled: self.session != nil, action: { [weak self] in self?.save() })
    }
    private func update(_ change: (inout EAButton) -> Void) {
        do { try self.store.update { state in if let index = state.buttons.firstIndex(where: { $0.id == self.buttonId }) { change(&state.buttons[index]) } }; self.reloadEntries() }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить кнопку", "Could not save button"), text: error.localizedDescription) }
    }
    override func sections() -> [[EliteRow]] {
        guard let button = self.button else { return [[.info(self.l("Кнопка удалена", "Button removed"))]] }
        let appearance = button.resolvingAppearance(variables: ["anonymous": .bool(self.context.account.network.eliteSettings.isEnabled)])
        let settings: [[EliteRow]] = [
            [.input(self.l("Название", "Title"), button.title, { [weak self] value in self?.update { $0.title = value } }),
             .action(self.l("Значок", "Icon"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationIconController(context: self.context) { [weak self] value in self?.update { $0.icon = value } }) }),
             .action(self.l("Своё изображение", "Choose Image"), "", { [weak self] in self?.chooseImage() }),
             .action(self.l("Цвет значка", "Icon Color"), "", { [weak self] in self?.color(button.color) { $0.color = $1 } }),
             .action(self.l("Цвет фона", "Background Color"), "", { [weak self] in self?.color(button.background) { $0.background = $1 } }),
             .action(self.l("Градиент", "Gradient"), button.gradient.isEmpty ? self.l("Нет", "None") : self.l("Включён", "Enabled"), { [weak self] in self?.gradient() }),
             .action(self.l("Непрозрачность", "Opacity"), eaValueTitle(.number(button.opacity * 100)) + "%", { [weak self] in guard let self else { return }; self.choices(self.l("Непрозрачность", "Opacity"), labels: ["25%", "50%", "75%", "100%"]) { [weak self] index in self?.update { $0.opacity = [0.25, 0.5, 0.75, 1][index] } } }),
             .input(self.l("Счётчик или метка", "Badge"), button.badge, { [weak self] value in self?.update { $0.badge = value } })],
            [.header(self.l("Поведение", "Behavior")),
             .toggle(self.l("Тактильный отклик", "Haptic Feedback"), button.appearance["haptic"]?.bool ?? false, { [weak self] value in self?.update { $0.appearance["haptic"] = .bool(value) } }),
             .toggle(self.l("Синхронизировать с «Не отправлять прочтения»", "Sync with DONT SEND READ RECEIPTS"), button.appearance["bindAnonymous"]?.bool ?? false, { [weak self] value in self?.update { $0.appearance["bindAnonymous"] = .bool(value) } }),
             .action(self.l("Состояние", "State"), button.state.rawValue.capitalized, { [weak self] in guard let self else { return }; self.choices(self.l("Состояние", "State"), labels: EAButtonState.allCases.map { $0.rawValue.capitalized }) { [weak self] index in self?.update { $0.state = EAButtonState.allCases[index] } } }),
             .toggle(self.l("Доступна", "Enabled"), button.enabled, { [weak self] value in self?.update { $0.enabled = value } }),
             .toggle(self.l("Видима", "Visible"), button.visible, { [weak self] value in self?.update { $0.visible = value } })],
            [.header(self.l("Расположение", "Placement")),
             .info(self.l("Панель быстрых действий чата. Дополнительные кнопки доступны через меню панели.", "Chat quick actions panel. Additional buttons are available from the panel menu.")),
             .action(self.l("Порядок", "Order"), eaValueTitle(.number(Double(button.order) + 1)), { [weak self] in
                 guard let self else { return }
                 eliteAutomationEditText(self, context: self.context, title: self.l("Порядок", "Order"), value: eaValueTitle(.number(Double(button.order) + 1))) { [weak self] text in guard let order = Int(text), order > 0 else { return }; self?.update { $0.order = order - 1 } }
             }),
             .action(self.l("Показывать в чатах", "Show in Chats"), button.visibility == nil ? self.l("Во всех", "All") : self.l("По условию", "By Condition"), { [weak self] in self?.visibility() })],
            [.action(self.l("Удалить кнопку", "Delete Button"), "", { [weak self] in
                guard let self else { return }
                eliteActions(self, context: self.context, title: self.l("Действия и черновики сохранятся в Automations. Другие кнопки не изменятся.", "Actions and drafts will remain in Automations. Other buttons will not change."), actions: [(self.l("Удалить только кнопку", "Delete Button Only"), true, { [weak self] in
                    guard let self else { return }
                    do { try self.store.update { $0.buttons.removeAll { $0.id == self.buttonId } }; (self.navigationController as? NavigationController)?.filterController(self, animated: true) }
                    catch { eliteAlert(self, context: self.context, title: self.l("Не удалось удалить", "Could not delete"), text: error.localizedDescription) }
                })])
            })]
        ]
        var result: [[EliteRow]] = [[settings[0][0], .custom { [weak self] data in
            ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: appearance.icon, color: eaColor(appearance.color)), title: self?.l("Внешний вид", "Appearance") ?? "", label: "", sectionId: 0, style: .blocks, action: { [weak self] in guard let self else { return }; self.showAppearance.toggle(); self.reloadEntries() })
        }]]
        if self.showAppearance { result.append(Array(settings[0].dropFirst())) }
        var trigger: [EliteRow] = [.action(self.l("Когда нажата кнопка", "When Button Is Pressed"), self.gestureTitle(self.activeGesture), { [weak self] in self?.chooseGesture() })]
        if let session = self.session {
            trigger.append(.toggle(self.l("Выполнять действия", "Run These Actions"), session.document.enabled, { [weak self] enabled in self?.session?.change { $0.enabled = enabled } }))
        }
        result.append(trigger)
        self.workflowOffset = result.reduce(0) { $0 + $1.count }
        if let workflow = self.workflow {
            result.append(contentsOf: workflow.sections(presenter: self, includeTrigger: false))
        } else {
            result.append([.action(self.l("Добавить действие", "Add Action"), "", { [weak self] in
                guard let self else { return }; self.openGesture(self.activeGesture, createIfMissing: true); self.workflow?.addAction(from: self)
            })])
        }
        result.append([
            .action(self.l("Тест без отправки", "Test without Sending"), "", { [weak self] in guard let self, let session = self.session else { return }; eaRun(self, session: session, dryRun: true) }),
            .action(self.l("Настройки кнопки", "Button Settings"), "", { [weak self] in guard let self else { return }; self.showSettings.toggle(); self.reloadEntries() })
        ])
        if self.showSettings {
            result.append([.action(self.l("Отменить изменение действий", "Undo Action Change"), "", { [weak self] in self?.session?.undo(); self?.reloadEntries() }),
                           .action(self.l("Повторить изменение действий", "Redo Action Change"), "", { [weak self] in self?.session?.redo(); self?.reloadEntries() })])
            result.append(contentsOf: settings.dropFirst())
        }
        if let error = self.session?.error { result.append([.info(error)]) }
        return result
    }
    override func reorderEntries(from: Int, to: Int) -> Bool {
        self.workflow?.reorder(from: from, to: to, offset: self.workflowOffset) ?? false
    }
    private func chooseImage() {
        let picker = EliteLocalAvatarPhotoPicker { [weak self] image in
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
            self.update { $0.icon = "elite-png:" + data.base64EncodedString() }
        }
        self.photoPicker = picker
        self.present(picker.controller, animated: true)
    }
    private func gestureTitle(_ gesture: String) -> String {
        switch gesture { case "long": return self.l("Долгое нажатие", "Long Press"); case "double": return self.l("Двойное нажатие", "Double Tap"); default: return self.l("Обычное нажатие", "Tap") }
    }
    private func chooseGesture() {
        self.choices(self.l("Нажатие", "Press"), labels: ["tap", "long", "double"].map(self.gestureTitle)) { [weak self] index in self?.openGesture(["tap", "long", "double"][index], createIfMissing: true) }
    }
    private func openGesture(_ gesture: String, createIfMissing: Bool) {
        guard let button = self.button else { return }
        if self.sessions[gesture] != nil { self.activeGesture = gesture; self.reloadEntries(); return }
        let id = gesture == "long" ? button.longPressAutomationId : gesture == "double" ? button.doublePressAutomationId : button.automationId
        var document = id.flatMap { id in self.store.snapshot().automations.first { $0.id == id } }
        var createdWorkflow = false
        if document == nil, createIfMissing {
            let created = EAAutomation(name: button.title + (gesture == "tap" ? "" : " — " + self.gestureTitle(gesture)), trigger: "button.pressed")
            do {
                try self.store.update { state in
                    guard let index = state.buttons.firstIndex(where: { $0.id == self.buttonId }) else { throw EAError.invalid("Button removed") }
                    state.automations.append(created)
                    if gesture == "long" { state.buttons[index].longPressAutomationId = created.id }
                    else if gesture == "double" { state.buttons[index].doublePressAutomationId = created.id }
                    else { state.buttons[index].automationId = created.id }
                }
                document = created
                createdWorkflow = true
            } catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить", "Could not save"), text: error.localizedDescription); return }
        }
        self.activeGesture = gesture
        if let document {
            let session = self.sessions.values.first { $0.document.id == document.id } ?? EliteAutomationEditorSession(context: self.context, store: self.store, document: document)
            if createdWorkflow { session.change { $0.enabled = true } }
            self.sessions[gesture] = session
            self.editors[gesture] = EliteAutomationWorkflowEditor(context: self.context, session: session)
        }
        self.reloadEntries()
    }
    private func save() {
        var seen = Set<String>()
        let sessions = ["tap", "long", "double"].compactMap { self.sessions[$0] }.filter { seen.insert($0.document.id).inserted }
        func next(_ index: Int) {
            guard index < sessions.count else { self.reloadEntries(); return }
            eaSaveAutomation(self, session: sessions[index], completion: { next(index + 1) })
        }
        next(0)
    }
    private func color(_ value: String, change: @escaping (inout EAButton, String) -> Void) {
        self.push(EliteAutomationColorController(context: self.context, color: eaColor(value)) { [weak self] color in self?.update { change(&$0, eaColorText(color)) } })
    }
    private func gradient() {
        self.choices(self.l("Градиент", "Gradient"), labels: [self.l("Без градиента", "None"), "Aurora", self.l("Рассвет", "Sunrise"), self.l("Полночь", "Midnight"), self.l("Первый цвет", "First Color"), self.l("Второй цвет", "Second Color")]) { [weak self] index in
            guard let self else { return }
            if index < 4 { self.update { $0.gradient = [[], ["#1ae0b7", "#8958e8"], ["#ffbe76", "#ff7979"], ["#101c3c", "#4834d4"]][index] } }
            else {
                let position = index - 4
                self.push(EliteAutomationColorController(context: self.context, color: 0x2481cc) { [weak self] color in self?.update { button in while button.gradient.count < 2 { button.gradient.append("#2481cc") }; button.gradient[position] = eaColorText(color) } })
            }
        }
    }
    private func visibility() {
        guard let button = self.button else { return }
        self.choices(self.l("Видимость кнопки", "Button Visibility"), labels: [self.l("Во всех чатах", "All Chats"), self.l("Личные чаты", "Private Chats"), self.l("Группы", "Groups"), self.l("Боты", "Bots"), self.l("Выбранный чат", "Selected Chat"), self.l("Все кроме выбранного", "All Except Selected"), self.l("Своё условие", "Custom Condition")]) { [weak self] index in
            guard let self else { return }
            switch index {
            case 0: self.update { $0.visibility = nil }
            case 1, 2: self.update { $0.visibility = .compare(.event("chatType"), .equal, .literal(.text(index == 1 ? "private" : "group")), caseSensitive: false) }
            case 3: self.update { $0.visibility = .compare(.event("isBot"), .equal, .literal(.bool(true)), caseSensitive: false) }
            case 4, 5:
                eliteAutomationSelectPeer(self, context: self.context) { [weak self] peer in self?.update { $0.visibility = .compare(.event("chat"), index == 4 ? .equal : .notEqual, .literal(.reference(type: .chat, id: String(peer.id.toInt64()))), caseSensitive: false) } }
            default:
                let document = self.store.snapshot().automations.first { $0.id == button.automationId } ?? EAAutomation(name: button.title)
                self.push(EliteAutomationConditionController(context: self.context, session: .init(context: self.context, store: self.store, document: document), condition: button.visibility ?? .all([])) { [weak self] value in self?.update { $0.visibility = value } })
            }
        }
    }
}
