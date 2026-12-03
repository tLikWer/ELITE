import Foundation
import UIKit
import UniformTypeIdentifiers
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import ItemListUI
import EliteAutomation

public func eliteAutomationsController(context: AccountContext) -> ViewController {
    EliteAutomationsController(context: context)
}

func eaColor(_ text: String) -> UInt32 {
    let hex = text.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard let value = UInt32(hex, radix: 16) else { return 0x2481cc }
    return hex.count == 8 ? value >> 8 : value & 0xffffff
}
func eaColorText(_ color: UInt32) -> String { String(format: "#%06x", color & 0xffffff) }

func eaValueTitle(_ value: EAValue) -> String {
    switch value {
    case .null: return "—"
    case let .text(text): return text
    case let .number(number): return number.rounded() == number ? String(format: "%.0f", number) : String(number)
    case let .bool(value): return value ? "✓" : "−"
    case let .date(value): return DateFormatter.localizedString(from: Date(timeIntervalSince1970: value), dateStyle: .short, timeStyle: .short)
    case let .reference(type, _): return type.rawValue.capitalized
    case let .list(values): return values.map(eaValueTitle).joined(separator: ", ")
    case let .object(values): return values.keys.sorted().map { "\($0): \(eaValueTitle(values[$0]!))" }.joined(separator: "\n")
    }
}

func eaExpressionTitle(_ value: EAExpression, registry: EARegistry) -> String {
    switch value {
    case let .literal(value): return eaValueTitle(value)
    case let .variable(name), let .event(name): return "[\(registry.descriptor(id: name)?.title ?? (name.hasPrefix("chat.") ? String(name.dropFirst(5)) : name))]"
    case .result: return "[Action Result]"
    case let .transform(value, name, arguments):
        return eaExpressionTitle(value, registry: registry) + " → " + (registry.descriptor(id: name)?.title ?? name) + (arguments.isEmpty ? "" : " " + arguments.map { eaExpressionTitle($0, registry: registry) }.joined(separator: ", "))
    case let .interpolate(parts): return parts.map { eaExpressionTitle($0, registry: registry) }.joined()
    }
}

func eaParameterTitle(_ key: String, expression: EAExpression, session: EliteAutomationEditorSession) -> String {
    if case let .event(id) = expression, let descriptor = session.registry.descriptor(id: id) { return "[" + eaEditorComponentTitle(descriptor, context: session.context) + "]" }
    if case let .variable(id) = expression, let descriptor = session.registry.descriptor(id: id) { return "[" + eaEditorComponentTitle(descriptor, context: session.context) + "]" }
    if case let .literal(.reference(type, id)) = expression {
        if type == .chat || type == .user {
            if id == String(session.context.account.peerId.toInt64()) { return eliteText(session.context, "Избранное", "Saved Messages") }
            return session.peerTitles[id] ?? eliteText(session.context, "Выбранный чат", "Selected Chat")
        }
        if type.rawValue == "emoji" { return eliteText(session.context, "Выбранный эмодзи", "Selected Emoji") }
    }
    if case let .result(id) = expression, let block = session.block(id) {
        return eliteText(session.context, "Результат: ", "Result: ") + eaBlockTitle(block, context: session.context, registry: session.registry)
    }
    if case let .literal(.text(id)) = expression {
        if key == "automationId" { return session.store.snapshot().automations.first { $0.id == id }?.name ?? eliteText(session.context, "Выберите автоматизацию", "Choose Automation") }
        if key == "buttonId" { return session.store.snapshot().buttons.first { $0.id == id }?.title ?? eliteText(session.context, "Выберите кнопку", "Choose Button") }
        if key == "templateId" { return (try? session.context.engine.automations.messageTemplates.load(id: id))?.name ?? eliteText(session.context, "Выберите шаблон", "Choose Template") }
    }
    return eaExpressionTitle(expression, registry: session.registry)
}

