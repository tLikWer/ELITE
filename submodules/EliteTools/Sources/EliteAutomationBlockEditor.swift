import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import EliteAutomation

final class EliteAutomationCatalogController: EliteListController {
    private let store: EAStore
    private let kind: EAComponentKind
    private let inputType: EAValueType?
    private let selected: (EAComponentDescriptor) -> Void
    private var query = ""
    private var category: String?
    init(context: AccountContext, store: EAStore, kind: EAComponentKind, inputType: EAValueType? = nil, selected: @escaping (EAComponentDescriptor) -> Void) {
        self.store = store; self.kind = kind; self.inputType = inputType; self.selected = selected
        super.init(context: context, title: eliteText(context, "Выберите блок", "Choose a Block"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        let all = self.context.engine.automations.registry.components(kind: self.kind).filter { descriptor in
            guard let inputType = self.inputType, inputType != .any else { return true }
            return descriptor.inputTypes.contains(.any) || descriptor.inputTypes.contains(inputType)
        }
        let state = self.store.snapshot()
        let entries = all.filter { (self.category == nil || $0.category == self.category) && (self.query.isEmpty || ($0.title + " " + $0.category).localizedCaseInsensitiveContains(self.query)) }
        func row(_ descriptor: EAComponentDescriptor) -> EliteRow {
            .action(descriptor.title, descriptor.availability.map { eaAvailability($0, context: self.context) }.joined(separator: " · "), { [weak self] in self?.choose(descriptor) })
        }
        var result: [[EliteRow]] = [[.input(self.l("Поиск действий и событий", "Search actions and events"), self.query, { [weak self] in self?.query = $0; self?.reloadEntries() }),
            .action(self.l("Категория", "Category"), self.category ?? self.l("Все", "All"), { [weak self] in
                guard let self else { return }
                let categories = Array(Set(all.map(\.category))).sorted()
                self.choices(self.l("Категория", "Category"), labels: [self.l("Все", "All")] + categories) { [weak self] index in self?.category = index == 0 ? nil : categories[index - 1]; self?.reloadEntries() }
            })]]
        if self.query.isEmpty && self.category == nil {
            let favorites = all.filter { state.favoriteComponents.contains($0.id) }
            let recent = state.recentComponents.compactMap { id in all.first { $0.id == id } }
            if !favorites.isEmpty { result.append([.header(self.l("Избранное", "Favorites"))] + favorites.map(row)) }
            if !recent.isEmpty { result.append([.header(self.l("Недавние", "Recent"))] + recent.map(row)) }
        }
        for category in Array(Set(entries.map(\.category))).sorted() { result.append([.header(category)] + entries.filter { $0.category == category }.map(row)) }
        return result
    }
    private func choose(_ descriptor: EAComponentDescriptor) {
        do { try self.store.update { state in state.recentComponents.removeAll { $0 == descriptor.id }; state.recentComponents.insert(descriptor.id, at: 0); state.recentComponents = Array(state.recentComponents.prefix(24)) } }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить", "Could not save"), text: error.localizedDescription); return }
        self.selected(descriptor)
        (self.navigationController as? NavigationController)?.filterController(self, animated: true)
    }
}

func eaAvailability(_ availability: EAAvailability, context: AccountContext) -> String {
    switch availability {
    case .foreground: return eliteText(context, "В приложении", "In App")
    case .backgroundWhenAllowed: return eliteText(context, "В фоне, если разрешит iOS", "Background when iOS allows")
    case .notificationExtension: return eliteText(context, "В расширении уведомлений", "Notification Extension")
    case .requiresApp: return eliteText(context, "Требуется открыть приложение", "Requires opening the app")
    case .userInteraction: return eliteText(context, "Требуется ваше действие", "Requires your interaction")
    }
}

func eaBlockTitle(_ block: EABlock, context: AccountContext, registry: EARegistry) -> String {
    switch block.kind {
    case .action: return registry.descriptor(id: block.component)?.title ?? eliteText(context, "Недоступное действие", "Unavailable Action")
    case .condition: return eliteText(context, "Если", "If")
    case .repeatCount: return eliteText(context, "Повторить", "Repeat")
    case .forEach: return eliteText(context, "Для каждого элемента", "For Each Item")
    case .call: return eliteText(context, "Запустить автоматизацию", "Run Automation")
    case .setVariable: return eliteText(context, "Изменить переменную", "Set Variable")
    case .wait: return eliteText(context, "Подождать", "Wait")
    case .stop: return eliteText(context, "Остановить", "Stop")
    case .returnValue: return eliteText(context, "Вернуть результат", "Return Result")
    case .random: return eliteText(context, "Случайное действие", "Random Action")
    }
}

func eaCanvas(context: AccountContext, session: EliteAutomationEditorSession, parentId: String? = nil, otherwise: Bool = false) -> ViewController {
    func roots() -> [EABlock] {
        guard let id = parentId, let block = session.block(id) else { return session.document.blocks }
        return otherwise ? block.otherwise : block.children
    }
    return EliteAutomationCanvasController(context: context, title: eliteText(context, otherwise ? "Иначе" : "Действия", otherwise ? "Otherwise" : "Actions"), rows: {
        var rows: [EliteAutomationCanvasRow] = []
        func append(_ blocks: [EABlock], depth: Int, prefix: String = "") {
            for block in blocks {
                let detail = block.parameters.keys.sorted().map { eaParameterTitle($0, expression: block.parameters[$0]!, session: session) }.joined(separator: " · ")
                rows.append(.init(id: block.id, title: prefix + eaBlockTitle(block, context: context, registry: session.registry), detail: detail.isEmpty && (!block.children.isEmpty || !block.otherwise.isEmpty) ? "\(block.children.count + block.otherwise.count) " + eliteText(context, "действий", "actions") : detail, icon: block.kind == .condition ? "arrow.triangle.branch" : block.kind == .repeatCount || block.kind == .forEach ? "repeat" : "bolt.fill", color: eaColor(session.document.color), depth: depth))
                if !block.collapsed { append(block.children, depth: depth + 1); append(block.otherwise, depth: depth + 1, prefix: eliteText(context, "Иначе: ", "Otherwise: ")) }
            }
        }
        append(roots(), depth: 0)
        return rows
    }, selected: { id, presenter in
        presenter.push(EliteAutomationBlockController(context: context, session: session, blockId: id))
    }, moved: { source, target in session.moveBlock(source, before: target) }, add: { presenter in
        eaAddBlock(presenter, session: session) { block in
            if let parentId { session.updateBlock(parentId) { if otherwise { $0.otherwise.append(block) } else { $0.children.append(block) } } }
            else { session.change { $0.blocks.append(block) } }
            (presenter as? EliteListController)?.reloadEntries()
        }
    }, undo: { session.undo() }, redo: { session.redo() }, run: { presenter in eaRun(presenter, session: session, dryRun: true) })
}

private func eaAddBlock(_ presenter: ViewController, session: EliteAutomationEditorSession, added: @escaping (EABlock) -> Void) {
    let context = session.context
    let controls: [(String, EABlock)] = [
        (eliteText(context, "Если / Иначе", "If / Otherwise"), EABlock(kind: .condition, condition: .compare(.event("chatType"), .equal, .literal(.text("private")), caseSensitive: false))),
        (eliteText(context, "Повторить", "Repeat"), EABlock(kind: .repeatCount, parameters: ["count": .literal(.number(2))])),
        (eliteText(context, "Для каждого элемента", "For Each Item"), EABlock(kind: .forEach, parameters: ["list": .literal(.list([])), "item": .literal(.text("item"))])),
        (eliteText(context, "Подождать", "Wait"), EABlock(kind: .wait, parameters: ["duration": .literal(.number(1))])),
        (eliteText(context, "Изменить переменную", "Set Variable"), EABlock(kind: .setVariable, parameters: ["name": .literal(.text("Counter")), "value": .literal(.number(0)), "scope": .literal(.text("account"))])),
        (eliteText(context, "Запустить автоматизацию", "Run Automation"), EABlock(kind: .call)),
        (eliteText(context, "Случайное действие", "Random Action"), EABlock(kind: .random)),
        (eliteText(context, "Вернуть результат", "Return Result"), EABlock(kind: .returnValue, parameters: ["value": .variable("lastResult")])),
        (eliteText(context, "Остановить", "Stop"), EABlock(kind: .stop))
    ]
    eliteActions(presenter, context: context, title: eliteText(context, "Добавить блок", "Add a Block"), actions: [(eliteText(context, "Действие", "Action"), false, {
        presenter.push(EliteAutomationCatalogController(context: context, store: session.store, kind: .action) { descriptor in
            added(EABlock(kind: .action, component: descriptor.id, parameters: Dictionary(uniqueKeysWithValues: descriptor.parameters.filter { $0.defaultValue != .null }.map { ($0.id, .literal($0.defaultValue)) })))
        })
    })] + controls.map { title, block in (title, false, { added(block) }) })
}

private final class EliteAutomationBlockController: EliteListController {
    private let session: EliteAutomationEditorSession
    private let blockId: String
    init(context: AccountContext, session: EliteAutomationEditorSession, blockId: String) {
        self.session = session; self.blockId = blockId
        super.init(context: context, title: session.block(blockId).map { eaBlockTitle($0, context: context, registry: session.registry) } ?? "")
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        guard let block = self.session.block(self.blockId) else { return [[.info(self.l("Блок удалён", "Block removed"))]] }
        let descriptor = self.session.registry.descriptor(id: block.component)
        var parameters = descriptor?.parameters ?? []
        switch block.kind {
        case .repeatCount: parameters = [.init(id: "count", title: self.l("Количество повторений", "Repeat Count"), types: [.number], defaultValue: .number(2))]
        case .forEach: parameters = [.init(id: "list", title: self.l("Список", "List"), types: [.list]), .init(id: "item", title: self.l("Имя переменной элемента", "Item Variable"), types: [.text], defaultValue: .text("item"))]
        case .call: parameters = [.init(id: "automationId", title: self.l("Автоматизация", "Automation"), types: [.text])]
        case .setVariable: parameters = [.init(id: "name", title: self.l("Имя переменной", "Variable Name"), types: [.text]), .init(id: "value", title: self.l("Значение", "Value"), types: [.any]), .init(id: "scope", title: self.l("Хранение", "Scope"), types: [.text], defaultValue: .text("account"))]
        case .wait: parameters = [.init(id: "duration", title: self.l("Секунды", "Seconds"), types: [.number], defaultValue: .number(1))]
        case .returnValue: parameters = [.init(id: "value", title: self.l("Результат", "Result"), types: [.any])]
        default: break
        }
        var result: [[EliteRow]] = []
        if let descriptor { result.append([.info(descriptor.availability.map { eaAvailability($0, context: self.context) }.joined(separator: "\n"))]) }
        result.append(parameters.map { parameter in
            .action(parameter.title, eaParameterTitle(parameter.id, expression: block.parameters[parameter.id] ?? .literal(parameter.defaultValue), session: self.session), { [weak self] in self?.editParameter(parameter, block: block) })
        })
        if block.kind == .condition {
            result.append([.action(self.l("Условие", "Condition"), "", { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: block.condition ?? .all([])) { [weak self] condition in
                    guard let self else { return }; self.session.updateBlock(self.blockId) { $0.condition = condition }
                })
            })])
        }
        if [.condition, .repeatCount, .forEach, .random].contains(block.kind) {
            result.append([.action(self.l("Вложенные действия", "Actions Inside"), "\(block.children.count)", { [weak self] in guard let self else { return }; self.push(eaCanvas(context: self.context, session: self.session, parentId: self.blockId)) }),
                .toggle(self.l("Свернуть в редакторе", "Collapse in Editor"), block.collapsed, { [weak self] value in guard let self else { return }; self.session.updateBlock(self.blockId) { $0.collapsed = value } })])
        }
        if block.kind == .condition { result.append([.action(self.l("Иначе", "Otherwise"), "\(block.otherwise.count)", { [weak self] in guard let self else { return }; self.push(eaCanvas(context: self.context, session: self.session, parentId: self.blockId, otherwise: true)) })]) }
        if block.kind == .action {
            let favorite = self.session.store.snapshot().favoriteComponents.contains(block.component)
            result.append([.toggle(self.l("В избранном", "Favorite"), favorite, { [weak self] value in
                guard let self else { return }
                do { try self.session.store.update { if value { $0.favoriteComponents.insert(block.component) } else { $0.favoriteComponents.remove(block.component) } } }
                catch { eliteAlert(self, context: self.context, title: self.l("Ошибка сохранения", "Save failed"), text: error.localizedDescription) }
            })])
        }
        result.append([.action(self.l("Дублировать блок", "Duplicate Block"), "", { [weak self] in guard let self else { return }; self.session.duplicateBlock(self.blockId); (self.navigationController as? NavigationController)?.filterController(self, animated: true) }),
            .action(self.l("Удалить блок", "Delete Block"), "", { [weak self] in guard let self else { return }; self.session.removeBlock(self.blockId); (self.navigationController as? NavigationController)?.filterController(self, animated: true) })])
        return result
    }
    private func editParameter(_ parameter: EAParameterDescriptor, block: EABlock) {
        let update: (EAExpression) -> Void = { [weak self] value in guard let self else { return }; self.session.updateBlock(self.blockId) { $0.parameters[parameter.id] = value }; self.reloadEntries() }
        if parameter.id == "templateId" {
            eliteAutomationSelectMessageTemplate(self, context: self.context) { id in update(.literal(.text(id))) }
        } else if parameter.id == "automationId" {
            let automations = self.session.store.snapshot().automations.filter { $0.id != self.session.document.id }
            self.choices(parameter.title, labels: automations.map(\.name)) { update(.literal(.text(automations[$0].id))) }
        } else if parameter.id == "buttonId" {
            let buttons = self.session.store.snapshot().buttons
            self.choices(parameter.title, labels: [self.l("Нажатая кнопка", "Pressed Button")] + buttons.map(\.title)) { index in update(index == 0 ? .event("buttonId") : .literal(.text(buttons[index - 1].id))) }
        } else if parameter.id == "scope" && block.kind == .setVariable {
            self.choices(parameter.title, labels: [self.l("Только этот запуск", "This Run"), self.l("Этот аккаунт", "This Account"), self.l("Этот чат", "This Chat")]) { update(.literal(.text(["run", "account", "chat"][$0]))) }
        } else if parameter.id == "setting" && block.component.hasPrefix("elite.setting.") {
            let values = ["cleanLinks", "confirmCalls", "filterEnabled", "filterWords", "stopAfterVoice", "activityMode"]
            self.choices(parameter.title, labels: [self.l("Очищать ссылки", "Clean Links"), self.l("Подтверждать звонки", "Confirm Calls"), self.l("Фильтр сообщений", "Message Filter"), self.l("Слова фильтра", "Filter Words"), self.l("Остановить после голосового", "Stop After Voice"), self.l("Активность", "Activity")]) { update(.literal(.text(values[$0]))) }
        } else if parameter.id == "value" && block.component == "elite.setting.set", case let .literal(.text(setting)) = block.parameters["setting"], setting == "activityMode" {
            self.choices(parameter.title, labels: [self.l("Обычная", "Normal"), self.l("Скрыта", "Hidden"), self.l("Печатает", "Typing"), self.l("Записывает голосовое", "Recording Voice"), self.l("Загружает фото", "Uploading Photo"), self.l("Загружает видео", "Uploading Video"), self.l("Загружает файл", "Uploading File"), self.l("Играет", "Playing Game"), self.l("Записывает видеосообщение", "Recording Video Message"), self.l("Загружает видеосообщение", "Uploading Video Message"), self.l("Выбирает стикер", "Choosing Sticker")]) { update(.literal(.text(EliteActivityMode.allCases[$0].rawValue))) }
        } else if parameter.id == "style" && block.component == "elite.editAnimation" {
            self.choices(parameter.title, labels: [self.l("Печатать текст", "Type Text"), self.l("Курсор", "Cursor"), self.l("По словам", "Word by Word"), self.l("Проявление", "Uncover"), self.l("Стереть и напечатать", "Erase and Type")]) { update(.literal(.number(Double($0)))) }
        } else if parameter.id == "gradient" && block.component == "presentation.set" {
            self.choices(parameter.title, labels: ["Aurora", self.l("Рассвет", "Sunrise"), self.l("Полночь", "Midnight"), self.l("Радуга", "Rainbow")]) { update(.literal(.text(["aurora", "sunrise", "midnight", "rainbow"][$0]))) }
        } else if parameter.id == "animation" && block.component == "presentation.set" {
            let modes = ["still", "shift", "rotate", "aurora", "pulse", "rainbow"]
            self.choices(parameter.title, labels: [self.l("Без движения", "Still"), self.l("Плавный переход", "Flow"), self.l("Вращение", "Rotate"), "Aurora", self.l("Пульсация", "Pulse"), self.l("Радуга", "Rainbow")]) { update(.literal(.text(modes[$0]))) }
        } else if parameter.id == "value" && block.component == "button.animate" {
            self.choices(parameter.title, labels: [self.l("Пульсация", "Pulse"), self.l("Подпрыгивание", "Bounce"), self.l("Покачивание", "Shake")]) { update(.literal(.text(["pulse", "bounce", "shake"][$0]))) }
        } else if parameter.id == "value" && block.component == "button.set", case let .literal(.text(property)) = block.parameters["property"] {
            switch property {
            case "state": self.choices(parameter.title, labels: EAButtonState.allCases.map { $0.rawValue.capitalized }) { update(.literal(.text(EAButtonState.allCases[$0].rawValue))) }
            case "icon": self.push(EliteAutomationIconController(context: self.context) { update(.literal(.text($0))) })
            case "color", "background": self.push(EliteAutomationColorController(context: self.context, color: 0x2481cc) { update(.literal(.text(eaColorText($0)))) })
            case "visible", "enabled": self.choices(parameter.title, labels: [self.l("Да", "Yes"), self.l("Нет", "No")]) { update(.literal(.bool($0 == 0))) }
            default: self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: parameter.title, value: block.parameters[parameter.id] ?? .literal(parameter.defaultValue), types: property == "gradient" ? [.list] : property == "opacity" ? [.number] : [.text], updated: update))
            }
        } else if parameter.id == "property" && block.component == "button.set" {
            let values = ["title", "icon", "color", "background", "gradient", "badge", "visible", "enabled", "state", "opacity"]
            self.choices(parameter.title, labels: [self.l("Название", "Title"), self.l("Значок", "Icon"), self.l("Цвет", "Color"), self.l("Фон", "Background"), self.l("Градиент", "Gradient"), self.l("Счётчик", "Badge"), self.l("Видимость", "Visibility"), self.l("Доступность", "Enabled"), self.l("Состояние", "State"), self.l("Непрозрачность", "Opacity")]) { update(.literal(.text(values[$0]))) }
        } else {
            self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: parameter.title, value: block.parameters[parameter.id] ?? .literal(parameter.defaultValue), types: parameter.types, updated: update))
        }
    }
}

