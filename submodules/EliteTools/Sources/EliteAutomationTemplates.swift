import Foundation
import Display
import AccountContext
import TelegramCore
import ItemListUI
import EliteAutomation

private struct EliteAutomationTemplate {
    let title: String
    let description: String
    let choosePeer: Bool
    let create: (EnginePeer?) -> ([EAAutomation], [EAButton])
}

final class EliteAutomationTemplatesController: EliteListController {
    private let store: EAStore
    init(context: AccountContext, store: EAStore) { self.store = store; super.init(context: context, title: eliteText(context, "Шаблоны", "Templates")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        [[.info(self.l("Шаблон создаёт выключенную редактируемую автоматизацию. Настройте условия и проверьте тестовый запуск перед включением.", "Templates create disabled, editable automations. Configure their conditions and test them before enabling."))], self.templates.map { template in .action(template.title, template.description, { [weak self] in
            guard let self else { return }
            if template.choosePeer { eliteAutomationSelectPeer(self, context: self.context) { [weak self] peer in self?.create(template, peer: peer) } }
            else { self.create(template, peer: nil) }
        }) }]
    }
    private func create(_ template: EliteAutomationTemplate, peer: EnginePeer?) {
        let (automations, buttons) = template.create(peer)
        do {
            try self.store.update { state in state.automations.append(contentsOf: automations); state.buttons.append(contentsOf: buttons) }
            if let automation = automations.first { self.push(EliteAutomationDocumentController(context: self.context, session: .init(context: self.context, store: self.store, document: automation))) }
        } catch { eliteAlert(self, context: self.context, title: self.l("Не удалось создать шаблон", "Could not create template"), text: error.localizedDescription) }
    }
    private var templates: [EliteAutomationTemplate] {
        func action(_ id: String, _ parameters: [String: EAExpression] = [:]) -> EABlock { EABlock(kind: .action, component: id, parameters: parameters) }
        func chat(_ peer: EnginePeer?) -> EAExpression { peer.map { .literal(.reference(type: .chat, id: String($0.id.toInt64()))) } ?? .event("chat") }
        func only(_ peer: EnginePeer?) -> EACondition { .compare(.event("chat"), .equal, chat(peer), caseSensitive: false) }
        func from(_ peer: EnginePeer?) -> EACondition {
            if let peer, case .user = peer { return .compare(.event("sender"), .equal, .literal(.reference(type: .user, id: String(peer.id.toInt64()))), caseSensitive: false) }
            return only(peer)
        }
        let reply = self.l("Привет", "Hello")
        var values: [EliteAutomationTemplate] = [
            .init(title: self.l("Умный автоответчик", "Smart Auto Reply"), description: self.l("Отвечает на приветствие от всех, кроме выбранного человека.", "Answers greetings from everyone except a selected person."), choosePeer: true, create: { peer in
                let document = EAAutomation(name: self.l("Умный автоответчик", "Smart Auto Reply"), trigger: "message.received", blocks: [action("telegram.reply", ["text": .literal(.text(reply))])], cooldown: 30, condition: .all([.compare(.event("text"), .contains, .literal(.text(reply)), caseSensitive: false), .not(from(peer))]))
                return ([document], [])
            }),
            .init(title: self.l("Ответ с динамическим временем", "Reply with a Time"), description: self.l("Добавляет один час к текущему времени и вставляет его в ответ.", "Adds one hour to the current time and inserts it in a reply."), choosePeer: true, create: { peer in
                let time = EAExpression.transform(.transform(.variable("currentTime"), "date.add", [.literal(.number(3600))]), "date.format", [.literal(.text("HH:mm"))])
                let text = EAExpression.interpolate([.literal(.text(self.l("Привет, я отвечу в ", "Hi, I will reply at "))), time])
                return ([EAAutomation(name: self.l("Ответ с динамическим временем", "Reply with a Time"), trigger: "message.received", blocks: [action("telegram.reply", ["text": text])], cooldown: 300, condition: from(peer))], [])
            }),
            .init(title: self.l("Оформление для близкого человека", "A Personal Chat"), description: self.l("Локальный псевдоним и Aurora при открытии выбранного чата.", "A local alias and Aurora when you open a selected chat."), choosePeer: true, create: { peer in
                return ([EAAutomation(name: self.l("Личный чат", "Personal Chat"), trigger: "chat.opened", blocks: [action("presentation.set", ["alias": .literal(.text(self.l("Брат", "Brother"))), "gradient": .literal(.text("aurora"))])], condition: only(peer))], [])
            }),
            .init(title: self.l("Кнопка Anonymous Mode", "Anonymous Mode Button"), description: self.l("Переключает режим и синхронизирует значок с настройками Elite.", "Toggles the mode and keeps its icon in sync with Elite settings."), choosePeer: false, create: { _ in
                let document = EAAutomation(name: "Anonymous Mode", trigger: "button.pressed", blocks: [action("anonymous.toggle"), action("local.haptic")])
                let button = EAButton(title: "Anonymous Mode", icon: "eye", automationId: document.id, appearance: ["bindAnonymous": .bool(true), "haptic": .bool(false)])
                return ([document], [button])
            }),
            .init(title: self.l("Кнопка с индикатором", "Button with Feedback"), description: self.l("Показывает выполнение, затем успех и возвращает исходный вид.", "Shows loading, then success, and restores its appearance."), choosePeer: false, create: { _ in
                let document = EAAutomation(name: self.l("Кнопка с индикатором", "Button with Feedback"), trigger: "button.pressed", blocks: [
                    action("button.set", ["property": .literal(.text("state")), "value": .literal(.text("loading"))]),
                    action("local.haptic"),
                    action("button.set", ["property": .literal(.text("state")), "value": .literal(.text("success"))]),
                    action("button.set", ["property": .literal(.text("icon")), "value": .literal(.text("checkmark.circle.fill"))]),
                    EABlock(kind: .wait, parameters: ["duration": .literal(.number(2))]), action("button.reset")])
                return ([document], [EAButton(title: document.name, automationId: document.id)])
            }),
            .init(title: self.l("Счётчик сообщений", "Message Counter"), description: self.l("Считает сообщения отдельно для каждого чата и обновляет метку кнопки.", "Counts messages for each chat and updates a button badge."), choosePeer: true, create: { peer in
                let buttonId = UUID().uuidString
                let set: (EAExpression) -> EABlock = { value in EABlock(kind: .setVariable, parameters: ["name": .literal(.text("MessageCount")), "value": value, "scope": .literal(.text("chat"))]) }
                let document = EAAutomation(name: self.l("Счётчик сообщений", "Message Counter"), trigger: "message.received", blocks: [
                    EABlock(kind: .condition, children: [set(.literal(.number(0)))], condition: .compare(.variable("chat.MessageCount"), .equal, .literal(.null), caseSensitive: false)),
                    set(.transform(.variable("chat.MessageCount"), "number.add", [.literal(.number(1))])),
                    action("button.set", ["buttonId": .literal(.text(buttonId)), "property": .literal(.text("badge")), "value": .transform(.variable("chat.MessageCount"), "value.text", [])])], condition: only(peer))
                let show = EAAutomation(name: self.l("Показать счётчик", "Show Counter"), trigger: "button.pressed", blocks: [action("local.alert", ["text": .transform(.variable("chat.MessageCount"), "value.text", [])])])
                return ([document, show], [EAButton(id: buttonId, title: self.l("Сообщения", "Messages"), icon: "number", automationId: show.id, visibility: only(peer))])
            }),
            .init(title: self.l("Рассвет и полночь", "Sunrise and Midnight"), description: self.l("Выбирает локальный градиент аватара по времени суток.", "Chooses a local avatar gradient for the time of day."), choosePeer: true, create: { peer in
                let hour = EAExpression.transform(.transform(.variable("currentTime"), "date.format", [.literal(.text("H"))]), "value.number", [])
                let block = EABlock(kind: .condition, children: [action("presentation.set", ["gradient": .literal(.text("sunrise"))])], otherwise: [action("presentation.set", ["gradient": .literal(.text("midnight"))])], condition: .all([.compare(hour, .greaterOrEqual, .literal(.number(6)), caseSensitive: false), .compare(hour, .less, .literal(.number(18)), caseSensitive: false)]))
                return ([EAAutomation(name: self.l("Рассвет и полночь", "Sunrise and Midnight"), trigger: "chat.opened", blocks: [block], condition: only(peer))], [])
            }),
            .init(title: self.l("Чистые ссылки", "Clean Links"), description: self.l("Очищает ссылки во входящем сообщении и копирует результат по условию.", "Removes tracking from incoming links and copies the result."), choosePeer: true, create: { peer in
                return ([EAAutomation(name: self.l("Чистые ссылки", "Clean Links"), trigger: "message.received", blocks: [action("text.cleanLinks", ["text": .event("text")]), action("local.clipboard", ["text": .variable("lastResult")])], condition: .all([only(peer), .compare(.event("hasLink"), .equal, .literal(.bool(true)), caseSensitive: false)]))], [])
            }),
            .init(title: self.l("Случайное приветствие", "Random Greeting"), description: self.l("Кнопка выбирает один из трёх редактируемых ответов.", "A button chooses one of three editable replies."), choosePeer: false, create: { _ in
                let messages = [self.l("Привет!", "Hello!"), self.l("Рад тебя видеть!", "Good to see you!"), self.l("Как дела?", "How are you?")]
                let document = EAAutomation(name: self.l("Случайное приветствие", "Random Greeting"), trigger: "button.pressed", blocks: [EABlock(kind: .random, children: messages.map { action("telegram.sendText", ["text": .literal(.text($0))]) })])
                return ([document], [EAButton(title: document.name, icon: "hand.wave.fill", automationId: document.id)])
            }),
            .init(title: self.l("Проверить перед отправкой", "Confirm Before Sending"), description: self.l("Кнопка задаёт вопрос и отправляет сообщение только после согласия.", "A button asks for confirmation before sending a message."), choosePeer: false, create: { _ in
                let document = EAAutomation(name: self.l("Подтверждение отправки", "Confirm Send"), trigger: "button.pressed", blocks: [action("local.confirm", ["text": .literal(.text(self.l("Отправить сообщение в этот чат?", "Send a message to this chat?")))]), EABlock(kind: .condition, children: [action("telegram.sendText", ["text": .literal(.text(reply))])], condition: .compare(.variable("lastResult"), .equal, .literal(.bool(true)), caseSensitive: false))])
                return ([document], [EAButton(title: document.name, icon: "paperplane.fill", automationId: document.id)])
            }),
            .init(title: self.l("Мягкое напоминание", "Gentle Reminder"), description: self.l("Локальное напоминание по расписанию, пока Elite открыт.", "A scheduled local reminder while Elite is open."), choosePeer: false, create: { _ in
                return ([EAAutomation(name: self.l("Мягкое напоминание", "Gentle Reminder"), trigger: "schedule.due", blocks: [action("local.haptic"), action("local.alert", ["text": .literal(.text(self.l("Время сделать перерыв", "Time for a break")))])])], [])
            })
        ]
        if self.context.engine.automations.registry.descriptor(id: "anonymous.scope") != nil {
            values.insert(.init(title: self.l("Anonymous Mode для чата", "Anonymous Mode for a Chat"), description: self.l("Включает режим в выбранном чате и восстанавливает прежнее состояние при закрытии.", "Enables the mode in a selected chat and restores its previous state on close."), choosePeer: true, create: { peer in
                let enter = EAAutomation(name: self.l("Anonymous Mode — вход", "Anonymous Mode — Enter"), trigger: "chat.opened", blocks: [action("anonymous.scope")], condition: only(peer))
                let leave = EAAutomation(name: self.l("Anonymous Mode — выход", "Anonymous Mode — Leave"), trigger: "chat.closed", blocks: [action("anonymous.release")], condition: only(peer))
                return ([enter, leave], [])
            }), at: 2)
        }
        return values
    }
}
