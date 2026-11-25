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
    private(set) var document: EAAutomation
    private var undoStack: [EAAutomation] = []
    private var redoStack: [EAAutomation] = []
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
    func save() throws {
        let issues = self.registry.validate(self.document).filter { $0.severity == .error }
        guard issues.isEmpty else { throw EAError.invalid(issues.map(\.message).joined(separator: "\n")) }
        try self.store.update { state in
            if let index = state.automations.firstIndex(where: { $0.id == self.document.id }) { state.automations[index] = self.document }
            else { state.automations.append(self.document) }
            state.drafts.removeValue(forKey: self.document.id)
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
    private var exportedFile: URL?
    init(context: AccountContext) {
        super.init(context: context, title: "Automations")
        self.changes = (context.engine.automations.changes |> deliverOnMainQueue).start(next: { [weak self] in self?.reloadEntries() })
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.changes?.dispose(); if let file = self.exportedFile { try? FileManager.default.removeItem(at: file) } }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Создать", "Create")), style: .bold, enabled: self.context.engine.automations.store != nil, action: { [weak self] in self?.create() })
    }
    override func sections() -> [[EliteRow]] {
        let service = self.context.engine.automations
        guard let store = service.store else { return [[.info(service.storageError ?? self.l("Не удалось открыть локальное хранилище", "Could not open local storage"))]] }
        let state = store.snapshot()
        let documents = state.automations.filter { (self.folder == nil || $0.folder == self.folder) && (self.query.isEmpty || ($0.name + " " + $0.description).localizedCaseInsensitiveContains(self.query)) }.sorted { ($0.folder, $0.name) < ($1.folder, $1.name) }
        var result: [[EliteRow]] = [[
            .input(self.l("Поиск автоматизаций", "Search automations"), self.query, { [weak self] in self?.query = $0; self?.reloadEntries() }),
            .action(self.l("Папка", "Folder"), self.folder ?? self.l("Все", "All"), { [weak self] in
                guard let self else { return }
                let folders = Array(Set(state.automations.map(\.folder))).sorted()
                self.choices(self.l("Папка", "Folder"), labels: [self.l("Все", "All")] + folders.map { $0.isEmpty ? self.l("Без папки", "No folder") : $0 }) { [weak self] index in self?.folder = index == 0 ? nil : folders[index - 1]; self?.reloadEntries() }
            })]]
        for document in documents {
            result.append([
                .action(document.name, (service.registry.descriptor(id: document.trigger)?.title ?? document.trigger) + (state.drafts[document.id] == nil ? "" : self.l(" · Черновик", " · Draft")), { [weak self] in guard let self else { return }; self.edit(document, store: store) }),
                .toggle(self.l("Включено", "Enabled"), document.enabled, { [weak self] enabled in
                    guard let self else { return }
                    self.setEnabled(document, enabled: enabled, store: store)
                })
            ])
        }
        if documents.isEmpty { result.append([.info(self.l("Создайте автоматизацию или выберите готовый шаблон.", "Create an automation or choose a template."))]) }
        result.append([
            .action(self.l("Шаблоны", "Templates"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationTemplatesController(context: self.context, store: store)) }),
            .action(self.l("Мои кнопки", "My Buttons"), "\(state.buttons.count)", { [weak self] in guard let self else { return }; self.push(EliteAutomationButtonsController(context: self.context, store: store)) }),
            .action(self.l("Локальное оформление", "Local Customization"), "", { [weak self] in guard let self else { return }; self.push(eliteLocalCustomizationController(context: self.context)) }),
            .action(self.l("Шаблоны сообщений", "Message Templates"), "", { [weak self] in guard let self else { return }; self.push(eliteAutomationMessageTemplatesController(context: self.context)) }),
            .action(self.l("Согласованные тестовые чаты", "Agreed Test Chats"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationTestChatsController(context: self.context, store: store)) }),
            .action(self.l("Переменные аккаунта", "Account Variables"), "\(state.variables.count)", { [weak self] in guard let self else { return }; self.push(EliteAutomationVariablesController(context: self.context, store: store)) }),
            .action(self.l("История выполнения", "Execution History"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationHistoryController(context: self.context, store: store)) }),
            .action(self.l("Импортировать из файла", "Import from File"), "", { [weak self] in
                guard let self else { return }
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
                picker.delegate = self; self.present(picker, animated: true)
            }),
            .action(self.l("Экспортировать всё", "Export All"), "", { [weak self] in self?.export(store: store) })
        ])
        return result
    }
    private func create() {
        guard let store = self.context.engine.automations.store else { return }
        let document = EAAutomation(name: self.l("Новая автоматизация", "New Automation"))
        do { try store.update { $0.automations.append(document) }; self.edit(document, store: store) }
        catch { self.show(error) }
    }
    private func setEnabled(_ document: EAAutomation, enabled: Bool, store: EAStore) {
        if enabled && store.snapshot().drafts[document.id] != nil {
            eliteAlert(self, context: self.context, title: self.l("Сначала сохраните черновик", "Save the Draft First"), text: self.l("Откройте автоматизацию и сохраните изменения перед включением.", "Open the automation and save your changes before enabling it.")); return
        }
        let session = EliteAutomationEditorSession(context: self.context, store: store, document: document)
        if enabled {
            let issues = session.registry.validate(document).filter { $0.severity == .error }
            if !issues.isEmpty { eliteAlert(self, context: self.context, title: self.l("Проверьте автоматизацию", "Check Automation"), text: issues.map(\.message).joined(separator: "\n")); return }
        }
        let missing = enabled ? session.requiredPermissions().subtracting(document.permissions) : []
        let save = { [weak self] in
            guard let self else { return }
            do { try store.update { state in if let index = state.automations.firstIndex(where: { $0.id == document.id }) { state.automations[index].enabled = enabled; state.automations[index].permissions.formUnion(missing) } } }
            catch { self.show(error) }
        }
        if missing.isEmpty { save() }
        else { eliteActions(self, context: self.context, title: self.l("Разрешить автоматизации?\n", "Allow this automation?\n") + missing.sorted().map { eaPermissionTitle($0, context: self.context) }.joined(separator: "\n"), actions: [(self.l("Разрешить и включить", "Allow and Enable"), false, save)]) }
    }
    private func edit(_ document: EAAutomation, store: EAStore) {
        self.push(EliteAutomationDocumentController(context: self.context, session: EliteAutomationEditorSession(context: self.context, store: store, document: document)))
    }
    private func show(_ error: Error) { eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить", "Could not save"), text: error.localizedDescription) }
    private func export(store: EAStore) {
        do {
            let data = try store.export(automationIds: store.snapshot().automations.map(\.id))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Elite-Automations-" + UUID().uuidString + ".eliteautomation")
            try data.write(to: file, options: .atomic)
            self.exportedFile = file
            eliteShare(self, items: [file])
        } catch { self.show(error) }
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
        } catch { self.show(error) }
    }
}

