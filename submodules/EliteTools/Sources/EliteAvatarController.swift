import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import AvatarNode
import WallpaperGalleryScreen

final class EliteAvatarController: EliteTableController {
    private var style: EliteAvatarStyle { self.context.account.network.eliteSettings.avatarStyle }
    private let textModes = ["firstLetter", "initials", "full", "first", "last", "custom", "none"]
    private var textTitles: [String] { [self.l("Первая буква", "First letter"), self.l("Инициалы", "Initials"), self.l("Полное имя", "Full name"), self.l("Имя", "First name"), self.l("Фамилия", "Last name"), self.l("Свой текст или символ", "Custom text or symbol"), self.l("Без текста", "No text")] }
    init(context: AccountContext) { super.init(context: context, title: eliteText(context, "Аватарки на этом устройстве", "Avatars on this device")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); self.table.reloadData() }
    private func update(_ change: (inout EliteAvatarStyle) -> Void) {
        var value = self.style; change(&value)
        self.context.account.network.eliteSettings.avatarStyle = value
        self.table.reloadData()
    }
    override func numberOfSections(in tableView: UITableView) -> Int { 4 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { [1, 4, 4, 6][section] }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        [self.l("Предпросмотр", "Preview"), self.l("Кому", "Apply to"), self.l("Надпись", "Text"), self.l("Оформление", "Appearance")][section]
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let style = self.style
        if indexPath.section == 0 {
            let cell = self.cell(self.l("Анна Иванова", "Anna Ivanova"))
            cell.imageView?.image = eliteAvatarImage(style: style, first: self.l("Анна", "Anna"), last: self.l("Иванова", "Ivanova"), title: self.l("Анна Иванова", "Anna Ivanova"), size: CGSize(width: 72, height: 72))
            cell.imageView?.layer.cornerRadius = 36; cell.imageView?.clipsToBounds = true
            return cell
        }
        let scope = style.scope == "selected" ? self.l("Из списка", "Selected") : (style.scope == "except" ? self.l("Все кроме списка", "Everyone except selected") : self.l("Все", "Everyone"))
        let titles = [[], [self.l("Заменять аватарки", "Replace avatars"), scope, self.l("Список чатов", "Chat selection"), self.l("Только без фотографии", "Only without a photo")],
            [self.textTitles[self.textModes.firstIndex(of: style.text) ?? 1], self.l("Свой текст", "Custom text"), self.l("Заглавные буквы", "Uppercase"), self.l("Размер текста", "Text size")],
            [self.l("Цвет текста", "Text color"), self.l("Цвет фона", "Background color"), self.l("Градиент", "Gradient"), self.l("Второй цвет", "Second color"), self.l("Готовые сочетания", "Color presets"), self.l("Сбросить оформление", "Reset appearance")]]
        let cell = self.cell(titles[indexPath.section][indexPath.row])
        var toggle: Bool?
        switch (indexPath.section, indexPath.row) {
        case (1, 0): toggle = style.enabled
        case (1, 2): cell.detailTextLabel?.text = "\(style.peerIds.count)"
        case (1, 3): toggle = style.onlyMissingPhotos
        case (2, 1): cell.detailTextLabel?.text = style.customText
        case (2, 2): toggle = style.uppercase
        case (2, 3): cell.detailTextLabel?.text = "\(Int(style.fontScale * 100))%"
        case (3, 2): toggle = style.gradient
        default: break
        }
        if let toggle {
            let control = UISwitch(); control.isOn = toggle; control.tag = indexPath.section * 10 + indexPath.row
            control.accessibilityLabel = cell.textLabel?.text
            control.addTarget(self, action: #selector(toggleChanged(_:)), for: .valueChanged); cell.accessoryView = control
        } else { cell.accessoryType = .disclosureIndicator }
        return cell
    }
    @objc private func toggleChanged(_ control: UISwitch) {
        self.update { value in
            switch control.tag {
            case 10: value.enabled = control.isOn
            case 13: value.onlyMissingPhotos = control.isOn
            case 22: value.uppercase = control.isOn
            case 32: value.gradient = control.isOn
            default: break
            }
        }
    }
    private func choices(_ title: String, labels: [String], selected: @escaping (Int) -> Void) {
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for (index, label) in labels.enumerated() { sheet.addAction(UIAlertAction(title: label, style: .default, handler: { _ in selected(index) })) }
        sheet.addAction(UIAlertAction(title: self.l("Отмена", "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = self.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
        self.present(sheet, animated: true)
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        super.tableView(tableView, didSelectRowAt: indexPath)
        if let control = tableView.cellForRow(at: indexPath)?.accessoryView as? UISwitch { control.setOn(!control.isOn, animated: true); self.toggleChanged(control); return }
        switch (indexPath.section, indexPath.row) {
        case (1, 1): self.choices(self.l("Кому", "Apply to"), labels: [self.l("Всем", "Everyone"), self.l("Из списка", "Selected"), self.l("Всем кроме списка", "Everyone except selected")]) { [weak self] index in self?.update { $0.scope = ["all", "selected", "except"][index] } }
        case (1, 2): self.push(EliteAvatarPeerPicker(context: self.context))
        case (2, 0): self.choices(self.l("Надпись", "Text"), labels: self.textTitles) { [weak self] index in guard let self else { return }; self.update { $0.text = self.textModes[index] } }
        case (2, 1):
            self.push(EliteTextEditor(context: self.context, title: self.l("Свой текст", "Custom text"), text: self.style.customText, button: self.l("Сохранить", "Save"), submit: { [weak self] text, editor in
                self?.update { $0.customText = String(text.prefix(80)); $0.text = "custom" }
                (editor.navigationController as? NavigationController)?.filterController(editor, animated: true)
            }))
        case (2, 3): self.choices(self.l("Размер текста", "Text size"), labels: ["75%", "100%", "125%", "150%"]) { [weak self] index in self?.update { $0.fontScale = [0.75, 1, 1.25, 1.5][index] } }
        case (3, 0), (3, 1), (3, 3): self.push(EliteAvatarColorController(context: self.context, field: indexPath.row))
        case (3, 4): self.choices(self.l("Готовые сочетания", "Color presets"), labels: [self.l("Чёрный / белый", "Black / white"), self.l("Белый / чёрный", "White / black"), self.l("Синий / фиолетовый", "Blue / violet"), self.l("Зелёный / бирюзовый", "Green / teal"), self.l("Оранжевый / розовый", "Orange / pink")]) { [weak self] index in
            self?.update { value in
                let colors: [(UInt32, UInt32, UInt32)] = [(0xffffff, 0, 0), (0, 0xffffff, 0xffffff), (0xffffff, 0x2481cc, 0x865bdb), (0xffffff, 0x239961, 0x19b6b6), (0xffffff, 0xed9045, 0xe65386)]
                (value.foreground, value.background, value.secondary) = colors[index]; value.gradient = index >= 2
            }
        }
        case (3, 5): self.update { value in let old = value; value = EliteAvatarStyle(); value.enabled = old.enabled; value.scope = old.scope; value.peerIds = old.peerIds }
        default: break
        }
    }
}

private final class EliteAvatarColorController: ViewController {
    private let context: AccountContext
    private let panel: WallpaperColorPanelNode
    private let preview = UIImageView()
    private var style: EliteAvatarStyle
    init(context: AccountContext, field: Int) {
        self.context = context; self.style = context.account.network.eliteSettings.avatarStyle
        let data = context.sharedContext.currentPresentationData.with { $0 }
        self.panel = WallpaperColorPanelNode(theme: data.theme, strings: data.strings)
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: data))
        self.title = eliteText(context, "Цвет аватарки", "Avatar color")
        self.panel.updateState { state in
            var state = state; state.selection = 0; state.maximumNumberOfColors = 1
            state.colors = [HSBColor(rgb: field == 0 ? self.style.foreground : (field == 1 ? self.style.background : self.style.secondary))]
            return state
        }
        self.panel.colorsChanged = { [weak self] colors, _, ended in
            guard let self, let color = colors.first else { return }
            if field == 0 { self.style.foreground = color.rgb & 0xffffff } else if field == 1 { self.style.background = color.rgb & 0xffffff } else { self.style.secondary = color.rgb & 0xffffff }
            self.updatePreview()
            if ended { self.context.account.network.eliteSettings.avatarStyle = self.style }
        }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode(); self.displayNode.backgroundColor = self.context.sharedContext.currentPresentationData.with { $0.theme.list.blocksBackgroundColor }
        self.displayNodeDidLoad(); self.displayNode.addSubnode(self.panel); self.view.addSubview(self.preview)
        self.preview.layer.cornerRadius = 50; self.preview.clipsToBounds = true; self.updatePreview()
    }
    private func updatePreview() { self.preview.image = eliteAvatarImage(style: self.style, first: "Anna", last: "Ivanova", title: "Anna Ivanova", size: CGSize(width: 100, height: 100)) }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.preview.frame = CGRect(x: (layout.size.width - 100) / 2, y: top + 16, width: 100, height: 100)
        let height = min(360, max(160, layout.size.height - top - 140 - layout.insets(options: [.input]).bottom))
        self.panel.frame = CGRect(x: 0, y: top + 132, width: layout.size.width, height: height)
        self.panel.updateLayout(size: self.panel.frame.size, bottomInset: 0, transition: transition)
    }
}

private final class EliteAvatarPeerPicker: EliteTableController, UISearchBarDelegate {
    private let search = UISearchBar()
    private let request = MetaDisposable()
    private var peers: [EnginePeer] = []
    init(context: AccountContext) { super.init(context: context, title: eliteText(context, "Выбор чатов", "Select chats")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose() }
    override func loadDisplayNode() {
        super.loadDisplayNode(); self.search.delegate = self; self.search.placeholder = self.l("Поиск по всем вашим чатам", "Search your chats")
        self.search.sizeToFit(); self.table.tableHeaderView = self.search; self.searchBar(self.search, textDidChange: "")
    }
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        // Local search includes archived chats, bots, groups and channels; no public-directory search.
        let peers: Signal<[EnginePeer], NoError>
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            peers = combineLatest(self.context.engine.messages.chatListPeers(group: .root, filterPredicate: nil, count: 200), self.context.engine.messages.chatListPeers(group: .archive, filterPredicate: nil, count: 200))
            |> map { root, archive in
                var seen = Set<EnginePeer.Id>()
                return (root.0 + archive.0).filter { seen.insert($0.id).inserted }
            }
        } else {
            peers = self.context.engine.contacts.searchLocalPeers(query: searchText) |> map { $0.compactMap { $0.peer } }
        }
        self.request.set((peers |> deliverOnMainQueue).start(next: { [weak self] values in
            self?.peers = values; self?.table.reloadData()
        }))
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { self.peers.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let peer = self.peers[indexPath.row]; let cell = self.cell(peer.debugDisplayTitle)
        cell.accessoryType = self.context.account.network.eliteSettings.avatarStyle.peerIds.contains(peer.id.toInt64()) ? .checkmark : .none
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        super.tableView(tableView, didSelectRowAt: indexPath)
        let id = self.peers[indexPath.row].id.toInt64(); var style = self.context.account.network.eliteSettings.avatarStyle
        if style.peerIds.contains(id) { style.peerIds.removeAll { $0 == id } } else { style.peerIds.append(id) }
        self.context.account.network.eliteSettings.avatarStyle = style
        tableView.reloadRows(at: [indexPath], with: .none)
    }
}