func eaExpressionType(_ value: EAExpression, session: EliteAutomationEditorSession) -> EAValueType {
    switch value {
    case let .literal(value): return value.type
    case let .variable(id): return session.registry.descriptor(id: id)?.output ?? session.store.snapshot().variables[id]?.type ?? .any
    case let .event(id): return session.registry.descriptor(id: id)?.output ?? .any
    case let .result(id): return session.block(id).flatMap { session.registry.descriptor(id: $0.component)?.output } ?? .any
    case let .transform(_, id, _): return session.registry.descriptor(id: id)?.output ?? .any
    case .interpolate: return .text
    }
}

func eaCloneBlocks(_ source: [EABlock]) -> [EABlock] {
    var mapping: [String: String] = [:]
    func collect(_ blocks: [EABlock]) { for block in blocks { mapping[block.id] = UUID().uuidString; collect(block.children); collect(block.otherwise) } }
    collect(source)
    func expression(_ value: EAExpression) -> EAExpression {
        switch value {
        case let .result(id): return .result(mapping[id] ?? id)
        case let .transform(input, component, arguments): return .transform(expression(input), component, arguments.map(expression))
        case let .interpolate(parts): return .interpolate(parts.map(expression))
        default: return value
        }
    }
    func condition(_ value: EACondition) -> EACondition {
        switch value {
        case let .compare(left, operation, right, sensitive): return .compare(expression(left), operation, expression(right), caseSensitive: sensitive)
        case let .all(values): return .all(values.map(condition))
        case let .any(values): return .any(values.map(condition))
        case let .not(value): return .not(condition(value))
        }
    }
    func clone(_ values: [EABlock]) -> [EABlock] {
        values.map { original in
            var value = original; value.id = mapping[value.id] ?? UUID().uuidString
            value.parameters = value.parameters.mapValues(expression)
            value.condition = value.condition.map(condition)
            value.children = clone(value.children); value.otherwise = clone(value.otherwise)
            return value
        }
    }
    return clone(source)
}

