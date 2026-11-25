import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import ItemListUI
import PresentationDataUtils

public func eliteText(_ context: AccountContext, _ ru: String, _ en: String) -> String {
    return context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode.lowercased().hasPrefix("ru") } ? ru : en
}

public func eliteToolsController(context: AccountContext, peerId: EnginePeer.Id? = nil, threadId: Int64? = nil) -> ViewController {
    return EliteToolsController(context: context, peerId: peerId, threadId: threadId)
}

public func eliteLinkToolsController(context: AccountContext, text: String = "") -> ViewController {
    return EliteTextEditor(context: context, title: eliteText(context, "Вставьте ссылки или текст", "Paste links or text"), text: text, button: eliteText(context, "Проверить", "Inspect"), submit: { text, editor in
        guard text.utf8.count <= 256 * 1024 else {
            eliteAlert(editor, context: context, title: eliteText(context, "Слишком много текста", "Too much text"), text: "256 KB max"); return
        }
        let cleaned = EliteContentTools.cleanLinks(in: text)
        let links = EliteContentTools.links(in: text)
        let domains = Array(Set(links.compactMap { URLComponents(string: $0)?.host })).sorted().joined(separator: "\n")
        let changed = links.filter { EliteContentTools.cleanURL($0) != $0 }.count
        let summary = eliteText(context, "Изменено ссылок: ", "Links changed: ") + "\(changed) / \(links.count)\n" + domains + "\n\n" + cleaned
        eliteActions(editor, context: context, title: eliteText(context, "Результат очистки", "Cleaned result") + "\n\n" + String(summary.prefix(2500)), actions: [
            (eliteText(context, "Копировать очищенное", "Copy cleaned"), false, { UIPasteboard.general.string = cleaned }),
            (eliteText(context, "Копировать оригинал", "Copy original"), false, { UIPasteboard.general.string = text }),
            (eliteText(context, "Только ссылки, без текста", "Extract links only"), false, { UIPasteboard.general.string = links.map(EliteContentTools.cleanURL).joined(separator: "\n") }),
            (eliteText(context, "Поделиться результатом", "Share result"), false, { [weak editor] in if let editor { eliteShare(editor, items: [cleaned]) } })
        ])
    })
}

func eliteAlert(_ presenter: ViewController, context: AccountContext, title: String, text: String) {
    let data = context.sharedContext.currentPresentationData.with { $0 }
    presenter.present(textAlertController(context: context, title: title, text: text, actions: [TextAlertAction(type: .defaultAction, title: data.strings.Common_OK, action: {})]), in: .window(.root))
}

func eliteShare(_ presenter: UIViewController, items: [Any]) {
    let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
    sheet.popoverPresentationController?.sourceView = presenter.view
    sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
    presenter.present(sheet, animated: true)
}

final class EliteTextEditor: ViewController {
    private let editor = UITextView()
    private let context: AccountContext
    private var presentationDisposable: Disposable?
    private let initial: String
    private let editable: Bool
    private let submit: (String, EliteTextEditor) -> Void
    init(context: AccountContext, title: String, text: String, button: String, editable: Bool = true, submit: @escaping (String, EliteTextEditor) -> Void) {
        self.context = context
        self.initial = text; self.editable = editable; self.submit = submit
        let data = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: data))
        self.title = title
        self.overrideUserInterfaceStyle = data.theme.overallDarkAppearance ? .dark : .light
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: button, style: .done, target: self, action: #selector(save))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode(); self.displayNodeDidLoad()
        self.editor.text = self.initial; self.editor.font = .preferredFont(forTextStyle: .body)
        self.editor.isEditable = self.editable
        self.editor.adjustsFontForContentSizeCategory = true
        self.presentationDisposable = (self.context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.editor.backgroundColor = data.theme.list.itemBlocksBackgroundColor
            self.editor.textColor = data.theme.list.itemPrimaryTextColor
            self.editor.tintColor = data.theme.list.itemAccentColor
            self.editor.keyboardAppearance = data.theme.overallDarkAppearance ? .dark : .light
            self.editor.font = Font.regular(ItemListPresentationData(data).fontSize.itemListBaseFontSize)
            self.displayNode.backgroundColor = data.theme.list.itemBlocksBackgroundColor
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
        })
        self.editor.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        self.editor.accessibilityLabel = self.title
        self.view.addSubview(self.editor)
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.editor.frame = CGRect(x: 0, y: top, width: layout.size.width, height: max(0, layout.size.height - top - layout.insets(options: [.input]).bottom))
    }
    deinit { self.presentationDisposable?.dispose() }
    @objc private func save() { self.editor.resignFirstResponder(); self.submit(self.editor.text ?? "", self) }
}

