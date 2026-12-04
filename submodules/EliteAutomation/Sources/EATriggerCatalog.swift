import Foundation

/// Presentation only: an entry exists only when its implementation is registered by the host.
public struct EATriggerCatalogEntry: Equatable {
    public let descriptor: EAComponentDescriptor
    public var id: String { self.descriptor.id }
    public let title: String
    public let summary: String
    public let categoryId: String
    public let category: String
    public let icon: String
    public let color: UInt32
    fileprivate let searchText: String
}

public struct EATriggerCatalogCategory: Equatable {
    public let id: String
    public let title: String
    public let icon: String
}

/// Shared by the trigger picker, workflow summaries and button editor. Persisted IDs never change
/// with the language, and searching includes human synonyms in both supported languages.
public enum EATriggerCatalog {
    private struct Copy {
        let category: String
        let title: (String, String)
        let summary: (String, String)
        let keywords: String
    }
    private static let categoryOrder = ["messages", "chats", "profiles", "calls", "app", "elite", "buttons", "variables", "time"]
    private static let categoryCopy: [String: (ru: String, en: String, icon: String, color: UInt32)] = [
        "messages": ("Сообщения", "Messages", "message.fill", 0x259b50),
        "chats": ("Чаты", "Chats", "bubble.left.and.bubble.right.fill", 0x2481cc),
        "profiles": ("Мой профиль", "My Profile", "person.crop.circle", 0x605bd5),
        "calls": ("Звонки", "Calls", "phone.fill", 0x188d7a),
        "app": ("Приложение", "App", "app.fill", 0x2481cc),
        "elite": ("Функции Elite", "Elite Features", "sparkles", 0x8059c5),
        "buttons": ("Кнопки", "Buttons", "hand.tap.fill", 0x9752ae),
        "variables": ("Переменные", "Variables", "number.circle", 0x8059c5),
        "time": ("Время", "Time", "clock.fill", 0xb96821)
    ]
    private static let eventIcons = [
        "message.sent": "paperplane.fill", "message.edited": "pencil", "message.deleted": "trash.fill",
        "message.read": "eye.fill", "profile.opened": "person.crop.circle", "manual": "play.fill"
    ]
    private static let copy: [String: Copy] = {
        var result: [String: Copy] = [:]
        func add(_ id: String, _ category: String, _ ru: String, _ en: String, _ ruSummary: String, _ enSummary: String, _ keywords: String = "") {
            result[id] = Copy(category: category, title: (ru, en), summary: (ruSummary, enSummary), keywords: keywords)
        }
        add("manual", "app", "Я запускаю автоматизацию", "I run the automation", "Запуск из списка или другой автоматизации.", "Run from the library or another automation.", "вручную ручной manual shortcut")
        add("button.pressed", "buttons", "Нажата привязанная кнопка", "The linked button is pressed", "Жест, назначенный в настройках кнопки.", "A gesture assigned in the button editor.")
        add("button.anyPressed", "buttons", "Я нажимаю любую свою кнопку", "I press any custom button", "Срабатывает при нажатии пользовательской кнопки в чате, вместе с действиями её жеста.", "Runs when a custom chat button is pressed, alongside its assigned gesture actions.", "private chat buttons tap нажатие")
        add("schedule.due", "time", "Наступает заданное время", "A scheduled time arrives", "Дата и повтор задаются в расписании. Проверяется, пока Elite открыт; просроченные запуски пропускаются.", "Choose a date and repeat interval in Schedule. Checked while Elite is open; stale runs are skipped.", "таймер интервал повтор дата timer repeat date schedule")
        add("variable.changed", "variables", "Меняется сохранённая переменная", "A saved variable changes", "Переменная аккаунта или чата изменена действием автоматизации.", "An automation action changes an account or chat variable.", "счётчик значение counter value")
        let incoming = ("Новое входящее сообщение, полученное открытым приложением. Секретные и исчезающие сообщения исключены.", "A new incoming message received while the app is open. Secret and disappearing messages are excluded.")
        add("message.received", "messages", "Получено сообщение", "A message arrives", incoming.0, incoming.1, "входящее received incoming text текст")
        add("message.sent", "messages", "Моё сообщение отправлено", "My message is sent", "Telegram подтвердил отправку с этого устройства. Это не событие прочтения собеседником.", "Telegram confirms a send from this device. This does not mean the recipient has read it.", "исходящее доставлено отправка outgoing delivered")
        add("message.deleted", "messages", "Сообщение удалено", "A message is deleted", "Получено событие удаления, для которого Telegram сообщил чат. Текст удалённого сообщения недоступен.", "A deletion event with a known chat is received. The deleted message text is unavailable.", "delete remove удаление")
        add("message.read", "messages", "Входящее сообщение отмечено прочитанным", "An incoming message is marked read", "Изменяется отметка прочтения входящего сообщения в вашем аккаунте.", "Your account applies the read state of an incoming message.", "прочитать read receipt")
        add("reaction.received", "messages", "Получена реакция на сообщение", "A reaction notification arrives", "Telegram передал уведомление о реакции. Это не полный поток всех добавлений и удалений реакций.", "Telegram delivers a reaction notification, not every reaction addition or removal.", "emoji эмодзи лайк like")
        for (id, ru, en, keywords) in [
            ("text", "Текстовое сообщение", "text message", "text текст"),
            ("photo", "Фото", "photo", "картинка изображение image picture"),
            ("video", "Видео", "video", "ролик clip"),
            ("sticker", "Стикер", "sticker", "наклейка"),
            ("gif", "GIF", "GIF", "анимация гиф animation"),
            ("voice", "Голосовое сообщение", "voice message", "голос запись voice note recording"),
            ("videoMessage", "Видеосообщение", "video message", "кружок round video"),
            ("audio", "Аудиофайл", "audio file", "музыка песня music song"),
            ("file", "Файл", "file", "документ document attachment"),
            ("contact", "Контакт", "contact", "телефон карточка phone vcard"),
            ("location", "Геолокация", "location", "место карта адрес map venue"),
            ("poll", "Опрос", "poll", "викторина голосование quiz vote"),
            ("dice", "Игровой эмодзи", "dice or game emoji", "кубик дартс баскетбол dice darts"),
            ("game", "Игра", "game", "игра бот bot game"),
            ("other", "Другое вложение", "other attachment", "медиа attachment media")
        ] {
            let article = ["audio", "other"].contains(id) ? "An " : "A "
            add("message." + id, "messages", ru + " получено", article + en + " arrives", incoming.0, incoming.1, keywords)
        }
        // Use natural Russian agreement for the compact picker labels.
        for (id, title) in [("text", "Получено текстовое сообщение"), ("photo", "Получено фото"), ("video", "Получено видео"), ("sticker", "Получен стикер"), ("gif", "Получен GIF"), ("voice", "Получено голосовое сообщение"), ("videoMessage", "Получено видеосообщение"), ("audio", "Получен аудиофайл"), ("file", "Получен файл"), ("contact", "Получен контакт"), ("location", "Получена геолокация"), ("poll", "Получен опрос"), ("dice", "Получен игровой эмодзи"), ("game", "Получена игра"), ("other", "Получено другое вложение")] {
            if let previous = result["message." + id] { result["message." + id] = Copy(category: previous.category, title: (title, previous.title.1), summary: previous.summary, keywords: previous.keywords) }
        }
        add("message.link", "messages", "Получено сообщение со ссылкой", "A message with a link arrives", incoming.0, incoming.1, "url ссылка website сайт")
        add("message.replyReceived", "messages", "Получен ответ в переписке", "A reply arrives", "Входящее сообщение отвечает на другое сообщение в чате — не обязательно на ваше.", "An incoming message replies to another chat message, which is not necessarily yours.", "reply ответ цитата quote")
        add("message.mentioned", "messages", "Меня упомянули", "I am mentioned", "Telegram пометил новое входящее сообщение как персональное упоминание.", "Telegram marks a new incoming message as a personal mention.", "mention тег tag username")
        add("chat.opened", "chats", "Я открываю чат", "I open a chat", "Чат стал текущим. Временное окно поверх него не считается новым открытием.", "A chat becomes current. A temporary overlay does not count as reopening it.", "open navigation открыть")
        add("chat.closed", "chats", "Я закрываю чат", "I leave a chat", "Выход из чата или переход в другой. Открытие профиля или меню поверх чата не считается выходом.", "Leaving a chat or switching to another. A profile or menu over the chat does not count as leaving.", "close exit выйти закрыть")
        add("chat.switched", "chats", "Я перехожу в другой чат", "I switch to another chat", "Доступны новый и предыдущий чат.", "Both the new and previous chat are available.", "switch previous перейти предыдущий")
        add("chat.unreadChanged", "chats", "Меняется число непрочитанных", "The unread count changes", "Отслеживается текущий открытый чат.", "Observed for the currently open chat.", "unread counter badge непрочитанные счётчик")
        add("chat.archiveChanged", "chats", "Чат попадает в архив или выходит из него", "A chat enters or leaves the archive", "Отслеживается состояние архива текущего открытого чата.", "Observed for the currently open chat.", "archive unarchive архив")
        add("chat.presenceChanged", "chats", "Меняется статус собеседника", "The other person's status changes", "В открытом чате, когда Telegram разрешает видеть статус. Учитывается истечение статуса «в сети».", "In the open chat, when Telegram makes presence available, including online status expiry.", "online offline last seen в сети был недавно")
        add("profile.opened", "chats", "Я открываю профиль", "I open a profile", "Профиль открыт в интерфейсе Elite.", "A profile opens in the Elite interface.", "profile user contact профиль")
        add("profile.closed", "chats", "Я закрываю профиль", "I close a profile", "Профиль закрыт в интерфейсе Elite.", "A profile closes in the Elite interface.", "profile user contact профиль")
        add("typing.local.started", "chats", "Я начинаю печатать", "I start typing", "Состояние ввода на этом устройстве меняется на набор текста.", "This device enters the text typing state.", "keyboard input typing клавиатура набор")
        add("typing.local.stopped", "chats", "Я заканчиваю печатать", "I stop typing", "Локальное состояние набора текста завершено или истекло.", "The local text typing state ends or expires.", "keyboard input typing клавиатура набор")
        add("chat.typingStarted", "chats", "Собеседник начинает печатать", "Someone starts typing", "Получено доступное клиенту состояние набора текста.", "A text typing state becomes available to the client.", "typing собеседник печатает")
        add("chat.typingStopped", "chats", "Собеседник заканчивает печатать", "Someone stops typing", "Состояние набора текста завершилось или истекло.", "A text typing state ends or expires.", "typing timeout собеседник печатает")
        let profileSummary = ("Изменение сохранённых данных своего аккаунта, пока Elite открыт. Первичная загрузка не запускает автоматизацию.", "Your account's locally available profile changes while Elite is open. Initial loading does not trigger a run.")
        for (id, ru, en, words) in [
            ("profileChanged", "Меняется мой профиль", "My profile changes", "имя фото username premium name photo"),
            ("nameChanged", "Меняется моё имя или фамилия", "My name changes", "имя фамилия first last name"),
            ("usernameChanged", "Меняется мой username", "My username changes", "ник адрес пользователь username"),
            ("photoChanged", "Меняется моё фото профиля", "My profile photo changes", "аватар фотография avatar picture photo"),
            ("premiumChanged", "Меняется мой статус Premium", "My Premium status changes", "premium подписка subscription")
        ] { add("account." + id, "profiles", ru, en, profileSummary.0, profileSummary.1, "мой моя моё мои свой собственный my own " + words) }
        if let previous = result["account.profileChanged"] { result["account.profileChanged"] = Copy(category: previous.category, title: previous.title, summary: ("Меняются имя, фамилия, основной username, фото или статус Premium в доступных локально данных аккаунта.", "A locally available name, primary username, photo or Premium status changes."), keywords: previous.keywords) }
        for (id, ru, en) in [("incoming", "Поступает звонок", "A call comes in"), ("outgoing", "Я звоню", "I make a call"), ("connected", "Начинается разговор", "A call connects"), ("ended", "Звонок завершается", "A call ends"), ("missed", "Входящий звонок пропущен", "I miss an incoming call")] {
            add("call." + id, "calls", ru, en, "Личный звонок в активном аккаунте, пока приложение получает его состояние.", "A one-to-one call in the active account while the app receives its state.", "call voice video звонок разговор")
        }
        add("account.switched", "app", "Я переключаюсь на этот аккаунт", "I switch to this account", "Этот Telegram-аккаунт становится выбранным. Данные других аккаунтов изолированы.", "This Telegram account becomes selected. Other accounts' data remains separate.", "account switch аккаунт переключить")
        add("app.launched", "app", "Elite запускается", "Elite starts", "Один раз при запуске службы автоматизаций аккаунта в основном приложении.", "Once when the account's automation service starts in the main app.", "launch startup запуск старт")
        add("app.foreground", "app", "Я возвращаюсь в Elite", "I return to Elite", "Приложение переходит на передний план.", "The app enters the foreground.", "foreground active открыть активно")
        add("app.background", "app", "Я сворачиваю Elite", "I leave Elite", "Событие перехода в фон. После него доступны только действия, которым iOS даёт время на выполнение.", "The transition to background. Only work allowed by iOS can continue afterward.", "background close фон свернуть")
        add("connection.changed", "app", "Меняется подключение", "The connection changes", "Telegram сообщает состояния: нет сети, подключение, обновление или подключено.", "Telegram reports offline, connecting, updating or online.", "network connection internet сеть интернет")
        add("theme.changed", "app", "Меняется тема оформления", "The appearance theme changes", "Изменяется текущая тема Telegram, в том числе светлая или тёмная.", "The current Telegram theme changes, including light or dark appearance.", "dark light theme ночь оформление")
        add("elite.changed", "elite", "Меняется настройка Elite", "An Elite setting changes", "Изменяется доступное движку состояние функции, например Anonymous Mode. Нужную настройку можно проверить условием.", "A feature state exposed to the engine changes, such as Anonymous Mode. Use a condition to choose the setting.", "anonymous mode anonymous анонимный режим настройка feature setting")
        return result
    }()

