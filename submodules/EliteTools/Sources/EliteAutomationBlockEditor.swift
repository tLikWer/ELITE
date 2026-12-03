import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import EliteAutomation
import AvatarEditorScreen

final class EliteAutomationCatalogController: EliteListController {
    private let store: EAStore
    private let kind: EAComponentKind
    private let inputType: EAValueType?
    private let selected: (EAComponentDescriptor) -> Void
    private let controlSelected: ((EABlock) -> Void)?
    private var query = ""
    private var category: String?
    private var advanced = false
    private let editorSession: EliteAutomationEditorSession?
    private weak var parentCatalog: EliteAutomationCatalogController?
    init(context: AccountContext, store: EAStore, kind: EAComponentKind, inputType: EAValueType? = nil, category: String? = nil, editorSession: EliteAutomationEditorSession? = nil, controlSelected: ((EABlock) -> Void)? = nil, selected: @escaping (EAComponentDescriptor) -> Void) {
        self.store = store; self.kind = kind; self.inputType = inputType; self.selected = selected; self.controlSelected = controlSelected
        self.category = category
        self.editorSession = editorSession
        let title = kind == .trigger ? eliteText(context, "Когда запускать", "When to Run") : kind == .transformation ? eliteText(context, "Преобразовать значение", "Transform Value") : eliteText(context, "Добавить действие", "Add Action")
        super.init(context: context, title: category.map { eaCategoryTitle($0, context: context) } ?? title)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        let registry = self.context.engine.automations.registry
        let language = self.context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }
        if self.kind == .trigger {
            let categories = EATriggerCatalog.categories(registry: registry, languageCode: language)
            let entries = EATriggerCatalog.entries(registry: registry, languageCode: language, query: self.query, categoryId: self.category)
            var result: [[EliteRow]] = [[.input(self.l("Найти событие", "Find an Event"), self.query, { [weak self] in self?.query = $0; self?.reloadEntries() }),
                .action(self.l("Категория", "Category"), categories.first { $0.id == self.category }?.title ?? self.l("Все события", "All Events"), { [weak self] in
                    guard let self else { return }
                    self.choices(self.l("События", "Events"), labels: [self.l("Все события", "All Events")] + categories.map(\.title)) { [weak self] index in self?.category = index == 0 ? nil : categories[index - 1].id; self?.reloadEntries() }
                })]]
            for category in categories {
                let group = entries.filter { entry in
                    entry.categoryId == category.id && (!self.query.isEmpty || !eaIncomingTypes.dropFirst().contains(where: { $0.id == entry.id }))
                }
                if !group.isEmpty { result.append([.header(category.title)] + group.map { entry in eaTriggerRow(entry) { [weak self] in self?.choose(entry.descriptor) } }) }
            }
            if entries.isEmpty { result.append([.info(self.l("Нет подходящих событий. Попробуйте другое слово.", "No matching events. Try another word."))]) }
            return result
        }
        let all = registry.components(kind: self.kind).filter { descriptor in
            guard let inputType = self.inputType, inputType != .any else { return true }
            return descriptor.inputTypes.contains(.any) || descriptor.inputTypes.contains(inputType)
        }
        let state = self.store.snapshot()
        let entries = all.filter { (self.category == nil || $0.category == self.category) && (self.query.isEmpty || (eaEditorComponentTitle($0, context: self.context) + " " + $0.title + " " + eaCategoryTitle($0.category, context: self.context) + " " + $0.category).localizedCaseInsensitiveContains(self.query)) }
        func row(_ descriptor: EAComponentDescriptor) -> EliteRow {
            .custom { [weak self] data in
                ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: eaComponentIcon(descriptor.category), color: 0x2481cc), title: self.map { eaEditorComponentTitle(descriptor, context: $0.context) } ?? descriptor.title, label: "", sectionId: 1, style: .blocks, action: { [weak self] in self?.choose(descriptor) })
            }
        }
        let prompt = self.kind == .transformation ? self.l("Найти преобразование", "Find a Transformation") : self.l("Найти действие", "Find an Action")
        var result: [[EliteRow]] = [[.input(prompt, self.query, { [weak self] in self?.query = $0; self?.reloadEntries() })]]
        if self.kind == .action, self.query.isEmpty, self.category == nil {
            var shown = Set<String>()
            func group(_ title: String, _ descriptors: [EAComponentDescriptor]) {
                let unique = descriptors.filter { shown.insert($0.id).inserted }
                if !unique.isEmpty { result.append([.header(title)] + unique.map(row)) }
            }
            group(self.l("Избранное", "Favorites"), all.filter { state.favoriteComponents.contains($0.id) })
            let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
            group(self.l("Недавние", "Recent"), Array(state.recentComponents.compactMap { byId[$0] }.prefix(4)))
            group(self.l("Частые действия", "Common Actions"), ["telegram.sendTemplate", "telegram.sendText", "anonymous.toggle", "button.setIcon"].compactMap { byId[$0] })
            let categories = Set(all.map(\.category)).sorted { eaCategoryTitle($0, context: self.context).localizedCaseInsensitiveCompare(eaCategoryTitle($1, context: self.context)) == .orderedAscending }
            result.append([.header(self.l("Категории", "Categories"))] + categories.map { category in
                .custom { [weak self] data in
                    ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: eaComponentIcon(category), color: 0x2481cc), title: self.map { eaCategoryTitle(category, context: $0.context) } ?? category, label: "", sectionId: 1, style: .blocks, action: { [weak self] in
                        guard let self else { return }
                        let child = EliteAutomationCatalogController(context: self.context, store: self.store, kind: self.kind, inputType: self.inputType, category: category, editorSession: self.editorSession, controlSelected: self.controlSelected, selected: self.selected)
                        child.parentCatalog = self
                        self.push(child)
                    })
                }
            })
        } else {
            for category in Set(entries.map(\.category)).sorted() {
                let header: [EliteRow] = self.category == nil ? [.header(eaCategoryTitle(category, context: self.context))] : []
                result.append(header + entries.filter { $0.category == category }.map(row))
            }
        }
        if self.controlSelected != nil, self.category == nil {
            let controls = eaControlBlocks(context: self.context).filter { self.query.isEmpty || $0.0.localizedCaseInsensitiveContains(self.query) }
            let visible = self.advanced || !self.query.isEmpty ? controls : Array(controls.prefix(3))
            if !visible.isEmpty {
                var rows: [EliteRow] = [.header(self.l("Условия и повторения", "Conditions and Repeats"))]
                rows += visible.map { title, block in .action(title, "", { [weak self] in
                    guard let self else { return }
                    self.controlSelected?(block)
                    self.closeCatalog()
                }) }
                if !self.advanced && self.query.isEmpty { rows.append(.action(self.l("Все блоки управления", "All Control Blocks"), "", { [weak self] in self?.advanced = true; self?.reloadEntries() })) }
                result.append(rows)
            }
        }
        if result.count == 1 { result.append([.info(self.l("Ничего не найдено", "No Results"))]) }
        return result
    }
    private func closeCatalog(animated: Bool = true) {
        guard let navigation = self.navigationController as? NavigationController else { return }
        navigation.setViewControllers(navigation.viewControllers.filter { $0 !== self && $0 !== self.parentCatalog }, animated: animated)
    }

    private func choose(_ descriptor: EAComponentDescriptor) {
        do { try self.store.update { state in state.recentComponents.removeAll { $0 == descriptor.id }; state.recentComponents.insert(descriptor.id, at: 0); state.recentComponents = Array(state.recentComponents.prefix(24)) } }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить", "Could not save"), text: error.localizedDescription); return }
        if descriptor.id == "telegram.sendTemplate", let added = self.controlSelected {
            guard let compose = self.context.engine.automations.editMessageTemplate else {
                eliteAlert(self, context: self.context, title: self.l("Редактор сообщений недоступен", "Message Composer Unavailable"), text: self.l("Откройте настройки этого аккаунта ещё раз.", "Reopen settings for this account."))
                return
            }
            let templates = self.context.engine.automations.messageTemplates
            do {
                let value = try templates.create(name: self.editorSession?.document.name ?? self.l("Сообщение", "Message"))
                compose(value.id) { [weak self] confirmed in
                    do {
                        let saved = try templates.load(id: value.id)
                        if saved.messages.isEmpty { try templates.delete(id: saved.id); return }
                        guard confirmed, let self else { return }
                        added(EABlock(kind: .action, component: descriptor.id, parameters: ["templateId": .literal(.text(saved.id))]))
                        self.closeCatalog()
                    } catch {
                        if let self { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить сообщение", "Could Not Save Message"), text: error.localizedDescription) }
                    }
                }
            } catch { eliteAlert(self, context: self.context, title: self.l("Не удалось открыть редактор", "Could Not Open Composer"), text: error.localizedDescription) }
            return
        }
        if ["telegram.sendText", "telegram.reply"].contains(descriptor.id), let session = self.editorSession, let added = self.controlSelected {
            self.push(EliteAutomationTextController(context: self.context, session: session, expression: .literal(.text("")), commitOnDone: true) { [weak self] value in
                added(EABlock(kind: .action, component: descriptor.id, parameters: ["text": value]))
                self?.closeCatalog(animated: false)
            })
            return
        }
        if descriptor.id == "button.setIcon", let added = self.controlSelected {
            self.push(EliteAutomationIconController(context: self.context) { [weak self] icon in
                added(EABlock(kind: .action, component: descriptor.id, parameters: ["value": .literal(.text(icon))]))
                self?.closeCatalog(animated: false)
            })
            return
        }
        self.selected(descriptor)
        self.closeCatalog()
    }
}

