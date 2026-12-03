import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import EliteAutomation

func eaPermissionTitle(_ permission: String, context: AccountContext) -> String {
    switch permission {
    case "telegram.write": return eliteText(context, "Отправка сообщений, изменения чатов и своего профиля в Telegram", "Send messages and change chats and your Telegram profile")
    case "local.settings": return eliteText(context, "Изменение настроек Elite на устройстве", "Change Elite settings on this device")
    case "local.history.erase": return eliteText(context, "Удаление сохранённых копий сообщений с устройства", "Erase retained messages from this device")
    case "local.presentation": return eliteText(context, "Изменение оформления профилей только для вас", "Customize how profiles appear to you")
    case "local.clipboard": return eliteText(context, "Копирование в буфер обмена", "Copy to clipboard")
    case "local.navigation": return eliteText(context, "Открытие чатов и профилей", "Open chats and profiles")
    default: return permission.replacingOccurrences(of: ".", with: " ").capitalized
    }
}

func eaRun(_ presenter: ViewController, session: EliteAutomationEditorSession, dryRun: Bool, buttonInputs: [String: EAValue] = [:]) {
    presenter.push(EliteAutomationRunController(context: session.context, session: session, dryRun: dryRun, buttonInputs: buttonInputs))
}

private final class EliteAutomationRunController: EliteListController {
    private let session: EliteAutomationEditorSession
    private let dryRun: Bool
    private let eventKind: String
    private var values: [String: EAValue] = [:]
    private var selectedChat = ""
    private var showsInputOptions = false
    private var showsTrace = false
    private var running = false
    private var record: EARunRecord?
    private var cancellation: EACancellation?
    init(context: AccountContext, session: EliteAutomationEditorSession, dryRun: Bool, buttonInputs: [String: EAValue]) {
        self.session = session; self.dryRun = dryRun
        let eventKind = buttonInputs.isEmpty ? session.document.trigger : "button.pressed"
        self.eventKind = eventKind
        self.values = ["chatType": .text("private"), "isBot": .bool(false)]
        if eventKind.hasPrefix("message.") && eventKind != "message.read" && eventKind != "message.deleted" {
            let subtype = eaIncomingTypes.dropFirst().first { $0.id == eventKind }?.id
            let kind = subtype.map { String($0.dropFirst("message.".count)) } ?? "text"
            let text = eventKind == "message.link" ? "https://telegram.org" : kind == "text" ? eliteText(context, "Привет", "Hello") : ""
            self.values.merge(["messageType": .text(kind == "audio" ? "file" : kind), "mediaType": .text(kind),
                               "text": .text(text), "textLength": .number(Double(text.count)), "hasMedia": .bool(kind != "text"),
                               "caption": .text(""), "hasLink": .bool(!EliteContentTools.links(in: text).isEmpty),
                               "isReply": .bool(eventKind == "message.replyReceived"), "hasMention": .bool(eventKind == "message.mentioned")],
                              uniquingKeysWith: { _, value in value })
        }
        self.values.merge(buttonInputs, uniquingKeysWith: { _, pressed in pressed })
        if eventKind == "button.anyPressed", let first = session.store.snapshot().buttons.filter({ $0.appearance["editorDraft"]?.bool != true }).min(by: { ($0.order, $0.id) < ($1.order, $1.id) }) {
            let button = first.resolvingAppearance(variables: ["anonymous": .bool(context.account.network.eliteSettings.isEnabled)])
            self.values.merge(button.pressValues(gesture: "tap"), uniquingKeysWith: { _, pressed in pressed })
        }
        let testTitle = buttonInputs.isEmpty ? eliteText(context, "Тест автоматизации", "Test Automation") : eliteText(context, "Тест кнопки", "Test Button")
        super.init(context: context, title: dryRun ? testTitle : eliteText(context, "Запуск автоматизации", "Run Automation"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.cancellation?.cancel() }
    override func navigationAction() -> ItemListNavigationButton? {
        let hasInputs = self.eventKind != "button.anyPressed" || self.session.store.snapshot().buttons.contains(where: { $0.id == self.values["buttonId"]?.string && $0.appearance["editorDraft"]?.bool != true })
        let unsaved = self.session.store.snapshot().automations.first { $0.id == self.session.document.id } != self.session.document
        let title = self.dryRun ? self.l("Проверить", "Test") : unsaved ? self.l("Сохранить и запустить", "Save and Run") : self.l("Запустить", "Run")
        return ItemListNavigationButton(content: .text(self.running ? self.l("Стоп", "Stop") : title), style: .bold, enabled: self.running || hasInputs, action: { [weak self] in guard let self else { return }; if self.running { self.cancellation?.cancel() } else { self.begin() } })
    }
    override func sections() -> [[EliteRow]] {
        var result: [[EliteRow]] = [[.info(self.dryRun ? self.l("Демонстрационные данные. Сообщения не отправляются, настройки и кнопки не изменяются.", "Demo inputs. Messages are not sent and settings and buttons are not changed.") : self.l("Действия будут выполнены в вашем аккаунте.", "Actions will run in your account."))],
            [.action(self.l("Чат для запуска", "Chat for This Run"), self.selectedChat.isEmpty ? self.l("Выбрать", "Choose") : self.selectedChat, { [weak self] in
                guard let self, !self.running else { return }
                eliteAutomationSelectPeer(self, context: self.context) { [weak self] peer in
                    guard let self else { return }
                    self.values.merge(self.context.engine.automations.peerValues(peer), uniquingKeysWith: { _, new in new })
                    self.values["sender"] = .reference(type: .user, id: String(peer.id.toInt64()))
                    self.values["chatTitle"] = .text(peer.debugDisplayTitle)
                    self.values["originalName"] = .text(peer.debugDisplayTitle)
                    self.selectedChat = peer.debugDisplayTitle
                    self.reloadEntries()
                }
            })]]
        if self.eventKind == "button.pressed", let name = self.values["buttonTitle"]?.string {
            result.insert([.info(name + " · " + self.gestureTitle(self.values["gesture"]?.string ?? "tap"))], at: 1)
        }
        let isMessage = self.eventKind.hasPrefix("message.")
        if isMessage || self.showsInputOptions {
            result.append([.namedInput(self.l("Текст", "Text"), self.l("Текст сообщения", "Message text"), self.values["text"]?.string ?? "", { [weak self] text in
                self?.values["text"] = .text(text)
                self?.values["textLength"] = .number(Double(text.count))
                self?.values["hasLink"] = .bool(!EliteContentTools.links(in: text).isEmpty)
                if self?.values["hasMedia"]?.bool == true { self?.values["caption"] = .text(text) }
            })])
        }
        if self.showsInputOptions {
            result.append([.toggle(self.l("Собеседник — бот", "Chat User Is a Bot"), self.values["isBot"]?.bool ?? false, { [weak self] in self?.values["isBot"] = .bool($0) })])
        }
        result.append([.action(self.showsInputOptions ? self.l("Скрыть дополнительные данные", "Hide Extra Inputs") : self.l("Дополнительные данные", "More Inputs"), "", { [weak self] in
            self?.showsInputOptions.toggle(); self?.reloadEntries()
        })])
        if self.eventKind == "button.anyPressed" {
            let live: [String: EAValue] = ["anonymous": .bool(self.context.account.network.eliteSettings.isEnabled)]
            let buttons = self.session.store.snapshot().buttons.filter { $0.appearance["editorDraft"]?.bool != true }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }.map { $0.resolvingAppearance(variables: live) }
            let gesture = self.values["gesture"]?.string ?? "tap"
            if buttons.isEmpty {
                result.append([.info(self.l("Для проверки нужна пользовательская кнопка.", "Create a custom button to test this event."))])
            } else {
                result.insert([
                    .action(self.l("Нажатая кнопка", "Pressed Button"), buttons.first(where: { $0.id == self.values["buttonId"]?.string })?.title ?? self.l("Выбрать", "Choose"), { [weak self] in
                        guard let self, !self.running else { return }
                        self.choices(self.l("Нажатая кнопка", "Pressed Button"), labels: buttons.map(\.title)) { [weak self] index in
                            self?.values.merge(buttons[index].pressValues(gesture: gesture), uniquingKeysWith: { _, pressed in pressed })
                            self?.reloadEntries()
                        }
                    }),
                    .action(self.l("Жест", "Gesture"), self.gestureTitle(gesture), { [weak self] in
                        guard let self, !self.running else { return }
                        let gestures = ["tap", "long", "double"]
                        self.choices(self.l("Жест", "Gesture"), labels: gestures.map(self.gestureTitle)) { [weak self] index in
                            self?.values["gesture"] = .text(gestures[index]); self?.reloadEntries()
                        }
                    })
                ], at: 1)
            }
        }
        if self.running { result.append([.info(self.l("Выполняется…", "Running…"))]) }
        if let record = self.record {
            let trace = eaHistoryRows(record, context: self.context, showInputs: self.showsTrace)
            result.insert(contentsOf: trace + [[.action(self.showsTrace ? self.l("Скрыть входные данные", "Hide Inputs") : self.l("Показать входные данные", "Show Inputs"), "", { [weak self] in self?.showsTrace.toggle(); self?.reloadEntries() })]], at: 0)
        }
        return result
    }
    private func begin() {
        let permissions = self.session.requiredPermissions()
        let missing = permissions.subtracting(self.session.document.permissions)
        let start = { [weak self] in
            guard let self else { return }
            do { if !self.dryRun { try self.session.save() } }
            catch { eliteAlert(self, context: self.context, title: self.l("Проверьте автоматизацию", "Check Automation"), text: error.localizedDescription); return }
            self.running = true; self.record = nil; self.reloadEntries()
            let completion: (EARunRecord) -> Void = { [weak self] record in
                Queue.mainQueue().async { [weak self] in self?.running = false; self?.record = record; self?.cancellation = nil; self?.reloadEntries() }
            }
            let service = self.context.engine.automations
            if self.dryRun {
                self.cancellation = service.runtime?.preview(automation: self.session.document, event: service.event(kind: self.eventKind, values: self.values), completion: completion)
            } else {
                self.cancellation = service.run(automationId: self.session.document.id, dryRun: false, values: self.values, completion: completion)
            }
            if self.cancellation == nil {
                self.running = false
                self.reloadEntries()
                eliteAlert(self, context: self.context, title: self.l("Не удалось начать запуск", "Could Not Start"), text: service.storageError ?? self.l("Движок автоматизаций недоступен для этого аккаунта.", "Automations are unavailable for this account."))
            }
        }
        if self.dryRun || missing.isEmpty { start() }
        else { eliteActions(self, context: self.context, title: self.l("Разрешить выполнение?\n", "Allow execution?\n") + missing.sorted().map { eaPermissionTitle($0, context: self.context) }.joined(separator: "\n"), actions: [(self.l("Разрешить и запустить", "Allow and Run"), false, { [weak self] in self?.session.change { $0.permissions.formUnion(missing) }; start() })]) }
    }
}

func eaHistoryRows(_ record: EARunRecord, context: AccountContext, showInputs: Bool = true) -> [[EliteRow]] {
    var result: [[EliteRow]] = [[.header(eaStatusTitle(record.status, context: context)), .info(DateFormatter.localizedString(from: record.startedAt, dateStyle: .short, timeStyle: .medium))]]
    if record.result != .null { result[0].append(.info(eaValueTitle(record.result))) }
    if let error = record.error { result.append([.info(error)]) }
    if showInputs && !record.event.values.isEmpty { result.append([.header(eliteText(context, "Входные данные", "Input")), .info(eaValueTitle(.object(record.event.values)))]) }
    for (index, step) in record.steps.enumerated() {
        let title = context.engine.automations.registry.descriptor(id: step.action).map { eaEditorComponentTitle($0, context: context) } ?? step.action
        var rows: [EliteRow] = [.header("\(index + 1). " + title)]
        if showInputs && !step.input.isEmpty { rows.append(.info(eaValueTitle(.object(step.input)))) }
        if let error = step.error { rows.append(.info(error)) }
        else if step.result != .null { rows.append(.info(eaValueTitle(step.result))) }
        result.append(rows)
    }
    return result
}

final class EliteAutomationHistoryController: EliteListController {
    private let store: EAStore
    private let automationId: String?
    private let record: EARunRecord?

