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
    private struct SearchTag: ItemListItemTag {
        func isEqual(to other: ItemListItemTag) -> Bool { other is SearchTag }
    }
    private let focusSearch: Bool
    private var appearedWithSearch = false
    override var initialFocusTag: ItemListItemTag? { self.appearedWithSearch ? SearchTag() : nil }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if self.focusSearch && !self.appearedWithSearch { self.appearedWithSearch = true; self.reloadEntries() }
    }
    private let inputType: EAValueType?
    private let selected: (EAComponentDescriptor) -> Void
    private let controlSelected: ((EABlock) -> Void)?
    private var query = ""
    private var category: String?
    private var advanced = false
    private let editorSession: EliteAutomationEditorSession?
    private weak var parentCatalog: EliteAutomationCatalogController?
    init(context: AccountContext, store: EAStore, kind: EAComponentKind, focusSearch: Bool = false, inputType: EAValueType? = nil, category: String? = nil, editorSession: EliteAutomationEditorSession? = nil, controlSelected: ((EABlock) -> Void)? = nil, selected: @escaping (EAComponentDescriptor) -> Void) {
        self.focusSearch = focusSearch
        self.store = store; self.kind = kind; self.inputType = inputType; self.selected = selected; self.controlSelected = controlSelected
        self.category = category
        self.editorSession = editorSession
        let title = kind == .transformation ? eliteText(context, "Преобразовать значение", "Transform Value") : eliteText(context, "Добавить действие", "Add Action")
        super.init(context: context, title: category.map { eaCategoryTitle($0, context: context) } ?? title)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func icon(_ category: String, action: String = "") -> UIImage? {
        let symbol = eaComponentIcon(category, action: action)
        let color: UInt32
        switch category.lowercased() {
        case "telegram", "messages", "chats": color = 0x2481cc
        case "elite", "buttons": color = 0x7653c6
        case "text", "appearance", "avatars": color = 0xb14487
        case "date", "time", "automation", "logic": color = 0xb56e20
        default: color = 0x347f7a
        }
        return eaAutomationIcon(name: symbol, color: color)
    }
    override func sections() -> [[EliteRow]] {
        let registry = self.context.engine.automations.registry
        let all = registry.components(kind: self.kind).filter { descriptor in
            guard let inputType = self.inputType, inputType != .any else { return true }
            return descriptor.inputTypes.contains(.any) || descriptor.inputTypes.contains(inputType)
        }
        let state = self.store.snapshot()
        let entries = all.filter { (self.category == nil || $0.category == self.category) && (self.query.isEmpty || (eaEditorComponentTitle($0, context: self.context) + " " + $0.title + " " + eaCategoryTitle($0.category, context: self.context) + " " + $0.category).localizedCaseInsensitiveContains(self.query)) }
        func row(_ descriptor: EAComponentDescriptor, section: ItemListSectionId) -> EliteRow {
            let icon = self.icon(descriptor.category, action: descriptor.id)
            return .custom { [weak self] data in
                ItemListDisclosureItem(presentationData: data, icon: icon, title: self.map { eaEditorComponentTitle(descriptor, context: $0.context) } ?? descriptor.title, label: "", sectionId: section, style: .blocks, disclosureStyle: .none, action: { [weak self] in self?.choose(descriptor) })
            }
        }
        let prompt = self.kind == .transformation ? self.l("Найти преобразование", "Find a Transformation") : self.l("Найти действие", "Find an Action")
        let currentQuery = self.query
        var result: [[EliteRow]] = [[.custom { [weak self] data in
            ItemListSingleLineInputItem(presentationData: data, title: NSAttributedString(string: ""), text: currentQuery, placeholder: prompt, type: .regular(capitalization: false, autocorrection: false), returnKeyType: .done, clearType: .onFocus, tag: SearchTag(), sectionId: 0, textUpdated: { [weak self] value in
                self?.query = value; self?.reloadEntries()
            }, action: { [weak self] in self?.view.endEditing(true) })
        }]]
        if self.kind == .action, self.query.isEmpty, self.category == nil {
            var shown = Set<String>()
            func group(_ title: String, _ descriptors: [EAComponentDescriptor]) {
                let unique = descriptors.filter { shown.insert($0.id).inserted }
                let section = ItemListSectionId(result.count)
                if !unique.isEmpty { result.append([.header(title)] + unique.map { row($0, section: section) }) }
            }
            group(self.l("Избранное", "Favorites"), all.filter { state.favoriteComponents.contains($0.id) })
            let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
            group(self.l("Недавние", "Recent"), Array(state.recentComponents.compactMap { byId[$0] }.prefix(4)))
            group(self.l("Частые действия", "Common Actions"), ["telegram.sendText", "telegram.sendTemplate", "anonymous.toggle", "button.setIcon"].compactMap { byId[$0] })
            let categories = Set(all.map(\.category)).sorted { eaCategoryTitle($0, context: self.context).localizedCaseInsensitiveCompare(eaCategoryTitle($1, context: self.context)) == .orderedAscending }
            let categorySection = ItemListSectionId(result.count)
            result.append([.header(self.l("Категории", "Categories"))] + categories.map { category in
                .custom { [weak self] data in
                    ItemListDisclosureItem(presentationData: data, icon: self?.icon(category), title: self.map { eaCategoryTitle(category, context: $0.context) } ?? category, label: "", sectionId: categorySection, style: .blocks, action: { [weak self] in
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
                let section = ItemListSectionId(result.count)
                result.append(header + entries.filter { $0.category == category }.map { row($0, section: section) })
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
        self.viewIfLoaded?.endEditing(true)
        self.parentCatalog?.viewIfLoaded?.endEditing(true)
        guard let navigation = self.navigationController as? NavigationController else { return }
        navigation.setViewControllers(navigation.viewControllers.filter { $0 !== self && $0 !== self.parentCatalog }, animated: animated)
    }

    private func choose(_ descriptor: EAComponentDescriptor) {
        self.viewIfLoaded?.endEditing(true)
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

private func eaComponentIcon(_ category: String, action: String = "") -> String {
    switch action {
    case "telegram.sendText": return "paperplane.fill"
    case "telegram.reply": return "arrowshape.turn.up.left.fill"
    case "telegram.forward": return "arrowshape.turn.up.right.fill"
    case "telegram.sendTemplate": return "photo.on.rectangle"
    case "telegram.editOwn": return "pencil"
    case "telegram.deleteOwn", "history.purgeDeleted": return "trash.fill"
    case "telegram.archive": return "archivebox.fill"
    case "telegram.read": return "envelope.open.fill"
    case "telegram.mute": return "bell.slash.fill"
    case "telegram.pin": return "pin.fill"
    case "telegram.react": return "hand.thumbsup.fill"
    case "local.sound": return "speaker.wave.2.fill"
    case "local.clipboard": return "doc.on.clipboard"
    case "local.haptic": return "waveform"
    case "local.askText": return "keyboard"
    case "local.alert": return "text.bubble.fill"
    case "local.confirm": return "questionmark.circle.fill"
    case "elite.setting.get", "elite.setting.set": return "switch.2"
    default: break
    }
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

func eaUsesIncomingSender(_ trigger: String) -> Bool {
    eaIncomingTypes.contains { $0.id == trigger } || ["message.mentioned", "message.replyReceived", "message.link"].contains(trigger)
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
    private let rootParent: String?
    private let rootOtherwise: Bool
    private var blockEntries: [Int: String] = [:]
    private var filtersExpanded = true
    private var peerLookups = Set<String>()
    private var openBranch: (id: String, otherwise: Bool)?

    init(context: AccountContext, session: EliteAutomationEditorSession, rootParent: String? = nil, rootOtherwise: Bool = false) {
        self.context = context; self.session = session
        self.rootParent = rootParent
        self.rootOtherwise = rootOtherwise
    }

    func sections(presenter: EliteListController, includeTrigger: Bool = true, showsAddAction: Bool = true) -> [[EliteRow]] {
        self.blockEntries = [:]
        let document = self.session.document
        var sections: [[EliteRow]] = []
        if includeTrigger {
            sections.append([self.triggerRow(presenter: presenter)])
        } else if self.rootParent == nil, let condition = document.condition {
            sections.append([.action(presenter.l("Условие для этого жеста", "Gesture Condition"), eaConditionSummary(condition, session: self.session), { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                if EAAudience.recognize(condition) != nil {
                    self.chooseAudience(replacing: [], presenter: presenter, forChats: true)
                } else { self.editCondition(from: presenter, forChats: true) }
            })])
        }
        var rows: [EliteRow] = []
        let offset = sections.reduce(0) { $0 + $1.count }
        func append(_ blocks: [EABlock], depth: Int, isOtherwise: Bool = false) {
            for (index, block) in blocks.enumerated() {
                let role = isOtherwise && index == 0 ? presenter.l("Иначе", "Otherwise") : block.kind == .condition ? presenter.l("Условие", "Condition") : nil
                let category = self.session.registry.descriptor(id: block.component)?.category ?? ""
                let symbol = block.component == "button.set" ? "hand.tap.fill" : block.component.hasPrefix("anonymous.") ? "eye.slash.fill" : eaComponentIcon(category, action: block.component)
                let row = EliteAutomationCanvasRow(id: block.id, title: eaBlockTitle(block, context: self.context, registry: self.session.registry), detail: eaBlockSummary(block, session: self.session), icon: block.kind == .condition ? "arrow.triangle.branch" : block.kind == .repeatCount || block.kind == .forEach ? "repeat" : symbol, color: block.kind == .condition ? 0xe59a24 : eaColor(document.color), depth: depth, role: role, valueIcon: eaBlockIconValue(block))
                self.blockEntries[offset + rows.count] = block.id
                if ["telegram.sendText", "telegram.reply", "telegram.sendTemplate", "local.alert"].contains(block.component) {
                    rows.append(self.sendRow(block, depth: depth, role: role, presenter: presenter))
                } else {
                    rows.append(.custom { [weak presenter] data in
                        EliteAutomationBlockItem(presentation: data, row: row, editValue: presenter.flatMap { self.valueEditor(block, presenter: $0) }, action: { [weak presenter] in presenter?.push(EliteAutomationBlockController(context: self.context, session: self.session, blockId: block.id)) })
                    })
                }
                if !block.collapsed {
                    append(block.children, depth: depth + 1)
                    if [.condition, .repeatCount, .forEach, .random].contains(block.kind) {
                        rows.append(self.insertionRow(in: block, otherwise: false, depth: depth + 1, presenter: presenter))
                    }
                    append(block.otherwise, depth: depth + 1, isOtherwise: true)
                    if block.kind == .condition {
                        rows.append(self.insertionRow(in: block, otherwise: true, depth: depth + 1, presenter: presenter))
                    }
                }
            }
        }
        if let rootParent = self.rootParent {
            guard let parent = self.session.block(rootParent) else { return [] }
            append(self.rootOtherwise ? parent.otherwise : parent.children, depth: 0)
        } else {
            append(document.blocks, depth: 0)
        }
        if !document.trigger.isEmpty || showsAddAction {
            rows.append(self.quickActions(parent: self.rootParent, otherwise: self.rootOtherwise, depth: 0, includeSearch: showsAddAction, presenter: presenter))
        }
        if !rows.isEmpty { sections.append(rows) }
        return sections
    }

    private func valueEditor(_ block: EABlock, presenter: EliteListController) -> (() -> Void)? {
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

    func addAction(from presenter: EliteListController) { self.addAction(from: presenter, parent: self.rootParent, otherwise: self.rootOtherwise) }

    func searchActions(from presenter: EliteListController) { self.addAction(from: presenter, parent: self.rootParent, otherwise: self.rootOtherwise, focusSearch: true) }

    private func insertionRow(in block: EABlock, otherwise: Bool, depth: Int, presenter: EliteListController) -> EliteRow {
        if self.openBranch?.id == block.id, self.openBranch?.otherwise == otherwise {
            return self.quickActions(parent: block.id, otherwise: otherwise, depth: depth, includeSearch: true, presenter: presenter)
        }
        let title = block.kind == .condition
            ? (otherwise ? presenter.l("Добавить в «Иначе»", "Add to Otherwise") : presenter.l("Добавить в «Если»", "Add to If"))
            : presenter.l("Добавить в блок", "Add Inside Block")
        let button = EASentencePart.command("plus.circle", title, { [weak self, weak presenter] in
            self?.openBranch = (block.id, otherwise)
            presenter?.reloadEntries()
        })
        return .custom { data in EASentenceItem(data: data, lines: [[button]], depth: depth, icon: nil) }
    }

    private func quickActions(parent: String?, otherwise: Bool, depth: Int, includeSearch: Bool, presenter: EliteListController) -> EliteRow {
        let trigger = self.session.document.trigger
        let suggestions = EAEditorQuickAction.suggestions(for: trigger, incomingMessage: eaUsesIncomingSender(trigger))
        var commands: [EASentencePart] = []
        for suggestion in suggestions where self.session.registry.descriptor(id: suggestion.component) != nil {
            let name: String
            let title: String
            switch suggestion {
            case .reply: name = "arrowshape.turn.up.left.fill"; title = presenter.l("Ответить", "Reply")
            case .send: name = "paperplane.fill"; title = presenter.l("Отправить сообщение", "Send Message")
            case .saveToSavedMessages: name = "bookmark.fill"; title = presenter.l("В избранное", "Send to Saved Messages")
            case .hideReadReceiptsInChat: name = "eye.slash.fill"; title = presenter.l("Скрыть прочтения до выхода", "Hide Reads Until I Leave")
            case .haptic: name = "waveform"; title = presenter.l("Вибрация", "Vibrate")
            case .showText: name = "text.bubble.fill"; title = presenter.l("Показать текст", "Show Text")
            }
            commands.append(.command(name, title, { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                self.insert(suggestion.makeBlock(), parent: parent, otherwise: otherwise, presenter: presenter, focusText: true)
            }))
        }
        if includeSearch || commands.isEmpty {
            commands.append(.command("magnifyingglass", presenter.l("Все действия", "All Actions"), { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                self.addAction(from: presenter, parent: parent, otherwise: otherwise, focusSearch: true)
            }))
        }
        return .custom { data in EASentenceItem(data: data, lines: [commands], depth: depth, icon: nil) }
    }

    private func insert(_ block: EABlock, parent: String?, otherwise: Bool, presenter: EliteListController, focusText: Bool) {
        guard self.session.appendBlock(block, parentId: parent, otherwise: otherwise) else { return }
        self.openBranch = nil
        if focusText, ["telegram.sendText", "telegram.reply", "local.alert"].contains(block.component) {
            presenter.resumeInput(afterSelecting: EAMessageFieldTag.request(block.id), selection: NSRange(location: 0, length: 0))
        } else { presenter.reloadEntries() }
    }

    private func addAction(from presenter: EliteListController, parent: String?, otherwise: Bool, focusSearch: Bool = false) {
        eaAddBlock(presenter, session: self.session, focusSearch: focusSearch) { [weak self, weak presenter] block in
            guard let self, let presenter else { return }
            self.insert(block, parent: parent, otherwise: otherwise, presenter: presenter, focusText: false)
        }
    }
    func editCondition(from presenter: EliteListController, forChats: Bool = false) {
        presenter.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: self.session.document.condition ?? .all([]), forChats: forChats) { [weak self, weak presenter] condition in
            self?.session.change { document in
                if case let .all(values) = condition, values.isEmpty { document.condition = nil } else { document.condition = condition }
            }
            presenter?.reloadEntries()
        })
    }
    private func editTrigger(from presenter: EliteListController) {
        presenter.push(EliteAutomationEventPicker(context: self.context) { [weak self, weak presenter] picker, event, navigation in
            guard let self, let presenter else { return }
            self.session.change { document in
                if document.trigger.isEmpty, document.name == presenter.l("Новая автоматизация", "New Automation") {
                    document.name = event.title
                }
                document.trigger = event.id
            }
            presenter.reloadEntries()
            navigation.filterController(picker, animated: true)
        })
    }
}


private extension EliteAutomationWorkflowEditor {
    func lookupTitle(_ id: String, presenter: EliteListController) {
        guard self.session.peerTitles[id] == nil, let peerId = Int64(id), self.peerLookups.insert(id).inserted else { return }
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id(peerId)))
        |> deliverOnMainQueue).startStandalone(next: { [weak self, weak presenter] peer in
            guard let self, let peer, !peer.debugDisplayTitle.isEmpty else { return }
            self.session.peerTitles[id] = peer.debugDisplayTitle
            presenter?.reloadEntries()
        })
    }

    func triggerRow(presenter: EliteListController) -> EliteRow {
        let document = self.session.document
        let choose: () -> Void = { [weak self, weak presenter] in
            guard let self, let presenter else { return }; self.editTrigger(from: presenter)
        }
        let descriptor = self.session.registry.descriptor(id: document.trigger)
        let language = self.context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }
        let event = descriptor.map { EATriggerCatalog.entry(for: $0, languageCode: language) }
        let label: String
        if document.trigger == "message.received" { label = presenter.l("Когда я получаю сообщение", "When I receive a message") }
        else if let event { label = event.title }
        else { label = presenter.l("Выбрать событие", "Choose an Event") }
        var head: [EASentencePart] = [.words(label, choose)]
        if event != nil {
            let name = self.filtersExpanded ? "chevron.down.circle" : "chevron.right.circle"
            let toggle: () -> Void = { [weak self, weak presenter] in
                self?.filtersExpanded.toggle()
                presenter?.reloadEntries()
            }
            head.append(.symbol(name, presenter.l("Показать или свернуть фильтры", "Show or Collapse Filters"), toggle))
        }
        var lines = [head]
        if event != nil && self.filtersExpanded {
            if let subtype = eaIncomingTypes.dropFirst().first(where: { $0.id == document.trigger }) {
                lines.append([.words(presenter.l("Тип сообщения", "Message Type"), nil), .chip(presenter.l(subtype.ru, subtype.en), { [weak self, weak presenter] in
                    guard let self, let presenter else { return }; self.chooseMessageType(presenter)
                })])
            }
            var hasSenderField = false
            func appendRule(_ rule: EACondition, path: [Int]) {
                if rule.eaSenderId != nil { hasSenderField = true }
                lines.append(self.filterLine(rule, path: path, presenter: presenter))
            }
            if let condition = document.condition, condition != .all([]) {
                if case let .all(rules) = condition, !rules.isEmpty, EAAudience.recognize(condition) == nil, eaEditorTimeRange(condition) == nil {
                    for (index, rule) in rules.enumerated() { appendRule(rule, path: [index]) }
                } else { appendRule(condition, path: []) }
            }
            if document.trigger == "schedule.due" {
                lines.append([.chip(presenter.l("Время и повторение", "Time and Repeat"), { [weak self, weak presenter] in
                    guard let self, let presenter else { return }
                    presenter.push(EliteAutomationScheduleController(context: self.context, session: self.session))
                })])
            }
            var filters: [EASentencePart] = []
            if !hasSenderField && eaUsesIncomingSender(document.trigger) {
                let isUnrestricted = document.condition == nil || document.condition == .all([])
                let title = isUnrestricted ? presenter.l("От кого · Любой", "From · Anyone") : presenter.l("Выбрать отправителя", "Choose Sender")
                filters.append(.command("person.crop.circle", title, { [weak self, weak presenter] in
                    guard let self, let presenter else { return }; self.chooseSender(at: nil, presenter: presenter)
                }))
            }
            let filterTitle = eaUsesIncomingSender(document.trigger) ? presenter.l("Ещё фильтры", "More Filters") : presenter.l("Добавить фильтр", "Add Filter")
            filters.append(.command("plus.circle", filterTitle, { [weak self, weak presenter] in
                guard let self, let presenter else { return }; self.addFilter(presenter)
            }))
            lines.append(filters)
        }
        let trailing: EASentencePart? = event == nil ? nil : .symbol("xmark.circle.fill", presenter.l("Убрать событие", "Remove Event"), { [weak self, weak presenter] in
            self?.session.change { $0.trigger = ""; $0.condition = nil }
            presenter?.reloadEntries()
        })
        return .custom { data in EASentenceItem(data: data, lines: lines, icon: event?.icon ?? "bolt.fill", trailing: trailing) }
    }

    func updateFilter(at path: [Int]?, value: EACondition?, presenter: EliteListController) {
        self.session.change { document in
            let new: EACondition?
            if let path {
                new = document.condition?.eaReplacingEditorRule(at: path[...], with: value)
            } else if let previous = document.condition, let value {
                if case let .all(items) = previous, EAAudience.recognize(previous) == nil, eaEditorTimeRange(previous) == nil {
                    new = .all(items + [value])
                } else { new = .all([previous, value]) }
            } else { new = value ?? document.condition }
            document.condition = new == .all([]) ? nil : new
        }
        presenter.reloadEntries()
    }

    func chooseMessageType(_ presenter: EliteListController) {
        let available = eaIncomingTypes.filter { self.session.registry.descriptor(id: $0.id) != nil }
        let labels = available.map { type in
            presenter.l(type.ru, type.en) + (self.session.document.trigger == type.id ? " ✓" : "")
        }
        presenter.choices(presenter.l("Тип сообщения", "Message Type"), labels: labels) { [weak self, weak presenter] index in
            self?.session.change { $0.trigger = available[index].id }; presenter?.reloadEntries()
        }
    }

    func chooseSender(at path: [Int]?, presenter: EliteListController) {
        eliteAutomationSelectPeer(presenter, context: self.context, filter: [.onlyPrivateChats, .excludeSecretChats]) { [weak self, weak presenter] peer in
            guard let self, let presenter, case .user = peer else { return }
            let id = String(peer.id.toInt64())
            self.session.peerTitles[id] = peer.debugDisplayTitle
            self.updateFilter(at: path, value: .compare(.event("sender"), .equal, .literal(.reference(type: .user, id: id)), caseSensitive: false), presenter: presenter)
        }
    }

    func chooseAudience(replacing path: [Int]?, rule: EACondition? = nil, presenter: EliteListController, forChats: Bool) {
        eaChooseAudience(presenter, title: presenter.l("Люди и чаты", "People and Chats"), condition: rule ?? (path == [] ? self.session.document.condition : nil), forChats: forChats) { [weak self, weak presenter] value in
            guard let self, let presenter else { return }; self.updateFilter(at: path, value: value, presenter: presenter)
        }
    }

    func filterLine(_ rule: EACondition, path: [Int], presenter: EliteListController) -> [EASentencePart] {
        let edit: () -> Void
        let title: String
        let value: String
        if let id = rule.eaSenderId {
            title = presenter.l("От кого", "From")
            self.lookupTitle(id, presenter: presenter)
            value = self.session.peerTitles[id] ?? presenter.l("Выбранный человек", "Selected Person")
            edit = { [weak self, weak presenter] in guard let self, let presenter else { return }; self.chooseSender(at: path, presenter: presenter) }
        } else if case let .compare(.event("text"), .contains, .literal(.text(needle)), sensitive) = rule {
            title = presenter.l("Текст содержит", "Message contains")
            value = needle
            edit = { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                self.editTextFilter(needle, caseSensitive: sensitive, path: path, presenter: presenter)
            }
        } else if let audience = eaAudienceTitle(rule, context: self.context, forChats: !eaUsesIncomingSender(self.session.document.trigger)) {
            title = presenter.l("Аудитория", "Audience")
            value = audience
            edit = { [weak self, weak presenter] in guard let self, let presenter else { return }; self.chooseAudience(replacing: path, rule: rule, presenter: presenter, forChats: !eaUsesIncomingSender(self.session.document.trigger)) }
        } else {
            title = presenter.l("Если", "If")
            value = eaConditionSummary(rule, session: self.session)
            edit = { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                if case .compare = rule {
                    presenter.push(EliteAutomationComparisonController(context: self.context, session: self.session, condition: rule, beforeBlockId: nil) { [weak self, weak presenter] replacement in
                        guard let self, let presenter else { return }
                        self.updateFilter(at: path, value: replacement, presenter: presenter)
                    })
                } else {
                    self.editCondition(from: presenter, forChats: !eaUsesIncomingSender(self.session.document.trigger))
                }
            }
        }
        return [.words(title, edit), .chip(value, edit), .symbol("minus.circle", presenter.l("Удалить фильтр", "Remove Filter"), { [weak self, weak presenter] in
            guard let self, let presenter else { return }; self.updateFilter(at: path, value: nil, presenter: presenter)
        })]
    }

    func editTextFilter(_ initial: String, caseSensitive: Bool, path: [Int]?, presenter: EliteListController) {
        eliteAutomationEditText(presenter, context: self.context, title: presenter.l("Текст содержит", "Message Contains"), value: initial) { [weak self, weak presenter] text in
            guard let self, let presenter, !text.isEmpty else { return }
            self.updateFilter(at: path, value: .compare(.event("text"), .contains, .literal(.text(text)), caseSensitive: caseSensitive), presenter: presenter)
        }
    }

    func addFilter(_ presenter: EliteListController) {
        let trigger = self.session.document.trigger
        var actions: [(String, Bool, () -> Void)] = []
        if eaEditorEventHasChat(trigger) {
            actions.append((presenter.l("Люди и чаты", "People and Chats"), false, { [weak self, weak presenter] in guard let self, let presenter else { return }; self.chooseAudience(replacing: nil, presenter: presenter, forChats: !eaUsesIncomingSender(trigger)) }))
        }
        if trigger == "message.received" {
            actions.append((presenter.l("Тип сообщения", "Message Type"), false, { [weak self, weak presenter] in guard let self, let presenter else { return }; self.chooseMessageType(presenter) }))
        }
        if trigger.hasPrefix("message."), !["message.deleted", "message.read"].contains(trigger) {
            actions.append((presenter.l("Текст содержит…", "Message Contains…"), false, { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                self.editTextFilter("", caseSensitive: false, path: nil, presenter: presenter)
            }))
        }
        actions.append((presenter.l("Другие условия", "Other Conditions"), false, { [weak self, weak presenter] in guard let self, let presenter else { return }; self.editCondition(from: presenter, forChats: !eaUsesIncomingSender(trigger)) }))
        eliteActions(presenter, context: self.context, title: "", actions: actions)
    }

    func chooseRecipient(of blockId: String, presenter: EliteListController) {
        let session = self.session
        let apply: (EAExpression) -> Void = { [weak presenter] value in
            session.updateBlock(blockId) { $0.parameters["chat"] = value }
            presenter?.reloadEntries()
        }
        var options: [(String, Bool, () -> Void)] = [
            (presenter.l("Выбрать чат", "Choose a Chat"), false, { [weak presenter] in
                guard let presenter else { return }
                eliteAutomationSelectPeer(presenter, context: session.context, filter: []) { peer in
                    let id = String(peer.id.toInt64())
                    session.peerTitles[id] = peer.debugDisplayTitle
                    apply(.literal(.reference(type: .chat, id: id)))
                }
            }),
            (presenter.l("Избранное", "Saved Messages"), false, { apply(.event("savedMessages")) })
        ]
        if eaEditorEventHasChat(session.document.trigger) {
            options.append((presenter.l("Чат события", "Event Chat"), false, { apply(.event("chat")) }))
        }
        if eaUsesIncomingSender(session.document.trigger) {
            options.append((presenter.l("Отправитель сообщения", "Message Sender"), false, { apply(.event("sender")) }))
        }
        options.append((presenter.l("Выбрать переменную", "Select Variable"), false, { [weak presenter] in
            guard let presenter else { return }
            presenter.push(EliteAutomationVariablePicker(context: session.context, session: session, types: [.chat, .user], beforeBlockId: blockId, selected: apply))
        }))
        eliteActions(presenter, context: session.context, title: presenter.l("Получатель", "Recipient"), actions: options)
    }

    func sendRow(_ block: EABlock, depth: Int, role: String?, presenter: EliteListController) -> EliteRow {
        let session = self.session
        let blockId = block.id
        let isReply = block.component == "telegram.reply"
        let isAlert = block.component == "local.alert"
        let verb = isAlert ? presenter.l("Показать", "Show") : isReply ? presenter.l("Ответить", "Reply with") : presenter.l("Отправить", "Send")
        var parts: [EASentencePart] = [.words(verb, nil)]
        if block.component == "telegram.sendTemplate" {
            let title: String
            if let expression = block.parameters["templateId"] { title = eaParameterTitle("templateId", expression: expression, session: session) }
            else { title = presenter.l("Сообщения", "Messages") }
            if let edit = self.valueEditor(block, presenter: presenter) { parts.append(.chip(title, edit)) }
        } else {
            parts.append(.message(EASentenceMessage(id: blockId, placeholder: isAlert ? presenter.l("Текст", "Text") : presenter.l("Сообщение", "Message"), variableTitle: presenter.l("Переменная", "Select Variable"), askTitle: presenter.l("Спросить при запуске", "Ask Each Time"), doneTitle: presenter.l("Готово", "Done"), session: session, pick: { [weak presenter] insert in
                guard let presenter else { return }
                presenter.push(EAWorkflowSourcesController(context: session.context, session: session, before: blockId, selected: { value in insert(eaMessageToken(value, session: session)) }))
            }, ask: { [weak presenter] insert in
                let prompt = EABlock(kind: .action, component: "local.askText", parameters: [
                    "text": .literal(.text(eliteText(session.context, "Введите текст сообщения", "Enter message text"))),
                    "previewResult": .literal(.text(eliteText(session.context, "Пример ответа", "Example answer")))
                ])
                guard let insertion = insert(.result(prompt.id)) else { return }
                session.change { eaEditorInsertPrompt(prompt, before: blockId, text: insertion.text, in: &$0.blocks) }
                presenter?.resumeInput(afterSelecting: EAMessageFieldTag.request(blockId), selection: NSRange(location: insertion.caret, length: 0))
            }, edit: { [weak presenter] value, updated in
                guard let presenter else { return }
                eaEditMessageToken(presenter, session: session, value: value, before: blockId, updated: updated)
            }, resume: { [weak presenter] caret in
                presenter?.resumeInput(afterSelecting: EAMessageFieldTag.request(blockId), selection: NSRange(location: caret, length: 0))
            }, takeSelection: { [weak presenter] in
                presenter?.takeInsertionSelection(for: EAMessageFieldTag(blockId: blockId))
            }, refresh: { [weak presenter] in presenter?.reloadEntries() })))
        }
        if isReply {
            let source = block.parameters["message"] ?? .event("message")
            let title = source == .event("message")
                ? (eaUsesIncomingSender(session.document.trigger) ? presenter.l("Входящее сообщение", "Incoming Message") : presenter.l("Сообщение события", "Event Message"))
                : eaParameterTitle("message", expression: source, session: session)
            parts.append(.words(presenter.l("на", "to"), nil))
            parts.append(.chip(title, { [weak presenter] in
                guard let presenter else { return }
                presenter.push(EliteAutomationVariablePicker(context: session.context, session: session, types: [.message], beforeBlockId: blockId) { [weak presenter] value in
                    guard let presenter else { return }
                    eaChangeReplySource(value, blockId: blockId, session: session, presenter: presenter)
                })
            }))
        }
        if !isAlert && (!isReply || block.eaReplyChatRestriction != nil) {
            let recipient = block.parameters["chat"] ?? .event("chat")
            if case let .literal(.reference(_, id)) = recipient { self.lookupTitle(id, presenter: presenter) }
            let recipientTitle: String
            if recipient == .event("chat") {
                recipientTitle = eaEditorEventHasChat(session.document.trigger) ? presenter.l("Этот чат", "This Chat") : presenter.l("Получатель", "Recipient")
            } else if recipient == .event("sender") {
                recipientTitle = presenter.l("Отправитель", "Sender")
            } else if recipient == .event("savedMessages") {
                recipientTitle = presenter.l("Избранное", "Saved Messages")
            } else {
                recipientTitle = eaParameterTitle("chat", expression: recipient, session: session)
            }
            parts.append(.words(isReply ? presenter.l("только в", "only in") : presenter.l("в", "to"), nil))
            parts.append(.chip(recipientTitle, { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                if isReply { eaClearReplyChat(blockId: blockId, session: session, presenter: presenter) }
                else { self.chooseRecipient(of: blockId, presenter: presenter) }
            }))
        }
        let options = EASentencePart.symbol("ellipsis.circle", presenter.l("Параметры действия", "Action Options"), { [weak presenter] in
            presenter?.push(EliteAutomationBlockController(context: session.context, session: session, blockId: blockId))
        })
        let lines: [[EASentencePart]] = role.map { [[.words($0, nil)], parts] } ?? [parts]
        return .custom { data in EASentenceItem(data: data, lines: lines, depth: depth, icon: isAlert ? "text.bubble.fill" : "message.fill", reorderable: true, trailing: options) }
    }
}

private func eaClearReplyChat(blockId: String, session: EliteAutomationEditorSession, presenter: EliteListController) {
    guard let restricted = session.block(blockId)?.eaReplyChatRestriction else { return }
    let title = presenter.l("Отвечать только в чате ", "Only reply in ") + eaParameterTitle("chat", expression: restricted, session: session)
    presenter.choices(title, labels: [presenter.l("Использовать чат исходного сообщения", "Use the Source Message’s Chat")]) { [weak presenter] _ in
        session.updateBlock(blockId) { block in
            block.eaSetReplySource(block.parameters["message"] ?? .event("message"), followSource: true)
        }
        presenter?.reloadEntries()
    }
}

private func eaChangeReplySource(_ value: EAExpression, blockId: String, session: EliteAutomationEditorSession, presenter: EliteListController) {
    guard let block = session.block(blockId) else { return }
    let change: (Bool) -> Void = { [weak presenter] useSourceChat in
        session.updateBlock(blockId) { $0.eaSetReplySource(value, followSource: useSourceChat) }
        presenter?.reloadEntries()
    }
    if let restricted = block.eaReplyChatRestriction, block.parameters["message"] != value {
        let keep = presenter.l("Только в чате ", "Only in ") + eaParameterTitle("chat", expression: restricted, session: session)
        presenter.choices(presenter.l("Куда ответить", "Where to Reply"), labels: [presenter.l("В чат исходного сообщения", "The Source Message’s Chat"), keep]) { change($0 == 0) }
    } else { change(block.eaReplyChatRestriction == nil) }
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
    if condition != .all([]), let title = eaAudienceTitle(condition, context: context) { return title }
    switch condition {
    case let .compare(.event("hasProfilePhoto"), .equal, .literal(.bool(hasPhoto)), _):
        return hasPhoto ? eliteText(context, "У собеседника есть фото", "Chat Has a Profile Photo") : eliteText(context, "У собеседника нет фото", "Chat Has No Profile Photo")
    case let .compare(left, operation, right, _):
        let titles: [EAComparison: String] = [.equal: eliteText(context, "равно", "is"), .notEqual: eliteText(context, "не равно", "is not"), .contains: eliteText(context, "содержит", "contains"), .notContains: eliteText(context, "не содержит", "does not contain"), .beginsWith: eliteText(context, "начинается с", "starts with"), .endsWith: eliteText(context, "заканчивается на", "ends with"), .greater: ">", .less: "<", .greaterOrEqual: "≥", .lessOrEqual: "≤"]
        return eaParameterTitle("", expression: left, session: session) + " " + (titles[operation] ?? "=") + " " + eaParameterTitle("", expression: right, session: session)
    case let .all(values): return values.isEmpty ? eliteText(context, "Всегда", "Always") : values.map { eaConditionSummary($0, session: session) }.joined(separator: eliteText(context, " и ", " and "))
    case let .any(values): return values.isEmpty ? eliteText(context, "Никогда", "Never") : values.map { eaConditionSummary($0, session: session) }.joined(separator: eliteText(context, " или ", " or "))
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

private func eaAddBlock(_ presenter: ViewController, session: EliteAutomationEditorSession, focusSearch: Bool = false, added: @escaping (EABlock) -> Void) {
    let catalog = EliteAutomationCatalogController(context: session.context, store: session.store, kind: .action, focusSearch: focusSearch, editorSession: session, controlSelected: added) { descriptor in
        added(EABlock(kind: .action, component: descriptor.id, parameters: Dictionary(uniqueKeysWithValues: descriptor.parameters.filter { $0.defaultValue != .null }.map { ($0.id, .literal($0.defaultValue)) })))
    }
    if focusSearch { catalog.navigationPresentation = .modal }
    presenter.push(catalog)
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
        if block.component == "telegram.reply", block.eaReplyChatRestriction == nil {
            parameters.removeAll { $0.id == "chat" }
        }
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
            case ("telegram.reply", "chat"): label = self.l("Только в этом чате", "Only in This Chat")
            case ("telegram.sendTemplate", "chat"), ("telegram.sendText", "chat"):
                label = self.l("Куда отправить", "Recipient")
            case ("telegram.sendTemplate", "templateId"): label = self.l("Шаблон сообщений", "Message Template")
            case ("telegram.sendText", "text"), ("telegram.reply", "text"): label = self.l("Текст сообщения", "Message Text")
            case ("telegram.reply", "message"): label = self.l("На какое сообщение", "Reply To")
            default: label = eaFieldTitle(parameter, context: self.context)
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
            result.append([.action(self.l("Действия внутри", "Actions Inside"), "\(block.children.count)", { [weak self] in guard let self else { return }; self.push(EliteAutomationCanvasController(context: self.context, session: self.session, parentId: self.blockId)) })])
        }
        if block.kind == .condition { result.append([.action(self.l("Иначе", "Otherwise"), "\(block.otherwise.count)", { [weak self] in guard let self else { return }; self.push(EliteAutomationCanvasController(context: self.context, session: self.session, parentId: self.blockId, otherwise: true)) })]) }
        if parameters.isEmpty && block.kind != .condition && block.children.isEmpty && block.otherwise.isEmpty {
            result.append([.info(self.l("Это действие готово к выполнению.", "This action is ready to run."))])
        }
        return result
    }
    private func editParameter(_ parameter: EAParameterDescriptor, block: EABlock) {
        if block.component == "telegram.reply", parameter.id == "chat" {
            eaClearReplyChat(blockId: block.id, session: self.session, presenter: self)
            return
        }
        let update: (EAExpression) -> Void = { [weak self] value in
            guard let self else { return }
            if block.component == "telegram.reply", parameter.id == "message" {
                eaChangeReplySource(value, blockId: block.id, session: self.session, presenter: self)
            } else {
                self.session.updateBlock(self.blockId) { $0.parameters[parameter.id] = value }
                self.reloadEntries()
            }
        }
        if block.component.hasPrefix("history.") && parameter.id == "lastDay" {
            self.choices(self.l("Когда удалены", "Deleted"), labels: [self.l("За всё время", "Any Time"), self.l("За последние 24 часа", "Last 24 Hours")]) { update(.literal(.bool($0 == 1))) }
        } else if block.component == "presentation.warningLabel" && parameter.id == "label" {
            self.choices(self.l("Метка", "Label"), labels: [self.l("Без метки", "None"), "FAKE", "SCAM"]) { update(.literal(.text(["", "fake", "scam"][$0]))) }
        } else if parameter.id == "caption" && block.component == "telegram.sendMedia" {
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Сохранить исходную подпись", "Keep Original Caption"), self.l("Своя подпись с переменными", "Custom Caption with Variables"), self.l("Без подписи", "No Caption")]) { [weak self] index in
                guard let self else { return }
                if index == 0 { self.session.updateBlock(self.blockId) { $0.parameters.removeValue(forKey: "caption") }; self.reloadEntries() }
                else if index == 2 { update(.literal(.text(""))) }
                else { self.push(EliteAutomationTextController(context: self.context, session: self.session, expression: block.parameters["caption"] ?? .literal(.text("")), beforeBlockId: self.blockId, updated: update)) }
            }
        } else if parameter.id == "duration" && block.component == "telegram.emojiStatus.set" {
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Пока не изменю", "Until Changed"), self.l("15 минут", "15 Minutes"), self.l("1 час", "1 Hour"), self.l("8 часов", "8 Hours"), self.l("1 день", "1 Day"), self.l("Другое время", "Custom Duration")]) { [weak self] index in
                guard let self else { return }
                if index == 0 { self.session.updateBlock(self.blockId) { $0.parameters.removeValue(forKey: "duration") }; self.reloadEntries() }
                else if index < 5 { update(.literal(.number([900, 3600, 28800, 86400][index - 1]))) }
                else { self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: eaFieldTitle(parameter, context: self.context), value: block.parameters[parameter.id] ?? .literal(.number(3600)), types: parameter.types, beforeBlockId: self.blockId, updated: update)) }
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
            self.choices(eaFieldTitle(parameter, context: self.context), labels: automations.map(\.name)) { update(.literal(.text(automations[$0].id))) }
        } else if parameter.id == "buttonId" {
            let buttons = self.session.store.snapshot().buttons
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Нажатая кнопка", "Pressed Button")] + buttons.map(\.title)) { index in update(index == 0 ? .event("buttonId") : .literal(.text(buttons[index - 1].id))) }
        } else if parameter.id == "scope" && block.kind == .setVariable {
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Только этот запуск", "This Run"), self.l("Этот аккаунт", "This Account"), self.l("Этот чат", "This Chat")]) { update(.literal(.text(["run", "account", "chat"][$0]))) }
        } else if parameter.id == "setting" && block.component.hasPrefix("elite.setting.") {
            let values = ["cleanLinks", "confirmCalls", "filterEnabled", "filterWords", "stopAfterVoice", "activityMode"]
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Очищать ссылки", "Clean Links"), self.l("Подтверждать звонки", "Confirm Calls"), self.l("Фильтр сообщений", "Message Filter"), self.l("Слова фильтра", "Filter Words"), self.l("Остановить после голосового", "Stop After Voice"), self.l("Активность", "Activity")]) { update(.literal(.text(values[$0]))) }
        } else if parameter.id == "value" && block.component == "elite.setting.set", case let .literal(.text(setting)) = block.parameters["setting"], setting == "activityMode" {
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Обычная", "Normal"), self.l("Скрыта", "Hidden"), self.l("Печатает", "Typing"), self.l("Записывает голосовое", "Recording Voice"), self.l("Загружает фото", "Uploading Photo"), self.l("Загружает видео", "Uploading Video"), self.l("Загружает файл", "Uploading File"), self.l("Играет", "Playing Game"), self.l("Записывает видеосообщение", "Recording Video Message"), self.l("Загружает видеосообщение", "Uploading Video Message"), self.l("Выбирает стикер", "Choosing Sticker")]) { update(.literal(.text(EliteActivityMode.allCases[$0].rawValue))) }
        } else if parameter.id == "style" && block.component == "elite.editAnimation" {
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Печатать текст", "Type Text"), self.l("Курсор", "Cursor"), self.l("По словам", "Word by Word"), self.l("Проявление", "Uncover"), self.l("Стереть и напечатать", "Erase and Type")]) { update(.literal(.number(Double($0)))) }
        } else if parameter.id == "incoming" && (block.component == "telegram.latestMessage" || block.component.hasPrefix("history.")) {
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Любое сообщение", "Any Message"), self.l("Только входящие", "Incoming Only"), self.l("Только мои", "My Messages Only")]) { [weak self] index in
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
            self.choices(eaFieldTitle(parameter, context: self.context), labels: ["Aurora", self.l("Рассвет", "Sunrise"), self.l("Полночь", "Midnight"), self.l("Радуга", "Rainbow")]) { [weak self] index in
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
            self.push(EliteAutomationColorController(context: self.context, color: eaEditorColor(block.parameters[parameter.id])) { update(.literal(.text(eaColorText($0)))) })
        } else if parameter.id == "value" && block.component == "button.animate" {
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Пульсация", "Pulse"), self.l("Подпрыгивание", "Bounce"), self.l("Покачивание", "Shake")]) { update(.literal(.text(["pulse", "bounce", "shake"][$0]))) }
        } else if parameter.id == "value" && block.component == "button.set", case let .literal(.text(property)) = block.parameters["property"] {
            switch property {
            case "state": self.choices(eaFieldTitle(parameter, context: self.context), labels: EAButtonState.allCases.map { $0.rawValue.capitalized }) { update(.literal(.text(EAButtonState.allCases[$0].rawValue))) }
            case "icon": self.push(EliteAutomationIconController(context: self.context) { update(.literal(.text($0))) })
            case "color", "background": self.push(EliteAutomationColorController(context: self.context, color: eaEditorColor(block.parameters[parameter.id])) { update(.literal(.text(eaColorText($0)))) })
            case "visible", "enabled": self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Да", "Yes"), self.l("Нет", "No")]) { update(.literal(.bool($0 == 0))) }
            default: self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: eaFieldTitle(parameter, context: self.context), value: block.parameters[parameter.id] ?? .literal(parameter.defaultValue), types: property == "gradient" ? [.list] : property == "opacity" ? [.number] : [.text], beforeBlockId: self.blockId, updated: update))
            }
        } else if parameter.id == "property" && block.component == "button.set" {
            let values = ["title", "icon", "color", "background", "gradient", "badge", "visible", "enabled", "state", "opacity"]
            self.choices(eaFieldTitle(parameter, context: self.context), labels: [self.l("Название", "Title"), self.l("Значок", "Icon"), self.l("Цвет", "Color"), self.l("Фон", "Background"), self.l("Градиент", "Gradient"), self.l("Счётчик", "Badge"), self.l("Видимость", "Visibility"), self.l("Доступность", "Enabled"), self.l("Состояние", "State"), self.l("Непрозрачность", "Opacity")]) { update(.literal(.text(values[$0]))) }
        } else {
            self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: eaFieldTitle(parameter, context: self.context), value: block.parameters[parameter.id] ?? .literal(parameter.defaultValue), types: parameter.types, beforeBlockId: self.blockId, updated: update))
        }
    }
}

