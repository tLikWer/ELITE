import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit

public func eliteText(_ context: AccountContext, _ ru: String, _ en: String) -> String {
    return context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode.lowercased().hasPrefix("ru") } ? ru : en
}

public func eliteToolsController(context: AccountContext, peerId: EnginePeer.Id? = nil, threadId: Int64? = nil) -> ViewController {
    return EliteToolsController(context: context, peerId: peerId, threadId: threadId)
}

public func eliteLinkToolsController(context: AccountContext, text: String = "") -> ViewController {
    return EliteTextEditor(context: context, title: eliteText(context, "Вставьте ссылки или текст", "Paste links or text"), text: text, button: eliteText(context, "Проверить", "Inspect"), submit: { text, editor in
        guard text.utf8.count <= 256 * 1024 else {
            eliteAlert(editor, title: eliteText(context, "Слишком много текста", "Too much text"), text: "256 KB max"); return
        }
        let cleaned = EliteContentTools.cleanLinks(in: text)
        let links = EliteContentTools.links(in: text)
        let domains = Array(Set(links.compactMap { URLComponents(string: $0)?.host })).sorted().joined(separator: "\n")
        let changed = links.filter { EliteContentTools.cleanURL($0) != $0 }.count
        let summary = eliteText(context, "Изменено ссылок: ", "Links changed: ") + "\(changed) / \(links.count)\n" + domains + "\n\n" + cleaned
        let alert = UIAlertController(title: eliteText(context, "Результат очистки", "Cleaned result"), message: String(summary.prefix(2500)), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: eliteText(context, "Копировать очищенное", "Copy cleaned"), style: .default, handler: { _ in UIPasteboard.general.string = cleaned }))
        alert.addAction(UIAlertAction(title: eliteText(context, "Копировать оригинал", "Copy original"), style: .default, handler: { _ in UIPasteboard.general.string = text }))
        alert.addAction(UIAlertAction(title: eliteText(context, "Только ссылки, без текста", "Extract links only"), style: .default, handler: { _ in UIPasteboard.general.string = links.map(EliteContentTools.cleanURL).joined(separator: "\n") }))
        alert.addAction(UIAlertAction(title: eliteText(context, "Поделиться результатом", "Share result"), style: .default, handler: { _ in eliteShare(editor, items: [cleaned]) }))
        alert.addAction(UIAlertAction(title: eliteText(context, "Закрыть", "Close"), style: .cancel))
        editor.present(alert, animated: true)
    })
}

func eliteAlert(_ presenter: UIViewController, title: String, text: String) {
    let alert = UIAlertController(title: title, message: text, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "OK", style: .default))
    presenter.present(alert, animated: true)
}

func eliteShare(_ presenter: UIViewController, items: [Any]) {
    let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
    sheet.popoverPresentationController?.sourceView = presenter.view
    sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
    presenter.present(sheet, animated: true)
}

class EliteTableController: ViewController, UITableViewDataSource, UITableViewDelegate {
    let context: AccountContext
    let table = UITableView(frame: .zero, style: .insetGrouped)
    init(context: AccountContext, title: String) {
        self.context = context
        let data = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: data))
        self.title = title
        self.overrideUserInterfaceStyle = data.theme.overallDarkAppearance ? .dark : .light
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNodeDidLoad()
        self.table.dataSource = self; self.table.delegate = self
        self.table.contentInsetAdjustmentBehavior = .never
        self.table.rowHeight = UITableView.automaticDimension; self.table.estimatedRowHeight = 56
        self.view.addSubview(self.table)
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.table.frame = CGRect(origin: .zero, size: layout.size)
        self.table.contentInset = UIEdgeInsets(top: self.navigationLayout(layout: layout).navigationFrame.maxY, left: layout.safeInsets.left, bottom: layout.insets(options: [.input]).bottom, right: layout.safeInsets.right)
        self.table.scrollIndicatorInsets = self.table.contentInset
    }
    func numberOfSections(in tableView: UITableView) -> Int { return 1 }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { return 0 }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell { return UITableViewCell() }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) { tableView.deselectRow(at: indexPath, animated: true) }
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { return nil }
    func cell(_ title: String, detail: String? = nil) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = title; cell.textLabel?.numberOfLines = 0
        cell.detailTextLabel?.text = detail; cell.detailTextLabel?.numberOfLines = 0
        cell.textLabel?.font = .preferredFont(forTextStyle: .body)
        cell.textLabel?.adjustsFontForContentSizeCategory = true
        return cell
    }
    func l(_ ru: String, _ en: String) -> String { return eliteText(self.context, ru, en) }
}

