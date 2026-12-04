import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import EliteAutomation
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import ItemListUI
import WallpaperGalleryScreen

/// Peer identities never need to be typed. This is Telegram's own chat/contact selector.
func eliteAutomationSelectPeer(_ controller: ViewController, context: AccountContext, filter: ChatListNodePeersFilter = [], selected: @escaping (EnginePeer) -> Void) {
    let picker = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: filter.union([.excludeDisabled, .doNotSearchMessages]), hasFilters: true, hasGlobalSearch: false))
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

func eaSelectAudiencePeers(_ presenter: EliteListController, title: String, selectedIds: [String], animated: Bool = false, completion: @escaping ([EnginePeer]) -> Void) {
    let context = presenter.context
    let selected = Set(selectedIds.compactMap { Int64($0) }.map { EnginePeer.Id($0) })
    let picker = context.sharedContext.makeContactMultiselectionController(ContactMultiselectionControllerParams(
        context: context,
        mode: .chatSelection(.init(
            title: title,
            searchPlaceholder: context.sharedContext.currentPresentationData.with { $0.strings.Common_Search },
            selectedChats: selected,
            additionalCategories: nil,
            chatListFilters: nil,
            includeSecretChats: true
        )),
        filters: []
    ))
    let _ = (picker.result
    |> take(1)
    |> mapToSignal { result -> Signal<[EnginePeer?], NoError> in
        guard case let .result(peerIds, _) = result else { return .complete() }
        let ids = peerIds.compactMap { item -> EnginePeer.Id? in
            guard case let .peer(id) = item else { return nil }
            return id
        }.sorted()
        guard !ids.isEmpty else { return .complete() }
        return context.engine.data.get(EngineDataList(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
    }
    |> deliverOnMainQueue).startStandalone(next: { [weak presenter, weak picker] values in
        guard let presenter, let picker, let navigation = picker.navigationController as? NavigationController,
              navigation.topViewController === picker else { return }
        let peers = values.compactMap { $0 }
        guard peers.count == values.count else {
            navigation.filterController(picker, animated: false)
            eliteAlert(presenter, context: context, title: title, text: eliteText(context, "Один из чатов больше недоступен. Выберите чаты ещё раз.", "A chat is no longer available. Please choose your chats again."))
            return
        }
        navigation.filterController(picker, animated: animated)
        completion(peers)
    })
    presenter.push(picker)
}

func eliteAutomationEditText(_ controller: ViewController, context: AccountContext, title: String, value: String, updated: @escaping (String) -> Void) {
    controller.push(EliteTextEditor(context: context, title: title, text: value, button: eliteText(context, "Готово", "Done"), submit: { value, editor in
        updated(value)
        (editor.navigationController as? NavigationController)?.filterController(editor, animated: true)
    }))
}

func eaEditorColor(_ expression: EAExpression?) -> UInt32 {
    guard case let .literal(value)? = expression, let color = value.string else { return 0x2481cc }
    return eaColor(color)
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
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: data.strings.Common_Done, style: .plain, target: self, action: #selector(self.applyColor))
        self.panel.colorsChanged = { [weak self] colors, _, _ in
            guard let self, let value = colors.first else { return }
            self.color = value.rgb & 0xffffff
            self.preview.backgroundColor = UIColor(rgb: self.color)
        }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.presentationDisposable?.dispose() }

    @objc private func applyColor() {
        self.view.endEditing(true)
        self.updated(self.color)
        (self.navigationController as? NavigationController)?.filterController(self, animated: true)
    }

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
    private static let favorites: [(name: String, ru: String, en: String)] = [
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
    private static let library: [(name: String, ru: String, en: String)] = {
        let groups = [
            ("Общение", "Communication", "bubble.left bubble.right bubble.left.and.bubble.right envelope tray paperplane phone video microphone mic antenna.radiowaves.left.and.right at quote.bubble megaphone ellipsis.message teletype"),
            ("Люди", "People", "person person.2 person.3 person.crop.circle person.badge.plus person.badge.minus person.text.rectangle figure.walk hand.wave hand.point.up hand.thumbsup hand.thumbsdown face.smiling mustache eyes"),
            ("Медиа", "Media", "camera camera.aperture photo photo.on.rectangle film play.rectangle music.note music.note.list speaker speaker.wave.1 speaker.wave.2 speaker.wave.3 speaker.slash headphones radio tv playpause forward backward shuffle repeat record.circle"),
            ("Инструменты", "Tools", "pencil trash scissors paintbrush eyedropper wrench hammer screwdriver ruler level flashlight.on.fill lightbulb gear timer alarm calendar clock hourglass magnifyingglass slider.horizontal.3 dial.min speedometer wand.and.stars scope"),
            ("Файлы", "Files", "doc doc.text doc.on.doc doc.richtext folder folder.badge.plus tray tray.2 archivebox shippingbox externaldrive bookmark book books.vertical note.text list.bullet list.number link paperclip tag printer clipboard square.and.arrow.up square.and.arrow.down"),
            ("Природа", "Nature", "sun.max sun.min sunrise sunset moon moon.stars cloud cloud.sun cloud.rain cloud.bolt cloud.snow snowflake wind tornado drop flame leaf tree pawprint hare tortoise bird fish ant ladybug"),
            ("Места", "Places", "house building building.2 map mappin location globe airplane car bicycle bus tram train.side.front.car ferry sailboat suitcase bed.double fork.knife cart bag creditcard banknote"),
            ("Символы", "Symbols", "heart star diamond flag bell trophy crown gift balloon party.popper sparkles bolt shield lock key eye power infinity target puzzlepiece dice gamecontroller command option return checkmark xmark plus minus multiply divide exclamationmark questionmark info arrow.up arrow.down arrow.left arrow.right arrow.uturn.left arrow.uturn.right chevron.left chevron.right chevron.up chevron.down")
        ]
        var result = favorites
        var seen = Set(result.map(\.name))
        for (ru, en, names) in groups {
            for root in names.split(separator: " ") {
                for suffix in ["", ".fill", ".circle", ".circle.fill", ".square", ".square.fill"] {
                    let name = String(root) + suffix
                    guard seen.insert(name).inserted, UIImage(systemName: name) != nil else { continue }
                    let label = name.replacingOccurrences(of: ".", with: " ").capitalized
                    result.append((name, ru + " · " + label, en + " · " + label))
                }
            }
        }
        return result
    }()
    private var visibleCount = 48
    init(context: AccountContext, selected: @escaping (String) -> Void) {
        self.selected = selected
        super.init(context: context, title: eliteText(context, "Значок", "Icon"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        let symbols = Self.library.filter { self.query.isEmpty || ($0.ru + " " + $0.en).localizedCaseInsensitiveContains(self.query) }
        var rows: [EliteRow] = symbols.prefix(self.visibleCount).map { symbol in
            .custom { [weak self] data in
                ItemListDisclosureItem(presentationData: data, icon: eaAutomationIcon(name: symbol.name, color: 0x2481cc), title: self?.l(symbol.ru, symbol.en) ?? symbol.en, label: "", sectionId: 1, style: .blocks, disclosureStyle: .none, action: { [weak self] in
                    guard let self else { return }
                    self.selected(symbol.name)
                    (self.navigationController as? NavigationController)?.filterController(self, animated: true)
                })
            }
        }
        if rows.count < symbols.count { rows.append(.action(self.l("Показать ещё", "Show More"), "", { [weak self] in self?.visibleCount += 48; self?.reloadEntries() })) }
        return [[.input(self.l("Поиск значков", "Search icons"), self.query, { [weak self] in self?.visibleCount = 48; self?.query = $0; self?.reloadEntries() })], rows]
    }
}
