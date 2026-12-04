import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import EliteAutomation

func eaVariableExpression(_ id: String) -> EAExpression {
    if ["currentTime", "currentDate", "weekday", "lastResult", "loop.index", "loop.item", "anonymous"].contains(id) || id.hasPrefix("elite.") { return .variable(id) }
    return .event(id)
}

private let eaFieldNames: [String: String] = [
    "Text": "Текст", "Message": "Сообщение", "Question": "Вопрос", "Test Answer": "Пример ответа",
    "Chat": "Чат", "Button": "Кнопка", "Automation": "Автоматизация", "Reply To": "Ответ на сообщение",
    "Message Template": "Шаблон сообщения", "Label": "Название", "Property": "Свойство", "Setting": "Настройка",
    "Enabled": "Включено", "Archived": "В архиве", "Pinned": "Закреплён",
    "Value": "Значение", "Value to Compare": "Сравнить со значением", "Comparison": "Сравнение",
    "Minimum": "Минимум", "Maximum": "Максимум", "Format": "Формат", "Seconds": "Секунды",
    "Text to Append": "Добавить текст", "Find": "Что найти", "Replace With": "Чем заменить",
    "Separator": "Разделитель", "Item Number": "Номер элемента", "Case Sensitive": "Учитывать регистр",
    "Display Name": "Отображаемое имя", "First Name": "Имя", "Last Name": "Фамилия", "Initials": "Инициалы",
    "Avatar Color": "Цвет аватара", "Avatar Gradient": "Градиент аватара", "Background Colors": "Цвета фона",
    "Animation Style": "Вид анимации", "Gradient Animation": "Движение градиента", "Clockwise": "По часовой стрелке",
    "Animation Duration in Seconds": "Длительность в секундах", "Animation Intensity (0–1)": "Интенсивность (0–1)",
    "Copy From": "Откуда скопировать", "Seconds (0 to Unmute)": "Секунды (0 — включить звук)",
    "Reaction (Empty to Remove)": "Реакция (пусто — убрать)",
    "Messages (1–20)": "Сообщения (1–20)", "Seconds Between Edits (1–5)": "Секунд между изменениями (1–5)",
    "Seconds Between Messages (1–5)": "Секунд между сообщениями (1–5)"
]

func eaFieldTitle(_ field: EAParameterDescriptor, context: AccountContext) -> String {
    eliteText(context, eaFieldNames[field.title] ?? field.title, field.title)
}

private let eaBuiltInNames: [String: String] = [
    "number.add": "Прибавить", "number.subtract": "Вычесть", "number.multiply": "Умножить",
    "number.divide": "Разделить", "number.round": "Округлить", "text.uppercase": "Заглавные буквы",
    "text.lowercase": "Строчные буквы", "text.trim": "Убрать пробелы по краям", "text.length": "Длина текста",
    "text.append": "Дополнить текст", "text.replace": "Заменить текст", "text.split": "Разделить текст на части",
    "list.join": "Соединить элементы", "list.count": "Количество элементов", "list.item": "Элемент по номеру",
    "list.sort": "Отсортировать", "list.random": "Случайный элемент", "list.filter": "Отфильтровать",
    "object.property": "Получить свойство", "date.add": "Сдвинуть время", "date.format": "Выбрать формат даты",
    "date.weekday": "День недели", "date.hour": "Час суток", "value.text": "Преобразовать в текст",
    "value.number": "Преобразовать в число", "value.boolean": "Преобразовать в «Да» или «Нет»",
    "username": "Имя пользователя", "isBot": "Собеседник — бот", "isContact": "Собеседник в контактах",
    "senderIsBot": "Отправитель — бот", "messageId": "Номер сообщения", "messageType": "Тип сообщения",
    "hasMedia": "Есть вложение", "hasLink": "Есть ссылка", "hasMention": "Меня упомянули",
    "textLength": "Длина сообщения", "fileSize": "Размер файла", "isReply": "Это ответ",
    "mediaType": "Вид вложения", "account": "Текущий аккаунт", "currentUser": "Мой профиль",
    "profile": "Мой обновлённый профиль", "previousProfile": "Мой предыдущий профиль",
    "changedProfileFields": "Что изменилось в профиле", "variable.name": "Имя изменённой переменной",
    "variable.value": "Новое значение переменной", "chatType": "Тип чата", "user": "Собеседник",
    "currentChatType": "Тип открытого чата", "currentChatUser": "Собеседник в открытом чате",
    "darkMode": "Тёмная тема", "connection": "Состояние подключения", "unreadCount": "Непрочитанные сообщения",
    "presence": "Статус собеседника", "loop.index": "Номер повтора", "loop.item": "Текущий элемент", "anonymous": "Не отправлять прочтения"
]