    public static func entry(for descriptor: EAComponentDescriptor, languageCode: String = "en") -> EATriggerCatalogEntry {
        let russian = languageCode.lowercased().hasPrefix("ru")
        let copy = descriptor.kind == .trigger ? self.copy[descriptor.id] : nil
        let categoryId = copy?.category ?? descriptor.category
        let category = self.categoryCopy[categoryId]
        let title = copy.map { russian ? $0.title.0 : $0.title.1 } ?? descriptor.title
        let summary = copy.map { russian ? $0.summary.0 : $0.summary.1 } ?? ""
        return EATriggerCatalogEntry(descriptor: descriptor, title: title, summary: summary,
            categoryId: categoryId, category: category.map { russian ? $0.ru : $0.en } ?? descriptor.category,
            icon: self.eventIcons[descriptor.id] ?? category?.icon ?? "bolt.fill", color: category?.color ?? 0x8059c5,
            searchText: [title, summary, descriptor.title, descriptor.category, copy?.title.0 ?? "", copy?.title.1 ?? "", copy?.keywords ?? "", category?.ru ?? "", category?.en ?? ""].joined(separator: " "))
    }

    public static func entries(registry: EARegistry, languageCode: String = "en", query: String = "", categoryId: String? = nil) -> [EATriggerCatalogEntry] {
        let locale = Locale(identifier: languageCode)
        func normalized(_ value: String) -> String { value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale).lowercased() }
        let terms = normalized(query).split(whereSeparator: { $0.isWhitespace })
        return registry.components(kind: .trigger).map { self.entry(for: $0, languageCode: languageCode) }.filter { entry in
            entry.id != "button.pressed" && (categoryId == nil || entry.categoryId == categoryId) && terms.allSatisfy { normalized(entry.searchText).contains($0) }
        }.sorted { lhs, rhs in
            let left = self.categoryOrder.firstIndex(of: lhs.categoryId) ?? self.categoryOrder.count
            let right = self.categoryOrder.firstIndex(of: rhs.categoryId) ?? self.categoryOrder.count
            if left != right { return left < right }
            let comparison = lhs.title.compare(rhs.title, options: [.caseInsensitive, .numeric], locale: locale)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
        }
    }

    public static func categories(registry: EARegistry, languageCode: String = "en") -> [EATriggerCatalogCategory] {
        var seen = Set<String>()
        return self.entries(registry: registry, languageCode: languageCode).compactMap { entry in
            guard seen.insert(entry.categoryId).inserted else { return nil }
            return EATriggerCatalogCategory(id: entry.categoryId, title: entry.category, icon: self.categoryCopy[entry.categoryId]?.icon ?? entry.icon)
        }
    }
}