final class EliteAutomationConditionController: EliteListController {
    private let session: EliteAutomationEditorSession
    private var condition: EACondition
    private let beforeBlockId: String?
    private let forChats: Bool
    private let updated: (EACondition) -> Void
    private var editingStructure = false

    init(context: AccountContext, session: EliteAutomationEditorSession, condition: EACondition, beforeBlockId: String? = nil, forChats: Bool? = nil, updated: @escaping (EACondition) -> Void) {
        self.session = session
        self.condition = condition
        self.beforeBlockId = beforeBlockId
        self.forChats = forChats ?? !eaUsesIncomingSender(session.document.trigger)
        self.updated = updated
        super.init(context: context, title: eliteText(context, "Условия", "Conditions"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func replace(_ path: [Int], with rule: EACondition?) {
        let next = self.condition.eaReplacingEditorRule(at: path[...], with: rule) ?? .all([])
        if self.condition != next {
            self.condition = next
            self.updated(next)
        }
        if next == .all([]) { self.editingStructure = false }
        self.reloadEntries()
    }

    override func navigationAction() -> ItemListNavigationButton? {
        guard self.condition != .all([]) else { return nil }
        return ItemListNavigationButton(content: .text(self.editingStructure ? self.l("Готово", "Done") : self.l("Править", "Edit")), style: self.editingStructure ? .bold : .regular, enabled: true, action: { [weak self] in
            guard let self else { return }
            self.editingStructure.toggle()
            self.reloadEntries()
        })
    }

    override func sections() -> [[EliteRow]] {
        if self.condition == .all([]) {
            let kinds = self.kinds { [weak self] in self?.replace([], with: $0) }
            return [[.header(self.l("Что проверить", "What to Check"))] + kinds.map { .action($0.0, "", $0.1) }]
        }
        var rows: [EliteRow] = []
        self.appendRows(for: self.condition, path: [], depth: 0, to: &rows)
        if self.editingStructure { return [[.header(self.l("Выберите правило для изменения", "Choose a Rule to Modify"))] + rows] }
        return [rows, [.action(self.l("Добавить условие", "Add Condition"), "", { [weak self] in
            guard let self else { return }
            self.add(to: self.condition, at: [])
        })]]
    }

    private func appendRows(for rule: EACondition, path: [Int], depth: Int, to rows: inout [EliteRow]) {
        let title: String
        let icon: String
        var children: [EACondition] = []
        if rule == .all([]) {
            title = self.l("Всегда", "Always")
            icon = "checkmark.circle"
        } else if rule == .any([]) {
            title = self.l("Ни одно условие не задано", "No Alternatives Match")
            icon = "circle"
        } else if let audience = eaAudienceTitle(rule, context: self.context, forChats: self.forChats) {
            title = audience
            icon = "person.2"
        } else if eaEditorTimeRange(rule) != nil {
            title = eaConditionSummary(rule, session: self.session)
            icon = "clock"
        } else {
            switch rule {
            case let .all(group), let .any(group):
                if group.count == 1 {
                    self.appendRows(for: group[0], path: path + [0], depth: depth, to: &rows)
                    return
                }
                if case .all = rule { title = self.l("Все условия ниже", "All of the Following") }
                else { title = self.l("Любое из условий ниже", "Any of the Following") }
                icon = "list.bullet"
                children = group
            case let .not(child):
                title = self.l("Условие ниже не выполняется", "The Following Is False")
                icon = "minus.circle"
                children = [child]
            case .compare:
                title = eaConditionSummary(rule, session: self.session)
                icon = "line.3.horizontal.decrease.circle"
            }
        }
        let row = EliteAutomationCanvasRow(id: "condition" + path.map { "." + String($0) }.joined(), title: title, detail: "", icon: icon, color: 0xe59a24, depth: depth, canReorder: false)
        rows.append(.custom { [weak self] data in
            EliteAutomationBlockItem(presentation: data, row: row, action: { [weak self] in
                guard let self else { return }
                if self.editingStructure { self.actions(for: rule, at: path, title: title) }
                else { self.edit(rule, at: path) }
            })
        })
        for (index, child) in children.enumerated() {
            self.appendRows(for: child, path: path + [index], depth: depth + 1, to: &rows)
        }
    }

    private func isGroup(_ rule: EACondition) -> Bool {
        guard rule != .all([]), rule != .any([]), eaAudienceTitle(rule, context: self.context) == nil, eaEditorTimeRange(rule) == nil else { return false }
        switch rule { case .all, .any: return true; default: return false }
    }

    private func edit(_ rule: EACondition, at path: [Int]) {
        let accept: (EACondition) -> Void = { [weak self] in self?.replace(path, with: $0) }
        if rule == .all([]) || rule == .any([]) {
            self.pickCondition(accept)
        } else if case .compare(.event("chatType"), .equal, .literal(.text), _) = rule {
            self.chooseChatType(accept)
        } else if eaAudienceTitle(rule, context: self.context) != nil {
            eaChooseAudience(self, title: self.l("Люди и чаты", "People and Chats"), condition: rule, forChats: self.forChats) { selected in accept(selected ?? .all([])) }
        } else if eaEditorTimeRange(rule) != nil {
            self.push(EliteAutomationTimeRangeController(context: self.context, condition: rule, updated: accept))
        } else {
            switch rule {
            case .compare:
                self.editComparison(rule, updated: accept)
            case let .all(group), let .any(group):
                let target: EACondition
                let label: String
                if case .all = rule { target = .any(group); label = self.l("Требовать любое условие", "Match Any Condition") }
                else { target = .all(group); label = self.l("Требовать все условия", "Match All Conditions") }
                eliteActions(self, context: self.context, title: "", actions: [
                    (self.l("Добавить условие в группу", "Add Condition to Group"), false, { [weak self] in self?.add(to: rule, at: path) }),
                    (label, false, { accept(target) })
                ])
            case let .not(child):
                eliteActions(self, context: self.context, title: "", actions: [(self.l("Снять отрицание", "Remove Negation"), false, { accept(child) })])
            }
        }
    }

    private func add(to rule: EACondition, at path: [Int]) {
        self.pickCondition { [weak self] added in
            guard let self else { return }
            if self.isGroup(rule) {
                switch rule {
                case let .all(items): self.replace(path, with: .all(items + [added]))
                case let .any(items): self.replace(path, with: .any(items + [added]))
                default: break
                }
            } else if rule == .all([]) || rule == .any([]) {
                self.replace(path, with: added)
            } else {
                self.replace(path, with: .all([rule, added]))
            }
        }
    }

    private func actions(for rule: EACondition, at path: [Int], title: String) {
        let inverse: EACondition
        if case let .not(child) = rule { inverse = child } else { inverse = .not(rule) }
        eliteActions(self, context: self.context, title: title, actions: [
            (self.l("Заменить условие", "Replace Condition"), false, { [weak self] in self?.pickCondition { [weak self] in self?.replace(path, with: $0) } }),
            (self.l("Объединить с другим условием", "Combine with Another Condition"), false, { [weak self] in
                self?.pickCondition { [weak self] added in self?.replace(path, with: .all([rule, added])) }
            }),
            (self.l("Обратить условие", "Reverse Condition"), false, { [weak self] in self?.replace(path, with: inverse) }),
            (self.l("Удалить", "Delete"), true, { [weak self] in self?.replace(path, with: nil) })
        ])
    }

    private func chooseChatType(_ selected: @escaping (EACondition) -> Void) {
        let presets: [EAAudience] = [.privateChats, .groups, .channels, .communities, .secretChats, .savedMessages]
        let rules = presets.compactMap { $0.condition(forChats: true) }
        self.choices(self.l("Тип чата", "Chat Type"), labels: rules.map { eaConditionSummary($0, session: self.session) }) { index in selected(rules[index]) }
    }

    private func editComparison(_ condition: EACondition, updated: @escaping (EACondition) -> Void) {
        self.push(EliteAutomationComparisonController(context: self.context, session: self.session, condition: condition, beforeBlockId: self.beforeBlockId, updated: updated))
    }

    private func pickCondition(_ selected: @escaping (EACondition) -> Void) {
        let items = self.kinds(selected)
        eliteActions(self, context: self.context, title: self.l("Что проверить", "What to Check"), actions: items.map { ($0.0, false, $0.1) })
    }

    private func kinds(_ selected: @escaping (EACondition) -> Void) -> [(String, () -> Void)] {
        [
            (self.l("Люди и чаты", "People and Chats"), { [weak self] in
                guard let self else { return }
                eaChooseAudience(self, title: self.l("Люди и чаты", "People and Chats"), condition: nil, forChats: self.forChats) { selected($0 ?? .all([])) }
            }),
            (self.l("Тип чата", "Chat Type"), { [weak self] in self?.chooseChatType(selected) }),
            (self.l("Текст сообщения", "Message Text"), { [weak self] in
                guard let self else { return }
                eliteAutomationEditText(self, context: self.context, title: self.l("Сообщение содержит", "Message Contains"), value: "") { text in
                    guard !text.isEmpty else { return }
                    selected(.compare(.event("text"), .contains, .literal(.text(text)), caseSensitive: false))
                }
            }),
            (self.l("У собеседника нет фото", "Person Has No Profile Photo"), {
                selected(.compare(.event("hasProfilePhoto"), .equal, .literal(.bool(false)), caseSensitive: false))
            }),
            (self.l("Время суток", "Time of Day"), { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationTimeRangeController(context: self.context, updated: selected))
            }),
            (self.l("Режим «Не отправлять прочтения»", "Read Receipt Privacy"), { [weak self] in
                guard let self else { return }
                self.choices(self.l("Не отправлять прочтения", "Don't Send Read Receipts"), labels: [self.l("Включено", "On"), self.l("Выключено", "Off")]) { index in
                    selected(.compare(.variable("anonymous"), .equal, .literal(.bool(index == 0)), caseSensitive: false))
                }
            }),
            (self.l("Сравнить значения", "Compare Values"), { [weak self] in
                self?.editComparison(.compare(.event("text"), .equal, .literal(.text("")), caseSensitive: false), updated: selected)
            })
        ]
    }
}

private final class EliteAutomationComparisonController: EliteListController {
    private let session: EliteAutomationEditorSession
    private let beforeBlockId: String?
    private let updated: (EACondition) -> Void
    private var condition: EACondition

    init(context: AccountContext, session: EliteAutomationEditorSession, condition: EACondition, beforeBlockId: String?, updated: @escaping (EACondition) -> Void) {
        self.session = session
        self.beforeBlockId = beforeBlockId
        self.updated = updated
        self.condition = condition
        super.init(context: context, title: eliteText(context, "Сравнение", "Comparison"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func set(_ condition: EACondition) {
        self.condition = condition
        self.reloadEntries()
    }

    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Готово", "Done")), style: .bold, enabled: true, action: { [weak self] in
            guard let self else { return }
            self.updated(self.condition)
            self.dismiss()
        })
    }

    private func comparisons(for type: EAValueType) -> [EAComparison] {
        switch type {
        case .text: return [.equal, .notEqual, .contains, .notContains, .beginsWith, .endsWith]
        case .number, .duration, .date, .time: return [.equal, .notEqual, .greater, .less, .greaterOrEqual, .lessOrEqual]
        case .list: return [.equal, .notEqual, .contains, .notContains]
        case .any: return EAComparison.allCases
        default: return [.equal, .notEqual]
        }
    }

    override func sections() -> [[EliteRow]] {
        guard case let .compare(left, operation, right, sensitive) = self.condition else { return [] }
        let type = eaExpressionType(left, session: self.session)
        let operators = self.comparisons(for: type)
        var rows: [EliteRow] = [
            .action(self.l("Значение", "Value"), eaParameterTitle("", expression: left, session: self.session), { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("Значение", "Value"), value: left, types: [.any], beforeBlockId: self.beforeBlockId) { [weak self] value in
                    guard let self else { return }
                    let type = eaExpressionType(value, session: self.session)
                    let next = self.comparisons(for: type).contains(operation) ? operation : .equal
                    self.set(.compare(value, next, right, caseSensitive: sensitive))
                })
            }),
            .action(self.l("Сравнение", "Comparison"), self.comparisonTitle(operation), { [weak self] in
                guard let self else { return }
                self.choices(self.l("Сравнение", "Comparison"), labels: operators.map(self.comparisonTitle)) { [weak self] index in
                    self?.set(.compare(left, operators[index], right, caseSensitive: sensitive))
                }
            }),
            .action(self.l("С чем сравнить", "Compare With"), eaParameterTitle("", expression: right, session: self.session), { [weak self] in
                self?.editRight(left: left, operation: operation, right: right, sensitive: sensitive)
            })
        ]
        if type == .text || type == .any {
            rows.append(.toggle(self.l("Учитывать регистр", "Case Sensitive"), sensitive, { [weak self] value in
                self?.set(.compare(left, operation, right, caseSensitive: value))
            }))
        }
        return [rows]
    }
    private func editRight(left: EAExpression, operation: EAComparison, right: EAExpression, sensitive: Bool) {
        let update: (EAExpression) -> Void = { [weak self] value in self?.set(.compare(left, operation, value, caseSensitive: sensitive)) }
        if case .event("chatType") = left {
            let values = ["private", "group", "channel", "secretChat", "savedMessages", "community"]
            self.choices(self.l("Тип чата", "Chat Type"), labels: [self.l("Личный чат", "Private Chat"), self.l("Группа", "Group"), self.l("Канал", "Channel"), self.l("Секретный чат", "Secret Chat"), "Saved Messages", self.l("Сообщество", "Community")]) { update(.literal(.text(values[$0]))) }
        } else if case .event("messageType") = left {
            let types = Array(eaIncomingTypes.dropFirst())
            self.choices(self.l("Тип сообщения", "Message Type"), labels: types.map { self.l($0.ru, $0.en) }) { index in
                update(.literal(.text(String(types[index].id.dropFirst("message.".count)))))
            }
        } else {
            self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("С чем сравнить", "Compare With"), value: right, types: (eaExpressionType(left, session: self.session) == .list && (operation == .contains || operation == .notContains)) ? [.any] : [eaExpressionType(left, session: self.session)], beforeBlockId: self.beforeBlockId, updated: update))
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
