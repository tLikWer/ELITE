import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import ItemListUI
import WallpaperGalleryScreen

/// Peer identities never need to be typed. This is Telegram's own chat/contact selector.
func eliteAutomationSelectPeer(_ controller: ViewController, context: AccountContext, selected: @escaping (EnginePeer) -> Void) {
    let picker = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeDisabled, .doNotSearchMessages], hasFilters: true, hasGlobalSearch: false))
    picker.peerSelected = { [weak picker] peer, _ in
        picker?.dismiss()
        selected(peer)
    }
    // PeerSelectionController dismisses itself through Telegram's navigation stack.
    // A root-window presentation leaves it without a navigation controller, so the
    // selected peer is delivered but the picker keeps covering the destination.
    controller.push(picker)
}

func eliteAutomationSelectPeers(_ controller: ViewController, context: AccountContext, selected: @escaping ([EnginePeer]) -> Void) {
    let picker = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeDisabled, .doNotSearchMessages], hasFilters: true, hasGlobalSearch: false, multipleSelection: true, immediatelyActivateMultipleSelection: true))
    picker.multiplePeersSelected = { [weak picker] peers, _, _, _, _, _ in picker?.dismiss(); if !peers.isEmpty { selected(peers) } }
    picker.peerSelected = { [weak picker] peer, _ in picker?.dismiss(); selected([peer]) }
    controller.push(picker)
}

func eliteAutomationEditText(_ controller: ViewController, context: AccountContext, title: String, value: String, updated: @escaping (String) -> Void) {
    controller.push(EliteTextEditor(context: context, title: title, text: value, button: eliteText(context, "Готово", "Done"), submit: { value, editor in
        updated(value)
        (editor.navigationController as? NavigationController)?.filterController(editor, animated: true)
    }))
}

final class EliteAutomationColorController: ViewController {
    private let context: AccountContext
    private let panel: WallpaperColorPanelNode
    private let preview = UIView()
    private let updated: (UInt32) -> Void
    private var color: UInt32
    private var presentationDisposable: Disposable?

    init(context: AccountContext, color: UInt32, updated: @escaping (UInt32) -> Void) {
        self.context = context
        self.color = color
        self.updated = updated
        let data = context.sharedContext.currentPresentationData.with { $0 }
        self.panel = WallpaperColorPanelNode(theme: data.theme, strings: data.strings)
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: data))
        self.title = eliteText(context, "Цвет", "Color")
        self.panel.updateState { state in
            var state = state
            state.selection = 0
            state.maximumNumberOfColors = 1
            state.colors = [HSBColor(rgb: color)]
            return state
        }
        self.panel.colorsChanged = { [weak self] colors, _, ended in
            guard let self, let value = colors.first else { return }
            self.color = value.rgb & 0xffffff
            self.preview.backgroundColor = UIColor(rgb: self.color)
            if ended { self.updated(self.color) }
        }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.presentationDisposable?.dispose() }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNodeDidLoad()
        self.displayNode.addSubnode(self.panel)
        self.view.addSubview(self.preview)
        self.preview.layer.cornerRadius = 30
        self.preview.backgroundColor = UIColor(rgb: self.color)
        self.presentationDisposable = (self.context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.displayNode.backgroundColor = data.theme.list.blocksBackgroundColor
            self.panel.updateTheme(data.theme)
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
        })
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.preview.frame = CGRect(x: (layout.size.width - 60) / 2, y: top + 16, width: 60, height: 60)
        let height = max(120, min(360, layout.size.height - top - 100 - layout.insets(options: [.input]).bottom))
        self.panel.frame = CGRect(x: 0, y: top + 96, width: layout.size.width, height: height)
        self.panel.updateLayout(size: self.panel.frame.size, bottomInset: 0, transition: transition)
    }
}

final class EliteAutomationIconController: EliteListController {
    private let selected: (String) -> Void
    private var query = ""
    private let symbols: [(name: String, ru: String, en: String)] = [
        ("bolt.fill", "Молния", "Lightning"), ("eye", "Глаз", "Eye"), ("eye.slash", "Скрытый глаз", "Hidden Eye"),
        ("message.fill", "Сообщение", "Message"), ("paperplane.fill", "Отправка", "Send"), ("person.fill", "Человек", "Person"),
        ("person.2.fill", "Группа", "Group"), ("bell.fill", "Колокольчик", "Bell"), ("bell.slash.fill", "Без звука", "Muted"),
        ("moon.fill", "Луна", "Moon"), ("sun.max.fill", "Солнце", "Sun"), ("clock.fill", "Часы", "Clock"),
        ("calendar", "Календарь", "Calendar"), ("checkmark.circle.fill", "Галочка", "Checkmark"), ("xmark.circle.fill", "Крестик", "Cross"),
        ("heart.fill", "Сердце", "Heart"), ("star.fill", "Звезда", "Star"), ("flame.fill", "Огонь", "Flame"),
        ("sparkles", "Искры", "Sparkles"), ("paintpalette.fill", "Палитра", "Palette"), ("photo.fill", "Фотография", "Photo"),
        ("folder.fill", "Папка", "Folder"), ("archivebox.fill", "Архив", "Archive"), ("lock.fill", "Замок", "Lock"),
        ("lock.open.fill", "Открытый замок", "Unlocked"), ("hand.raised.fill", "Ладонь", "Hand"),
        ("arrow.triangle.2.circlepath", "Обновление", "Refresh"), ("play.fill", "Воспроизведение", "Play"),
        ("pause.fill", "Пауза", "Pause"), ("stop.fill", "Стоп", "Stop"), ("number", "Счётчик", "Counter"),
        ("list.bullet", "Список", "List"), ("text.bubble.fill", "Текст", "Text"), ("doc.fill", "Документ", "Document"),
        ("gearshape.fill", "Настройки", "Settings"), ("waveform", "Звук", "Sound"), ("gift.fill", "Подарок", "Gift")
    ]
    init(context: AccountContext, selected: @escaping (String) -> Void) {
        self.selected = selected
        super.init(context: context, title: eliteText(context, "Значок", "Icon"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        let symbols = self.symbols.filter { self.query.isEmpty || ($0.ru + " " + $0.en).localizedCaseInsensitiveContains(self.query) }
        return [[.input(self.l("Поиск значков", "Search icons"), self.query, { [weak self] in self?.query = $0; self?.reloadEntries() })], symbols.map { symbol in
            .custom { [weak self] data in
                ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: symbol.name, color: 0x2481cc), title: self?.l(symbol.ru, symbol.en) ?? symbol.en, label: "", sectionId: 1, style: .blocks, disclosureStyle: .none, action: { [weak self] in
                    guard let self else { return }
                    self.selected(symbol.name)
                    (self.navigationController as? NavigationController)?.filterController(self, animated: true)
                })
            }
        }]
    }
}