func eaEditorComponentTitle(_ descriptor: EAComponentDescriptor, context: AccountContext) -> String {
    switch descriptor.id {
    case "originalName": return eliteText(context, "Имя в Telegram", descriptor.title)
    case "localName": return eliteText(context, "Локальное имя", descriptor.title)
    case "lastName": return eliteText(context, "Фамилия собеседника", descriptor.title)
    case "firstName": return eliteText(context, "Имя собеседника", descriptor.title)
    case "lastResult": return eliteText(context, "Последний результат", descriptor.title)
    case "message": return eliteText(context, "Сообщение события", descriptor.title)
    case "message.chat": return eliteText(context, "Получить чат сообщения", descriptor.title)
    case "previousChat": return eliteText(context, "Предыдущий чат", descriptor.title)
    case "currentChat": return eliteText(context, "Открытый чат", descriptor.title)
    case "chatTitle": return eliteText(context, "Название чата", descriptor.title)
    case "chat": return eliteText(context, "Чат события", descriptor.title)
    case "caption": return eliteText(context, "Подпись к медиа", descriptor.title)
    case "text": return eliteText(context, "Текст сообщения", descriptor.title)
    case "sender": return eliteText(context, "Отправитель", descriptor.title)
    case "senderUsername": return eliteText(context, "Имя пользователя отправителя", descriptor.title)
    case "senderLastName": return eliteText(context, "Фамилия отправителя", descriptor.title)
    case "senderFirstName": return eliteText(context, "Имя отправителя", descriptor.title)
    case "weekday": return eliteText(context, "День недели", descriptor.title)
    case "currentDate": return eliteText(context, "Сегодняшняя дата", descriptor.title)
    case "currentTime": return eliteText(context, "Текущее время", descriptor.title)
    case "buttonId": return eliteText(context, "Нажатая кнопка", "Pressed Button")
    case "buttonTitle": return eliteText(context, "Название нажатой кнопки", "Pressed Button Name")
    case "buttonState": return eliteText(context, "Состояние нажатой кнопки", "Pressed Button State")
    case "gesture": return eliteText(context, "Жест нажатия", "Button Gesture")
    case "button.setIcon": return eliteText(context, "Изменить значок кнопки", "Set Button Icon")
    case "elite.setting.get": return eliteText(context, "Получить значение настройки Elite", descriptor.title)
    case "elite.setting.set": return eliteText(context, "Изменить настройку Elite", descriptor.title)
    case "elite.spam": return eliteText(context, "Запустить Spam в тестовом чате", descriptor.title)
    case "elite.editAnimation": return eliteText(context, "Запустить EditAnimation", descriptor.title)
    case "telegram.archive": return eliteText(context, "Изменить архивацию чата", descriptor.title)
    case "telegram.mute": return eliteText(context, "Отключить уведомления чата", descriptor.title)
    case "telegram.read": return eliteText(context, "Отметить чат прочитанным", descriptor.title)
    case "telegram.getChat": return eliteText(context, "Получить сведения о чате", descriptor.title)
    case "telegram.getMessage": return eliteText(context, "Получить сведения о сообщении", descriptor.title)
    case "telegram.editOwn": return eliteText(context, "Изменить своё сообщение", descriptor.title)
    case "telegram.deleteOwn": return eliteText(context, "Удалить своё сообщение у всех", descriptor.title)
    case "telegram.react": return eliteText(context, "Изменить реакцию", descriptor.title)
    case "telegram.pin": return eliteText(context, "Изменить закрепление чата", descriptor.title)
    case "presentation.set": return eliteText(context, "Изменить аватар и имя", descriptor.title)
    case "presentation.reset": return eliteText(context, "Восстановить исходный вид", descriptor.title)
    case "presentation.get": return eliteText(context, "Получить имя и инициалы", descriptor.title)
    case "presentation.copy": return eliteText(context, "Скопировать аватар и имя", descriptor.title)
    case "text.cleanLinks": return eliteText(context, "Убрать отслеживание из ссылок", descriptor.title)
    case "local.clipboard": return eliteText(context, "Скопировать в буфер обмена", descriptor.title)
    case "local.haptic": return eliteText(context, "Воспроизвести вибрацию", descriptor.title)
    case "local.sound": return eliteText(context, "Воспроизвести звук уведомления", descriptor.title)
    case "local.alert": return eliteText(context, "Показать сообщение на экране", descriptor.title)
    case "local.askText": return eliteText(context, "Запросить текст", "Ask for Text")
    case "local.confirm": return eliteText(context, "Запросить подтверждение", descriptor.title)
    case "ui.openChat": return eliteText(context, "Открыть чат", descriptor.title)
    case "ui.openProfile": return eliteText(context, "Открыть профиль", descriptor.title)
    case "telegram.sendTemplate": return eliteText(context, "Отправить подготовленные сообщения", "Send Composed Messages")
    case "telegram.reply": return eliteText(context, "Ответить на сообщение", "Reply to Message")
    case "telegram.sendText": return eliteText(context, "Отправить сообщение", "Send Message")
    case "anonymous", "elite.anonymous": return eliteText(context, "Не отправлять прочтения", "DONT SEND READ RECEIPTS")
    case "anonymous.get": return eliteText(context, "Проверить: не отправлять прочтения", "Get DONT SEND READ RECEIPTS")
    case "anonymous.set": return eliteText(context, "Изменить: не отправлять прочтения", "Set DONT SEND READ RECEIPTS")
    case "anonymous.toggle": return eliteText(context, "Переключить: не отправлять прочтения", "Toggle DONT SEND READ RECEIPTS")
    case "anonymous.scope": return eliteText(context, "Не отправлять прочтения до выхода из чата", "DONT SEND READ RECEIPTS Until Leaving Chat")
    case "anonymous.release": return eliteText(context, "Восстановить отправку прочтений для чата", "Restore Read Receipts Setting for Chat")
    case "presentation.ghost": return eliteText(context, "Показать аватар-призрак", "Set Ghost Avatar")
    case "presentation.deletedName": return eliteText(context, "Показать имя Deleted Account", "Show Deleted Account Name")
    case "presentation.warningLabel": return eliteText(context, "Изменить метку чата", "Set Chat Label")
    case "presentation.blockSending": return eliteText(context, "Блокировать мои сообщения", "Block My Outgoing Messages")
    case "history.hideDeleted": return eliteText(context, "Скрыть удалённые сообщения", "Hide Deleted Messages in Chat")
    case "history.showDeleted": return eliteText(context, "Показать удалённые сообщения", "Show Deleted Messages in Chat")
    case "history.purgeDeleted": return eliteText(context, "Стереть локальные копии удалённых сообщений", "Erase Local Copies of Deleted Messages")
    case "telegram.latestMessage": return eliteText(context, "Получить последнее сообщение из чата", "Get Latest Message from Chat")
    case "telegram.getMedia": return eliteText(context, "Получить медиа сообщения", "Get Media from Message")
    case "telegram.sendMedia": return eliteText(context, "Отправить медиа", "Send Media")
    case "telegram.forward": return eliteText(context, "Переслать сообщение", "Forward Message")
    case "presentation.scopeGradient": return eliteText(context, "Градиент аватарки, пока открыт чат", "Avatar Gradient While Chat Is Open")
    case "presentation.releaseGradient": return eliteText(context, "Восстановить аватарку открытого чата", "Restore Chat Header Avatar")
    case "telegram.emojiStatus.set": return eliteText(context, "Установить эмодзи-статус", "Set Emoji Status")
    case "telegram.emojiStatus.get": return eliteText(context, "Получить эмодзи-статус", "Get Emoji Status")
    case "telegram.emojiStatus.clear": return eliteText(context, "Убрать эмодзи-статус", "Clear Emoji Status")
    case "savedMessages": return eliteText(context, "Избранное", "Saved Messages")
    case "profilePhoto": return eliteText(context, "Новое фото моего профиля", "New Profile Photo")
    case "messageMedia": return eliteText(context, "Медиа сообщения", "Message Media")
    case "hasProfilePhoto": return eliteText(context, "У собеседника есть фото", "Chat Has a Profile Photo")
    case "date.minuteOfDay": return eliteText(context, "Время суток", "Time of Day")
    default: return eliteText(context, eaBuiltInNames[descriptor.id] ?? descriptor.title, descriptor.title)
    }
}

