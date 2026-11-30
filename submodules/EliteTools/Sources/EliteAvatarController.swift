import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import AvatarNode
import AvatarEditorScreen

final class EliteAvatarStyleController: EliteListController {
    private var style: EliteAvatarStyle { self.context.account.network.eliteSettings.avatarStyle }
    private let textModes = ["firstLetter", "initials", "full", "first", "last", "custom", "none"]
    private var textTitles: [String] { [self.l("Первая буква", "First letter"), self.l("Инициалы", "Initials"), self.l("Полное имя", "Full name"), self.l("Имя", "First name"), self.l("Фамилия", "Last name"), self.l("Свой текст или символ", "Custom text or symbol"), self.l("Без текста", "No text")] }
    init(context: AccountContext) { super.init(context: context, title: eliteText(context, "Общий стиль", "Default Style")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func update(_ change: (inout EliteAvatarStyle) -> Void) {
        var value = self.style; change(&value)
        self.context.account.network.eliteSettings.avatarStyle = value
        self.reloadEntries()
    }
    override func sections() -> [[EliteRow]] {
        let style = self.style
        let name = self.l("Анна Иванова", "Anna Ivanova")
        let image = eliteAvatarImage(style: style, first: self.l("Анна", "Anna"), last: self.l("Иванова", "Ivanova"), title: name, size: CGSize(width: 40, height: 40), round: true, colors: self.gradient.resolvedColors)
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
             action(self.l("Фон", "Background"), "", 3, 1),
             action(self.l("Движение", "Motion"), self.motionTitles[self.modes.firstIndex(of: self.gradient.mode) ?? 0], 3, 2),
             action(self.l("Сбросить оформление", "Reset appearance"), "", 3, 5)]
        ]
    }
    private let modes = EliteAvatarGradientAnimation.Mode.allCases
    private var motionTitles: [String] {
        [self.l("Без движения", "Still"), self.l("Смена цветов", "Color Flow"), self.l("Вращение", "Rotation"), "Aurora", self.l("Пульсация", "Pulse"), self.l("Радуга", "Rainbow")]
    }
    private var gradient: EliteAvatarGradientAnimation {
        self.context.account.network.eliteSettings.defaultPresentationMask.gradientAnimation ?? .init(colors: self.style.gradient ? [self.style.background, self.style.secondary] : [self.style.background])
    }
    private func setGradient(_ change: (inout EliteAvatarGradientAnimation) -> Void) {
        var gradient = self.gradient
        change(&gradient)
        self.context.account.network.eliteSettings.defaultPresentationMask.gradientAnimation = gradient
        self.update {
            $0.background = gradient.resolvedColors.first ?? $0.background
            $0.secondary = gradient.resolvedColors.last ?? $0.secondary
            $0.gradient = gradient.colors.count > 1
        }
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
        case (3, 0): self.push(EliteAutomationColorController(context: self.context, color: self.style.foreground) { [weak self] color in self?.update { $0.foreground = color } })
        case (3, 1):
            let picker = AvatarBackgroundPickerController(context: self.context, title: self.l("Фон", "Background"), colors: self.gradient.colors) { [weak self] colors in
                self?.setGradient { $0.colors = colors }
            }
            self.present(UINavigationController(rootViewController: picker), animated: true)
        case (3, 2): self.choices(self.l("Движение", "Motion"), labels: self.motionTitles) { [weak self] index in
            guard let self else { return }
            self.setGradient { $0.mode = self.modes[index] }
        }
        case (3, 5):
            self.context.account.network.eliteSettings.defaultPresentationMask.gradientAnimation = nil
            self.update { value in let old = value; value = EliteAvatarStyle(); value.enabled = old.enabled; value.scope = old.scope; value.peerIds = old.peerIds }
        default: break
        }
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
