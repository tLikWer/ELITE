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
    return eliteText(context.sharedContext, ru, en)
}

func eliteText(_ sharedContext: SharedAccountContext, _ ru: String, _ en: String) -> String {
    return sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode.lowercased().hasPrefix("ru") } ? ru : en
}

func eliteAutomationsTitle(_ context: AccountContext) -> String {
    eliteText(context, "Автоматизации", "Automations")
}

func elitePrivateButtonsTitle(_ context: AccountContext) -> String {
    eliteText(context, "Кнопки в чатах", "Private Chat Buttons")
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
    eliteAlert(presenter, sharedContext: context.sharedContext, title: title, text: text)
}

func eliteAlert(_ presenter: ViewController, sharedContext: SharedAccountContext, title: String, text: String) {
    let data = sharedContext.currentPresentationData.with { $0 }
    presenter.present(textAlertController(sharedContext: sharedContext, title: title, text: text, actions: [TextAlertAction(type: .defaultAction, title: data.strings.Common_OK, action: {})]), in: .window(.root))
}

func eliteShare(_ presenter: UIViewController, items: [Any], completion: (() -> Void)? = nil) {
    let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
    sheet.popoverPresentationController?.sourceView = presenter.view
    sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
    sheet.completionWithItemsHandler = { _, _, _, _ in completion?() }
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
        self.editor.keyboardDismissMode = .interactive
        self.displayNode.view.addSubview(self.editor)
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.editor.frame = CGRect(x: 0, y: top, width: layout.size.width, height: max(0, layout.size.height - top - layout.insets(options: [.input]).bottom))
    }
    private var hasPresentedEditor = false
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if self.editable && !self.hasPresentedEditor {
            self.hasPresentedEditor = true
            self.editor.becomeFirstResponder()
        }
    }
    override func viewWillDisappear(_ animated: Bool) {
        self.editor.resignFirstResponder()
        super.viewWillDisappear(animated)
    }
    deinit { self.presentationDisposable?.dispose() }
    @objc private func save() { self.editor.resignFirstResponder(); self.submit(self.editor.text ?? "", self) }
}

private final class EliteFilterWordsController: EliteListController {
    private var text: String
    private struct InputTag: ItemListItemTag {
        func isEqual(to other: ItemListItemTag) -> Bool { other is InputTag }
    }
    private var appeared = false
    override var initialFocusTag: ItemListItemTag? { self.appeared ? InputTag() : nil }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !self.appeared else { return }
        self.appeared = true
        self.reloadEntries()
    }
    init(context: AccountContext, text: String) {
        self.text = text
        super.init(context: context, title: eliteText(context, "Слова и фразы", "Words and phrases"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [[EliteRow]] {
        let value = self.text
        let hint = self.l("По одной фразе на строку", "One phrase per line")
        return [[.custom { [weak self] data in
            ItemListMultilineInputItem(presentationData: data, text: value, placeholder: hint, maxLength: nil, sectionId: 0, style: .blocks, capitalization: false, autocorrection: false, minimalHeight: 96, textUpdated: { [weak self] text in
                guard let self, text != self.text else { return }
                self.text = text
                self.reloadEntries()
            }, tag: InputTag())
        }, .info(self.l("Совпадение ищется в любой части текста без учёта регистра.", "Matches anywhere in the message, ignoring capitalization."))]]
    }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Сохранить", "Save")), style: .bold, enabled: true, action: { [weak self] in
            guard let self else { return }
            let phrases = self.text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard EliteContentTools.filterPhrases(self.text) == phrases else {
                eliteAlert(self, context: self.context, title: self.l("Список слишком длинный", "Filter exceeds the limit"), text: self.l("Можно сохранить до 100 фраз по 256 символов каждая.", "Use up to 100 phrases of up to 256 characters each."))
                return
            }
            self.view.endEditing(true)
            self.context.account.network.eliteSettings.filterWords = self.text
            (self.navigationController as? NavigationController)?.filterController(self, animated: true)
        })
    }
}