func eaEditorTypeTitle(_ type: EAValueType, context: AccountContext) -> String {
    switch type {
    case .chat: return eliteText(context, "Чат", "Chat")
    case .user: return eliteText(context, "Пользователь", "Person")
    case .message: return eliteText(context, "Сообщение", "Message")
    case .media: return eliteText(context, "Медиа", "Media")
    case .emoji: return eliteText(context, "Эмодзи", "Emoji")
    case .text: return eliteText(context, "Текст", "Text")
    case .number: return eliteText(context, "Число", "Number")
    case .duration: return eliteText(context, "Длительность", "Duration")
    case .date: return eliteText(context, "Дата", "Date")
    case .time: return eliteText(context, "Время", "Time")
    case .boolean: return eliteText(context, "Да или нет", "Yes or No")
    case .any: return eliteText(context, "Значение", "Value")
    case .icon: return eliteText(context, "Значок", "Icon")
    case .color: return eliteText(context, "Цвет", "Color")
    case .list: return eliteText(context, "Список", "List")
    case .object: return eliteText(context, "Набор полей", "Fields")
    case .null: return eliteText(context, "Пустое значение", "Empty Value")
    }
}

final class EliteAutomationExpressionController: EliteListController {
    private let session: EliteAutomationEditorSession
    private var value: EAExpression
    private let types: [EAValueType]
    private let literalOnly: Bool
    private let beforeBlockId: String?
    private let peerRequest = MetaDisposable()
    private let updated: (EAExpression) -> Void
    init(context: AccountContext, session: EliteAutomationEditorSession, title: String, value: EAExpression, types: [EAValueType], literalOnly: Bool = false, beforeBlockId: String? = nil, updated: @escaping (EAExpression) -> Void) {
        self.session = session; self.value = value; self.types = types; self.literalOnly = literalOnly; self.beforeBlockId = beforeBlockId; self.updated = updated
        super.init(context: context, title: title)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.peerRequest.dispose() }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if case let .literal(.reference(type, id)) = self.value, (type == .chat || type == .user), let peerId = Int64(id) {
            self.peerRequest.set((self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id(peerId))) |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, let peer else { return }
                self.session.peerTitles[id] = peer.debugDisplayTitle
                self.reloadEntries()
            }))
        }
    }
    private func set(_ value: EAExpression) { self.value = value; self.updated(value); self.reloadEntries() }
    private func accepts(_ type: EAValueType) -> Bool { self.types.contains(.any) || self.types.contains(type) }
    override func sections() -> [[EliteRow]] {
        var rows: [EliteRow] = []
        if self.accepts(.text) {
            rows.append(.action(self.literalOnly ? self.l("Текст", "Text") : self.l("Текст с переменными", "Text with Variables"), "", { [weak self] in
                guard let self else { return }
                if self.literalOnly {
                    let text: String
                    if case let .literal(.text(value)) = self.value { text = value } else { text = "" }
                    eliteAutomationEditText(self, context: self.context, title: self.l("Текст", "Text"), value: text) { [weak self] in self?.set(.literal(.text($0))) }
                } else { self.push(EliteAutomationTextController(context: self.context, session: self.session, expression: self.value, beforeBlockId: self.beforeBlockId) { [weak self] value in self?.set(value) }) }
            }))
        }
        if self.accepts(.number) || self.accepts(.duration) {
            rows.append(.action(self.l("Число", "Number"), "", { [weak self] in
                guard let self else { return }
                let initial: String
                if case let .literal(value) = self.value { initial = value.number.map { eaValueTitle(.number($0)) } ?? "0" } else { initial = "0" }
                eliteAutomationEditText(self, context: self.context, title: self.l("Число", "Number"), value: initial) { [weak self] text in
                    guard let self else { return }
                    guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else { eliteAlert(self, context: self.context, title: self.l("Введите число", "Enter a number"), text: ""); return }
                    self.set(.literal(.number(value)))
                }
            }))
        }
        if self.accepts(.boolean) { rows += [.action(self.l("Да", "True"), "", { [weak self] in self?.set(.literal(.bool(true))) }), .action(self.l("Нет", "False"), "", { [weak self] in self?.set(.literal(.bool(false))) })] }
        if self.accepts(.date) || self.accepts(.time) {
            rows.append(.action(self.l("Дата и время", "Date and Time"), "", { [weak self] in
                guard let self else { return }
                let date: Date
                if case let .literal(.date(value)) = self.value { date = Date(timeIntervalSince1970: value) } else { date = Date() }
                self.push(EliteAutomationDateController(context: self.context, date: date) { [weak self] in self?.set(.literal(.date($0.timeIntervalSince1970))) })
            }))
        }
        if self.accepts(.chat) || self.accepts(.user) {
            if !self.literalOnly && self.accepts(.chat) {
                rows.append(.action(self.l("Избранное", "Saved Messages"), "", { [weak self] in self?.set(.event("savedMessages")) }))
                rows.append(.action(self.l("Текущий чат", "Current Chat"), self.l("Чат, в котором произошло событие или нажата кнопка", "The chat where the event or button press happened"), { [weak self] in self?.set(.event("chat")) }))
            }
            if !self.literalOnly && self.accepts(.user) {
                rows.append(.action(self.l("Отправитель сообщения", "Message Sender"), "", { [weak self] in self?.set(.event("sender")) }))
            }
            let personOnly = self.accepts(.user) && !self.accepts(.chat)
            let title = personOnly ? self.l("Выбрать человека", "Choose a Person") : self.l("Выбрать чат", "Choose a Chat")
            rows.append(.action(title, "", { [weak self] in
                guard let self else { return }
                eliteAutomationSelectPeer(self, context: self.context, filter: personOnly ? [.onlyPrivateChats, .excludeSecretChats] : []) { [weak self] peer in
                    guard let self else { return }
                    let id = String(peer.id.toInt64())
                    if personOnly { guard case .user = peer else { return } }
                    self.session.peerTitles[id] = peer.debugDisplayTitle
                    self.set(.literal(.reference(type: personOnly ? .user : .chat, id: id)))
                }
            }))
        }
        if self.accepts(.color) {
            rows.append(.action(self.l("Цвет", "Color"), "", { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationColorController(context: self.context, color: eaEditorColor(self.value)) { [weak self] in
                    self?.set(.literal(.reference(type: .color, id: eaColorText($0))))
                })
            }))
        }
        if self.accepts(.icon) { rows.append(.action(self.l("Значок", "Icon"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationIconController(context: self.context) { [weak self] in self?.set(.literal(.reference(type: .icon, id: $0))) }) })) }
        if self.accepts(.list) { rows.append(.action(self.l("Список значений", "List of Values"), "", { [weak self] in
            guard let self else { return }
            let values: [EAValue]
            if case let .literal(.list(current)) = self.value { values = current } else { values = [] }
            self.push(EliteAutomationValueListController(context: self.context, session: self.session, values: values) { [weak self] in self?.set(.literal(.list($0))) })
        })) }
        var result: [[EliteRow]] = [[.info(eaParameterTitle("", expression: self.value, session: self.session)), .info(self.preview())], rows]
        if !self.literalOnly && !self.types.contains(.any) && self.types.contains(where: { [.media, .message].contains($0) }) {
            let sources = self.session.registry.components(kind: .variable).filter { self.types.contains($0.output) }
            if !sources.isEmpty { result.append([.header(self.l("Из события", "From the Event"))] + sources.map { descriptor in
                .action(eaEditorComponentTitle(descriptor, context: self.context), "", { [weak self] in self?.set(eaVariableExpression(descriptor.id)) })
            }) }
        }
        if !self.literalOnly {
            let sources = eaEditorResultSources(blocks: self.session.document.blocks, before: self.beforeBlockId).filter { eaEditorAccepts(eaExpressionType(.result($0.id), session: self.session), types: self.types) }
            if !sources.isEmpty { result.append([.header(self.l("Результаты предыдущих действий", "Previous Action Results"))] + sources.map { block in
                .action(eaBlockTitle(block, context: self.context, registry: self.session.registry), "", { [weak self] in self?.set(.result(block.id)) })
            }) }
        }
        if !self.literalOnly { result.append([
            .action(self.l("Выбрать переменную", "Select Variable"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationVariablePicker(context: self.context, session: self.session, types: self.types, beforeBlockId: self.beforeBlockId) { [weak self] in self?.set($0) }) }),
            .action(self.l("Преобразовать значение", "Transform Value"), "", { [weak self] in self?.addTransformation() })]) }
        if case let .transform(input, id, arguments) = self.value, let descriptor = self.session.registry.descriptor(id: id) {
            result.append([.header(eaEditorComponentTitle(descriptor, context: self.context)), .action(self.l("Исходное значение", "Input Value"), eaExpressionTitle(input, registry: self.session.registry, context: self.context), { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("Исходное значение", "Input Value"), value: input, types: descriptor.inputTypes, beforeBlockId: self.beforeBlockId) { [weak self] value in self?.set(.transform(value, id, arguments)) })
            })] + descriptor.parameters.enumerated().map { index, parameter in
                .action(eaFieldTitle(parameter, context: self.context), index < arguments.count ? eaExpressionTitle(arguments[index], registry: self.session.registry, context: self.context) : eaValueTitle(parameter.defaultValue), { [weak self] in
                    guard let self else { return }
                    let value = index < arguments.count ? arguments[index] : .literal(parameter.defaultValue)
                    let update: (EAExpression) -> Void = { [weak self] value in var values = arguments; while values.count <= index { values.append(.literal(.null)) }; values[index] = value; self?.set(.transform(input, id, values)) }
                    if id == "date.add" {
                        self.choices(self.l("Прибавить время", "Add Time"), labels: [self.l("1 минута", "1 Minute"), self.l("15 минут", "15 Minutes"), self.l("1 час", "1 Hour"), self.l("2 часа", "2 Hours"), self.l("1 день", "1 Day"), self.l("Другое значение", "Custom Value")]) { [weak self] choice in
                            guard let self else { return }
                            if choice < 5 { update(.literal(.number([60, 900, 3600, 7200, 86400][choice]))) }
                            else { self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: eaFieldTitle(parameter, context: self.context), value: value, types: parameter.types, beforeBlockId: self.beforeBlockId, updated: update)) }
                        }
                    } else if id == "list.filter" && parameter.id == "operation" {
                        self.choices(self.l("Сравнение", "Comparison"), labels: [self.l("Равно", "Equals"), self.l("Не равно", "Does Not Equal"), self.l("Содержит", "Contains"), self.l("Не содержит", "Does Not Contain")]) { update(.literal(.text(["equal", "notEqual", "contains", "notContains"][$0]))) }
                    } else if id == "date.format" {
                        let formats = ["HH:mm", "HH:mm:ss", "dd.MM.yyyy", "EEEE", "d MMMM", "yyyy-MM-dd HH:mm"]
                        self.choices(self.l("Формат", "Format"), labels: formats.map { let formatter = DateFormatter(); formatter.dateFormat = $0; return formatter.string(from: Date()) }) { update(.literal(.text(formats[$0]))) }
                    } else { self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: eaFieldTitle(parameter, context: self.context), value: value, types: parameter.types, beforeBlockId: self.beforeBlockId, updated: update)) }
                })
            } + [.action(self.l("Убрать преобразование", "Remove Transformation"), "", { [weak self] in self?.set(input) })])
        }
        return result
    }
    private func preview() -> String {
        let event = self.context.engine.automations.event(kind: "manual", values: ["text": .text(self.l("Привет", "Hello")), "firstName": .text(self.l("Анна", "Anna")), "chatType": .text("private")])
        var variables = self.session.store.snapshot().variables
        variables["anonymous"] = .bool(self.context.account.network.eliteSettings.isEnabled)
        do {
            let value = try EAEvaluator(registry: self.session.registry).evaluate(self.value, context: .init(accountId: event.accountId, event: event, variables: variables))
            if value == .null { return self.l("Значение появится при запуске из выбранного события.", "The value becomes available when the selected event runs.") }
            return self.l("Предпросмотр: ", "Preview: ") + eaValueTitle(value)
        }
        catch { return error.localizedDescription }
    }
    private func addTransformation() {
        self.push(EliteAutomationCatalogController(context: self.context, store: self.session.store, kind: .transformation, inputType: eaExpressionType(self.value, session: self.session)) { [weak self] descriptor in
            guard let self else { return }
            self.set(.transform(self.value, descriptor.id, descriptor.parameters.map { .literal($0.defaultValue) }))
        })
    }
}

