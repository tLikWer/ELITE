import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ItemListUI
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
        let motion = self.gradient
        let side = EliteAvatarPreviewItem.headerDiameter
        let image = eliteAvatarImage(style: style, first: self.l("Анна", "Anna"), last: self.l("Иванова", "Ivanova"), title: name, size: CGSize(width: side, height: side), drawBackground: false)
        let scope = style.scope == "selected" ? self.l("Из списка", "Selected") : (style.scope == "except" ? self.l("Все кроме списка", "Everyone except selected") : self.l("Все", "Everyone"))
        var audience: [EliteRow] = [
            .toggle(self.l("Применять общий стиль", "Use Default Style"), style.enabled, { [weak self] enabled in self?.update { $0.enabled = enabled } }),
            .action(self.l("Для каких чатов", "Apply to Chats"), scope, { [weak self] in self?.chooseScope() })
        ]
        if style.scope == "selected" || style.scope == "except" {
            audience.append(.action(style.scope == "except" ? self.l("Исключённые чаты", "Excluded Chats") : self.l("Выбранные чаты", "Selected Chats"), String(style.peerIds.count), { [weak self] in self?.chooseChats(scope: style.scope) }))
        }
        audience.append(.toggle(self.l("Только без фотографии", "Only without a photo"), style.onlyMissingPhotos, { [weak self] value in self?.update { $0.onlyMissingPhotos = value } }))

        var text: [EliteRow] = [.header(self.l("Надпись", "Text")),
            .action(self.l("Что показывать", "Show on Avatar"), self.textTitles[self.textModes.firstIndex(of: style.text) ?? 1], { [weak self] in self?.chooseText() })]
        if style.text == "custom" {
            text.append(.action(self.l("Свой текст", "Custom Text"), style.customText, { [weak self] in self?.editText() }))
        }
        if style.text != "none" {
            text.append(.action(self.l("Цвет текста", "Text Color"), "", { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationColorController(context: self.context, color: self.style.foreground) { [weak self] color in self?.update { $0.foreground = color } })
            }))
            text.append(.action(self.l("Размер текста", "Text Size"), "\(Int(style.fontScale * 100))%", { [weak self] in
                guard let self else { return }
                self.choices(self.l("Размер текста", "Text Size"), labels: ["75%", "100%", "125%", "150%"]) { [weak self] index in self?.update { $0.fontScale = [0.75, 1, 1.25, 1.5][index] } }
            }))
            text.append(.toggle(self.l("Заглавные буквы", "Uppercase"), style.uppercase, { [weak self] value in self?.update { $0.uppercase = value } }))
        }
        return [
            [.custom { [previewTitle = self.l("Пример аватара", "Avatar Preview")] data in EliteAvatarPreviewItem(data: data, title: previewTitle, image: image, gradient: motion) }],
            audience,
            [.header(self.l("Фон аватара", "Avatar Background")),
             self.avatarBackgroundRow(motion) { [weak self] in self?.chooseColors() },
             .action(self.l("Анимация", "Animation"), self.avatarMotionTitle(motion.mode), { [weak self] in
                 self?.chooseAvatarMotion(motion) { [weak self] mode in self?.setGradient { $0.mode = mode } }
             })],
            text,
            [.action(self.l("Сбросить оформление", "Reset Appearance"), "", { [weak self] in self?.confirmReset() })]
        ]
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
    private func chooseScope() {
        self.choices(self.l("Для каких чатов", "Apply to Chats"), labels: [self.l("Все чаты", "All Chats"), self.l("Выбранные чаты", "Selected Chats"), self.l("Все, кроме выбранных", "All Except Selected")]) { [weak self] index in
            guard let self else { return }
            if index == 0 {
                self.update { $0.scope = "all" }
            } else {
                self.chooseChats(scope: index == 1 ? "selected" : "except")
            }
        }
    }
    private func chooseChats(scope: String) {
        self.push(EliteAvatarPeerPicker(context: self.context, scope: scope, selected: Set(self.style.peerIds)) { [weak self] selected in
            self?.update { $0.scope = scope; $0.peerIds = selected.sorted() }
        })
    }
    private func chooseText() {
        self.choices(self.l("Что показывать", "Show on Avatar"), labels: self.textTitles) { [weak self] index in
            guard let self else { return }
            let mode = self.textModes[index]
            if mode == "custom" { self.editText() } else { self.update { $0.text = mode } }
        }
    }
    private func editText() {
        self.push(EliteTextEditor(context: self.context, title: self.l("Свой текст", "Custom Text"), text: self.style.customText, button: self.l("Готово", "Done"), submit: { [weak self] text, editor in
            guard let self else { return }
            guard text.count <= 80 else {
                eliteAlert(editor, context: self.context, title: self.l("До 80 символов", "Use up to 80 characters"), text: "")
                return
            }
            self.update { $0.customText = text; $0.text = "custom" }
            (editor.navigationController as? NavigationController)?.filterController(editor, animated: true)
        }))
    }
    private func chooseColors() {
        let picker = AvatarBackgroundPickerController(context: self.context, title: self.l("Цвета фона", "Background Colors"), colors: self.gradient.colors) { [weak self] colors in
            self?.setGradient { $0.colors = colors }
        }
        self.present(UINavigationController(rootViewController: picker), animated: true)
    }
    private func confirmReset() {
        eliteActions(self, context: self.context, title: self.l("Вернуть стандартные цвета, надпись и анимацию?", "Restore the default colors, text and animation?"), actions: [(self.l("Сбросить", "Reset"), true, { [weak self] in
            guard let self else { return }
            self.context.account.network.eliteSettings.defaultPresentationMask.gradientAnimation = nil
            self.update { value in
                let previous = value
                value = EliteAvatarStyle()
                value.enabled = previous.enabled
                value.scope = previous.scope
                value.peerIds = previous.peerIds
                value.onlyMissingPhotos = previous.onlyMissingPhotos
            }
        })])
    }
}

private final class EliteAvatarPeerPicker: EliteListController {
    private let request = MetaDisposable()
    private var peers: [EnginePeer] = []
    private var query = ""
    private var selection: Set<Int64>
    private let scope: String
    private let finished: (Set<Int64>) -> Void
    init(context: AccountContext, scope: String, selected: Set<Int64>, finished: @escaping (Set<Int64>) -> Void) {
        self.selection = selected
        self.scope = scope
        self.finished = finished
        super.init(context: context, title: scope == "except" ? eliteText(context, "Исключённые чаты", "Excluded Chats") : eliteText(context, "Выбранные чаты", "Selected Chats"))
        self.search("")
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose() }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Готово", "Done")), style: .bold, enabled: self.scope == "except" || !self.selection.isEmpty, action: { [weak self] in
            guard let self else { return }
            self.finished(self.selection)
            (self.navigationController as? NavigationController)?.filterController(self, animated: true)
        })
    }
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
        let selected = self.selection
        return [[.input(self.l("Поиск по всем вашим чатам", "Search your chats"), self.query, { [weak self] in self?.search($0) })],
            self.peers.map { peer in
                .check(peer.debugDisplayTitle, selected.contains(peer.id.toInt64()), { [weak self] in
                    guard let self else { return }
                    let id = peer.id.toInt64()
                    if self.selection.contains(id) { self.selection.remove(id) } else { self.selection.insert(id) }
                    self.reloadEntries()
                })
            }]
    }
}