final class EliteToolsController: EliteListController {
    private var archive = EliteMessageArchive()
    private let requests = DisposableSet()
    private let peerId: EnginePeer.Id?
    init(context: AccountContext, peerId: EnginePeer.Id? = nil, threadId: Int64? = nil) {
        self.peerId = peerId
        super.init(context: context, title: eliteText(context, "Инструменты Elite", "Elite Tools"))
        self.requests.add((context.engine.messages.eliteMessageArchive() |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.archive = value; self?.reloadEntries()
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.requests.dispose() }
    override func sections() -> [[EliteRow]] {
        let settings = self.context.account.network.eliteSettings
        var result: [[EliteRow]] = [
            [.action(eliteAutomationsTitle(self.context), "", { [weak self] in guard let self else { return }; self.push(eliteAutomationsController(context: self.context)) }),
             .action(elitePrivateButtonsTitle(self.context), "", { [weak self] in guard let self else { return }; self.push(elitePrivateChatButtonsController(context: self.context)) })],
            [.header(self.l("Конфиденциальность", "Privacy")),
             .toggle(self.l("Не отправлять прочтения", "Don't send read receipts"), settings.isEnabled, { settings.isEnabled = $0 }),
             .toggle(self.l("Скрывать активность", "Hide activity"), settings.activityMode == .hidden, { settings.activityMode = $0 ? .hidden : .normal }),
             .toggle(self.l("Подтверждать звонки", "Confirm calls"), settings.confirmCalls, { settings.confirmCalls = $0 })],
            [.header(self.l("Оформление", "Appearance")),
             .action(self.l("Аватары", "Avatars"), "", { [weak self] in guard let self else { return }; self.push(EliteAvatarController(context: self.context)) })],
            [.header(self.l("Уведомления", "Notifications")),
             .action(self.l("Диагностика push", "Push diagnostics"), "", { [weak self] in guard let self else { return }; self.push(ElitePushDiagnosticsController(context: self.context)) })],
            [.header(self.l("История сообщений", "Message history")),
             .toggle(self.l("Сохранять историю правок", "Save edit history"), self.archive.saveEdits, { [weak self] in self?.updateArchive(edits: true, value: $0) }),
             .toggle(self.l("Сохранять удалённые сообщения", "Save deleted messages"), self.archive.saveDeleted, { [weak self] in self?.updateArchive(edits: false, value: $0) }),
             .action(self.l("Архив сообщений", "Message archive"), "", { [weak self] in guard let self else { return }; self.push(EliteArchiveController(context: self.context)) })],
            [.header(self.l("Фильтры сообщений", "Message filters")),
             .toggle(self.l("Скрывать сообщения по словам", "Hide messages by keyword"), settings.filterEnabled, { settings.filterEnabled = $0 }),
             .action(self.l("Слова и фразы", "Words and phrases"), String(EliteContentTools.filterPhrases(settings.filterWords).count), { [weak self] in self?.editFilter() }),
             .info(self.l("Скрывает в истории чата входящие сообщения с указанным словом или фразой. Выключите фильтр, чтобы снова их увидеть.", "Hides incoming messages containing a listed word or phrase from your chat history. Turn the filter off to see them again."))],
            [.header(self.l("Воспроизведение и ссылки", "Playback and links")),
             .toggle(self.l("Не включать следующее голосовое", "Stop after voice message"), settings.stopAfterVoice, { settings.stopAfterVoice = $0 }),
             .toggle(self.l("Очищать открываемые ссылки", "Clean links when opening"), settings.cleanLinks, { settings.cleanLinks = $0 }),
             .action(self.l("Проверить ссылки", "Inspect links"), "", { [weak self] in guard let self else { return }; self.push(eliteLinkToolsController(context: self.context)) })]
        ]
        if let peerId = self.deliveryPeerId {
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
        // The multiline list has its own compact editor so commas inside a phrase are preserved.
        let editor = EliteFilterWordsController(context: self.context, text: settings.filterWords)
        self.push(editor)
    }
    private var deliveryPeerId: EnginePeer.Id? {
        guard let peerId = self.peerId, peerId.namespace == Namespaces.Peer.CloudUser,
              peerId != self.context.account.peerId, peerId.id._internalGetInt64Value() != 777000 else { return nil }
        return peerId
    }
    private func chooseDelivery() {
        guard let peerId = self.deliveryPeerId else { return }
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