class EliteAutomationVariablePicker: EliteListController {
    let session: EliteAutomationEditorSession
    let types: [EAValueType]
    let beforeBlockId: String?
    private let selected: (EAExpression) -> Void
    private var query = ""
    private var browsingAll = false

    init(context: AccountContext, session: EliteAutomationEditorSession, types: [EAValueType], beforeBlockId: String? = nil, selected: @escaping (EAExpression) -> Void) {
        self.session = session
        self.types = types
        self.beforeBlockId = beforeBlockId
        self.selected = selected
        super.init(context: context, title: eliteText(context, "Выбрать переменную", "Select Variable"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func choose(_ expression: EAExpression) {
        self.viewIfLoaded?.endEditing(true)
        self.selected(expression)
        (self.navigationController as? NavigationController)?.filterController(self, animated: true)
    }
    func suggestedSections() -> [[EliteRow]] { [] }
    override func sections() -> [[EliteRow]] {
        var result: [[EliteRow]] = [[.input(self.l("Поиск переменных", "Search variables"), self.query, { [weak self] value in
            self?.query = value
            self?.reloadEntries()
        })]]
        if self.query.isEmpty && !self.browsingAll {
            let suggestions = self.suggestedSections()
            if !suggestions.isEmpty {
                return result + suggestions + [[.action(self.l("Все переменные", "All Variables"), "", { [weak self] in
                    self?.browsingAll = true
                    self?.reloadEntries()
                })]]
            }
        }
        let state = self.session.store.snapshot()
        let descriptors = self.session.registry.components(kind: .variable).filter { eaEditorAccepts($0.output, types: self.types) && (self.query.isEmpty || (eaEditorComponentTitle($0, context: self.context) + " " + $0.title).localizedCaseInsensitiveContains(self.query)) }
        if !descriptors.isEmpty {
            result.append([.header(self.l("Событие и приложение", "Event and App"))] + descriptors.map { descriptor in
                .action(eaEditorComponentTitle(descriptor, context: self.context), eaEditorTypeTitle(descriptor.output, context: self.context), { [weak self] in self?.choose(eaVariableExpression(descriptor.id)) })
            })
        }
        let variables = state.variables.filter { !$0.key.hasPrefix("system.") && !$0.key.hasPrefix("__") && eaEditorAccepts($0.value.type, types: self.types) && (self.query.isEmpty || $0.key.localizedCaseInsensitiveContains(self.query)) }
        if !variables.isEmpty {
            result.append([.header(self.l("Ваши переменные", "Your Variables"))] + variables.sorted { $0.key < $1.key }.map { name, value in
                .action(name, eaValueTitle(value), { [weak self] in self?.choose(.variable(name)) })
            })
        }
        var blocks: [EABlock] = []
        func visit(_ values: [EABlock]) { for value in values { blocks.append(value); visit(value.children); visit(value.otherwise) } }
        visit(self.session.document.blocks)
        var names: [String: String] = [:]
        for block in blocks {
            if block.kind == .setVariable, case let .literal(.text(name)) = block.parameters["name"] {
                let chat: Bool
                if case .literal(.text("chat")) = block.parameters["scope"] { chat = true } else { chat = false }
                names[chat ? "chat." + name : name] = name + (chat ? self.l(" · этот чат", " · this chat") : "")
            }
            if block.kind == .forEach, case let .literal(.text(name)) = block.parameters["item"] { names[name] = name }
        }
        for variables in state.chatVariables.values { for name in variables.keys { names["chat." + name] = name + self.l(" · этот чат", " · this chat") } }
        let matchingNames = names.filter { self.query.isEmpty || $0.value.localizedCaseInsensitiveContains(self.query) }
        if !matchingNames.isEmpty {
            result.append([.header(self.l("Переменные сценария и чатов", "Workflow and Chat Variables"))] + matchingNames.sorted { $0.key < $1.key }.map { name, title in
                .action(title, "", { [weak self] in self?.choose(.variable(name)) })
            })
        }
        let results = eaEditorResultSources(blocks: self.session.document.blocks, before: self.beforeBlockId).filter { block in
            eaEditorAccepts(eaExpressionType(.result(block.id), session: self.session), types: self.types) && (self.query.isEmpty || eaBlockTitle(block, context: self.context, registry: self.session.registry).localizedCaseInsensitiveContains(self.query))
        }
        if !results.isEmpty { result.append([.header(self.l("Результаты предыдущих действий", "Previous Action Results"))] + results.map { block in .action(eaBlockTitle(block, context: self.context, registry: self.session.registry), eaEditorTypeTitle(eaExpressionType(.result(block.id), session: self.session), context: self.context), { [weak self] in self?.choose(.result(block.id)) }) }) }
        if self.query.isEmpty {
            result.append([.action(self.l("Ввести имя переменной", "Enter Variable Name"), "", { [weak self] in
                guard let self else { return }
                eliteAutomationEditText(self, context: self.context, title: self.l("Имя переменной", "Variable Name"), value: "") { [weak self] name in
                    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { self?.choose(.variable(name)) }
                }
            })])
        } else if result.count == 1 {
            result.append([.info(self.l("Переменных с таким названием нет", "No matching variables"))])
        }
        return result
    }
}

private final class EliteAutomationValueListController: EliteListController {
    private let session: EliteAutomationEditorSession
    private var values: [EAValue]
    private let updated: ([EAValue]) -> Void
    init(context: AccountContext, session: EliteAutomationEditorSession, values: [EAValue], updated: @escaping ([EAValue]) -> Void) {
        self.session = session; self.values = values; self.updated = updated
        super.init(context: context, title: eliteText(context, "Список", "List"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        [self.values.enumerated().map { index, value in .action(eaValueTitle(value), "", { [weak self] in
            guard let self else { return }
            self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("Элемент", "Item"), value: .literal(value), types: [.any], literalOnly: true) { [weak self] expression in
                guard let self, case let .literal(value) = expression, self.values.indices.contains(index) else { return }
                self.values[index] = value; self.updated(self.values); self.reloadEntries()
            })
        }) }, [.action(self.l("Добавить элемент", "Add Item"), "", { [weak self] in guard let self else { return }; self.values.append(.text("")); self.updated(self.values); self.reloadEntries() }),
            .action(self.l("Удалить элемент", "Remove Item"), "", { [weak self] in guard let self else { return }; self.choices(self.l("Удалить элемент", "Remove Item"), labels: self.values.map(eaValueTitle)) { [weak self] index in guard let self else { return }; self.values.remove(at: index); self.updated(self.values); self.reloadEntries() } })]]
    }
}

final class EliteAutomationVariablesController: EliteListController {
    private let store: EAStore
    init(context: AccountContext, store: EAStore) { self.store = store; super.init(context: context, title: eliteText(context, "Переменные аккаунта", "Account Variables")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Создать", "Create")), style: .bold, enabled: true, action: { [weak self] in
            guard let self else { return }
            eliteAutomationEditText(self, context: self.context, title: self.l("Имя переменной", "Variable Name"), value: "") { [weak self] name in
                guard let self else { return }
                let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, !key.hasPrefix("system."), !key.hasPrefix("__") else {
                    eliteAlert(self, context: self.context, title: self.l("Выберите другое имя", "Choose Another Name"), text: "")
                    return
                }
                do {
                    var existing: EAValue?
                    try self.store.update { state in
                        existing = state.variables[key]
                        if existing == nil { state.variables[key] = .text("") }
                    }
                    if existing == nil {
                        self.context.engine.automations.dispatch(kind: "variable.changed", values: ["variable.name": .text(key), "variable.value": .text("")])
                    }
                    self.edit(name: key, value: existing ?? .text(""))
                } catch {
                    eliteAlert(self, context: self.context, title: self.l("Ошибка сохранения", "Save Failed"), text: error.localizedDescription)
                }
            }
        })
    }
    override func sections() -> [[EliteRow]] {
        let variables = self.store.snapshot().variables.filter { !$0.key.hasPrefix("system.") && !$0.key.hasPrefix("__") }.sorted { $0.key < $1.key }
        if variables.isEmpty { return [[.info(self.l("Пока нет переменных аккаунта", "No Account Variables Yet"))]] }
        let rows = variables.map { name, value in
            EliteRow.action(name, eaValueTitle(value), { [weak self] in self?.edit(name: name, value: value) })
        }
        return [rows, [.action(self.l("Удалить переменную", "Delete Variable"), "", { [weak self] in
            guard let self else { return }
            self.choices(self.l("Удалить переменную", "Delete Variable"), labels: variables.map(\.key)) { [weak self] index in
                self?.update(name: variables[index].key, value: nil)
            }
        })]]
    }
    private func edit(name: String, value: EAValue) {
        let session = EliteAutomationEditorSession(context: self.context, store: self.store, document: EAAutomation(name: name))
        self.push(EliteAutomationExpressionController(context: self.context, session: session, title: name, value: .literal(value), types: [.any]) { [weak self] expression in
            guard let self else { return }
            let event = self.context.engine.automations.event(kind: "manual")
            do {
                let result = try EAEvaluator(registry: session.registry).evaluate(expression, context: .init(accountId: event.accountId, event: event, variables: self.store.snapshot().variables))
                self.update(name: name, value: result)
            } catch {
                eliteAlert(self, context: self.context, title: self.l("Не удалось вычислить значение", "Could Not Evaluate Value"), text: error.localizedDescription)
            }
        })
    }
    private func update(name: String, value: EAValue?) {
        do { try self.store.update { $0.variables[name] = value }; self.context.engine.automations.dispatch(kind: "variable.changed", values: ["variable.name": .text(name), "variable.value": value ?? .null]); self.reloadEntries() }
        catch { eliteAlert(self, context: self.context, title: self.l("Ошибка сохранения", "Save failed"), text: error.localizedDescription) }
    }
}

final class EAVariableAttachment: NSTextAttachment {
    let expression: EAExpression
    init(expression: EAExpression, title: String, font: UIFont, color: UIColor) {
        self.expression = expression
        super.init(data: nil, ofType: nil)
        self.accessibilityLabel = title
        let label = title as NSString
        let tokenFont = UIFont.systemFont(ofSize: font.pointSize, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: tokenFont, .foregroundColor: color, .paragraphStyle: paragraph]
        let padding: CGFloat = 6
        let textWidth = min(ceil(label.size(withAttributes: attributes).width), ceil(tokenFont.pointSize * 10))
        let height = ceil(tokenFont.lineHeight) + 4
        let size = CGSize(width: textWidth + 2 * padding, height: height)
        self.image = UIGraphicsImageRenderer(size: size).image { _ in
            color.withAlphaComponent(0.14).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 7).fill()
            label.draw(in: CGRect(x: padding, y: 2, width: textWidth, height: ceil(tokenFont.lineHeight)), withAttributes: attributes)
        }
        self.bounds = CGRect(x: 0, y: floor(font.descender - 2), width: size.width, height: size.height)
    }
    required init?(coder: NSCoder) { return nil }
}

func eaMessageDisplayTitle(_ expression: EAExpression, session: EliteAutomationEditorSession, empty: String) -> String {
    if let clock = EAEditorClockToken(expression) {
        let title = clock.source == .variable("currentDate") ? eliteText(session.context, "Дата", "Date") : eliteText(session.context, "Время", "Time")
        guard clock.shift != 0 else { return title }
        let hours = clock.shift.truncatingRemainder(dividingBy: 3600) == 0
        let amount = abs(clock.shift) / (hours ? 3600 : 60)
        let number = NumberFormatter.localizedString(from: NSNumber(value: amount), number: .decimal)
        return title + (clock.shift > 0 ? " + " : " − ") + number + (hours ? eliteText(session.context, " ч", " h") : eliteText(session.context, " мин", " min"))
    }
    switch expression {
    case .event("text"): return eliteText(session.context, "Сообщение", "Message")
    case let .result(id) where session.block(id)?.component == "local.askText": return eliteText(session.context, "Ответ", "Answer")
    case .literal(.null): return empty
    case let .literal(.text(text)): return text.isEmpty ? empty : text
    case let .interpolate(parts): return parts.isEmpty ? empty : parts.map { eaMessageDisplayTitle($0, session: session, empty: "") }.joined()
    default: return eaParameterTitle("", expression: expression, session: session)
    }
}

func eaAttributedMessage(_ value: EAExpression, session: EliteAutomationEditorSession, font: UIFont, color: UIColor, accent: UIColor) -> NSAttributedString {
    if case let .literal(.text(text)) = value { return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]) }
    if case .literal(.null) = value { return NSAttributedString(string: "") }
    if case let .interpolate(parts) = value {
        let result = NSMutableAttributedString(string: "")
        for part in parts { result.append(eaAttributedMessage(part, session: session, font: font, color: color, accent: accent)) }
        return result
    }
    return NSAttributedString(attachment: EAVariableAttachment(expression: value, title: eaMessageDisplayTitle(value, session: session, empty: ""), font: font, color: accent))
}