final class EliteAutomationConditionController: EliteListController {
    private let session: EliteAutomationEditorSession
    private var condition: EACondition
    private let updated: (EACondition) -> Void
    init(context: AccountContext, session: EliteAutomationEditorSession, condition: EACondition, updated: @escaping (EACondition) -> Void) {
        self.session = session; self.condition = condition; self.updated = updated
        super.init(context: context, title: eliteText(context, "Условия", "Conditions"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func set(_ condition: EACondition) { self.condition = condition; self.updated(condition); self.reloadEntries() }
    override func sections() -> [[EliteRow]] {
        var rows: [EliteRow] = []
        switch self.condition {
        case let .compare(left, operation, right, sensitive):
            rows = [
                .action(self.l("Значение", "Value"), eaExpressionTitle(left, registry: self.session.registry), { [weak self] in guard let self else { return }; self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("Значение", "Value"), value: left, types: [.any]) { [weak self] value in self?.set(.compare(value, operation, right, caseSensitive: sensitive)) }) }),
                .action(self.l("Сравнение", "Comparison"), self.comparisonTitle(operation), { [weak self] in guard let self else { return }; self.choices(self.l("Сравнение", "Comparison"), labels: EAComparison.allCases.map(self.comparisonTitle)) { [weak self] index in self?.set(.compare(left, EAComparison.allCases[index], right, caseSensitive: sensitive)) } }),
                .action(self.l("С чем сравнить", "Compare With"), eaExpressionTitle(right, registry: self.session.registry), { [weak self] in self?.editRight(left: left, operation: operation, right: right, sensitive: sensitive) }),
                .toggle(self.l("Учитывать регистр", "Case Sensitive"), sensitive, { [weak self] value in self?.set(.compare(left, operation, right, caseSensitive: value)) })]
        case let .all(conditions), let .any(conditions):
            let all: Bool
            if case .all = self.condition { all = true } else { all = false }
            rows = [.action(self.l("Совпадение", "Match"), all ? self.l("Все условия (И)", "All Conditions (AND)") : self.l("Любое условие (ИЛИ)", "Any Condition (OR)"), { [weak self] in self?.set(all ? .any(conditions) : .all(conditions)) })]
            rows += conditions.enumerated().map { index, condition in
                .action(self.l("Условие ", "Condition ") + "\(index + 1)", "", { [weak self] in
                    guard let self else { return }
                    self.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: condition) { [weak self] value in
                        var conditions = conditions; conditions[index] = value; self?.set(all ? .all(conditions) : .any(conditions))
                    })
                })
            }
            rows.append(.action(self.l("Добавить условие", "Add Condition"), "", { [weak self] in
                guard let self else { return }
                let new = conditions + [.compare(.event("text"), .contains, .literal(.text("")), caseSensitive: false)]
                self.set(all ? .all(new) : .any(new))
            }))
            if !conditions.isEmpty { rows.append(.action(self.l("Удалить условие", "Remove Condition"), "", { [weak self] in
                guard let self else { return }
                self.choices(self.l("Удалить условие", "Remove Condition"), labels: conditions.indices.map { self.l("Условие ", "Condition ") + "\($0 + 1)" }) { [weak self] index in var values = conditions; values.remove(at: index); self?.set(all ? .all(values) : .any(values)) }
            })) }
        case let .not(condition):
            rows = [.info(self.l("Условие должно быть ложным", "The condition must be false")), .action(self.l("Условие", "Condition"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: condition) { [weak self] in self?.set(.not($0)) }) })]
        }
        return [[.action(self.l("Добавить фильтр аудитории", "Add an Audience Filter"), "", { [weak self] in self?.audience() })], rows, [.action(self.l("Объединить с другим условием", "Combine with Another Condition"), "", { [weak self] in guard let self else { return }; self.set(.all([self.condition])) }),
            .action(self.l("Инвертировать (НЕ)", "Invert (NOT)"), "", { [weak self] in guard let self else { return }; if case let .not(value) = self.condition { self.set(value) } else { self.set(.not(self.condition)) } }),
            .action(self.l("Новое сравнение", "New Comparison"), "", { [weak self] in self?.set(.compare(.event("chatType"), .equal, .literal(.text("private")), caseSensitive: false)) }),
            .action(self.l("Сбросить ограничения", "Clear Conditions"), "", { [weak self] in self?.set(.all([])) })]]
    }
    private func audience() {
        let labels = [self.l("Все", "Everyone"), self.l("Контакты", "Contacts"), self.l("Незнакомые пользователи", "People Outside Contacts"), self.l("Боты", "Bots"), self.l("Личные чаты", "Private Chats"), self.l("Группы", "Groups"), self.l("Каналы", "Channels"), self.l("Секретные чаты", "Secret Chats"), "Saved Messages", self.l("Выбранные люди и чаты", "Selected People and Chats"), self.l("Все кроме выбранных", "Everyone Except Selected")]
        self.choices(self.l("Кому применять", "Apply To"), labels: labels) { [weak self] index in
            guard let self else { return }
            func type(_ value: String) -> EACondition { .compare(.event("chatType"), .equal, .literal(.text(value)), caseSensitive: false) }
            func flag(_ key: String, _ value: Bool) -> EACondition { .compare(.event(key), .equal, .literal(.bool(value)), caseSensitive: false) }
            switch index {
            case 0: break
            case 1: self.addCondition(flag("isContact", true))
            case 2: self.addCondition(.all([flag("isContact", false), .any([.compare(.event("sender"), .notEqual, .literal(.null), caseSensitive: false), .compare(.event("user"), .notEqual, .literal(.null), caseSensitive: false), type("secretChat")])]))
            case 3: self.addCondition(.any([flag("isBot", true), flag("senderIsBot", true)]))
            case 4: self.addCondition(type("private"))
            case 5: self.addCondition(type("group"))
            case 6: self.addCondition(type("channel"))
            case 7: self.addCondition(type("secretChat"))
            case 8: self.addCondition(type("savedMessages"))
            default:
                eliteAutomationSelectPeers(self, context: self.context) { [weak self] peers in
                    guard let self else { return }
                    let selected: EACondition = .any(peers.map { peer in
                        let chat = EACondition.compare(.event("chat"), .equal, .literal(.reference(type: .chat, id: String(peer.id.toInt64()))), caseSensitive: false)
                        if case .user = peer {
                            let user = EAExpression.literal(.reference(type: .user, id: String(peer.id.toInt64())))
                            return .any([chat, .compare(.event("sender"), .equal, user, caseSensitive: false), .compare(.event("user"), .equal, user, caseSensitive: false)])
                        }
                        return chat
                    })
                    self.addCondition(index == 9 ? selected : .all([.compare(.event("chat"), .notEqual, .literal(.null), caseSensitive: false), .not(selected)]))
                }
            }
        }
    }
    private func addCondition(_ value: EACondition) {
        if case let .all(values) = self.condition { self.set(.all(values + [value])) }
        else { self.set(.all([self.condition, value])) }
    }
    private func editRight(left: EAExpression, operation: EAComparison, right: EAExpression, sensitive: Bool) {
        let update: (EAExpression) -> Void = { [weak self] value in self?.set(.compare(left, operation, value, caseSensitive: sensitive)) }
        if case .event("chatType") = left {
            let values = ["private", "group", "channel", "secretChat", "savedMessages", "community"]
            self.choices(self.l("Тип чата", "Chat Type"), labels: [self.l("Личный чат", "Private Chat"), self.l("Группа", "Group"), self.l("Канал", "Channel"), self.l("Секретный чат", "Secret Chat"), "Saved Messages", self.l("Сообщество", "Community")]) { update(.literal(.text(values[$0]))) }
        } else if case .event("messageType") = left {
            let values = ["text", "photo", "video", "sticker", "gif", "voice", "videoMessage", "file"]
            self.choices(self.l("Тип сообщения", "Message Type"), labels: [self.l("Текст", "Text"), self.l("Фото", "Photo"), self.l("Видео", "Video"), self.l("Стикер", "Sticker"), "GIF", self.l("Голосовое", "Voice"), self.l("Видеосообщение", "Video Message"), self.l("Файл", "File")]) { update(.literal(.text(values[$0]))) }
        } else {
            self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("С чем сравнить", "Compare With"), value: right, types: [eaExpressionType(left, session: self.session)], updated: update))
        }
    }
    private func comparisonTitle(_ comparison: EAComparison) -> String {
        switch comparison {
        case .equal: return self.l("равно", "is")
        case .notEqual: return self.l("не равно", "is not")
        case .contains: return self.l("содержит", "contains")
        case .notContains: return self.l("не содержит", "does not contain")
        case .beginsWith: return self.l("начинается с", "starts with")
        case .endsWith: return self.l("заканчивается на", "ends with")
        case .greater: return self.l("больше", "is greater than")
        case .less: return self.l("меньше", "is less than")
        case .greaterOrEqual: return self.l("не меньше", "is at least")
        case .lessOrEqual: return self.l("не больше", "is at most")
        }
    }
}