private func eaCategoryTitle(_ category: String, context: AccountContext) -> String {
    let russian = ["Buttons": "Кнопки", "Avatars": "Аватары", "Text": "Текст", "Numbers": "Числа", "Date": "Дата", "Time": "Время", "Lists": "Списки", "Chats": "Чаты", "Messages": "Сообщения", "Device": "Устройство", "Automation": "Автоматизации", "Interface": "Интерфейс", "Appearance": "Оформление", "Clipboard": "Буфер обмена", "Local Customization": "Оформление", "Logic": "Логика", "Math": "Математика", "List": "Список"]
    return eliteText(context, russian[category] ?? category, category)
}

private func eaComponentIcon(_ category: String) -> String {
    switch category.lowercased() {
    case "telegram", "messages": return "message.fill"
    case "buttons": return "hand.tap.fill"
    case "avatars", "appearance", "personalization", "local customization": return "paintpalette.fill"
    case "text": return "textformat"
    case "numbers", "math": return "number"
    case "date", "time": return "clock.fill"
    case "elite": return "eye.slash.fill"
    case "device": return "iphone"
    case "chats": return "bubble.left.and.bubble.right.fill"
    case "interface": return "rectangle.on.rectangle"
    case "automation": return "bolt.circle.fill"
    case "lists": return "list.bullet"
    default: return "bolt.fill"
    }
}

let eaIncomingTypes: [(id: String, ru: String, en: String)] = [
    ("message.received", "Любой", "Any"), ("message.text", "Текст", "Text"), ("message.photo", "Фото", "Photo"),
    ("message.video", "Видео", "Video"), ("message.sticker", "Стикер", "Sticker"), ("message.gif", "GIF", "GIF"),
    ("message.voice", "Голосовое", "Voice"), ("message.videoMessage", "Видеосообщение", "Video message"),
    ("message.audio", "Аудио", "Audio"), ("message.file", "Файл", "File"), ("message.contact", "Контакт", "Contact"),
    ("message.location", "Геопозиция", "Location"), ("message.poll", "Опрос", "Poll"), ("message.dice", "Игровой эмодзи", "Dice"),
    ("message.game", "Игра", "Game"), ("message.other", "Другое вложение", "Other attachment")
]

private func eaTriggerRow(_ entry: EATriggerCatalogEntry, selected: @escaping () -> Void) -> EliteRow {
    .custom { data in
        ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: entry.icon, color: 0x8e5ddd), title: entry.title, label: "", sectionId: 1, style: .blocks, action: selected)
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
    case .action:
        if block.component == "button.setIcon" || (block.component == "button.set" && block.parameters["property"] == .literal(.text("icon"))) {
            return eliteText(context, "Изменить значок кнопки", "Set Button Icon")
        }
        return registry.descriptor(id: block.component).map { eaEditorComponentTitle($0, context: context) } ?? eliteText(context, "Недоступное действие", "Unavailable Action")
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

/// The same inline workflow is embedded in an automation and in each button gesture.
/// Entry offsets are supplied by the parent so metadata rows never become draggable blocks.
final class EliteAutomationWorkflowEditor {
    private let context: AccountContext
    private let session: EliteAutomationEditorSession
    private var blockEntries: [Int: String] = [:]

    init(context: AccountContext, session: EliteAutomationEditorSession) {
        self.context = context; self.session = session
    }

