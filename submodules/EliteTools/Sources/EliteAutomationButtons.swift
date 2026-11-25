import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import EliteAutomation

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
    private let store: EAStore
    init(context: AccountContext, store: EAStore) { self.store = store; super.init(context: context, title: eliteText(context, "Мои кнопки", "My Buttons")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Создать", "Create")), style: .bold, enabled: true, action: { [weak self] in self?.create() })
    }
    override func sections() -> [[EliteRow]] {
        [[.info(self.l("Каждая кнопка запускает обычную автоматизацию. Условия, действия и переменные редактируются в том же редакторе.", "Every button runs an automation. Conditions, actions and variables use the same editor."))], self.store.snapshot().buttons.sorted { ($0.order, $0.title) < ($1.order, $1.title) }.map { button in
            .action(button.title, button.visible ? "" : self.l("Скрыта", "Hidden"), { [weak self] in guard let self else { return }; self.push(EliteAutomationButtonController(context: self.context, store: self.store, buttonId: button.id)) })
        }]
    }
    private func create() {
        let document = EAAutomation(name: self.l("Новая кнопка", "New Button"), trigger: "button.pressed")
        let button = EAButton(title: document.name, order: self.store.snapshot().buttons.count, automationId: document.id)
        do { try self.store.update { $0.automations.append(document); $0.buttons.append(button) }; self.push(EliteAutomationButtonController(context: self.context, store: self.store, buttonId: button.id)) }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось создать кнопку", "Could not create button"), text: error.localizedDescription) }
    }
}

final class EliteAutomationButtonController: EliteListController {
    private let store: EAStore
    private let buttonId: String
    private var button: EAButton? { self.store.snapshot().buttons.first { $0.id == self.buttonId } }
    init(context: AccountContext, store: EAStore, buttonId: String) { self.store = store; self.buttonId = buttonId; super.init(context: context, title: eliteText(context, "Кнопка", "Button")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func update(_ change: (inout EAButton) -> Void) {
        do { try self.store.update { state in if let index = state.buttons.firstIndex(where: { $0.id == self.buttonId }) { change(&state.buttons[index]) } }; self.reloadEntries() }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить кнопку", "Could not save button"), text: error.localizedDescription) }
    }
    override func sections() -> [[EliteRow]] {
        guard let button = self.button else { return [[.info(self.l("Кнопка удалена", "Button removed"))]] }
        return [
            [.input(self.l("Название", "Title"), button.title, { [weak self] value in self?.update { $0.title = value } }),
             .action(self.l("Значок", "Icon"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationIconController(context: self.context) { [weak self] value in self?.update { $0.icon = value } }) }),
             .action(self.l("Цвет значка", "Icon Color"), "", { [weak self] in self?.color(button.color) { $0.color = $1 } }),
             .action(self.l("Цвет фона", "Background Color"), "", { [weak self] in self?.color(button.background) { $0.background = $1 } }),
             .action(self.l("Градиент", "Gradient"), button.gradient.isEmpty ? self.l("Нет", "None") : self.l("Включён", "Enabled"), { [weak self] in self?.gradient() }),
             .action(self.l("Непрозрачность", "Opacity"), eaValueTitle(.number(button.opacity * 100)) + "%", { [weak self] in guard let self else { return }; self.choices(self.l("Непрозрачность", "Opacity"), labels: ["25%", "50%", "75%", "100%"]) { [weak self] index in self?.update { $0.opacity = [0.25, 0.5, 0.75, 1][index] } } }),
             .input(self.l("Счётчик или метка", "Badge"), button.badge, { [weak self] value in self?.update { $0.badge = value } })],
            [.header(self.l("Поведение", "Behavior")),
             .action(self.l("Нажатие", "Tap"), self.automationTitle(button.automationId), { [weak self] in self?.editAction(gesture: "tap") }),
             .action(self.l("Долгое нажатие", "Long Press"), button.longPressAutomationId.map(self.automationTitle) ?? self.l("Не настроено", "Not Set"), { [weak self] in self?.editAction(gesture: "long") }),
             .action(self.l("Двойное нажатие", "Double Tap"), button.doublePressAutomationId.map(self.automationTitle) ?? self.l("Не настроено", "Not Set"), { [weak self] in self?.editAction(gesture: "double") }),
             .toggle(self.l("Тактильный отклик", "Haptic Feedback"), button.appearance["haptic"]?.bool ?? false, { [weak self] value in self?.update { $0.appearance["haptic"] = .bool(value) } }),
             .toggle(self.l("Синхронизировать с Anonymous Mode", "Sync with Anonymous Mode"), button.appearance["bindAnonymous"]?.bool ?? false, { [weak self] value in self?.update { $0.appearance["bindAnonymous"] = .bool(value) } }),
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
                eliteActions(self, context: self.context, title: self.l("Удалить кнопку? Автоматизация сохранится.", "Delete the button? Its automation will be kept."), actions: [(self.l("Удалить", "Delete"), true, { [weak self] in
                    guard let self else { return }
                    do { try self.store.update { $0.buttons.removeAll { $0.id == self.buttonId } }; (self.navigationController as? NavigationController)?.filterController(self, animated: true) }
                    catch { eliteAlert(self, context: self.context, title: self.l("Не удалось удалить", "Could not delete"), text: error.localizedDescription) }
                })])
            })]
        ]
    }
    private func automationTitle(_ id: String) -> String { self.store.snapshot().automations.first { $0.id == id }?.name ?? self.l("Не настроено", "Not Set") }
    private func editAction(gesture: String) {
        guard let button = self.button else { return }
        let id = gesture == "long" ? button.longPressAutomationId : gesture == "double" ? button.doublePressAutomationId : button.automationId
        if let id, let document = self.store.snapshot().automations.first(where: { $0.id == id }) {
            self.push(EliteAutomationDocumentController(context: self.context, session: .init(context: self.context, store: self.store, document: document)))
            return
        }
        let suffix = gesture == "long" ? self.l(" — долгое нажатие", " — Long Press") : gesture == "double" ? self.l(" — двойное нажатие", " — Double Tap") : ""
        let document = EAAutomation(name: button.title + suffix, trigger: "button.pressed")
        do {
            try self.store.update { $0.automations.append(document) }
            self.update { if gesture == "long" { $0.longPressAutomationId = document.id } else if gesture == "double" { $0.doublePressAutomationId = document.id } else { $0.automationId = document.id } }
            self.push(EliteAutomationDocumentController(context: self.context, session: .init(context: self.context, store: self.store, document: document)))
        } catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить", "Could not save"), text: error.localizedDescription) }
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