public enum EAAutomationLibrary {
    /// The first user choice is a recoverable draft. Only the editor's Save can publish it.
    public static func createDraft(for event: EATriggerCatalogEntry, folder: String, in store: EAStore) throws -> EAAutomation {
        let document = EAAutomation(name: event.title, trigger: event.id, enabled: true, icon: event.icon, color: String(format: "#%06X", event.color), folder: folder)
        try store.update { $0.storeDraft(document, schedule: nil) }
        return document
    }

    public static func buttonAutomationIds(in state: EAState) -> Set<String> {
        return Set(state.buttons.flatMap(\.gestureAutomationIds))
    }

    /// An independently triggered workflow remains in the library even if a button also runs it.
    /// Orphaned button workflows stay visible so that existing data never becomes inaccessible.
    public static func standaloneAutomations(in state: EAState) -> [EAAutomation] {
        let buttonIds = self.buttonAutomationIds(in: state)
        let savedIds = Set(state.automations.map(\.id))
        let saved = state.automations.filter { $0.trigger != "button.pressed" || !buttonIds.contains($0.id) }
        let newDrafts = state.drafts.values.filter { !savedIds.contains($0.id) && $0.trigger != "button.pressed" && !buttonIds.contains($0.id) }
        return saved + newDrafts.sorted { $0.id < $1.id }
    }
}