    func sections(presenter: EliteListController, includeTrigger: Bool = true) -> [[EliteRow]] {
        self.blockEntries = [:]
        let document = self.session.document
        let language = self.context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }
        var sections: [[EliteRow]] = []
        if includeTrigger {
            if let descriptor = self.session.registry.descriptor(id: document.trigger) {
                let entry = EATriggerCatalog.entry(for: descriptor, languageCode: language)
                let row = EliteAutomationCanvasRow(id: "workflow.trigger", title: entry.title, detail: "", icon: entry.icon, color: 0x8e5ddd, depth: 0, role: presenter.l("Когда", "When"), canReorder: false)
                sections.append([.custom { [weak self, weak presenter] data in
                    EliteAutomationBlockItem(presentation: data, row: row, action: { [weak self, weak presenter] in guard let self, let presenter else { return }; self.editTrigger(from: presenter) })
                }])
            } else {
                sections.append([.action(presenter.l("Выбрать событие", "Choose an Event"), "", { [weak self, weak presenter] in guard let self, let presenter else { return }; self.editTrigger(from: presenter) })])
            }
            if let type = eaIncomingTypes.first(where: { $0.id == document.trigger }) {
                sections.append([.action(presenter.l("Тип сообщения", "Message type"), presenter.l(type.ru, type.en), { [weak self, weak presenter] in
                    guard let self, let presenter else { return }
                    presenter.choices(presenter.l("Тип сообщения", "Message type"), labels: eaIncomingTypes.map { presenter.l($0.ru, $0.en) }) { index in
                        self.session.change { $0.trigger = eaIncomingTypes[index].id }
                        presenter.reloadEntries()
                    }
                })])
            }
            if document.trigger == "schedule.due" {
                let count = self.session.store.snapshot().schedules.filter { $0.automationId == document.id }.count
                sections.append([.action(presenter.l("Время и повторение", "Time and Repeat"), count == 0 ? presenter.l("Выбрать время", "Choose Time") : presenter.l("Настроено", "Configured"), { [weak self, weak presenter] in
                    guard let self, let presenter else { return }; presenter.push(EliteAutomationScheduleController(context: self.context, session: self.session))
                })])
            }
        }
        if let condition = document.condition {
            let row = EliteAutomationCanvasRow(id: "workflow.condition", title: eaConditionSummary(condition, session: self.session), detail: "", icon: "line.3.horizontal.decrease.circle.fill", color: 0xe59a24, depth: 0, role: presenter.l("Только если", "Only If"), canReorder: false)
            sections.append([.custom { [weak self, weak presenter] data in
                EliteAutomationBlockItem(presentation: data, row: row, action: { [weak self, weak presenter] in guard let self, let presenter else { return }; self.editCondition(from: presenter) })
            }])
        } else {
            let incoming = eaIncomingTypes.contains { $0.id == document.trigger } || ["message.mentioned", "message.replyReceived", "message.link"].contains(document.trigger)
            let hasChat = !includeTrigger || document.trigger.hasPrefix("message.") || document.trigger.hasPrefix("chat.") || document.trigger.hasPrefix("typing.") || document.trigger.hasPrefix("call.") || ["profile.opened", "profile.closed", "reaction.received"].contains(document.trigger)
            sections.append([.action(incoming ? presenter.l("От кого", "From") : hasChat ? presenter.l("В каких чатах", "In Which Chats") : presenter.l("Добавить условие", "Add a Condition"), incoming ? presenter.l("От всех", "Everyone") : hasChat ? presenter.l("Во всех", "All Chats") : "", { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                if hasChat { self.chooseAudience(from: presenter) } else { self.editCondition(from: presenter) }
            })])
        }
        var rows: [EliteRow] = [.header(presenter.l("Что сделать", "Do"))]
        let offset = sections.reduce(0) { $0 + $1.count }
        func append(_ blocks: [EABlock], depth: Int, isOtherwise: Bool = false) {
            for (index, block) in blocks.enumerated() {
                let role = isOtherwise && index == 0 ? presenter.l("Иначе", "Otherwise") : block.kind == .condition ? presenter.l("Условие", "Condition") : nil
                let category = self.session.registry.descriptor(id: block.component)?.category ?? ""
                let symbol = block.component == "button.set" ? "hand.tap.fill" : block.component.hasPrefix("anonymous.") ? "eye.slash.fill" : eaComponentIcon(category)
                let row = EliteAutomationCanvasRow(id: block.id, title: eaBlockTitle(block, context: self.context, registry: self.session.registry), detail: eaBlockSummary(block, session: self.session), icon: block.kind == .condition ? "arrow.triangle.branch" : block.kind == .repeatCount || block.kind == .forEach ? "repeat" : symbol, color: block.kind == .condition ? 0xe59a24 : eaColor(document.color), depth: depth, role: role, valueIcon: eaBlockIconValue(block))
                self.blockEntries[offset + rows.count] = block.id
                rows.append(.custom { [weak presenter] data in
                    EliteAutomationBlockItem(presentation: data, row: row, editValue: presenter.flatMap { self.valueEditor(block, presenter: $0) }, action: { [weak presenter] in presenter?.push(EliteAutomationBlockController(context: self.context, session: self.session, blockId: block.id)) })
                })
                if !block.collapsed {
                    append(block.children, depth: depth + 1)
                    if [.condition, .repeatCount, .forEach, .random].contains(block.kind) {
                        rows.append(.action(block.kind == .condition ? presenter.l("Добавить в «Если»", "Add to If") : presenter.l("Добавить внутрь блока", "Add Inside Block"), "", { [weak self, weak presenter] in guard let self, let presenter else { return }; self.addAction(from: presenter, parent: block.id, otherwise: false) }))
                    }
                    append(block.otherwise, depth: depth + 1, isOtherwise: true)
                    if block.kind == .condition {
                        rows.append(.action(presenter.l("Добавить в «Иначе»", "Add to Otherwise"), "", { [weak self, weak presenter] in guard let self, let presenter else { return }; self.addAction(from: presenter, parent: block.id, otherwise: true) }))
                    }
                }
            }
        }
        append(document.blocks, depth: 0)
        rows.append(.action(presenter.l("Добавить действие", "Add Action"), "", { [weak self, weak presenter] in guard let self, let presenter else { return }; self.addAction(from: presenter) }))
        sections.append(rows)
        return sections
    }

    private func valueEditor(_ block: EABlock, presenter: EliteListController) -> (() -> Void)? {
        if ["telegram.sendText", "telegram.reply"].contains(block.component) {
            return { [weak presenter] in
                presenter?.push(EliteAutomationTextController(context: self.context, session: self.session, expression: block.parameters["text"] ?? .literal(.text("")), beforeBlockId: block.id) { [weak presenter] value in
                    self.session.updateBlock(block.id) { $0.parameters["text"] = value }
                    presenter?.reloadEntries()
                })
            }
        }
        if block.component == "telegram.sendTemplate" {
            if case let .literal(.text(id)) = block.parameters["templateId"] { return { self.context.engine.automations.editMessageTemplate?(id, nil) } }
            return { [weak presenter] in
                guard let presenter else { return }
                eliteAutomationSelectMessageTemplate(presenter, context: self.context) { [weak presenter] id in
                    self.session.updateBlock(block.id) { $0.parameters["templateId"] = .literal(.text(id)) }
                    presenter?.reloadEntries()
                }
            }
        }
        if block.component == "button.setIcon" || (block.component == "button.set" && block.parameters["property"] == .literal(.text("icon"))) {
            return { [weak presenter] in
                presenter?.push(EliteAutomationIconController(context: self.context) { [weak presenter] icon in
                    self.session.updateBlock(block.id) { $0.parameters["value"] = .literal(.text(icon)) }
                    presenter?.reloadEntries()
                })
            }
        }
        if block.component == "anonymous.set" {
            return { [weak presenter] in
                guard let presenter else { return }
                presenter.choices(presenter.l("Не отправлять прочтения", "Don’t send read receipts"), labels: [presenter.l("Включить", "Turn on"), presenter.l("Выключить", "Turn off")]) { [weak presenter] index in
                    self.session.updateBlock(block.id) { $0.parameters["enabled"] = .literal(.bool(index == 0)) }
                    presenter?.reloadEntries()
                }
            }
        }
        if block.kind == .condition {
            return { [weak presenter] in
                presenter?.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: block.condition ?? .all([]), beforeBlockId: block.id) { [weak presenter] condition in
                    self.session.updateBlock(block.id) { $0.condition = condition }
                    presenter?.reloadEntries()
                })
            }
        }
        return nil
    }

    func reorder(from: Int, to: Int, offset: Int) -> Bool {
        guard let source = self.blockEntries[from - offset], let target = self.blockEntries[to - offset], source != target else { return false }
        let previous = self.session.document
        self.session.moveBlock(source, before: target)
        return self.session.document != previous
    }

    func addAction(from presenter: EliteListController) { self.addAction(from: presenter, parent: nil, otherwise: false) }

    private func addAction(from presenter: EliteListController, parent: String?, otherwise: Bool) {
        eaAddBlock(presenter, session: self.session) { [weak self, weak presenter] block in
            guard let self else { return }
            if let parent { self.session.updateBlock(parent) { if otherwise { $0.otherwise.append(block) } else { $0.children.append(block) } } }
            else { self.session.change { $0.blocks.append(block) } }
            presenter?.reloadEntries()
        }
    }
    private func editCondition(from presenter: EliteListController) {
        presenter.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: self.session.document.condition ?? .all([])) { [weak self, weak presenter] condition in
            self?.session.change { document in
                if case let .all(values) = condition, values.isEmpty { document.condition = nil } else { document.condition = condition }
            }
            presenter?.reloadEntries()
        })
    }
    private func chooseAudience(from presenter: EliteListController) {
        let labels = [presenter.l("Все", "Everyone"), presenter.l("Контакты", "Contacts"), presenter.l("Незнакомые пользователи", "People Outside Contacts"), presenter.l("Боты", "Bots"), presenter.l("Выбрать людей или чаты", "Choose People or Chats"), presenter.l("Все кроме выбранных", "Everyone Except Selected"), presenter.l("Другие условия", "Other Conditions")]
        presenter.choices(presenter.l("Кому применять", "Apply To"), labels: labels) { [weak self, weak presenter] index in
            guard let self, let presenter else { return }
            func apply(_ condition: EACondition?) { self.session.change { $0.condition = condition }; presenter.reloadEntries() }
            switch index {
            case 0: apply(nil)
            case 1: apply(.compare(.event("isContact"), .equal, .literal(.bool(true)), caseSensitive: false))
            case 2: apply(.all([.compare(.event("isContact"), .equal, .literal(.bool(false)), caseSensitive: false), .any([.compare(.event("sender"), .notEqual, .literal(.null), caseSensitive: false), .compare(.event("user"), .notEqual, .literal(.null), caseSensitive: false)])]))
            case 3: apply(.any([.compare(.event("isBot"), .equal, .literal(.bool(true)), caseSensitive: false), .compare(.event("senderIsBot"), .equal, .literal(.bool(true)), caseSensitive: false)]))
            case 4, 5:
                eliteAutomationSelectPeers(presenter, context: self.context) { [weak self, weak presenter] peers in
                    guard let self else { return }
                    let selected: EACondition = .any(peers.map { peer in
                        let chat = EACondition.compare(.event("chat"), .equal, .literal(.reference(type: .chat, id: String(peer.id.toInt64()))), caseSensitive: false)
                        if case .user = peer {
                            let user = EAExpression.literal(.reference(type: .user, id: String(peer.id.toInt64())))
                            return .any([chat, .compare(.event("sender"), .equal, user, caseSensitive: false), .compare(.event("user"), .equal, user, caseSensitive: false)])
                        }
                        return chat
                    })
                    self.session.change { $0.condition = index == 4 ? selected : .all([.compare(.event("chat"), .notEqual, .literal(.null), caseSensitive: false), .not(selected)]) }
                    presenter?.reloadEntries()
                }
            default: self.editCondition(from: presenter)
            }
        }
    }
    private func editTrigger(from presenter: EliteListController) {
        presenter.push(EliteAutomationCatalogController(context: self.context, store: self.session.store, kind: .trigger) { [weak self, weak presenter] descriptor in
            self?.session.change { $0.trigger = descriptor.id }
            presenter?.reloadEntries()
        })
    }
}

