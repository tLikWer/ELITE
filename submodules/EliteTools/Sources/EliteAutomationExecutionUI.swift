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
    private var chatInputs: [String: EAValue] = [:]
    private var senderInputs: [String: EAValue] = [:]
    private var accountInputs: [String: EAValue] = [:]
    private var previousChat: (id: EAValue, title: String)?
    private let accountLookup = MetaDisposable()
    private let peerLookup = MetaDisposable()
    private var loadingAccount = false
    private var selectingPeer = false

    private var incoming: Bool { eaUsesIncomingSender(self.eventKind) }
    private var independentSender: Bool {
        self.incoming && ["group", "channel", "community"].contains(self.chatInputs["chatType"]?.string ?? "")
    }
    private var eventInputs: [String: EAValue] {
        let outgoing = self.eventKind == "message.sent"
        let peers = eaEditorRunPeerValues(chat: self.chatInputs, sender: outgoing ? self.accountInputs : self.senderInputs, incoming: self.incoming || self.eventKind == "reaction.received", outgoing: outgoing)
        var inputs = self.values.merging(peers) { _, peer in peer }
        if self.dryRun, (self.eventKind.hasPrefix("message.") && !["message.read", "message.deleted"].contains(self.eventKind)) || self.eventKind == "reaction.received" {
            inputs["message"] = EAValue.previewMessage(in: inputs["chat"])
        }
        return inputs
    }
    private var showsInputOptions = false
    private var showsTrace = false
    private var showsTestInputs = false
    private var appeared = false
    private var startedPreview = false
    private var running = false
    private var record: EARunRecord?
    private var cancellation: EACancellation?
    init(context: AccountContext, session: EliteAutomationEditorSession, dryRun: Bool, buttonInputs: [String: EAValue]) {
        self.session = session; self.dryRun = dryRun
        let eventKind = buttonInputs.isEmpty ? session.document.trigger : "button.pressed"
        self.eventKind = eventKind
        if dryRun && eaEditorEventHasChat(eventKind) {
            let name = eliteText(context, "Анна", "Anna")
            self.chatInputs = ["chat": .reference(type: .chat, id: "2147483646"), "user": .reference(type: .user, id: "2147483646"),
                               "chatTitle": .text(name), "chatType": .text("private"), "firstName": .text(name), "originalName": .text(name),
                               "localName": .text(name), "hasProfilePhoto": .bool(false), "isContact": .bool(false), "isBot": .bool(false)]
            self.senderInputs = self.chatInputs
            if eventKind == "chat.switched" {
                self.previousChat = (.reference(type: .chat, id: "2147483645"), eliteText(context, "Предыдущий пример чата", "Previous Sample Chat"))
            }
        }
        if dryRun && eventKind.hasPrefix("message.") && eventKind != "message.read" && eventKind != "message.deleted" {
            let subtype = eaIncomingTypes.dropFirst().first { $0.id == eventKind }?.id
            let kind = subtype.map { String($0.dropFirst("message.".count)) } ?? "text"
            let text = eventKind == "message.link" ? "https://telegram.org" : kind == "text" ? eliteText(context, "Привет", "Hello") : ""
            self.values["messageId"] = .number(1)
            if ["photo", "video", "sticker", "gif", "voice", "videoMessage", "audio", "file"].contains(kind) {
                self.values["messageMedia"] = .reference(type: .media, id: "demo-attachment")
            }
            self.values.merge(["messageType": .text(kind == "audio" ? "file" : kind), "mediaType": .text(kind),
                               "text": .text(text), "textLength": .number(Double(text.count)), "hasMedia": .bool(kind != "text"),
                               "caption": .text(""), "hasLink": .bool(!EliteContentTools.links(in: text).isEmpty),
                               "isReply": .bool(eventKind == "message.replyReceived"), "hasMention": .bool(eventKind == "message.mentioned")],
                              uniquingKeysWith: { _, value in value })
        }
        if dryRun {
            switch eventKind {
            case "theme.changed": self.values["darkMode"] = .bool(context.sharedContext.currentPresentationData.with { $0.theme.overallDarkAppearance })
            case "connection.changed": self.values["connection"] = .text("online")
            case "chat.unreadChanged": self.values["unreadCount"] = .number(1)
            case "chat.presenceChanged": self.values["presence"] = .text("online")
            case "variable.changed":
                self.values["variable.name"] = .text(eliteText(context, "Счётчик", "Counter"))
                self.values["variable.value"] = .number(1)
            case "reaction.received": self.values["text"] = .text(eliteText(context, "Привет", "Hello"))
            default: break
            }
        }
        self.values.merge(buttonInputs, uniquingKeysWith: { _, pressed in pressed })
        if eventKind == "button.anyPressed", let first = session.store.snapshot().buttons.filter({ $0.appearance["editorDraft"]?.bool != true }).min(by: { ($0.order, $0.id) < ($1.order, $1.id) }) {
            let button = first.resolvingAppearance(variables: ["anonymous": .bool(context.account.network.eliteSettings.isEnabled)])
            self.values.merge(button.pressValues(gesture: "tap"), uniquingKeysWith: { _, pressed in pressed })
        }
        let testTitle = buttonInputs.isEmpty ? eliteText(context, "Тест автоматизации", "Test Automation") : eliteText(context, "Тест кнопки", "Test Button")
        super.init(context: context, title: dryRun ? testTitle : eliteText(context, "Запуск автоматизации", "Run Automation"))
        if dryRun, self.incoming, let senderId = session.document.condition?.eaPreviewSenderId {
            let peerId = EnginePeer.Id(senderId)
            self.selectingPeer = true
            self.peerLookup.set((context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
                TelegramEngine.EngineData.Item.Peer.IsContact(id: peerId)
            ) |> deliverOnMainQueue).start(next: { [weak self] peer, isContact in
                guard let self else { return }
                if let peer, case let .user(user) = peer, !user.isDeleted {
                    var person = context.engine.automations.peerValues(peer)
                    person["isContact"] = .bool(isContact)
                    self.chatInputs = person
                    self.senderInputs = person
                }
                self.selectingPeer = false
                self.reloadEntries()
                self.startInitialPreviewIfReady()
            }))
        }
        if eventKind == "message.sent" {
            self.loadingAccount = true
            self.accountInputs = ["user": .reference(type: .user, id: String(context.account.peerId.toInt64())), "isBot": .bool(false)]
            self.accountLookup.set((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self else { return }
                if let peer { self.accountInputs = context.engine.automations.peerValues(peer) }
                self.loadingAccount = false
                self.reloadEntries()
                self.startInitialPreviewIfReady()
            }))
        }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.peerLookup.dispose(); self.accountLookup.dispose(); self.cancellation?.cancel() }

    private func setDemoFlag(_ key: String, _ value: Bool) {
        if self.chatInputs["user"] != nil { self.chatInputs[key] = .bool(value) }
        self.senderInputs[key] = .bool(value)
        self.record = nil
    }

    private func choosePeer(sender: Bool) {
        guard !self.running else { return }
        let filter: ChatListNodePeersFilter = sender ? [.onlyPrivateChats, .excludeSecretChats] : []
        eliteAutomationSelectPeer(self, context: self.context, filter: filter) { [weak self] peer in
            guard let self else { return }
            let fields = self.context.engine.automations.peerValues(peer)
            let apply: ([String: EAValue], [String: EAValue]) -> Void = { [weak self] chat, person in
                guard let self else { return }
                self.selectingPeer = false
                if sender { self.senderInputs = person }
                else {
                    self.chatInputs = chat
                    self.senderInputs = person
                }
                self.record = nil
                self.reloadEntries()
                self.startInitialPreviewIfReady()
            }
            self.peerLookup.set(nil)
            if case .user = peer {
                self.selectingPeer = true
                self.reloadEntries()
                self.peerLookup.set((self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.IsContact(id: peer.id))
                |> deliverOnMainQueue).start(next: { contact in
                    var person = fields
                    person["isContact"] = .bool(contact)
                    apply(person, person)
                }))
            } else if case let .secretChat(secret) = peer {
                self.selectingPeer = true
                self.reloadEntries()
                self.peerLookup.set((self.context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: secret.regularPeerId),
                    TelegramEngine.EngineData.Item.Peer.IsContact(id: secret.regularPeerId)
                ) |> deliverOnMainQueue).start(next: { [weak self] user, contact in
                    guard let self else { return }
                    var person = user.map { self.context.engine.automations.peerValues($0) } ?? ["user": .reference(type: .user, id: String(secret.regularPeerId.toInt64()))]
                    person["isContact"] = .bool(contact)
                    var chat = fields
                    chat["chatTitle"] = person["chatTitle"] ?? .text(self.l("Секретный чат", "Secret Chat"))
                    apply(chat, person)
                }))
            } else { apply(fields, [:]) }
        }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.appeared = true
        self.startInitialPreviewIfReady()
    }

    override func viewWillDisappear(_ animated: Bool) {
        self.appeared = false
        super.viewWillDisappear(animated)
    }

    private var hasInputs: Bool {
        self.eventKind != "button.anyPressed" || self.session.store.snapshot().buttons.contains(where: {
            $0.id == self.values["buttonId"]?.string && $0.appearance["editorDraft"]?.bool != true
        })
    }

    private func startInitialPreviewIfReady() {
        guard self.dryRun, self.appeared, !self.startedPreview, !self.selectingPeer, !self.loadingAccount, self.hasInputs else { return }
        self.startedPreview = true
        self.begin()
    }

    override func navigationAction() -> ItemListNavigationButton? {
        let unsaved = self.session.store.snapshot().automations.first { $0.id == self.session.document.id } != self.session.document
        let title = self.dryRun ? (self.record == nil ? self.l("Проверить", "Test") : self.l("Повторить", "Test Again")) : unsaved ? self.l("Сохранить и запустить", "Save and Run") : self.l("Запустить", "Run")
        return ItemListNavigationButton(content: .text(self.running ? self.l("Стоп", "Stop") : title), style: .bold, enabled: self.running || (self.hasInputs && !self.selectingPeer && !self.loadingAccount), action: { [weak self] in guard let self else { return }; if self.running { self.cancellation?.cancel() } else { self.begin() } })
    }
    private func inputSections() -> [[EliteRow]] {
        var result: [[EliteRow]] = [[.info(self.dryRun ? self.l("Для проверки используются примерные данные.", "Preview with sample inputs.") : self.l("Действия будут выполнены в вашем аккаунте.", "Actions will run in your account."))],
            [.action(self.dryRun ? self.l("Чат для проверки", "Test Chat") : self.l("Чат для запуска", "Chat for This Run"),
                     self.chatInputs["chatTitle"]?.string ?? self.l("Без чата", "No Chat"), { [weak self] in self?.choosePeer(sender: false) })]]
        if self.dryRun && self.eventKind == "chat.switched" {
            result.append([.action(self.l("Предыдущий чат", "Previous Chat"), self.previousChat?.title ?? self.l("Выбрать", "Choose"), { [weak self] in
                guard let self, !self.running else { return }
                eliteAutomationSelectPeer(self, context: self.context) { [weak self] peer in
                    self?.previousChat = (.reference(type: .chat, id: String(peer.id.toInt64())), peer.debugDisplayTitle)
                    self?.record = nil
                    self?.reloadEntries()
                }
            })])
        }
        if !self.chatInputs.isEmpty && !eaEditorEventHasChat(self.eventKind) {
            result[1].append(.action(self.l("Убрать чат", "Clear Chat"), "", { [weak self] in
                guard let self, !self.running else { return }
                self.peerLookup.set(nil)
                self.selectingPeer = false
                self.chatInputs = [:]
                self.senderInputs = [:]
                self.record = nil
                self.reloadEntries()
            }))
        }
        if self.independentSender {
            result.append([.action(self.l("Отправитель", "Sender"), self.senderInputs["chatTitle"]?.string ?? self.l("Выбрать", "Choose"), { [weak self] in self?.choosePeer(sender: true) })])
        }
        if self.eventKind == "button.pressed", let name = self.values["buttonTitle"]?.string {
            result.insert([.info(name + " · " + self.gestureTitle(self.values["gesture"]?.string ?? "tap"))], at: 1)
        }
        let isMessage = self.eventKind.hasPrefix("message.")
        if isMessage && !["message.read", "message.deleted"].contains(self.eventKind) {
            result.append([.namedInput(self.l("Текст", "Text"), self.l("Текст сообщения", "Message text"), self.values["text"]?.string ?? "", { [weak self] text in
                guard let self, self.values["text"] != .text(text) else { return }
                self.values["text"] = .text(text)
                self.values["textLength"] = .number(Double(text.count))
                self.values["hasLink"] = .bool(!EliteContentTools.links(in: text).isEmpty)
                if self.values["hasMedia"]?.bool == true { self.values["caption"] = .text(text) }
                if self.record != nil { self.record = nil; self.reloadEntries() }
            })])
        }
        let person = self.incoming ? self.senderInputs : self.chatInputs
        if self.dryRun && person["user"] != nil {
            if self.showsInputOptions {
                let bot = self.incoming ? self.l("Отправитель — бот", "Sender Is a Bot") : self.l("Собеседник — бот", "Chat User Is a Bot")
                let contact = self.incoming ? self.l("Отправитель в контактах", "Sender Is a Contact") : self.l("Собеседник в контактах", "Chat User Is a Contact")
                result.append([.toggle(contact, person["isContact"]?.bool == true, { [weak self] in self?.setDemoFlag("isContact", $0) }),
                               .toggle(bot, person["isBot"]?.bool == true, { [weak self] in self?.setDemoFlag("isBot", $0) })])
            }
            result.append([.action(self.showsInputOptions ? self.l("Скрыть параметры собеседника", "Hide Person Details") : self.l("Параметры собеседника", "Person Details"), "", { [weak self] in
                self?.showsInputOptions.toggle(); self?.reloadEntries()
            })])
        }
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
                            self?.record = nil
                            self?.reloadEntries()
                        }
                    }),
                    .action(self.l("Жест", "Gesture"), self.gestureTitle(gesture), { [weak self] in
                        guard let self, !self.running else { return }
                        let gestures = ["tap", "long", "double"]
                        self.choices(self.l("Жест", "Gesture"), labels: gestures.map(self.gestureTitle)) { [weak self] index in
                            self?.values["gesture"] = .text(gestures[index]); self?.record = nil; self?.reloadEntries()
                        }
                    })
                ], at: 1)
            }
        }
        return result
    }

    override func sections() -> [[EliteRow]] {
        var result: [[EliteRow]] = []
        if !self.dryRun { result = self.inputSections() }
        if self.running { result.append([.info(self.l("Выполняется…", "Running…"))]) }
        if let record = self.record {
            if record.status == .skipped, record.steps.isEmpty, let rule = self.session.document.condition {
                result.append([.info(self.l("Условие запуска не выполнено", "The run condition did not match") + " · " + eaConditionSummary(rule, session: self.session))])
            }
            let trace = eaHistoryRows(record, context: self.context, showInputs: self.showsTrace)
            result.append(contentsOf: trace + [[.action(self.showsTrace ? self.l("Скрыть входные данные", "Hide Inputs") : self.l("Показать входные данные", "Show Inputs"), "", { [weak self] in self?.showsTrace.toggle(); self?.reloadEntries() })]])
        }
        if self.dryRun {
            if self.hasInputs {
                let label = self.showsTestInputs ? self.l("Скрыть тестовые данные", "Hide Test Inputs") : self.l("Изменить тестовые данные", "Edit Test Inputs")
                result.append([.action(label, "", { [weak self] in self?.showsTestInputs.toggle(); self?.reloadEntries() })])
            }
            if self.showsTestInputs || !self.hasInputs { result += self.inputSections() }
        }
        return result
    }
    private func begin() {
        guard !self.running, !self.selectingPeer, !self.loadingAccount else { return }
        let missing: Set<String> = self.dryRun ? [] : self.session.requiredPermissions().subtracting(self.session.document.permissions)
        let start = { [weak self] in
            guard let self else { return }
            do { if !self.dryRun { try self.session.save() } }
            catch { eliteAlert(self, context: self.context, title: self.l("Проверьте автоматизацию", "Check Automation"), text: error.localizedDescription); return }
            self.running = true; self.record = nil; self.reloadEntries()
            let inputs = self.eventInputs
            let completion: (EARunRecord) -> Void = { [weak self] record in
                Queue.mainQueue().async { [weak self] in
                    guard let self else { return }
                    self.running = false
                    self.record = inputs == self.eventInputs ? record : nil
                    self.cancellation = nil
                    self.reloadEntries()
                }
            }
            let service = self.context.engine.automations
            if self.dryRun {
                let event = eaEditorPreviewEvent(service.event(kind: self.eventKind, values: inputs), previousChat: self.previousChat?.id)
                self.cancellation = service.runtime?.preview(automation: self.session.document, event: event, completion: completion)
            } else {
                self.cancellation = service.run(automationId: self.session.document.id, dryRun: false, values: inputs, completion: completion)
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
    let registry = context.engine.automations.registry
    func display(_ value: EAValue) -> String {
        if case let .bool(flag) = value { return flag ? eliteText(context, "Да", "Yes") : eliteText(context, "Нет", "No") }
        if value.type == .chat, value == record.event.values["chat"], let name = record.event.values["chatTitle"]?.string { return name }
        if value.type == .user, value == record.event.values["sender"], let name = record.event.values["senderFirstName"]?.string, !name.isEmpty { return name }
        return eaValueTitle(value)
    }
    func fields(_ values: [String: EAValue], action: EAComponentDescriptor? = nil) -> [EliteRow] {
        values.keys.sorted().compactMap { key in
            guard let value = values[key] else { return nil }
            let label = action?.parameters.first { $0.id == key }?.title
                ?? registry.descriptor(id: key).map { eaEditorComponentTitle($0, context: context) } ?? key
            return .action(label, display(value), nil)
        }
    }
    var result: [[EliteRow]] = [[.header(eaStatusTitle(record.status, context: context)), .info(DateFormatter.localizedString(from: record.startedAt, dateStyle: .short, timeStyle: .medium))]]
    if record.result != .null { result[0].append(.action(eliteText(context, "Результат", "Result"), display(record.result), nil)) }
    if let error = record.error { result.append([.info(error)]) }
    if showInputs && !record.event.values.isEmpty { result.append([.header(eliteText(context, "Данные события", "Event Details"))] + fields(record.event.values)) }
    for (index, step) in record.steps.enumerated() {
        let descriptor = registry.descriptor(id: step.action)
        let title: String
        switch step.action {
        case "condition": title = eliteText(context, "Проверка условия", "Check Condition")
        case "variable.set": title = eliteText(context, "Сохранить переменную", "Set Variable")
        case "wait": title = eliteText(context, "Подождать", "Wait")
        default: title = descriptor.map { eaEditorComponentTitle($0, context: context) } ?? step.action
        }
        var rows: [EliteRow] = [.header("\(index + 1). " + title)]
        if showInputs { rows += fields(step.input, action: descriptor) }
        if let error = step.error {
            rows.append(.info(error))
        } else if record.dryRun && !showInputs && ["telegram.sendText", "telegram.reply"].contains(step.action), case let .text(message)? = step.input["text"] {
            if let recipient = step.input["chat"], recipient != .null {
                let title: String?
                if recipient == record.event.values["savedMessages"] || recipient.string == String(context.account.peerId.toInt64()) {
                    title = eliteText(context, "Избранное", "Saved Messages")
                } else if recipient == record.event.values["chat"] {
                    title = record.event.values["chatTitle"]?.string
                } else if recipient == record.event.values["sender"] {
                    title = record.event.values["senderFirstName"]?.string
                } else {
                    title = nil
                }
                if let title, !title.isEmpty { rows.append(.action(eliteText(context, "Кому", "To"), title, nil)) }
            }
            rows.append(.info(message.isEmpty ? eliteText(context, "Пустое сообщение", "Empty message") : message))
        } else if step.result != .null {
            rows.append(.info(display(step.result)))
        } else if record.dryRun && descriptor?.permissions.contains("telegram.write") == true {
            rows.append(.info(eliteText(context, "Запрос в Telegram пропущен при проверке", "Telegram request skipped in this test")))
        }
        result.append(rows)
    }
    return result
}

final class EliteAutomationHistoryController: EliteListController {
    private let store: EAStore
    private let automationId: String?
    private let record: EARunRecord?
    private var showsInputs = false

    init(context: AccountContext, store: EAStore, automationId: String? = nil, record: EARunRecord? = nil) {
        self.store = store
        self.automationId = automationId
        self.record = record
        super.init(context: context, title: record == nil ? eliteText(context, "История выполнения", "Run History") : eliteText(context, "Результат запуска", "Run Result"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [[EliteRow]] {
        if let record {
            var rows = eaHistoryRows(record, context: self.context, showInputs: self.showsInputs)
            rows.append([.action(self.showsInputs ? self.l("Скрыть входные данные", "Hide Inputs") : self.l("Показать входные данные", "Show Inputs"), "", { [weak self] in
                self?.showsInputs.toggle(); self?.reloadEntries()
            })])
            return rows
        }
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
            self.review.automations.map { automation in .action(automation.name, automation.description, { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationImportDetailsController(context: self.context, automation: automation, schedules: self.review.schedules.filter { $0.automationId == automation.id }))
            }) },
            [.header(self.l("Разрешения", "Permissions"))] + self.review.requiredPermissions.sorted().map { permission in .toggle(eaPermissionTitle(permission, context: self.context), self.permissions.contains(permission), { [weak self] value in if value { self?.permissions.insert(permission) } else { self?.permissions.remove(permission) } }) }]
        if !self.review.buttons.isEmpty {
            result.insert([.header(self.l("Кнопки для чатов", "Chat Buttons"))] + self.review.buttons.map { .info($0.title) }, at: 1)
        }
        let errors = self.review.issues.filter { $0.severity == .error }
        if !errors.isEmpty { result.append([.header(self.l("Нужно исправить", "Needs Attention"))] + errors.map { .info($0.message) }) }
        return result
    }
}

private final class EliteAutomationImportDetailsController: EliteListController {
    private let automation: EAAutomation
    private let schedules: [EASchedule]
    init(context: AccountContext, automation: EAAutomation, schedules: [EASchedule]) { self.automation = automation; self.schedules = schedules; super.init(context: context, title: automation.name) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        let registry = self.context.engine.automations.registry
        func conditionTitle(_ condition: EACondition) -> String {
            switch condition {
            case let .compare(left, operation, right, _):
                let titles: [EAComparison: String] = [.equal: self.l("равно", "is"), .notEqual: self.l("не равно", "is not"), .contains: self.l("содержит", "contains"), .notContains: self.l("не содержит", "does not contain"), .beginsWith: self.l("начинается с", "starts with"), .endsWith: self.l("заканчивается на", "ends with"), .greater: ">", .less: "<", .greaterOrEqual: "≥", .lessOrEqual: "≤"]
                return eaExpressionTitle(left, registry: registry, context: self.context) + " " + (titles[operation] ?? "=") + " " + eaExpressionTitle(right, registry: registry, context: self.context)
            case let .all(values): return values.map(conditionTitle).joined(separator: self.l(" И ", " AND "))
            case let .any(values): return values.map(conditionTitle).joined(separator: self.l(" ИЛИ ", " OR "))
            case let .not(value): return self.l("НЕ ", "NOT ") + conditionTitle(value)
            }
        }
        let language = self.context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }
        let trigger = registry.descriptor(id: self.automation.trigger).map { EATriggerCatalog.entry(for: $0, languageCode: language).title }
        var rows: [[EliteRow]] = [[.header(self.l("Когда", "When")), .info(trigger ?? self.l("Недоступный триггер", "Unavailable Trigger"))]]
        if !self.automation.description.isEmpty { rows[0].append(.info(self.automation.description)) }
        if !self.schedules.isEmpty {
            rows.append([.header(self.l("Расписание", "Schedule"))] + self.schedules.map {
                let date = $0.nextDate == .distantFuture ? self.l("Время прошло", "Time Has Passed") : DateFormatter.localizedString(from: $0.nextDate, dateStyle: .medium, timeStyle: .short)
                return .info(date + " · " + self.intervalTitle($0.interval))
            })
        }
        if let condition = self.automation.condition { rows.append([.header(self.l("Только если", "Only If")), .info(conditionTitle(condition))]) }
        func visit(_ blocks: [EABlock], depth: Int, otherwise: Bool = false) {
            for block in blocks {
                let descriptor = registry.descriptor(id: block.component)
                let prefix = String(repeating: "  ", count: min(depth, 6)) + (otherwise ? self.l("Иначе: ", "Otherwise: ") : "")
                var detail: [String] = []
                if let condition = block.condition { detail.append(conditionTitle(condition)) }
                for key in block.parameters.keys.sorted() {
                    let title = descriptor?.parameters.first { $0.id == key }.map { eaFieldTitle($0, context: self.context) } ?? key.replacingOccurrences(of: "Id", with: "")
                    let description: String
                    if ["automationId", "buttonId", "templateId"].contains(key) { description = self.l("Выбранный элемент — проверьте после импорта", "Selected item — review after import") }
                    else { description = eaExpressionTitle(block.parameters[key]!, registry: registry, context: self.context) }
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
        let schedules = self.session.schedules
        var result: [[EliteRow]] = [[.info(self.l("Проверяется, пока Elite открыт. Если время пропущено, применяется выбранный срок актуальности; просроченные действия не выполняются.", "Checked while Elite is open. Missed times follow your maximum lateness policy; expired actions are skipped."))]]
        for schedule in schedules {
            let expired = schedule.nextDate == .distantFuture
            let dateTitle = expired ? self.l("Время прошло", "Time Has Passed") : DateFormatter.localizedString(from: schedule.nextDate, dateStyle: .medium, timeStyle: .short)
            result.append([
                .action(self.l("Дата и время", "Date and Time"), dateTitle, { [weak self] in guard let self else { return }; self.push(EliteAutomationDateController(context: self.context, date: expired ? Date().addingTimeInterval(3600) : schedule.nextDate) { [weak self] value in self?.update(schedule.id) { $0.nextDate = value } }) }),
                .action(self.l("Повторять", "Repeat"), self.intervalTitle(schedule.interval), { [weak self] in
                    guard let self else { return }
                    let intervals: [Double?] = [nil, 60, 900, 3600, 86400, 604800]
                    self.choices(self.l("Повторять", "Repeat"), labels: [self.l("Один раз", "Once"), self.l("Каждую минуту", "Every Minute"), self.l("Каждые 15 минут", "Every 15 Minutes"), self.l("Каждый час", "Hourly"), self.l("Каждый день", "Daily"), self.l("Каждую неделю", "Weekly")]) { [weak self] index in self?.update(schedule.id) { $0.interval = intervals[index] } }
                }),
                .action(self.l("Удалить время", "Remove Time"), "", { [weak self] in
                    guard let self else { return }
                    self.session.changeSchedules { $0.removeAll { $0.id == schedule.id } }
                    self.reloadEntries()
                })
            ])
        }
        result.append([.action(self.l("Добавить время", "Add Time"), "", { [weak self] in
            guard let self else { return }
            self.push(EliteAutomationDateController(context: self.context, date: Date().addingTimeInterval(3600)) { [weak self] date in
                guard let self else { return }
                self.session.changeSchedules { $0.append(EASchedule(automationId: self.session.document.id, nextDate: date, maximumLateness: self.session.document.maximumEventAge)) }
                self.reloadEntries()
            })
        })])
        if let error = self.session.error { result.append([.info(error)]) }
        return result
    }
    private func update(_ id: String, change: (inout EASchedule) -> Void) {
        self.session.changeSchedules { schedules in
            if let index = schedules.firstIndex(where: { $0.id == id }) { change(&schedules[index]) }
        }
        self.reloadEntries()
    }
}

private extension EliteListController {
    func intervalTitle(_ interval: Double?) -> String {
        switch interval {
        case nil: return self.l("Один раз", "Once")
        case 60: return self.l("Каждую минуту", "Every Minute")
        case 900: return self.l("Каждые 15 минут", "Every 15 Minutes")
        case 3600: return self.l("Каждый час", "Hourly")
        case 86400: return self.l("Каждый день", "Daily")
        case 604800: return self.l("Каждую неделю", "Weekly")
        case let value?: return eaValueTitle(.number(value)) + self.l(" сек.", " sec")
        }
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
