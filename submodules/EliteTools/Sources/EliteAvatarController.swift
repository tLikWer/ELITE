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

final class EliteAvatarController: EliteListController {
    private var style: EliteAvatarStyle { self.context.account.network.eliteSettings.avatarStyle }
    private let textModes = ["firstLetter", "initials", "full", "first", "last", "custom", "none"]
    private var textTitles: [String] { [self.l("Первая буква", "First letter"), self.l("Инициалы", "Initials"), self.l("Полное имя", "Full name"), self.l("Имя", "First name"), self.l("Фамилия", "Last name"), self.l("Свой текст или символ", "Custom text or symbol"), self.l("Без текста", "No text")] }
    init(context: AccountContext) { super.init(context: context, title: eliteText(context, "Аватарки на этом устройстве", "Avatars on this device")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func update(_ change: (inout EliteAvatarStyle) -> Void) {
        var value = self.style; change(&value)
        self.context.account.network.eliteSettings.avatarStyle = value
        self.reloadEntries()
    }
    override func sections() -> [[EliteRow]] {
        let style = self.style
        let name = self.l("Анна Иванова", "Anna Ivanova")
        let image = eliteAvatarImage(style: style, first: self.l("Анна", "Anna"), last: self.l("Иванова", "Ivanova"), title: name, size: CGSize(width: 40, height: 40), round: true)
        let scope = style.scope == "selected" ? self.l("Из списка", "Selected") : (style.scope == "except" ? self.l("Все кроме списка", "Everyone except selected") : self.l("Все", "Everyone"))
        func action(_ title: String, _ detail: String = "", _ section: Int, _ row: Int) -> EliteRow {
            .action(title, detail, { [weak self] in self?.select(IndexPath(row: row, section: section)) })
        }
        return [
            [.preview(name, image)],
            [.header(self.l("Кому применять", "Apply to")),
             .toggle(self.l("Заменять аватарки", "Replace avatars"), style.enabled, { [weak self] enabled in self?.update { $0.enabled = enabled } }),
             action(self.l("Кому", "Who"), scope, 1, 1),
             action(self.l("Список чатов", "Chat selection"), "\(style.peerIds.count)", 1, 2),
             .toggle(self.l("Только без фотографии", "Only without a photo"), style.onlyMissingPhotos, { [weak self] value in self?.update { $0.onlyMissingPhotos = value } })],
            [.header(self.l("Надпись", "Text")),
             action(self.l("Вид надписи", "Text style"), self.textTitles[self.textModes.firstIndex(of: style.text) ?? 1], 2, 0),
             action(self.l("Свой текст", "Custom text"), style.customText, 2, 1),
             .toggle(self.l("Заглавные буквы", "Uppercase"), style.uppercase, { [weak self] value in self?.update { $0.uppercase = value } }),
             action(self.l("Размер текста", "Text size"), "\(Int(style.fontScale * 100))%", 2, 3)],
            [.header(self.l("Цвета", "Colors")),
             action(self.l("Цвет текста", "Text color"), "", 3, 0),
             action(self.l("Цвет фона", "Background color"), "", 3, 1),
             .toggle(self.l("Градиент", "Gradient"), style.gradient, { [weak self] value in self?.update { $0.gradient = value } }),
             action(self.l("Второй цвет", "Second color"), "", 3, 3),
             action(self.l("Готовые сочетания", "Color presets"), "", 3, 4),
             action(self.l("Сбросить оформление", "Reset appearance"), "", 3, 5)]
        ]
    }
    private func select(_ indexPath: IndexPath) {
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
    private var presentationDisposable: Disposable?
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
    deinit { self.presentationDisposable?.dispose() }
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode(); self.displayNode.backgroundColor = self.context.sharedContext.currentPresentationData.with { $0.theme.list.blocksBackgroundColor }
        self.displayNodeDidLoad(); self.displayNode.addSubnode(self.panel); self.view.addSubview(self.preview)
        self.preview.layer.cornerRadius = 50; self.preview.clipsToBounds = true; self.updatePreview()
        self.presentationDisposable = (self.context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.displayNode.backgroundColor = data.theme.list.blocksBackgroundColor
            self.panel.updateTheme(data.theme)
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
        })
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

private final class EliteAvatarPeerPicker: EliteListController {
    private let request = MetaDisposable()
    private var peers: [EnginePeer] = []
    private var query = ""
    init(context: AccountContext) {
        super.init(context: context, title: eliteText(context, "Выбор чатов", "Select chats"))
        self.search("")
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose() }
    private func search(_ text: String) {
        self.query = text
        let peers: Signal<[EnginePeer], NoError>
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            peers = combineLatest(self.context.engine.messages.chatListPeers(group: .root, filterPredicate: nil, count: 200), self.context.engine.messages.chatListPeers(group: .archive, filterPredicate: nil, count: 200))
            |> map { root, archive in
                var seen = Set<EnginePeer.Id>()
                return (root.0 + archive.0).filter { seen.insert($0.id).inserted }
            }
        } else {
            peers = self.context.engine.contacts.searchLocalPeers(query: text) |> map { $0.compactMap { $0.peer } }
        }
        self.request.set((peers |> deliverOnMainQueue).start(next: { [weak self] values in
            self?.peers = values; self?.reloadEntries()
        }))
    }
    override func sections() -> [[EliteRow]] {
        let selected = Set(self.context.account.network.eliteSettings.avatarStyle.peerIds)
        return [[.input(self.l("Поиск по всем вашим чатам", "Search your chats"), self.query, { [weak self] in self?.search($0) })],
            self.peers.map { peer in
                .check(peer.debugDisplayTitle, selected.contains(peer.id.toInt64()), { [weak self] in
                    guard let self else { return }
                    let id = peer.id.toInt64()
                    var style = self.context.account.network.eliteSettings.avatarStyle
                    if style.peerIds.contains(id) { style.peerIds.removeAll { $0 == id } } else { style.peerIds.append(id) }
                    self.context.account.network.eliteSettings.avatarStyle = style
                    self.reloadEntries()
                })
            }]
    }
}