func eaConditionSummary(_ condition: EACondition, session: EliteAutomationEditorSession) -> String {
    let context = session.context
    if case let .compare(.variable(key), .equal, .literal(.bool(enabled)), _) = condition,
       let setting = eaToggleSettings(context: context).first(where: { key == "elite." + $0.0 || (key == "anonymous" && $0.0 == key) }) {
        return setting.1 + (enabled ? eliteText(context, " · Вкл.", " · On") : eliteText(context, " · Выкл.", " · Off"))
    }
    if let range = eaEditorTimeRange(condition) {
        if range.start == range.end { return eliteText(context, "В любое время суток", "Any Time of Day") }
        return eliteText(context, "Время: ", "Time: ") + eaEditorClockTitle(range.start) + " – " + eaEditorClockTitle(range.end)
    }
    func audienceIds(_ value: EACondition) -> Set<String>? {
        switch value {
        case let .compare(.event(key), .equal, .literal(.reference(type, id)), _) where ["chat", "user", "sender"].contains(key) && [.chat, .user].contains(type): return [id]
        case let .any(values):
            var result = Set<String>()
            for value in values { guard let ids = audienceIds(value) else { return nil }; result.formUnion(ids) }
            return result.isEmpty ? nil : result
        default: return nil
        }
    }
    if let ids = audienceIds(condition) { return eliteText(context, "Выбранные люди и чаты: ", "Selected People and Chats: ") + String(ids.count) }
    if case let .all(values) = condition, values.count == 2 {
        if values[0] == .compare(.event("chat"), .notEqual, .literal(.null), caseSensitive: false), case let .not(selected) = values[1], let ids = audienceIds(selected) { return eliteText(context, "Все кроме выбранных: ", "Everyone Except Selected: ") + String(ids.count) }
    }
    let strangers: EACondition = .all([.compare(.event("isContact"), .equal, .literal(.bool(false)), caseSensitive: false), .any([.compare(.event("sender"), .notEqual, .literal(.null), caseSensitive: false), .compare(.event("user"), .notEqual, .literal(.null), caseSensitive: false)])])
    if condition == strangers { return eliteText(context, "Люди не из контактов", "People Outside Contacts") }
    let bots: EACondition = .any([.compare(.event("isBot"), .equal, .literal(.bool(true)), caseSensitive: false), .compare(.event("senderIsBot"), .equal, .literal(.bool(true)), caseSensitive: false)])
    if condition == bots { return eliteText(context, "Только боты", "Bots Only") }
    switch condition {
    case .compare(.event("isContact"), .equal, .literal(.bool(true)), _): return eliteText(context, "Только контакты", "Contacts Only")
    case .compare(.event("isContact"), .equal, .literal(.bool(false)), _): return eliteText(context, "Люди не из контактов", "People Outside Contacts")
    case let .compare(left, operation, right, _):
        let titles: [EAComparison: String] = [.equal: eliteText(context, "равно", "is"), .notEqual: eliteText(context, "не равно", "is not"), .contains: eliteText(context, "содержит", "contains"), .notContains: eliteText(context, "не содержит", "does not contain"), .beginsWith: eliteText(context, "начинается с", "starts with"), .endsWith: eliteText(context, "заканчивается на", "ends with"), .greater: ">", .less: "<", .greaterOrEqual: "≥", .lessOrEqual: "≤"]
        return eaExpressionTitle(left, registry: session.registry) + " " + (titles[operation] ?? "=") + " " + eaExpressionTitle(right, registry: session.registry)
    case let .all(values): return values.isEmpty ? eliteText(context, "Всегда", "Always") : values.map { eaConditionSummary($0, session: session) }.joined(separator: eliteText(context, " и ", " and "))
    case let .any(values): return values.map { eaConditionSummary($0, session: session) }.joined(separator: eliteText(context, " или ", " or "))
    case let .not(value): return eliteText(context, "Не: ", "Not: ") + eaConditionSummary(value, session: session)
    }
}