    init(context: AccountContext, store: EAStore, automationId: String? = nil, record: EARunRecord? = nil) {
        self.store = store
        self.automationId = automationId
        self.record = record
        super.init(context: context, title: record == nil ? eliteText(context, "История выполнения", "Run History") : eliteText(context, "Результат запуска", "Run Result"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [[EliteRow]] {
        if let record { return eaHistoryRows(record, context: self.context) }
        let state = self.store.snapshot()
        let records = state.runHistory(for: self.automationId)
        guard !records.isEmpty else { return [[.info(self.l("Запусков пока нет.", "No runs yet."))]] }
        var sections: [[EliteRow]] = [records.map { record in
            let status = eaStatusTitle(record.status, context: self.context)
            let title = state.automations.first { $0.id == record.automationId }?.name ?? self.l("Удалённая автоматизация", "Deleted Automation")
            let time = DateFormatter.localizedString(from: record.startedAt, dateStyle: .short, timeStyle: .short)
            return .action(self.automationId == nil ? title : status, self.automationId == nil ? status + " · " + time : time, { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationHistoryController(context: self.context, store: self.store, record: record))
            })
        }]
        let finished = Set(records.filter { $0.status != .running }.map(\.id))
        if !finished.isEmpty {
            sections.append([.action(self.l("Очистить историю", "Clear History"), "", { [weak self] in
                guard let self else { return }
                let question = self.automationId == nil ? self.l("Удалить историю завершённых запусков всех автоматизаций?", "Clear completed runs for all automations?") : self.l("Удалить историю завершённых запусков этой автоматизации?", "Clear completed runs for this automation?")
                eliteActions(self, context: self.context, title: question, actions: [(self.l("Очистить", "Clear"), true, { [weak self] in
                    guard let self else { return }
                    do { try self.store.update { $0.clearCompletedRuns(finished, for: self.automationId) }; self.reloadEntries() }
                    catch { eliteAlert(self, context: self.context, title: self.l("Не удалось очистить", "Could not clear"), text: error.localizedDescription) }
                })])
            })])
        }
        return sections
    }
}

private func eaStatusTitle(_ status: EARunStatus, context: AccountContext) -> String {
    switch status {
    case .running: return eliteText(context, "Выполняется", "Running")
    case .succeeded: return eliteText(context, "Выполнено", "Completed")
    case .failed: return eliteText(context, "Ошибка", "Failed")
    case .cancelled: return eliteText(context, "Отменено", "Cancelled")
    case .skipped: return eliteText(context, "Пропущено", "Skipped")
    }
}

final class EliteAutomationImportController: EliteListController {
    private let store: EAStore
    private let review: EAImportReview
    private var permissions = Set<String>()
    init(context: AccountContext, store: EAStore, review: EAImportReview) { self.store = store; self.review = review; super.init(context: context, title: eliteText(context, "Проверка импорта", "Review Import")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Импортировать", "Import")), style: .bold, enabled: !self.review.issues.contains { $0.severity == .error } && self.review.requiredPermissions.isSubset(of: self.permissions), action: { [weak self] in
            guard let self else { return }
            do { try self.store.importReviewed(self.review, permissions: self.permissions); (self.navigationController as? NavigationController)?.filterController(self, animated: true) }
            catch { eliteAlert(self, context: self.context, title: self.l("Импорт не выполнен", "Import Failed"), text: error.localizedDescription) }
        })
    }
    override func sections() -> [[EliteRow]] {
        var result: [[EliteRow]] = [[.info(self.l("Автоматизации будут импортированы выключенными. Проверьте каждую перед включением.", "Imported automations start disabled. Review each one before enabling it."))],
            self.review.automations.map { automation in .action(automation.name, automation.description, { [weak self] in guard let self else { return }; self.push(EliteAutomationImportDetailsController(context: self.context, automation: automation)) }) },
            [.header(self.l("Разрешения", "Permissions"))] + self.review.requiredPermissions.sorted().map { permission in .toggle(eaPermissionTitle(permission, context: self.context), self.permissions.contains(permission), { [weak self] value in if value { self?.permissions.insert(permission) } else { self?.permissions.remove(permission) } }) }]
        let errors = self.review.issues.filter { $0.severity == .error }
        if !errors.isEmpty { result.append([.header(self.l("Нужно исправить", "Needs Attention"))] + errors.map { .info($0.message) }) }
        return result
    }
}

private final class EliteAutomationImportDetailsController: EliteListController {
    private let automation: EAAutomation
    init(context: AccountContext, automation: EAAutomation) { self.automation = automation; super.init(context: context, title: automation.name) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        let registry = self.context.engine.automations.registry
        func conditionTitle(_ condition: EACondition) -> String {
            switch condition {
            case let .compare(left, operation, right, _):
                let titles: [EAComparison: String] = [.equal: self.l("равно", "is"), .notEqual: self.l("не равно", "is not"), .contains: self.l("содержит", "contains"), .notContains: self.l("не содержит", "does not contain"), .beginsWith: self.l("начинается с", "starts with"), .endsWith: self.l("заканчивается на", "ends with"), .greater: ">", .less: "<", .greaterOrEqual: "≥", .lessOrEqual: "≤"]
                return eaExpressionTitle(left, registry: registry) + " " + (titles[operation] ?? "=") + " " + eaExpressionTitle(right, registry: registry)
            case let .all(values): return values.map(conditionTitle).joined(separator: self.l(" И ", " AND "))
            case let .any(values): return values.map(conditionTitle).joined(separator: self.l(" ИЛИ ", " OR "))
            case let .not(value): return self.l("НЕ ", "NOT ") + conditionTitle(value)
            }
        }
        var rows: [[EliteRow]] = [[.header(self.l("Когда", "When")), .info(registry.descriptor(id: self.automation.trigger)?.title ?? self.l("Недоступный триггер", "Unavailable Trigger")), .info(self.automation.description)]]
        if let condition = self.automation.condition { rows.append([.header(self.l("Только если", "Only If")), .info(conditionTitle(condition))]) }
        func visit(_ blocks: [EABlock], depth: Int, otherwise: Bool = false) {
            for block in blocks {
                let descriptor = registry.descriptor(id: block.component)
                let prefix = String(repeating: "  ", count: min(depth, 6)) + (otherwise ? self.l("Иначе: ", "Otherwise: ") : "")
                var detail: [String] = []
                if let condition = block.condition { detail.append(conditionTitle(condition)) }
                for key in block.parameters.keys.sorted() {
                    let title = descriptor?.parameters.first { $0.id == key }?.title ?? key.replacingOccurrences(of: "Id", with: "")
                    let description: String
                    if ["automationId", "buttonId", "templateId"].contains(key) { description = self.l("Выбранный элемент — проверьте после импорта", "Selected item — review after import") }
                    else { description = eaExpressionTitle(block.parameters[key]!, registry: registry) }
                    detail.append(title + ": " + description)
                }
                rows.append([.header(prefix + eaBlockTitle(block, context: self.context, registry: registry)), .info(detail.joined(separator: "\n"))])
                visit(block.children, depth: depth + 1); visit(block.otherwise, depth: depth + 1, otherwise: true)
            }
        }
        visit(self.automation.blocks, depth: 0)
        return rows
    }
}

final class EliteAutomationScheduleController: EliteListController {
    private let session: EliteAutomationEditorSession
    init(context: AccountContext, session: EliteAutomationEditorSession) { self.session = session; super.init(context: context, title: eliteText(context, "Расписание", "Schedule")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        let schedules = self.session.store.snapshot().schedules.filter { $0.automationId == self.session.document.id }
        var result: [[EliteRow]] = [[.info(self.l("Проверяется, пока Elite открыт. Если время пропущено, применяется выбранный срок актуальности; просроченные действия не выполняются.", "Checked while Elite is open. Missed times follow your maximum lateness policy; expired actions are skipped."))]]
        for schedule in schedules {
            result.append([
                .action(self.l("Дата и время", "Date and Time"), DateFormatter.localizedString(from: schedule.nextDate, dateStyle: .medium, timeStyle: .short), { [weak self] in guard let self else { return }; self.push(EliteAutomationDateController(context: self.context, date: schedule.nextDate) { [weak self] value in self?.update(schedule.id) { $0.nextDate = value } }) }),
                .action(self.l("Повторять", "Repeat"), schedule.interval.map { eaValueTitle(.number($0)) + " s" } ?? self.l("Один раз", "Once"), { [weak self] in
                    guard let self else { return }
                    let intervals: [Double?] = [nil, 60, 900, 3600, 86400, 604800]
                    self.choices(self.l("Повторять", "Repeat"), labels: [self.l("Один раз", "Once"), self.l("Каждую минуту", "Every Minute"), self.l("Каждые 15 минут", "Every 15 Minutes"), self.l("Каждый час", "Hourly"), self.l("Каждый день", "Daily"), self.l("Каждую неделю", "Weekly")]) { [weak self] index in self?.update(schedule.id) { $0.interval = intervals[index] } }
                }),
                .action(self.l("Удалить время", "Remove Time"), "", { [weak self] in guard let self else { return }; do { try self.session.store.update { $0.schedules.removeAll { $0.id == schedule.id } }; self.reloadEntries() } catch { self.show(error) } })
            ])
        }
        result.append([.action(self.l("Добавить время", "Add Time"), "", { [weak self] in
            guard let self else { return }
            self.push(EliteAutomationDateController(context: self.context, date: Date().addingTimeInterval(3600)) { [weak self] date in
                guard let self else { return }
                do { try self.session.store.update { $0.schedules.append(EASchedule(automationId: self.session.document.id, nextDate: date, maximumLateness: self.session.document.maximumEventAge)) }; self.reloadEntries() }
                catch { self.show(error) }
            })
        })])
        return result
    }
    private func show(_ error: Error) { eliteAlert(self, context: self.context, title: self.l("Ошибка сохранения", "Save Failed"), text: error.localizedDescription) }
    private func update(_ id: String, change: (inout EASchedule) -> Void) {
        do { try self.session.store.update { state in if let index = state.schedules.firstIndex(where: { $0.id == id }) { change(&state.schedules[index]) } }; self.reloadEntries() }
        catch { self.show(error) }
    }
}

final class EliteAutomationDateController: ViewController {
    private let context: AccountContext
    private let picker = UIDatePicker()
    private let date: Date
    private let updated: (Date) -> Void
    init(context: AccountContext, date: Date, updated: @escaping (Date) -> Void) {
        self.context = context; self.date = date; self.updated = updated
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: context.sharedContext.currentPresentationData.with { $0 }))
        self.title = eliteText(context, "Дата и время", "Date and Time")
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: eliteText(context, "Готово", "Done"), style: .done, target: self, action: #selector(done))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode(); self.displayNodeDidLoad()
        self.displayNode.backgroundColor = self.context.sharedContext.currentPresentationData.with { $0.theme.list.itemBlocksBackgroundColor }
        self.picker.datePickerMode = .dateAndTime; self.picker.date = self.date
        self.picker.preferredDatePickerStyle = .wheels
        self.view.addSubview(self.picker)
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.picker.frame = CGRect(x: 0, y: top + 20, width: layout.size.width, height: 250)
    }
    @objc private func done() { self.updated(self.picker.date); (self.navigationController as? NavigationController)?.filterController(self, animated: true) }
}
