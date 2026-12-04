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

func eaShareAutomationPackage(_ presenter: EliteListController, store: EAStore, automationIds: [String] = [], editing: EAAutomation? = nil, buttonIds: [String] = []) {
    do {
        let data = try store.export(automationIds: automationIds, editing: editing, buttonIds: buttonIds)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Elite-" + UUID().uuidString + ".eliteautomation")
        try data.write(to: file, options: .atomic)
        eliteShare(presenter, items: [file]) { try? FileManager.default.removeItem(at: file) }
    } catch { eliteAlert(presenter, context: presenter.context, title: presenter.l("Экспорт не выполнен", "Export Failed"), text: error.localizedDescription) }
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

func eaExpressionTitle(_ value: EAExpression, registry: EARegistry, context: AccountContext) -> String {
    func componentTitle(_ name: String) -> String {
        if let descriptor = registry.descriptor(id: name) { return eaEditorComponentTitle(descriptor, context: context) }
        return name.hasPrefix("chat.") ? String(name.dropFirst(5)) : name
    }
    func title(_ part: EAExpression) -> String { eaExpressionTitle(part, registry: registry, context: context) }
    switch value {
    case let .literal(value): return eaValueTitle(value)
    case let .variable(name), let .event(name): return "[" + componentTitle(name) + "]"
    case .result: return "[" + eliteText(context, "Результат действия", "Action Result") + "]"
    case let .transform(input, name, arguments):
        let suffix = arguments.isEmpty ? "" : " " + arguments.map(title).joined(separator: ", ")
        return title(input) + " → " + componentTitle(name) + suffix
    case let .interpolate(parts): return parts.map(title).joined()
    }
}

func eaParameterTitle(_ key: String, expression: EAExpression, session: EliteAutomationEditorSession) -> String {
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
    return eaExpressionTitle(expression, registry: session.registry, context: session.context)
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

final class EliteAutomationEditorSession: EliteAutomationDraftSession {
    let context: AccountContext
    init(context: AccountContext, store: EAStore, document: EAAutomation) {
        self.context = context
        super.init(store: store, registry: context.engine.automations.registry, document: document)
    }
}

private final class EliteAutomationsController: EliteListController, UIDocumentPickerDelegate {
    private var query = ""
    private var folder: String?
    private var createdDocumentId: String?
    private var changes: Disposable?
    init(context: AccountContext) {
        super.init(context: context, title: eliteAutomationsTitle(context))
        self.changes = (context.engine.automations.changes |> deliverOnMainQueue).start(next: { [weak self] in self?.reloadEntries() })
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.changes?.dispose() }
    override func viewWillAppear(_ animated: Bool) {
        if let id = self.createdDocumentId, let state = self.context.engine.automations.store?.snapshot() {
            self.createdDocumentId = nil
            if let created = state.drafts[id] ?? state.automations.first(where: { $0.id == id }) {
                if self.folder != nil { self.folder = created.folder }
                if !self.matchesSearch(created) { self.query = "" }
            }
        }
        super.viewWillAppear(animated)
    }
    private func triggerTitle(_ document: EAAutomation) -> String {
        let language = self.context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }
        if let descriptor = self.context.engine.automations.registry.descriptor(id: document.trigger) {
            return EATriggerCatalog.entry(for: descriptor, languageCode: language).title
        }
        return document.trigger.isEmpty ? self.l("Событие не выбрано", "Choose an Event") : self.l("Событие недоступно", "Event Unavailable")
    }
    private func matchesSearch(_ document: EAAutomation) -> Bool {
        let search = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return true }
        return [document.name, document.description, document.folder, self.triggerTitle(document)].contains { $0.localizedCaseInsensitiveContains(search) }
    }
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
            let title = self.l("Создать автоматизацию", "Create Automation")
            let icon = eaAutomationIcon(name: "plus", color: 0x2481cc)
            return [[.custom { [weak self] data in
                ItemListDisclosureItem(presentationData: data, icon: icon, title: title, label: "", sectionId: 0, style: .blocks, action: { [weak self] in self?.create() })
            }]]
        }
        let documents = library.filter { (self.folder == nil || $0.folder == self.folder) && self.matchesSearch($0) }.sorted { ($0.folder, $0.name) < ($1.folder, $1.name) }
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
                let trigger = self.triggerTitle(shown)
                var status = self.l("Черновик", "Draft")
                if let enabled = liveEnabled[document.id] {
                    status = enabled ? self.l("Включена", "On") : self.l("Выключена", "Off")
                    if state.drafts[document.id] != nil { status += self.l(" · Есть изменения", " · Unpublished edits") }
                }
                let icon = eaAutomationIcon(name: shown.icon, color: eaColor(shown.color))
                let title = shown.name.isEmpty ? self.l("Без названия", "Untitled") : shown.name
                let detail = title == trigger ? shown.blocks.first.map { eaBlockTitle($0, context: self.context, registry: service.registry) } : trigger
                let subtitle = detail.map { $0 + " · " + status } ?? status
                rows.append(.custom { [weak self] data in
                    ItemListDisclosureItem(presentationData: data, icon: icon, title: title, label: subtitle, labelStyle: .multilineDetailText, sectionId: 1, style: .blocks, action: { [weak self] in self?.edit(document, store: store) })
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
        self.push(EliteAutomationEventPicker(context: self.context) { [weak self] picker, event, navigation in
            guard let self else { return }
            let document: EAAutomation
            do {
                document = try EAAutomationLibrary.createDraft(for: event, folder: self.folder ?? "", in: store)
            } catch {
                eliteAlert(picker, context: self.context, title: self.l("Не удалось сохранить черновик", "Could Not Save Draft"), text: error.localizedDescription)
                return
            }
            self.createdDocumentId = document.id
            let session = EliteAutomationEditorSession(context: self.context, store: store, document: document)
            navigation.replaceController(picker, with: EliteAutomationDocumentController(context: self.context, session: session), animated: true)
        })
    }
    private func edit(_ document: EAAutomation, store: EAStore) {
        self.push(EliteAutomationDocumentController(context: self.context, session: EliteAutomationEditorSession(context: self.context, store: store, document: document)))
    }
    private func export(store: EAStore) {
        eaShareAutomationPackage(self, store: store, automationIds: store.snapshot().automations.map(\.id))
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