private func eaBlockIconValue(_ block: EABlock) -> String? {
    guard block.component == "button.setIcon" || (block.component == "button.set" && block.parameters["property"] == .literal(.text("icon"))),
          case let .literal(.text(icon)) = block.parameters["value"] else { return nil }
    return icon
}

private func eaBlockSummary(_ block: EABlock, session: EliteAutomationEditorSession) -> String {
    if ["telegram.sendText", "telegram.reply"].contains(block.component) {
        guard let value = block.parameters["text"], value != .literal(.text("")), value != .interpolate([]) else { return eliteText(session.context, "Написать текст", "Write Message") }
        return eaParameterTitle("text", expression: value, session: session)
    }
    if block.component == "telegram.sendTemplate" {
        if case .literal(.text) = block.parameters["templateId"] { return eliteText(session.context, "Изменить сообщения", "Edit Messages") }
        return eliteText(session.context, "Выбрать шаблон", "Choose Message Template")
    }
    if let condition = block.condition, block.kind == .condition { return eaConditionSummary(condition, session: session) }
    if block.component == "anonymous.set", case let .literal(.bool(enabled)) = block.parameters["enabled"] {
        return enabled ? eliteText(session.context, "Включить", "Turn on") : eliteText(session.context, "Выключить", "Turn off")
    }
    if eaBlockIconValue(block) != nil {
        return eliteText(session.context, "Значок", "Icon")
    }
    let parameters = session.registry.descriptor(id: block.component)?.parameters ?? []
    if !parameters.isEmpty {
        return parameters.compactMap { parameter -> String? in
            guard let value = block.parameters[parameter.id] else { return nil }
            return eaParameterTitle(parameter.id, expression: value, session: session)
        }.joined(separator: " · ")
    }
    return block.parameters.keys.sorted().map { eaParameterTitle($0, expression: block.parameters[$0]!, session: session) }.joined(separator: " · ")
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
                let detail = eaBlockSummary(block, session: session)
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

private func eaControlBlocks(context: AccountContext) -> [(String, EABlock)] {
    [
        (eliteText(context, "Если — иначе", "If — Otherwise"), EABlock(kind: .condition, condition: .compare(.event("chatType"), .equal, .literal(.text("private")), caseSensitive: false))),
        (eliteText(context, "Повторить", "Repeat"), EABlock(kind: .repeatCount, parameters: ["count": .literal(.number(2))])),
        (eliteText(context, "Подождать", "Wait"), EABlock(kind: .wait, parameters: ["duration": .literal(.number(1))])),
        (eliteText(context, "Для каждого элемента", "For Each Item"), EABlock(kind: .forEach, parameters: ["list": .literal(.list([])), "item": .literal(.text("item"))])),
        (eliteText(context, "Изменить переменную", "Set Variable"), EABlock(kind: .setVariable, parameters: ["name": .literal(.text("Counter")), "value": .literal(.number(0)), "scope": .literal(.text("account"))])),
        (eliteText(context, "Запустить автоматизацию", "Run Automation"), EABlock(kind: .call)),
        (eliteText(context, "Случайное действие", "Random Action"), EABlock(kind: .random)),
        (eliteText(context, "Вернуть результат", "Return Result"), EABlock(kind: .returnValue, parameters: ["value": .variable("lastResult")])),
        (eliteText(context, "Остановить", "Stop"), EABlock(kind: .stop))
    ]
}

private func eaAddBlock(_ presenter: ViewController, session: EliteAutomationEditorSession, added: @escaping (EABlock) -> Void) {
    presenter.push(EliteAutomationCatalogController(context: session.context, store: session.store, kind: .action, editorSession: session, controlSelected: added) { descriptor in
        added(EABlock(kind: .action, component: descriptor.id, parameters: Dictionary(uniqueKeysWithValues: descriptor.parameters.filter { $0.defaultValue != .null }.map { ($0.id, .literal($0.defaultValue)) })))
    })
}

private final class EliteAutomationBlockController: EliteListController {
    private let session: EliteAutomationEditorSession
    private let blockId: String
    init(context: AccountContext, session: EliteAutomationEditorSession, blockId: String) {
        self.session = session; self.blockId = blockId
        super.init(context: context, title: session.block(blockId).map { eaBlockTitle($0, context: context, registry: session.registry) } ?? "")
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func secondaryNavigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Ещё", "More")), style: .regular, enabled: true, action: { [weak self] in self?.more() })
    }
    private func more() {
        guard let block = self.session.block(self.blockId) else { return }
        var actions: [(String, Bool, () -> Void)] = [
            (self.l("Дублировать", "Duplicate"), false, { [weak self] in guard let self else { return }; self.session.duplicateBlock(self.blockId); (self.navigationController as? NavigationController)?.filterController(self, animated: true) }),
            (self.l("Удалить", "Delete"), true, { [weak self] in guard let self else { return }; self.session.removeBlock(self.blockId); (self.navigationController as? NavigationController)?.filterController(self, animated: true) })
        ]
        if [.condition, .repeatCount, .forEach, .random].contains(block.kind) {
            actions.insert((block.collapsed ? self.l("Развернуть действия", "Expand Actions") : self.l("Свернуть действия", "Collapse Actions"), false, { [weak self] in guard let self else { return }; self.session.updateBlock(self.blockId) { $0.collapsed.toggle() }; self.reloadEntries() }), at: 0)
        }
        if let descriptor = self.session.registry.descriptor(id: block.component) {
            actions.insert((self.l("Когда работает", "Availability"), false, { [weak self] in guard let self else { return }; eliteAlert(self, context: self.context, title: descriptor.title, text: descriptor.availability.map { eaAvailability($0, context: self.context) }.joined(separator: "\n")) }), at: 0)
            let favorite = self.session.store.snapshot().favoriteComponents.contains(block.component)
            actions.insert((favorite ? self.l("Убрать из избранного", "Remove from Favorites") : self.l("В избранное", "Add to Favorites"), false, { [weak self] in
                guard let self else { return }
                do { try self.session.store.update { if favorite { $0.favoriteComponents.remove(block.component) } else { $0.favoriteComponents.insert(block.component) } } }
                catch { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить", "Could Not Save"), text: error.localizedDescription) }
            }), at: 0)
        }
        eliteActions(self, context: self.context, title: eaBlockTitle(block, context: self.context, registry: self.session.registry), actions: actions)
    }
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
        result.append(parameters.map { parameter in
            let value = block.parameters[parameter.id] ?? .literal(parameter.defaultValue)
            if parameter.id == "emoji", block.component == "telegram.emojiStatus.set", case let .literal(.reference(.emoji, id)) = value, let fileId = Int64(id) {
                return eliteAutomationEmojiStatusRow(context: self.context, fileId: fileId, action: { [weak self] in self?.editParameter(parameter, block: block) })
            }
            if block.component.hasPrefix("history.") && parameter.id == "lastDay" {
                let lastDay = value == .literal(.bool(true))
                return .action(self.l("Когда удалены", "Deleted"), lastDay ? self.l("За 24 часа", "Last 24 Hours") : self.l("За всё время", "Any Time"), { [weak self] in
                    self?.editParameter(parameter, block: block)
                })
            }
            if block.component.hasPrefix("history.") && parameter.id == "incoming" {
                let direction: String
                switch value {
                case .literal(.bool(true)): direction = self.l("Собеседника", "Incoming")
                case .literal(.bool(false)): direction = self.l("Мои", "Mine")
                case .literal(.null): direction = self.l("Все", "All")
                default: direction = eaParameterTitle(parameter.id, expression: value, session: self.session)
                }
                return .action(self.l("Чьи сообщения", "Messages From"), direction, { [weak self] in self?.editParameter(parameter, block: block) })
            }
            let title: String
            if parameter.id == "chat" && !parameter.required && value == .literal(.null) { title = self.l("Чат события", "Event Chat") }
            else if parameter.id == "buttonId" && value == .literal(.null) { title = self.l("Нажатая кнопка", "Pressed button") }
            else if parameter.id == "caption" && block.component == "telegram.sendMedia" && block.parameters[parameter.id] == nil { title = self.l("Сохранить исходную подпись", "Keep Original Caption") }
            else if parameter.id == "caption" && block.component == "telegram.sendMedia" && value == .literal(.text("")) { title = self.l("Без подписи", "No Caption") }
            else if parameter.id == "duration" && block.component == "telegram.emojiStatus.set" && block.parameters[parameter.id] == nil { title = self.l("Пока не изменю", "Until Changed") }
            else if parameter.id == "incoming" && (block.component == "telegram.latestMessage" || block.component.hasPrefix("history.")) && block.parameters[parameter.id] == nil { title = self.l("Любое сообщение", "Any Message") }
            else { title = value == .literal(.null) ? self.l("Выбрать", "Choose") : eaParameterTitle(parameter.id, expression: value, session: self.session) }
            let label: String
            switch (block.component, parameter.id) {
            case ("telegram.sendTemplate", "chat"), ("telegram.sendText", "chat"), ("telegram.reply", "chat"):
                label = self.l("Куда отправить", "Recipient")
            case ("telegram.sendTemplate", "templateId"): label = self.l("Шаблон сообщений", "Message Template")
            case ("telegram.sendText", "text"), ("telegram.reply", "text"): label = self.l("Текст сообщения", "Message Text")
            case ("telegram.reply", "message"): label = self.l("На какое сообщение", "Reply To")
            default: label = parameter.title
            }
            return .action(label, title, { [weak self] in self?.editParameter(parameter, block: block) })
        })
        if block.component == "telegram.latestMessage" {
            result.append([.info(self.l("Ищет в истории на этом устройстве. Сеть для поиска не используется. Если подходящего сообщения нет, результат пустой.", "Searches the history stored on this device without a network request. The result is empty if no matching message is available."))])
        }
        if block.kind == .condition {
            result.append([.action(self.l("Условие", "Condition"), "", { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: block.condition ?? .all([]), beforeBlockId: self.blockId) { [weak self] condition in
                    guard let self else { return }; self.session.updateBlock(self.blockId) { $0.condition = condition }
                })
            })])
        }
        if [.condition, .repeatCount, .forEach, .random].contains(block.kind) {
            result.append([.action(self.l("Действия внутри", "Actions Inside"), "\(block.children.count)", { [weak self] in guard let self else { return }; self.push(eaCanvas(context: self.context, session: self.session, parentId: self.blockId)) })])
        }
        if block.kind == .condition { result.append([.action(self.l("Иначе", "Otherwise"), "\(block.otherwise.count)", { [weak self] in guard let self else { return }; self.push(eaCanvas(context: self.context, session: self.session, parentId: self.blockId, otherwise: true)) })]) }
        if parameters.isEmpty && block.kind != .condition && block.children.isEmpty && block.otherwise.isEmpty {
            result.append([.info(self.l("Это действие готово к выполнению.", "This action is ready to run."))])
        }
        return result
    }
    private func editParameter(_ parameter: EAParameterDescriptor, block: EABlock) {
        let update: (EAExpression) -> Void = { [weak self] value in guard let self else { return }; self.session.updateBlock(self.blockId) { $0.parameters[parameter.id] = value }; self.reloadEntries() }
        if block.component.hasPrefix("history.") && parameter.id == "lastDay" {
            self.choices(self.l("Когда удалены", "Deleted"), labels: [self.l("За всё время", "Any Time"), self.l("За последние 24 часа", "Last 24 Hours")]) { update(.literal(.bool($0 == 1))) }
        } else if block.component == "presentation.warningLabel" && parameter.id == "label" {
            self.choices(self.l("Метка", "Label"), labels: [self.l("Без метки", "None"), "FAKE", "SCAM"]) { update(.literal(.text(["", "fake", "scam"][$0]))) }
        } else if parameter.id == "caption" && block.component == "telegram.sendMedia" {
            self.choices(parameter.title, labels: [self.l("Сохранить исходную подпись", "Keep Original Caption"), self.l("Своя подпись с переменными", "Custom Caption with Variables"), self.l("Без подписи", "No Caption")]) { [weak self] index in
                guard let self else { return }
                if index == 0 { self.session.updateBlock(self.blockId) { $0.parameters.removeValue(forKey: "caption") }; self.reloadEntries() }
                else if index == 2 { update(.literal(.text(""))) }
                else { self.push(EliteAutomationTextController(context: self.context, session: self.session, expression: block.parameters["caption"] ?? .literal(.text("")), beforeBlockId: self.blockId, updated: update)) }
            }
        } else if parameter.id == "duration" && block.component == "telegram.emojiStatus.set" {
            self.choices(parameter.title, labels: [self.l("Пока не изменю", "Until Changed"), self.l("15 минут", "15 Minutes"), self.l("1 час", "1 Hour"), self.l("8 часов", "8 Hours"), self.l("1 день", "1 Day"), self.l("Другое время", "Custom Duration")]) { [weak self] index in
                guard let self else { return }
                if index == 0 { self.session.updateBlock(self.blockId) { $0.parameters.removeValue(forKey: "duration") }; self.reloadEntries() }
                else if index < 5 { update(.literal(.number([900, 3600, 28800, 86400][index - 1]))) }
                else { self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: parameter.title, value: block.parameters[parameter.id] ?? .literal(.number(3600)), types: parameter.types, beforeBlockId: self.blockId, updated: update)) }
            }
        } else if parameter.id == "emoji" && block.component == "telegram.emojiStatus.set" {
            let current: Int64?
            if case let .literal(.reference(_, id)) = block.parameters[parameter.id] { current = Int64(id) } else { current = nil }
            eliteAutomationSelectEmojiStatus(self, context: self.context, currentFileId: current) { [weak self] emoji, duration in
                guard let self else { return }
                self.session.updateBlock(self.blockId) { value in
                    value.parameters["emoji"] = .literal(emoji)
                    if let duration { value.parameters["duration"] = .literal(.number(duration)) }
                    else { value.parameters.removeValue(forKey: "duration") }
                }
                self.reloadEntries()
            }
        } else if parameter.id == "templateId" {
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
        } else if parameter.id == "incoming" && (block.component == "telegram.latestMessage" || block.component.hasPrefix("history.")) {
            self.choices(parameter.title, labels: [self.l("Любое сообщение", "Any Message"), self.l("Только входящие", "Incoming Only"), self.l("Только мои", "My Messages Only")]) { [weak self] index in
                guard let self else { return }
                if index == 0 { self.session.updateBlock(self.blockId) { $0.parameters.removeValue(forKey: "incoming") }; self.reloadEntries() }
                else { update(.literal(.bool(index == 1))) }
            }
        } else if parameter.id == "colors" && ["presentation.set", "presentation.scopeGradient"].contains(block.component) {
            var colors: [UInt32] = []
            if case let .literal(.list(values)) = block.parameters[parameter.id] { colors = values.compactMap { $0.string.flatMap { UInt32($0.dropFirst(), radix: 16) } } }
            let picker = AvatarBackgroundPickerController(context: self.context, title: self.l("Цвета фона", "Background Colors"), colors: colors) { selected in
                update(.literal(.list(selected.map { .reference(type: .color, id: eaColorText($0)) })))
            }
            self.present(UINavigationController(rootViewController: picker), animated: true)
        } else if parameter.id == "gradient" && ["presentation.set", "presentation.scopeGradient"].contains(block.component) {
            self.choices(parameter.title, labels: ["Aurora", self.l("Рассвет", "Sunrise"), self.l("Полночь", "Midnight"), self.l("Радуга", "Rainbow")]) { [weak self] index in
                guard let self else { return }
                self.session.updateBlock(self.blockId) {
                    $0.parameters["gradient"] = .literal(.text(["aurora", "sunrise", "midnight", "rainbow"][index]))
                    $0.parameters.removeValue(forKey: "colors")
                }
                self.reloadEntries()
            }
        } else if parameter.id == "animation" && ["presentation.set", "presentation.scopeGradient"].contains(block.component) {
            var preview = EliteAvatarGradientAnimation()
            if case let .literal(.text(preset)) = block.parameters["preset"] { preview = .preset(preset) }
            if case let .literal(.text(mode)) = block.parameters["animation"], let mode = EliteAvatarGradientAnimation.Mode(rawValue: mode) { preview.mode = mode }
            self.chooseAvatarMotion(preview) { update(.literal(.text($0.rawValue))) }
        } else if parameter.id == "value" && block.component == "button.setIcon" {
            self.push(EliteAutomationIconController(context: self.context) { update(.literal(.text($0))) })
        } else if parameter.id == "value" && ["button.setColor", "button.setBackground"].contains(block.component) {
            self.push(EliteAutomationColorController(context: self.context, color: 0x2481cc) { update(.literal(.text(eaColorText($0)))) })
        } else if parameter.id == "value" && block.component == "button.animate" {
            self.choices(parameter.title, labels: [self.l("Пульсация", "Pulse"), self.l("Подпрыгивание", "Bounce"), self.l("Покачивание", "Shake")]) { update(.literal(.text(["pulse", "bounce", "shake"][$0]))) }
        } else if parameter.id == "value" && block.component == "button.set", case let .literal(.text(property)) = block.parameters["property"] {
            switch property {
            case "state": self.choices(parameter.title, labels: EAButtonState.allCases.map { $0.rawValue.capitalized }) { update(.literal(.text(EAButtonState.allCases[$0].rawValue))) }
            case "icon": self.push(EliteAutomationIconController(context: self.context) { update(.literal(.text($0))) })
            case "color", "background": self.push(EliteAutomationColorController(context: self.context, color: 0x2481cc) { update(.literal(.text(eaColorText($0)))) })
            case "visible", "enabled": self.choices(parameter.title, labels: [self.l("Да", "Yes"), self.l("Нет", "No")]) { update(.literal(.bool($0 == 0))) }
            default: self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: parameter.title, value: block.parameters[parameter.id] ?? .literal(parameter.defaultValue), types: property == "gradient" ? [.list] : property == "opacity" ? [.number] : [.text], beforeBlockId: self.blockId, updated: update))
            }
        } else if parameter.id == "property" && block.component == "button.set" {
            let values = ["title", "icon", "color", "background", "gradient", "badge", "visible", "enabled", "state", "opacity"]
            self.choices(parameter.title, labels: [self.l("Название", "Title"), self.l("Значок", "Icon"), self.l("Цвет", "Color"), self.l("Фон", "Background"), self.l("Градиент", "Gradient"), self.l("Счётчик", "Badge"), self.l("Видимость", "Visibility"), self.l("Доступность", "Enabled"), self.l("Состояние", "State"), self.l("Непрозрачность", "Opacity")]) { update(.literal(.text(values[$0]))) }
        } else {
            self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: parameter.title, value: block.parameters[parameter.id] ?? .literal(parameter.defaultValue), types: parameter.types, beforeBlockId: self.blockId, updated: update))
        }
    }
}