func eaMessageExpression(_ text: NSAttributedString, session: EliteAutomationEditorSession) -> EAExpression {
    var parts: [EAExpression] = []
    text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { attachment, range, _ in
        if let token = attachment as? EAVariableAttachment { parts.append(token.expression) }
        else { parts.append(.literal(.text((text.string as NSString).substring(with: range)))) }
    }
    return eaEditorMessageExpression(parts) { eaExpressionType($0, session: session) }
}

func eaMessageToken(_ value: EAExpression, session: EliteAutomationEditorSession) -> EAExpression {
    if value == .variable("currentDate") { return .transform(value, "date.format", [.literal(.text("dd.MM.yyyy"))]) }
    if [.date, .time].contains(eaExpressionType(value, session: session)) { return .transform(value, "date.format", [.literal(.text("HH:mm"))]) }
    return value
}

func eaEditMessageToken(_ presenter: ViewController, session: EliteAutomationEditorSession, value: EAExpression, before: String?, updated: @escaping (EAExpression) -> Void) {
    let context = session.context
    let advanced: () -> Void = { [weak presenter] in
        presenter?.push(EliteAutomationExpressionController(context: context, session: session, title: eliteText(context, "Переменная", "Variable"), value: value, types: [.text, .number, .date, .time, .duration, .boolean], beforeBlockId: before) { updated(eaMessageToken($0, session: session)) })
    }
    guard let clock = EAEditorClockToken(value) else { advanced(); return }
    let now = Date()
    func example(_ token: EAEditorClockToken) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = token.format
        let date = now.addingTimeInterval(token.shift)
        return date >= .distantPast && date <= .distantFuture ? formatter.string(from: date) : ""
    }
    let date = clock.source == .variable("currentDate")
    let next = date ? eliteText(context, "Через 24 часа", "In 24 Hours") : eliteText(context, "Через час", "In One Hour")
    let presets: [(String, Double)] = [(eliteText(context, "Без сдвига", "No Offset"), 0), (next, date ? 86400 : 3600)]
    var actions: [(String, Bool, () -> Void)] = presets.map { title, shift in
        var token = clock
        token.shift = shift
        return (title + " · " + example(token), false, { updated(token.expression) })
    }
    actions.append((eliteText(context, "Сдвиг в минутах…", "Offset in Minutes…"), false, { [weak presenter] in
        guard let presenter else { return }
        eliteAutomationEditText(presenter, context: context, title: eliteText(context, "Минуты до или после", "Minutes Before (−) or After (+)"), value: eaValueTitle(.number(clock.shift / 60))) { [weak presenter] text in
            let minutes = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
            guard let n = Double(minutes), (n * 60).isFinite else {
                if let presenter { eliteAlert(presenter, context: context, title: eliteText(context, "Введите число минут", "Enter a Number of Minutes"), text: "") }
                return
            }
            var token = clock
            token.shift = n * 60
            updated(token.expression)
        }
    }))
    actions.append((eliteText(context, "Формат…", "Format…"), false, { [weak presenter] in
        guard let presenter else { return }
        let formats = ["HH:mm", "HH:mm:ss", "h:mm a", "dd.MM.yyyy", "d MMMM", "d MMM, HH:mm"]
        let options: [(String, Bool, () -> Void)] = formats.map { format in
            var token = clock
            token.format = format
            return (example(token), false, { updated(token.expression) })
        }
        eliteActions(presenter, context: context, title: eliteText(context, "Как показывать значение", "Display Format"), actions: options)
    }))
    actions.append((eliteText(context, "Другие преобразования", "More Transformations"), false, { advanced() }))
    eliteActions(presenter, context: context, title: eaMessageDisplayTitle(value, session: session, empty: ""), actions: actions)
}