final class EliteAutomationDocumentController: EliteListController {
    let session: EliteAutomationEditorSession
    init(context: AccountContext, session: EliteAutomationEditorSession) {
        self.session = session
        super.init(context: context, title: session.document.name)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Сохранить", "Save")), style: .bold, enabled: true, action: { [weak self] in self?.save() })
    }
    override func sections() -> [[EliteRow]] {
        let document = self.session.document
        var result: [[EliteRow]] = [[
            .input(self.l("Название", "Name"), document.name, { [weak self] value in self?.session.change { $0.name = value } }),
            .action(self.l("Описание", "Description"), document.description, { [weak self] in guard let self else { return }; eliteAutomationEditText(self, context: self.context, title: self.l("Описание", "Description"), value: document.description) { [weak self] value in self?.session.change { $0.description = value } } }),
            .action(self.l("Значок", "Icon"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationIconController(context: self.context) { [weak self] value in self?.session.change { $0.icon = value } }) }),
            .action(self.l("Цвет", "Color"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationColorController(context: self.context, color: eaColor(document.color)) { [weak self] value in self?.session.change { $0.color = eaColorText(value) } }) }),
            .input(self.l("Папка", "Folder"), document.folder, { [weak self] value in self?.session.change { $0.folder = value } })],
            [.header(self.l("Когда", "When")),
             .action(self.session.registry.descriptor(id: document.trigger)?.title ?? document.trigger, "", { [weak self] in
                 guard let self else { return }
                 self.push(EliteAutomationCatalogController(context: self.context, store: self.session.store, kind: .trigger) { [weak self] descriptor in self?.session.change { $0.trigger = descriptor.id }; self?.reloadEntries() })
             }),
             .action(self.l("Только если", "Only If"), document.condition == nil ? self.l("Без ограничений", "No filter") : self.l("Условие настроено", "Condition configured"), { [weak self] in
                 guard let self else { return }
                 self.push(EliteAutomationConditionController(context: self.context, session: self.session, condition: document.condition ?? .all([])) { [weak self] condition in self?.session.change { $0.condition = condition } })
             })],
            [.action(self.l("Действия", "Actions"), "\(document.blocks.count)", { [weak self] in guard let self else { return }; self.push(eaCanvas(context: self.context, session: self.session)) }),
             .action(self.l("Тест без отправки", "Test without sending"), "", { [weak self] in guard let self else { return }; eaRun(self, session: self.session, dryRun: true) }),
             .action(self.l("Запустить", "Run"), "", { [weak self] in guard let self else { return }; eaRun(self, session: self.session, dryRun: false) })],
            [.header(self.l("Выполнение", "Execution")),
             .toggle(self.l("Включено", "Enabled"), document.enabled, { [weak self] value in self?.session.change { $0.enabled = value } }),
             .action(self.l("Приоритет", "Priority"), "\(document.priority)", { [weak self] in self?.number(self?.l("Приоритет", "Priority") ?? "Priority", value: Double(document.priority)) { value, document in document.priority = Int(value) } }),
             .action(self.l("Пауза между запусками", "Cooldown"), eaValueTitle(.number(document.cooldown)) + " s", { [weak self] in self?.number(self?.l("Секунды", "Seconds") ?? "Seconds", value: document.cooldown) { value, document in document.cooldown = max(0, value) } }),
             .action(self.l("Срок актуальности события", "Maximum event age"), eaValueTitle(.number(document.maximumEventAge)) + " s", { [weak self] in self?.number(self?.l("Секунды", "Seconds") ?? "Seconds", value: document.maximumEventAge) { value, document in document.maximumEventAge = max(1, value) } }),
             .info(self.l("iOS запускает фоновые задачи по возможности. Старые события пропускаются; после принудительного закрытия непрерывная работа недоступна.", "iOS schedules background work when possible. Stale events are skipped; continuous execution is unavailable after force quit."))],
            [.action(self.l("Создать кнопку для автоматизации", "Create a Button"), "", { [weak self] in self?.makeButton() }),
             .action(self.l("Экспортировать", "Export"), "", { [weak self] in self?.export() }),
             .action(self.l("Дублировать", "Duplicate"), "", { [weak self] in self?.duplicate() }),
             .action(self.l("Удалить", "Delete"), "", { [weak self] in self?.remove() })]
        ]
        if document.trigger == "schedule.due" { result.insert([.action(self.l("Расписание", "Schedule"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationScheduleController(context: self.context, session: self.session)) })], at: 2) }
        if let error = self.session.error { result.insert([.info(error)], at: 0) }
        return result
    }
    private func number(_ title: String, value: Double, update: @escaping (Double, inout EAAutomation) -> Void) {
        eliteAutomationEditText(self, context: self.context, title: title, value: eaValueTitle(.number(value))) { [weak self] text in
            guard let self else { return }
            guard let value = Double(text), value.isFinite, abs(value) < Double(Int.max) else { eliteAlert(self, context: self.context, title: self.l("Введите число", "Enter a number"), text: ""); return }
            self.session.change { update(value, &$0) }; self.reloadEntries()
        }
    }
    private func save() {
        let permissions = self.session.requiredPermissions()
        let complete = { [weak self] in
            guard let self else { return }
            do { try self.session.save(); self.reloadEntries() }
            catch { eliteAlert(self, context: self.context, title: self.l("Проверьте автоматизацию", "Check the automation"), text: error.localizedDescription) }
        }
        let missing = permissions.subtracting(self.session.document.permissions)
        if missing.isEmpty { complete() }
        else {
            eliteActions(self, context: self.context, title: self.l("Разрешить действия этой автоматизации?\n", "Allow this automation to perform these actions?\n") + missing.sorted().map { eaPermissionTitle($0, context: self.context) }.joined(separator: "\n"), actions: [(self.l("Разрешить и сохранить", "Allow and Save"), false, { [weak self] in self?.session.change { $0.permissions.formUnion(missing) }; complete() })])
        }
    }
    private func makeButton() {
        var button = EAButton(title: self.session.document.name, icon: self.session.document.icon, color: self.session.document.color, automationId: self.session.document.id)
        button.order = self.session.store.snapshot().buttons.count
        do { try self.session.save(); try self.session.store.update { $0.buttons.append(button) }; self.push(EliteAutomationButtonController(context: self.context, store: self.session.store, buttonId: button.id)) }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось создать кнопку", "Could not create button"), text: error.localizedDescription) }
    }
    private func duplicate() {
        var copy = self.session.document
        copy.id = UUID().uuidString; copy.name += self.l(" — копия", " — Copy"); copy.enabled = false; copy.blocks = eaCloneBlocks(copy.blocks)
        do { try self.session.store.update { $0.automations.append(copy) }; self.push(EliteAutomationDocumentController(context: self.context, session: .init(context: self.context, store: self.session.store, document: copy))) }
        catch { eliteAlert(self, context: self.context, title: self.l("Не удалось скопировать", "Could not duplicate"), text: error.localizedDescription) }
    }
    private func export() {
        do {
            try self.session.save()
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
    private func remove() {
        eliteActions(self, context: self.context, title: self.l("Удалить автоматизацию и связанные кнопки?", "Delete this automation and its buttons?"), actions: [(self.l("Удалить", "Delete"), true, { [weak self] in
            guard let self else { return }
            do {
                try self.session.store.update { state in
                    state.automations.removeAll { $0.id == self.session.document.id }; state.drafts.removeValue(forKey: self.session.document.id)
                    state.buttons.removeAll { $0.automationId == self.session.document.id }; state.schedules.removeAll { $0.automationId == self.session.document.id }
                }
                (self.navigationController as? NavigationController)?.filterController(self, animated: true)
            } catch { eliteAlert(self, context: self.context, title: self.l("Не удалось удалить", "Could not delete"), text: error.localizedDescription) }
        })])
    }
}