final class EliteAutomationConditionController: EliteListController {
    private let session: EliteAutomationEditorSession
    private var condition: EACondition
    private let beforeBlockId: String?
    private let updated: (EACondition) -> Void
    init(context: AccountContext, session: EliteAutomationEditorSession, condition: EACondition, beforeBlockId: String? = nil, updated: @escaping (EACondition) -> Void) {
        self.session = session; self.condition = condition; self.beforeBlockId = beforeBlockId; self.updated = updated
        super.init(context: context, title: eliteText(context, "Условия", "Conditions"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func set(_ condition: EACondition) { self.condition = condition; self.updated(condition); self.reloadEntries() }
    override func sections() -> [[EliteRow]] {
        if eaEditorTimeRange(self.condition) != nil {
            return [[.action(self.l("Время суток", "Time of Day"), eaConditionSummary(self.condition, session: self.session), { [weak self] in self?.timeRange(append: false) })],
                [.action(self.l("Объединить с другим условием", "Combine with Another Condition"), "", { [weak self] in guard let self else { return }; self.set(.all([self.condition])) }),
                 .action(self.l("Сбросить ограничения", "Clear Conditions"), "", { [weak self] in self?.set(.all([])) })]]
        }
        if case let .all(values) = self.condition, values.isEmpty {
            return [[.header(self.l("Что проверить", "What to Check")),
                .action(self.l("Люди и чаты", "People and Chats"), self.l("Контакты, боты или выбранные собеседники", "Contacts, bots or selected people"), { [weak self] in self?.audience() }),
                .action(self.l("Текст сообщения", "Message Text"), self.l("Содержит слово или фразу", "Contains a word or phrase"), { [weak self] in self?.set(.compare(.event("text"), .contains, .literal(.text("")), caseSensitive: false)) }),
                .action(self.l("Тип чата", "Chat Type"), self.l("Личный чат, группа или канал", "Private chat, group or channel"), { [weak self] in self?.set(.compare(.event("chatType"), .equal, .literal(.text("private")), caseSensitive: false)) }),
                .action(self.l("У собеседника нет фото", "Chat Has No Profile Photo"), "", { [weak self] in self?.set(.compare(.event("hasProfilePhoto"), .equal, .literal(.bool(false)), caseSensitive: false)) }),
                .action(self.l("Время суток", "Time of Day"), self.l("Утро, вечер или свой диапазон", "Morning, evening or a custom range"), { [weak self] in self?.timeRange(append: false) }),
                .action(self.l("Не отправлять прочтения", "DONT SEND READ RECEIPTS"), self.l("Включено или выключено", "On or off"), { [weak self] in self?.set(.compare(.variable("anonymous"), .equal, .literal(.bool(true)), caseSensitive: false)) }),
                .action(self.l("Сравнить другие значения", "Compare Other Values"), self.l("Время, переменная или результат действия", "Time, a variable or an action result"), { [weak self] in self?.set(.compare(.variable("currentTime"), .greater, .literal(.date(Date().timeIntervalSince1970)), caseSensitive: false)) })]]
        }
        var rows: [EliteRow] = []
        switch self.condition {
        case let .compare(left, operation, right, sensitive):
            rows = [
                .action(self.l("Значение", "Value"), eaExpressionTitle(left, registry: self.session.registry), { [weak self] in guard let self else { return }; self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("Значение", "Value"), value: left, types: [.any], beforeBlockId: self.beforeBlockId) { [weak self] value in self?.set(.compare(value, operation, right, caseSensitive: sensitive)) }) }),
                .action(self.l("Сравнение", "Comparison"), self.comparisonTitle(operation), { [weak self] in guard let self else { return }; self.choices(self.l("Сравнение", "Comparison"), labels: EAComparison.allCases.map(self.comparisonTitle)) { [weak self] index in self?.set(.compare(left, EAComparison.allCases[index], right, caseSensitive: sensitive)) } }),
                .action(self.l("С чем сравнить", "Compare With"), eaExpressionTitle(right, registry: self.session.registry), { [weak self] in self?.editRight(left: left, operation: operation, right: right, sensitive: sensitive) }),
                .toggle(self.l("Учитывать регистр", "Case Sensitive"), sensitive, { [weak self] value in self?.set(.compare(left, operation, right, caseSensitive: value)) })]
        case let .all(conditions), let .any(conditions):
            let all: Bool
            if case .all = self.condition { all = true } else { all = false }
            rows = [.action(self.l("Совпадение", "Match"), all ? self.l("Все условия (И)", "All Conditions (AND)") : self.l("Любое условие (ИЛИ)", "Any Condition (OR)"), { [weak self] in self?.set(all ? .any(conditions) : .all(conditions)) })]
            rows += conditions.enumerated().map { index, condition in
                .action(eaConditionSummary(condition, session: self.session), "", { [weak self] in
                    guard let self else { return }
                    self.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: condition, beforeBlockId: self.beforeBlockId) { [weak self] value in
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
            rows = [.info(self.l("Условие должно быть ложным", "The condition must be false")), .action(self.l("Условие", "Condition"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: condition, beforeBlockId: self.beforeBlockId) { [weak self] in self?.set(.not($0)) }) })]
        }
        return [[.action(self.l("Добавить фильтр аудитории", "Add an Audience Filter"), "", { [weak self] in self?.audience() }), .action(self.l("Добавить время суток", "Add a Time of Day Condition"), "", { [weak self] in self?.timeRange(append: true) })], rows, [.action(self.l("Объединить с другим условием", "Combine with Another Condition"), "", { [weak self] in guard let self else { return }; self.set(.all([self.condition])) }),
            .action(self.l("Инвертировать (НЕ)", "Invert (NOT)"), "", { [weak self] in guard let self else { return }; if case let .not(value) = self.condition { self.set(value) } else { self.set(.not(self.condition)) } }),
            .action(self.l("Новое сравнение", "New Comparison"), "", { [weak self] in self?.set(.compare(.event("chatType"), .equal, .literal(.text("private")), caseSensitive: false)) }),
            .action(self.l("Сбросить ограничения", "Clear Conditions"), "", { [weak self] in self?.set(.all([])) })]]
    }
    private func timeRange(append: Bool) {
        self.push(EliteAutomationTimeRangeController(context: self.context, condition: append ? nil : self.condition) { [weak self] condition in
            guard let self else { return }
            if append { self.addCondition(condition) } else { self.set(condition) }
        })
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
            self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("С чем сравнить", "Compare With"), value: right, types: [eaExpressionType(left, session: self.session)], beforeBlockId: self.beforeBlockId, updated: update))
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