final class EliteToolsController: EliteListController {
    private var archive = EliteMessageArchive()
    private let requests = DisposableSet()
    private let peerId: EnginePeer.Id?
    init(context: AccountContext, peerId: EnginePeer.Id? = nil, threadId: Int64? = nil) {
        self.peerId = peerId
        super.init(context: context, title: eliteText(context, "Настройки Elite", "Elite Settings"))
        self.requests.add((context.engine.messages.eliteMessageArchive() |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.archive = value; self?.reloadEntries()
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.requests.dispose() }
    override func sections() -> [[EliteRow]] {
        let settings = self.context.account.network.eliteSettings
        var result: [[EliteRow]] = [
            [.header(self.l("Автоматизации", "Automations")),
             .action("Automations", "", { [weak self] in guard let self else { return }; self.push(eliteAutomationsController(context: self.context)) })],
            [.header(self.l("Конфиденциальность", "Privacy")),
             .toggle(self.l("Не отправлять прочтения", "Don't send read receipts"), settings.isEnabled, { settings.isEnabled = $0 }),
             .toggle(self.l("Скрывать активность", "Hide activity"), settings.activityMode == .hidden, { settings.activityMode = $0 ? .hidden : .normal }),
             .toggle(self.l("Подтверждать звонки", "Confirm calls"), settings.confirmCalls, { settings.confirmCalls = $0 })],
            [.header(self.l("Оформление", "Appearance")),
             .action(self.l("Аватарки", "Avatars"), "", { [weak self] in guard let self else { return }; self.push(EliteAvatarController(context: self.context)) }),
             .action(self.l("Локальное оформление", "Local Customization"), "", { [weak self] in guard let self else { return }; self.push(eliteLocalCustomizationController(context: self.context)) })],
            [.header(self.l("Уведомления", "Notifications")),
             .action(self.l("Диагностика push", "Push diagnostics"), "", { [weak self] in guard let self else { return }; self.push(ElitePushDiagnosticsController(context: self.context)) })],
            [.header(self.l("История сообщений", "Message history")),
             .toggle(self.l("Сохранять историю правок", "Save edit history"), self.archive.saveEdits, { [weak self] in self?.updateArchive(edits: true, value: $0) }),
             .toggle(self.l("Сохранять удалённые сообщения", "Save deleted messages"), self.archive.saveDeleted, { [weak self] in self?.updateArchive(edits: false, value: $0) }),
             .action(self.l("Архив сообщений", "Message archive"), "", { [weak self] in guard let self else { return }; self.push(EliteArchiveController(context: self.context)) })],
            [.header(self.l("Фильтры сообщений", "Message filters")),
             .toggle(self.l("Фильтровать входящие сообщения", "Filter incoming messages"), settings.filterEnabled, { settings.filterEnabled = $0 }),
             .action(self.l("Слова и фразы", "Words and phrases"), "", { [weak self] in self?.editFilter() })],
            [.header(self.l("Воспроизведение и ссылки", "Playback and links")),
             .toggle(self.l("Не включать следующее голосовое", "Stop after voice message"), settings.stopAfterVoice, { settings.stopAfterVoice = $0 }),
             .toggle(self.l("Очищать открываемые ссылки", "Clean links when opening"), settings.cleanLinks, { settings.cleanLinks = $0 }),
             .action(self.l("Проверить ссылки", "Inspect links"), "", { [weak self] in guard let self else { return }; self.push(eliteLinkToolsController(context: self.context)) })]
        ]
        let quickActionTitles: [(EliteChatQuickAction, String)] = [
            (.deleteIncoming, self.l("Удалить последнее входящее", "Delete last incoming message")),
            (.deleteOutgoing, self.l("Удалить последнее своё", "Delete my last message")),
            (.clearForEveryone, self.l("Очистить чат для всех", "Clear chat for everyone")),
            (.toggleBlock, self.l("Блокировка собеседника", "Block or unblock contact"))
        ]
        result.insert([.header(self.l("Кнопки в личных чатах", "Private chat buttons"))] + quickActionTitles.map { action, title -> EliteRow in
            .toggle(title, settings.chatQuickActions.contains(action), { enabled in
                var actions = settings.chatQuickActions.filter { $0 != action }
                if enabled { actions.append(action) }
                settings.chatQuickActions = actions
            })
        }, at: 2)
        if let peerId = self.peerId {
            let mode = settings.nextDelivery(peerId: peerId.toInt64())
            let title = mode == "online" ? self.l("Когда онлайн", "When online") : (mode == "reply" ? self.l("После ответа", "After reply") : self.l("Обычная отправка", "Normal"))
            result.insert([.header(self.l("Этот чат", "This chat")),
                .action(self.l("Следующее сообщение", "Next message"), title, { [weak self] in self?.chooseDelivery() }),
                .action(self.l("Ожидают ответа", "Waiting for reply"), "", { [weak self] in guard let self else { return }; self.push(EliteReplyQueueController(context: self.context, peerId: peerId)) })], at: 2)
        }
        return result
    }
    private func updateArchive(edits: Bool, value: Bool) {
        if edits { self.archive.saveEdits = value } else { self.archive.saveDeleted = value }
        self.requests.add((self.context.engine.messages.updateEliteMessageArchive { current in
            var current = current
            if edits { current.saveEdits = value } else { current.saveDeleted = value }
            return current
        } |> deliverOnMainQueue).start(next: { [weak self] value in self?.archive = value; self?.reloadEntries() }))
    }
    private func editFilter() {
        let settings = self.context.account.network.eliteSettings
        self.push(EliteTextEditor(context: self.context, title: self.l("Слова и фразы", "Words and phrases"), text: settings.filterWords, button: self.l("Сохранить", "Save"), submit: { text, editor in
            settings.filterWords = text
            (editor.navigationController as? NavigationController)?.filterController(editor, animated: true)
        }))
    }
    private func chooseDelivery() {
        guard let peerId = self.peerId, peerId.namespace == Namespaces.Peer.CloudUser, peerId != self.context.account.peerId, peerId.id._internalGetInt64Value() != 777000 else {
            eliteAlert(self, context: self.context, title: self.l("Откройте из личного чата", "Open from a private chat"), text: ""); return
        }
        let settings = self.context.account.network.eliteSettings
        self.choices(self.l("Следующая отправка", "Next send"), labels: [self.l("Обычная отправка", "Send normally"), self.l("Когда онлайн", "When online"), self.l("После ответа", "After reply")]) { [weak self] index in
            guard let self else { return }
            let mode = ["normal", "online", "reply"][index]
            if mode == "online" {
                self.requests.add((self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Presence(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] presence in
                    guard let self else { return }
                    if let presence, case .present = presence.status {
                        settings.setNextDelivery(peerId: peerId.toInt64(), mode: mode); self.reloadEntries()
                    } else {
                        eliteAlert(self, context: self.context, title: self.l("Недоступно для этого чата", "Unavailable for this chat"), text: self.l("Telegram не предоставляет точное время активности собеседника.", "Telegram does not provide this person's precise online status."))
                    }
                }))
            } else {
                settings.setNextDelivery(peerId: peerId.toInt64(), mode: mode); self.reloadEntries()
            }
        }
    }
}

final class EliteArchiveController: EliteListController {
    private var archive = EliteMessageArchive()
    private var query = ""
    private var kind: EliteArchivedMessage.Kind?
    private let requests = DisposableSet()
    private var displayed: [EliteArchivedMessage] {
        self.archive.records.reversed().filter { (self.kind == nil || $0.kind == self.kind) && (self.query.isEmpty || ($0.text + " " + $0.chat + " " + $0.author).localizedCaseInsensitiveContains(self.query)) }
    }
    init(context: AccountContext) {
        super.init(context: context, title: eliteText(context, "Архив сообщений", "Message archive"))
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.requests.add((self.context.engine.messages.eliteMessageArchive() |> deliverOnMainQueue).start(next: { [weak self] archive in
            self?.archive = archive; self?.reloadEntries()
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.requests.dispose() }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Очистить", "Clear")), style: .regular, enabled: !self.archive.records.isEmpty, action: { [weak self] in self?.clearArchive() })
    }
    override func sections() -> [[EliteRow]] {
        let filters = [self.l("Все", "All"), self.l("Правки", "Edits"), self.l("Удалённые", "Deleted")]
        var result: [[EliteRow]] = [[
            .input(self.l("Текст, автор или чат", "Text, author or chat"), self.query, { [weak self] text in self?.query = text; self?.reloadEntries() }),
            .action(self.l("Показывать", "Show"), filters[self.kind == .edited ? 1 : self.kind == .deleted ? 2 : 0], { [weak self] in
                guard let self else { return }
                self.choices(self.l("Показывать", "Show"), labels: filters) { [weak self] index in
                    self?.kind = index == 1 ? .edited : index == 2 ? .deleted : nil; self?.reloadEntries()
                }
            })]]
        let records = self.displayed
        if records.isEmpty {
            result.append([.info(self.l("Записей нет", "No records"))])
        } else {
            result.append(records.map { record in
                let kind = record.kind == .edited ? self.l("До правки", "Before edit") : self.l("Удалено", "Deleted")
                let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(record.capturedAt)), dateStyle: .short, timeStyle: .short)
                return .action(record.text.isEmpty ? self.l("Вложение", "Attachment") : String(record.text.prefix(350)), "\(kind) · \(record.chat) · \(record.author)\n\(date)", { [weak self] in
                    guard let self else { return }
                    let peerId = EnginePeer.Id(record.peerId)
                    self.push(eliteMessageHistoryController(context: self.context, peerId: peerId, messageId: record.kind == .edited ? EngineMessage.Id(peerId: peerId, namespace: record.namespace, id: record.messageId) : nil, threadId: record.threadId))
                })
            })
        }
        return result
    }
    private func clearArchive() {
        eliteActions(self, context: self.context, title: self.l("Очистить архив этого аккаунта?", "Clear this account's archive?"), actions: [
            (self.l("Очистить", "Clear"), true, { [weak self] in
                guard let self else { return }
                self.requests.add((self.context.engine.messages.updateEliteMessageArchive { value in var value = value; value.records = []; return value } |> deliverOnMainQueue).start(next: { [weak self] value in self?.archive = value; self?.reloadEntries() }))
            })
        ])
    }
}