/// Text remains editable prose; variable attachments carry typed expressions rather than template code.
final class EliteAutomationTextController: ViewController, UITextViewDelegate, UIGestureRecognizerDelegate {
    private let context: AccountContext
    private let session: EliteAutomationEditorSession
    private let updated: (EAExpression) -> Void
    private let commitOnDone: Bool
    private var didFocus = false
    private let editor = UITextView()
    private let initial: EAExpression
    private let beforeBlockId: String?
    private var presentationDisposable: Disposable?
    init(context: AccountContext, session: EliteAutomationEditorSession, expression: EAExpression, beforeBlockId: String? = nil, commitOnDone: Bool = false, updated: @escaping (EAExpression) -> Void) {
        self.context = context; self.session = session; self.beforeBlockId = beforeBlockId
        if case .literal(.null) = expression { self.initial = .literal(.text("")) } else { self.initial = expression }
        self.updated = updated
        self.commitOnDone = commitOnDone
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: context.sharedContext.currentPresentationData.with { $0 }))
        self.title = eliteText(context, "Текст сообщения", "Message Text")
        self.navigationItem.rightBarButtonItems = [UIBarButtonItem(title: eliteText(context, "Готово", "Done"), style: .done, target: self, action: #selector(done)), UIBarButtonItem(title: eliteText(context, "+ Переменная", "+ Variable"), style: .plain, target: self, action: #selector(addVariable))]
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.presentationDisposable?.dispose() }
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode(); self.displayNodeDidLoad()
        self.editor.delegate = self
        self.editor.font = .preferredFont(forTextStyle: .body)
        self.editor.adjustsFontForContentSizeCategory = true
        self.editor.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        self.editor.attributedText = self.render(self.initial)
        let tokenTap = UITapGestureRecognizer(target: self, action: #selector(tokenTapped(_:)))
        tokenTap.cancelsTouchesInView = false
        tokenTap.delegate = self
        self.editor.addGestureRecognizer(tokenTap)
        self.displayNode.view.addSubview(self.editor)
        self.updateDoneButton()
        self.presentationDisposable = (self.context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.editor.backgroundColor = data.theme.list.itemBlocksBackgroundColor
            let selection = self.editor.selectedRange
            self.editor.attributedText = self.render(self.expression())
            self.editor.selectedRange = NSRange(location: min(selection.location, self.editor.textStorage.length), length: 0)
            self.editor.textColor = data.theme.list.itemPrimaryTextColor
            self.editor.tintColor = data.theme.list.itemAccentColor
            self.editor.keyboardAppearance = data.theme.overallDarkAppearance ? .dark : .light
            self.displayNode.backgroundColor = data.theme.list.itemBlocksBackgroundColor
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
        })
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !self.didFocus {
            self.didFocus = true
            self.editor.becomeFirstResponder()
        }
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.editor.frame = CGRect(x: 0, y: top, width: layout.size.width, height: max(0, layout.size.height - top - layout.insets(options: [.input]).bottom))
    }
    private func render(_ value: EAExpression) -> NSAttributedString {
        let theme = self.context.sharedContext.currentPresentationData.with { $0.theme }
        return eaAttributedMessage(value, session: self.session, font: .preferredFont(forTextStyle: .body), color: theme.list.itemPrimaryTextColor, accent: theme.list.itemAccentColor)
    }
    private func expression() -> EAExpression { eaMessageExpression(self.editor.textStorage, session: self.session) }
    private func updateDoneButton() {
        if self.commitOnDone { self.navigationItem.rightBarButtonItems?.first?.isEnabled = self.editor.textStorage.length > 0 }
    }
    private func changed() {
        self.updateDoneButton()
        if !self.commitOnDone { self.updated(self.expression()) }
    }
    func textViewDidChange(_ textView: UITextView) { self.changed() }
    @objc private func done() { self.updated(self.expression()); (self.navigationController as? NavigationController)?.filterController(self, animated: true) }
    @objc private func addVariable() {
        let selection = self.editor.selectedRange
        self.editor.resignFirstResponder()
        self.push(EAWorkflowSourcesController(context: self.context, session: self.session, before: self.beforeBlockId) { [weak self] value in
            guard let self else { return }
            let inserted = eaMessageToken(value, session: self.session)
            self.editor.textStorage.replaceCharacters(in: selection, with: self.render(inserted))
            self.changed()
        })
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    @objc private func tokenTapped(_ recognizer: UITapGestureRecognizer) {
        var point = recognizer.location(in: self.editor)
        point.x -= self.editor.textContainerInset.left
        point.y -= self.editor.textContainerInset.top
        let manager = self.editor.layoutManager
        let glyph = manager.glyphIndex(for: point, in: self.editor.textContainer)
        guard glyph < manager.numberOfGlyphs,
              manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: self.editor.textContainer).contains(point) else { return }
        let index = manager.characterIndexForGlyph(at: glyph)
        guard index < self.editor.textStorage.length,
              let attachment = self.editor.textStorage.attribute(.attachment, at: index, effectiveRange: nil) as? EAVariableAttachment else { return }
        self.editor.resignFirstResponder()
        var editRange = NSRange(location: index, length: 1)
        eaEditMessageToken(self, session: self.session, value: attachment.expression, before: self.beforeBlockId) { [weak self] value in
            guard let self, NSMaxRange(editRange) <= self.editor.textStorage.length else { return }
            let rendered = self.render(value)
            self.editor.textStorage.replaceCharacters(in: editRange, with: rendered)
            editRange.length = rendered.length
            self.changed()
        }
    }
}