/// One document session backs the automation canvas, conditions, parameter editors and buttons.
final class EliteAutomationEditorSession {
    let context: AccountContext
    let store: EAStore
    let registry: EARegistry
    var peerTitles: [String: String] = [:]
    private(set) var document: EAAutomation
    private var undoStack: [EAAutomation] = []
    private var redoStack: [EAAutomation] = []
    var canUndo: Bool { !self.undoStack.isEmpty }
    var canRedo: Bool { !self.redoStack.isEmpty }
    var error: String?
    init(context: AccountContext, store: EAStore, document: EAAutomation) {
        self.context = context; self.store = store; self.registry = context.engine.automations.registry
        self.document = store.snapshot().drafts[document.id] ?? document
    }
    func change(_ body: (inout EAAutomation) -> Void) {
        let previous = self.document
        body(&self.document)
        guard previous != self.document else { return }
        self.undoStack.append(previous); self.redoStack.removeAll()
        self.persistDraft()
    }
    func undo() { guard let previous = self.undoStack.popLast() else { return }; self.redoStack.append(self.document); self.document = previous; self.persistDraft() }
    func redo() { guard let next = self.redoStack.popLast() else { return }; self.undoStack.append(self.document); self.document = next; self.persistDraft() }
    private func persistDraft() {
        do { try self.store.update { $0.drafts[self.document.id] = self.document }; self.error = nil }
        catch { self.error = error.localizedDescription }
    }
    func save(onSave: (inout EAState) throws -> Void = { _ in }) throws {
        let issues = self.registry.validate(self.document).filter { $0.severity == .error }
        guard issues.isEmpty else { throw EAError.invalid(issues.map(\.message).joined(separator: "\n")) }
        try self.store.update { state in
            if let index = state.automations.firstIndex(where: { $0.id == self.document.id }) { state.automations[index] = self.document }
            else { state.automations.append(self.document) }
            state.drafts.removeValue(forKey: self.document.id)
            try onSave(&state)
        }
        self.error = nil
    }
    func requiredPermissions() -> Set<String> {
        let saved = self.store.snapshot().automations
        var visited = Set<String>()
        var permissions = Set<String>()
        func visit(_ document: EAAutomation) {
            guard visited.insert(document.id).inserted else { return }
            permissions.formUnion(self.registry.permissions(for: document))
            func blocks(_ values: [EABlock]) {
                for block in values {
                    if block.kind == .call, case let .literal(.text(id)) = block.parameters["automationId"], let target = saved.first(where: { $0.id == id }) { visit(target) }
                    blocks(block.children); blocks(block.otherwise)
                }
            }
            blocks(document.blocks)
        }
        visit(self.document)
        return permissions
    }
    func block(_ id: String) -> EABlock? {
        func find(_ values: [EABlock]) -> EABlock? {
            for block in values {
                if block.id == id { return block }
                if let result = find(block.children) ?? find(block.otherwise) { return result }
            }
            return nil
        }
        return find(self.document.blocks)
    }
    func updateBlock(_ id: String, _ body: (inout EABlock) -> Void) {
        func update(_ blocks: inout [EABlock]) {
            for index in blocks.indices {
                if blocks[index].id == id { body(&blocks[index]); return }
                update(&blocks[index].children); update(&blocks[index].otherwise)
            }
        }
        self.change { update(&$0.blocks) }
    }
    func removeBlock(_ id: String) {
        func remove(_ blocks: inout [EABlock]) {
            blocks.removeAll { $0.id == id }
            for index in blocks.indices { remove(&blocks[index].children); remove(&blocks[index].otherwise) }
        }
        self.change { remove(&$0.blocks) }
    }
    func duplicateBlock(_ id: String) {
        func duplicate(_ blocks: inout [EABlock]) {
            if let index = blocks.firstIndex(where: { $0.id == id }), let copy = eaCloneBlocks([blocks[index]]).first { blocks.insert(copy, at: index + 1); return }
            for index in blocks.indices { duplicate(&blocks[index].children); duplicate(&blocks[index].otherwise) }
        }
        self.change { duplicate(&$0.blocks) }
    }
    func moveBlock(_ source: String, before target: String) {
        guard source != target, let sourceBlock = self.block(source) else { return }
        func contains(_ blocks: [EABlock], _ id: String) -> Bool { blocks.contains { $0.id == id || contains($0.children, id) || contains($0.otherwise, id) } }
        guard !contains(sourceBlock.children + sourceBlock.otherwise, target) else { return }
        var order: [String] = []
        func collect(_ blocks: [EABlock]) { for block in blocks { order.append(block.id); collect(block.children); collect(block.otherwise) } }
        collect(self.document.blocks)
        let after = (order.firstIndex(of: source) ?? 0) < (order.firstIndex(of: target) ?? 0)
        func remove(_ blocks: inout [EABlock]) -> EABlock? {
            if let index = blocks.firstIndex(where: { $0.id == source }) { return blocks.remove(at: index) }
            for index in blocks.indices {
                if let value = remove(&blocks[index].children) { return value }
                if let value = remove(&blocks[index].otherwise) { return value }
            }
            return nil
        }
        func insert(_ value: EABlock, into blocks: inout [EABlock]) -> Bool {
            if let index = blocks.firstIndex(where: { $0.id == target }) { blocks.insert(value, at: index + (after ? 1 : 0)); return true }
            for index in blocks.indices {
                if insert(value, into: &blocks[index].children) { return true }
                if insert(value, into: &blocks[index].otherwise) { return true }
            }
            return false
        }
        var blocks = self.document.blocks
        if let value = remove(&blocks), insert(value, into: &blocks) { self.change { $0.blocks = blocks } }
    }
}