final class EliteTextEditor: ViewController {
    private let editor = UITextView()
    private let initial: String
    private let editable: Bool
    private let submit: (String, EliteTextEditor) -> Void
    init(context: AccountContext, title: String, text: String, button: String, editable: Bool = true, submit: @escaping (String, EliteTextEditor) -> Void) {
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
        self.editor.backgroundColor = .systemBackground; self.editor.textColor = .label
        self.editor.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        self.editor.accessibilityLabel = self.title
        self.view.addSubview(self.editor)
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.editor.frame = CGRect(x: 0, y: top, width: layout.size.width, height: max(0, layout.size.height - top - layout.insets(options: [.input]).bottom))
    }
    @objc private func save() { self.editor.resignFirstResponder(); self.submit(self.editor.text ?? "", self) }
}

final class EliteToolsController: EliteTableController {
    private var archive = EliteMessageArchive()
    private let requests = DisposableSet()
    private let peerId: EnginePeer.Id?
    private let threadId: Int64?
    private var mediaTool: EliteMediaTool?
    init(context: AccountContext, peerId: EnginePeer.Id? = nil, threadId: Int64? = nil) {
        self.peerId = peerId; self.threadId = threadId
        super.init(context: context, title: eliteText(context, "Инструменты Elite", "Elite tools"))
        self.requests.add((context.engine.messages.eliteMessageArchive() |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.archive = value; self?.table.reloadData()
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.requests.dispose(); self.mediaTool?.cancel() }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); self.table.reloadData() }
    override func numberOfSections(in tableView: UITableView) -> Int { return 5 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { return [3, 2, 3, 5, 6][section] }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return [self.l("История текстов и подписей", "Text and caption history"), self.l("Фильтры сообщений", "Message filters"), self.l("Поведение и ссылки", "Behavior and links"), self.l("Видео из галереи", "Video from library"), self.l("Быстрые настройки", "Quick controls")][section]
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let settings = self.context.account.network.eliteSettings
        let titles = [
            [self.l("Сохранять историю правок", "Save edit history"), self.l("Сохранять удалённый текст", "Save deleted text"), self.l("Открыть архив", "Open archive")],
            [self.l("Фильтровать входящие сообщения", "Filter incoming messages"), self.l("Слова и фразы", "Words and phrases")],
            [self.l("Не включать следующее голосовое", "Stop after voice message"), self.l("Очищать открываемые ссылки", "Clean links when opening"), self.l("Проверить и очистить ссылки", "Inspect and clean links")],
            EliteMediaKind.allCases.map { eliteMediaTitle($0, context: self.context) },
            [self.l("Оформление аватарок", "Avatar appearance"), self.l("Следующая отправка в этом чате", "Next send in this chat"), self.l("Сообщения, ожидающие ответа", "Messages waiting for reply"), self.l("Не отправлять прочтения", "Don't send read receipts"), self.l("Скрывать активность", "Hide activity"), self.l("Подтверждать звонки", "Confirm calls")]
        ]
        var detail: String?
        if indexPath.section == 0 && indexPath.row == 2 { detail = self.l("До 2000 записей / 4 МБ на аккаунт", "Up to 2000 records / 4 MB per account") }
        if indexPath.section == 1 && indexPath.row == 1 { detail = self.l("По одной фразе в строке, без учёта регистра", "One phrase per line, case insensitive") }
        if indexPath.section == 4 && indexPath.row == 1 {
            if let peerId = self.peerId { let mode = settings.nextDelivery(peerId: peerId.toInt64()); detail = mode == "online" ? self.l("Когда онлайн", "When online") : (mode == "reply" ? self.l("После ответа", "After reply") : self.l("Обычная отправка", "Normal")) } else { detail = self.l("Откройте из личного чата", "Open from a private chat") }
        }
        let cell = self.cell(titles[indexPath.section][indexPath.row], detail: detail)
        let toggle: Bool?
        switch (indexPath.section, indexPath.row) {
        case (0, 0): toggle = self.archive.saveEdits
        case (0, 1): toggle = self.archive.saveDeleted
        case (1, 0): toggle = settings.filterEnabled
        case (2, 0): toggle = settings.stopAfterVoice
        case (2, 1): toggle = settings.cleanLinks
        case (4, 3): toggle = settings.isEnabled
        case (4, 4): toggle = settings.activityMode == .hidden
        case (4, 5): toggle = settings.confirmCalls
        default: toggle = nil
        }
        if let toggle {
            let control = UISwitch(); control.isOn = toggle; control.tag = indexPath.section * 10 + indexPath.row
            control.accessibilityLabel = cell.textLabel?.text
            control.addTarget(self, action: #selector(toggleChanged(_:)), for: .valueChanged)
            cell.accessoryView = control
        } else { cell.accessoryType = .disclosureIndicator }
        return cell
    }
    @objc private func toggleChanged(_ control: UISwitch) {
        let settings = self.context.account.network.eliteSettings
        switch control.tag {
        case 0, 1:
            let edits = control.tag == 0; let value = control.isOn
            self.requests.add((self.context.engine.messages.updateEliteMessageArchive { current in
                var current = current
                if edits { current.saveEdits = value } else { current.saveDeleted = value }
                return current
            } |> deliverOnMainQueue).start(next: { [weak self] value in self?.archive = value }))
        case 10: settings.filterEnabled = control.isOn
        case 20: settings.stopAfterVoice = control.isOn
        case 21: settings.cleanLinks = control.isOn
        case 43: settings.isEnabled = control.isOn
        case 44: settings.activityMode = control.isOn ? .hidden : .normal
        case 45: settings.confirmCalls = control.isOn
        default: break
        }
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        super.tableView(tableView, didSelectRowAt: indexPath)
        if let control = tableView.cellForRow(at: indexPath)?.accessoryView as? UISwitch {
            control.setOn(!control.isOn, animated: true); self.toggleChanged(control); return
        }
        switch (indexPath.section, indexPath.row) {
        case (4, 0): self.push(EliteAvatarController(context: self.context))
        case (4, 1): self.chooseDelivery()
        case (4, 2):
            if let peerId = self.peerId { self.push(EliteReplyQueueController(context: self.context, peerId: peerId)) }
            else { eliteAlert(self, title: self.l("Откройте из чата", "Open from a chat"), text: "") }
        case (0, 2): self.push(EliteArchiveController(context: self.context))
        case (1, 1):
            let settings = self.context.account.network.eliteSettings
            self.push(EliteTextEditor(context: self.context, title: self.l("Слова и фразы", "Words and phrases"), text: settings.filterWords, button: self.l("Сохранить", "Save"), submit: { text, editor in
                settings.filterWords = text
                (editor.navigationController as? NavigationController)?.filterController(editor, animated: true)
            }))
        case (2, 2):
            self.push(eliteLinkToolsController(context: self.context))
        case (3, _):
            self.mediaTool = EliteMediaTool(context: self.context, presenter: self, peerId: self.peerId, threadId: self.threadId)
            self.mediaTool?.pick(kind: EliteMediaKind.allCases[indexPath.row])
        default: break
        }
    }
}

extension EliteToolsController {
    private func chooseDelivery() {
        guard let peerId = self.peerId, peerId.namespace == Namespaces.Peer.CloudUser, peerId != self.context.account.peerId, peerId.id._internalGetInt64Value() != 777000 else {
            eliteAlert(self, title: self.l("Откройте из личного чата", "Open from a private chat"), text: ""); return
        }
        let sheet = UIAlertController(title: self.l("Следующая отправка", "Next send"), message: self.l("Применится к следующему сообщению или альбому: тексту, стикеру, GIF, файлу, фото, видео, голосовому, кружку или контакту. «После ответа» ждёт новое входящее сообщение и работает, когда Elite получает обновления.", "Applies to the next message or album: text, sticker, GIF, file, photo, video, voice, video message or contact. After reply waits for a new incoming message and works when Elite receives updates."), preferredStyle: .actionSheet)
        let settings = self.context.account.network.eliteSettings
        for (mode, title) in [("normal", self.l("Обычная отправка", "Send normally")), ("online", self.l("Когда онлайн", "When online")), ("reply", self.l("После ответа", "After reply"))] {
            sheet.addAction(UIAlertAction(title: title, style: .default, handler: { [weak self] _ in
                guard let self else { return }
                if mode == "online" {
                    self.requests.add((self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Presence(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] presence in
                        guard let self else { return }
                        if let presence, case .present = presence.status {
                            settings.setNextDelivery(peerId: peerId.toInt64(), mode: mode); self.table.reloadData()
                        } else {
                            eliteAlert(self, title: self.l("Недоступно для этого чата", "Unavailable for this chat"), text: self.l("Telegram не предоставляет точное время активности собеседника. Режим отправки не изменён.", "Telegram does not provide this person's precise online status. The send mode was not changed."))
                        }
                    }))
                } else {
                    settings.setNextDelivery(peerId: peerId.toInt64(), mode: mode); self.table.reloadData()
                }
            }))
        }
        sheet.addAction(UIAlertAction(title: self.l("Отмена", "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = self.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
        self.present(sheet, animated: true)
    }
}

final class EliteArchiveController: EliteTableController, UISearchBarDelegate {
    private var archive = EliteMessageArchive()
    private var query = ""
    private var kind: EliteArchivedMessage.Kind?
    private let requests = DisposableSet()
    private var displayed: [EliteArchivedMessage] {
        return self.archive.records.reversed().filter { (self.kind == nil || $0.kind == self.kind) && (self.query.isEmpty || ($0.text + " " + $0.chat + " " + $0.author).localizedCaseInsensitiveContains(self.query)) }
    }
    init(context: AccountContext) {
        super.init(context: context, title: eliteText(context, "Архив сообщений", "Message archive"))
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: eliteText(context, "Очистить", "Clear"), style: .plain, target: self, action: #selector(clearArchive))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.requests.dispose() }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); self.reload() }
    override func loadDisplayNode() {
        super.loadDisplayNode()
        let header = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 104))
        let search = UISearchBar(frame: CGRect(x: 0, y: 0, width: 300, height: 56)); search.autoresizingMask = [.flexibleWidth]
        search.delegate = self; search.placeholder = self.l("Текст, автор или чат", "Text, author or chat")
        let modes = UISegmentedControl(items: [self.l("Все", "All"), self.l("Правки", "Edits"), self.l("Удалённые", "Deleted")])
        modes.frame = CGRect(x: 16, y: 64, width: 268, height: 32); modes.autoresizingMask = [.flexibleWidth]
        modes.selectedSegmentIndex = 0; modes.addTarget(self, action: #selector(changeKind(_:)), for: .valueChanged)
        header.addSubview(search); header.addSubview(modes); self.table.tableHeaderView = header
        self.table.keyboardDismissMode = .onDrag
    }
    private func reload() {
        self.requests.add((self.context.engine.messages.eliteMessageArchive() |> deliverOnMainQueue).start(next: { [weak self] archive in
            self?.archive = archive; self?.table.reloadData()
        }))
    }
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) { self.query = searchText; self.table.reloadData() }
    @objc private func changeKind(_ sender: UISegmentedControl) { self.kind = sender.selectedSegmentIndex == 1 ? .edited : sender.selectedSegmentIndex == 2 ? .deleted : nil; self.table.reloadData() }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { return max(1, self.displayed.count) }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let records = self.displayed
        guard !records.isEmpty else { return self.cell(self.l("Записей нет", "No records"), detail: self.l("Здесь появятся полученные тексты после правки или удаления.", "Received text will appear here after an edit or deletion.")) }
        let record = records[indexPath.row]
        let kind = record.kind == .edited ? self.l("До правки", "Before edit") : self.l("Удалено", "Deleted")
        let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(record.capturedAt)), dateStyle: .short, timeStyle: .short)
        return self.cell(String(record.text.prefix(350)), detail: "\(kind) · \(record.chat) · \(record.author)\n\(date)")
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        super.tableView(tableView, didSelectRowAt: indexPath)
        let records = self.displayed; guard records.indices.contains(indexPath.row) else { return }
        let record = records[indexPath.row]
        let context = self.context
        let viewer = EliteTextEditor(context: context, title: record.chat, text: record.text, button: self.l("Копировать", "Copy"), editable: false, submit: { text, editor in
            UIPasteboard.general.string = text
            eliteAlert(editor, title: eliteText(context, "Скопировано", "Copied"), text: "")
        })
        self.push(viewer)
    }
    @objc private func clearArchive() {
        let alert = UIAlertController(title: self.l("Очистить архив этого аккаунта?", "Clear this account's archive?"), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: self.l("Отмена", "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: self.l("Очистить", "Clear"), style: .destructive, handler: { [weak self] _ in
            guard let self else { return }
            self.requests.add((self.context.engine.messages.updateEliteMessageArchive { value in var value = value; value.records = []; return value } |> deliverOnMainQueue).start(next: { [weak self] value in self?.archive = value; self?.table.reloadData() }))
        }))
        self.present(alert, animated: true)
    }
}