private final class EliteAutomationsController: EliteListController, UIDocumentPickerDelegate {
    private var query = ""
    private var folder: String?
    private var changes: Disposable?
    init(context: AccountContext) {
        super.init(context: context, title: eliteAutomationsTitle(context))
        self.changes = (context.engine.automations.changes |> deliverOnMainQueue).start(next: { [weak self] in self?.reloadEntries() })
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.changes?.dispose() }
    override func navigationAction() -> ItemListNavigationButton? {
        if self.libraryIsEmpty { return self.moreButton }
        return ItemListNavigationButton(content: .icon(.add), style: .regular, enabled: self.context.engine.automations.store != nil, action: { [weak self] in self?.create() })
    }
    override func secondaryNavigationAction() -> ItemListNavigationButton? {
        self.libraryIsEmpty ? nil : self.moreButton
    }
    private var libraryIsEmpty: Bool {
        guard let store = self.context.engine.automations.store else { return true }
        return EAAutomationLibrary.standaloneAutomations(in: store.snapshot()).isEmpty
    }
    private var moreButton: ItemListNavigationButton {
        ItemListNavigationButton(content: .text(self.l("Ещё", "More")), style: .regular, enabled: self.context.engine.automations.store != nil, action: { [weak self] in self?.more() })
    }
    override func sections() -> [[EliteRow]] {
        let service = self.context.engine.automations
        guard let store = service.store else { return [[.info(service.storageError ?? self.l("Не удалось открыть локальное хранилище", "Could not open local storage"))]] }
        let state = store.snapshot()
        let liveEnabled = Dictionary(uniqueKeysWithValues: state.automations.map { ($0.id, $0.enabled) })
        let library = EAAutomationLibrary.standaloneAutomations(in: state).map { state.drafts[$0.id] ?? $0 }
        if library.isEmpty {
            return [[.action(self.l("Создать автоматизацию", "Create Automation"), "", { [weak self] in self?.create() })]]
        }
        let documents = library.filter { (self.folder == nil || $0.folder == self.folder) && (self.query.isEmpty || ($0.name + " " + $0.description).localizedCaseInsensitiveContains(self.query)) }.sorted { ($0.folder, $0.name) < ($1.folder, $1.name) }
        var result: [[EliteRow]] = [[
            .input(self.l("Поиск автоматизаций", "Search automations"), self.query, { [weak self] in self?.query = $0; self?.reloadEntries() })]]
        if library.contains(where: { !$0.folder.isEmpty }) || self.folder != nil {
            result[0].append(.action(self.l("Папка", "Folder"), self.folder ?? self.l("Все", "All"), { [weak self] in
                guard let self else { return }
                let folders = Array(Set(library.map(\.folder))).sorted()
                self.choices(self.l("Папка", "Folder"), labels: [self.l("Все", "All")] + folders.map { $0.isEmpty ? self.l("Без папки", "No folder") : $0 }) { [weak self] index in self?.folder = index == 0 ? nil : folders[index - 1]; self?.reloadEntries() }
            }))
        }
        if documents.isEmpty {
            result.append([.info(self.l("Автоматизации не найдены", "No Automations Found")),
                .action(self.l("Показать все автоматизации", "Show All Automations"), "", { [weak self] in
                    self?.query = ""; self?.folder = nil; self?.reloadEntries()
                })])
        } else {
            var rows: [EliteRow] = []
            for document in documents {
                let shown = state.drafts[document.id] ?? document
                let language = self.context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }
                let trigger = service.registry.descriptor(id: shown.trigger).map { EATriggerCatalog.entry(for: $0, languageCode: language).title } ?? self.l("Событие недоступно", "Event Unavailable")
                var status = self.l("Черновик", "Draft")
                if let enabled = liveEnabled[document.id] {
                    status = enabled ? self.l("Включена", "On") : self.l("Выключена", "Off")
                    if state.drafts[document.id] != nil { status += self.l(" · Есть изменения", " · Unpublished edits") }
                }
                let icon = eaAutomationIcon(name: shown.icon, color: eaColor(shown.color))
                let title = shown.name.isEmpty ? self.l("Без названия", "Untitled") : shown.name
                rows.append(.custom { [weak self] data in
                    ItemListDisclosureItem(presentationData: data, icon: icon, title: title, label: trigger + " · " + status, labelStyle: .multilineDetailText, sectionId: 1, style: .blocks, action: { [weak self] in self?.edit(document, store: store) })
                })
            }
            result.append(rows)
        }
        return result
    }
    private func more() {
        guard let store = self.context.engine.automations.store else { return }
        var actions: [(String, Bool, () -> Void)] = [
            (self.l("История выполнения", "Execution History"), false, { [weak self] in guard let self else { return }; self.push(EliteAutomationHistoryController(context: self.context, store: store)) }),
            (self.l("Переменные", "Variables"), false, { [weak self] in guard let self else { return }; self.push(EliteAutomationVariablesController(context: self.context, store: store)) }),
            (self.l("Импортировать из файла", "Import from File"), false, { [weak self] in
                guard let self else { return }
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
                picker.delegate = self; self.present(picker, animated: true)
            }),
            (self.l("Настройки автоматизаций", "Automation Settings"), false, { [weak self] in guard let self else { return }; self.push(EliteAutomationResourcesController(context: self.context, store: store)) })
        ]
        if !store.snapshot().automations.isEmpty {
            actions.append((self.l("Экспортировать сохранённые сценарии", "Export Saved Workflows"), false, { [weak self] in self?.export(store: store) }))
        }
        eliteActions(self, context: self.context, title: "", actions: actions)
    }
    private func create() {
        guard let store = self.context.engine.automations.store else { return }
        let document = EAAutomation(name: self.l("Новая автоматизация", "New Automation"), enabled: true)
        self.edit(document, store: store)
    }
    private func edit(_ document: EAAutomation, store: EAStore) {
        self.push(EliteAutomationDocumentController(context: self.context, session: EliteAutomationEditorSession(context: self.context, store: store, document: document)))
    }
    private func export(store: EAStore) {
        do {
            let data = try store.export(automationIds: store.snapshot().automations.map(\.id))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Elite-Automations-" + UUID().uuidString + ".eliteautomation")
            try data.write(to: file, options: .atomic)
            eliteShare(self, items: [file]) { try? FileManager.default.removeItem(at: file) }
        } catch { eliteAlert(self, context: self.context, title: self.l("Экспорт не выполнен", "Export Failed"), text: error.localizedDescription) }
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first, let store = self.context.engine.automations.store else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard let size = values.fileSize, size <= 8 * 1024 * 1024 else { throw EAError.invalid(self.l("Файл слишком большой для безопасного импорта", "The file is too large to import safely")) }
            let review = try store.reviewImport(data: Data(contentsOf: url), registry: self.context.engine.automations.registry)
            self.push(EliteAutomationImportController(context: self.context, store: store, review: review))
        } catch { eliteAlert(self, context: self.context, title: self.l("Импорт не выполнен", "Import Failed"), text: error.localizedDescription) }
    }
}

/// Supporting tools stay available without filling the automation library with settings.
private final class EliteAutomationResourcesController: EliteListController {
    private let store: EAStore
    init(context: AccountContext, store: EAStore) {
        self.store = store
        super.init(context: context, title: eliteText(context, "Настройки автоматизаций", "Automation Settings"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        [[.action(self.l("Подготовленные сообщения", "Saved Messages to Send"), "", { [weak self] in guard let self else { return }; self.push(eliteAutomationMessageTemplatesController(context: self.context)) }),
          .action(self.l("Согласованные тестовые чаты", "Agreed Test Chats"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationTestChatsController(context: self.context, store: self.store)) })]]
    }
}
