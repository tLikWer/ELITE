import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import PresentationDataUtils
import ItemListUI
import SwiftSignalKit
import WallpaperBackgroundNode

public func eliteMessageHistoryController(context: AccountContext, peerId: EnginePeer.Id, messageId: EngineMessage.Id? = nil, threadId: Int64? = nil) -> ViewController {
    return EliteHistoryController(context: context, peerId: peerId, messageId: messageId, threadId: threadId)
}

private final class EliteHistoryController: ViewController {
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let request = MetaDisposable()
    private let applyRequest = MetaDisposable()
    private let presentationRequest = MetaDisposable()
    private let listNode = ListViewImpl()
    private let wallpaperNode: WallpaperBackgroundNode
    private let emptyNode = ImmediateTextNode()
    private var items: [EliteMessageHistoryItem] = []
    private let revisions: Bool
    private var presentationData: PresentationData
    private var displayedCount = 0
    private var validLayout: ContainerViewLayout?

    init(context: AccountContext, peerId: EnginePeer.Id, messageId: EngineMessage.Id?, threadId: Int64?) {
        self.context = context
        self.peerId = peerId
        self.revisions = messageId != nil
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.wallpaperNode = createWallpaperBackgroundNode(context: context, forChatDisplay: true)
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
        self.request.set((context.engine.messages.eliteMessageHistory(peerId: peerId, messageId: messageId, threadId: threadId) |> deliverOnMainQueue).start(next: { [weak self] items in
            self?.items = items; self?.reloadEntries()
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        self.request.dispose()
        self.applyRequest.dispose()
        self.presentationRequest.dispose()
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.addSubnode(self.wallpaperNode)
        self.displayNode.addSubnode(self.listNode)
        self.displayNode.addSubnode(self.emptyNode)
        self.wallpaperNode.isUserInteractionEnabled = false
        self.emptyNode.maximumNumberOfLines = 0
        self.emptyNode.textAlignment = .center
        self.displayNodeDidLoad()
        self.presentationRequest.set((chatPresentationForPeer(context: self.context, peerId: self.peerId) |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self else { return }
            let data = appearance.data
            self.presentationData = data
            self.title = self.revisions ? self.l("История изменений", "Edit History") : self.l("Удалённые сообщения", "Deleted Messages")
            self.setNavigationBarPresentationData(NavigationBarPresentationData(presentationData: data), animated: false)
            self.wallpaperNode.update(wallpaper: data.chatWallpaper, starGift: data.theme.starGift, animated: false)
            self.wallpaperNode.updateBubbleTheme(bubbleTheme: data.theme, bubbleCorners: data.chatBubbleCorners)
            self.emptyNode.attributedText = NSAttributedString(string: self.l("Сохранённых сообщений пока нет", "No saved messages yet"), font: Font.regular(16.0), textColor: serviceMessageColorComponents(theme: data.theme, wallpaper: data.chatWallpaper).primaryText)
            self.reloadEntries()
            if let layout = self.validLayout { self.containerLayoutUpdated(layout, transition: .immediate) }
        }))
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let firstLayout = self.validLayout == nil
        self.validLayout = layout
        let frame = CGRect(origin: .zero, size: layout.size)
        transition.updateFrame(node: self.wallpaperNode, frame: frame)
        self.wallpaperNode.updateLayout(size: layout.size, displayMode: .aspectFill, transition: transition)
        transition.updateFrame(node: self.listNode, frame: frame)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        let insets = UIEdgeInsets(top: top + 8.0, left: layout.safeInsets.left, bottom: layout.insets(options: []).bottom + 12.0, right: layout.safeInsets.right)
        self.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: layout.size, insets: insets, duration: 0.0, curve: .Default(duration: nil)), updateOpaqueState: nil, completion: { _ in })
        let size = self.emptyNode.updateLayout(CGSize(width: max(0, layout.size.width - 48.0), height: layout.size.height))
        transition.updateFrame(node: self.emptyNode, frame: CGRect(x: (layout.size.width - size.width) / 2.0, y: top + max(0, (layout.size.height - top - size.height) / 2.0), width: size.width, height: size.height))
        if firstLayout { self.reloadEntries() }
    }

    private func l(_ ru: String, _ en: String) -> String { eliteText(self.context, ru, en) }

    private func reloadEntries() {
        guard self.isNodeLoaded, self.validLayout != nil else { return }
        let context = self.context
        let data = self.presentationData
        let rows: [ListViewItem] = self.items.enumerated().map { index, item in
            let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(item.date)), dateStyle: .medium, timeStyle: .medium)
            let state = item.isDeleted ? self.l("Удалено", "Deleted") : (item.isCurrent ? self.l("Текущая версия", "Current version") : self.l("Версия", "Version") + " \(index + 1)")
            let label = state + " · " + date
            let native = context.sharedContext.makeChatMessagePreviewItem(context: context, messages: [item.message], theme: data.theme, strings: data.strings, wallpaper: data.chatWallpaper, fontSize: data.chatFontSize, chatBubbleCorners: data.chatBubbleCorners, dateTimeFormat: data.dateTimeFormat, nameOrder: data.nameDisplayOrder, forcedResourceStatus: nil, tapMessage: nil, clickThroughMessage: nil, backgroundNode: self.wallpaperNode, availableReactions: nil, accountPeer: nil, isCentered: false, isPreview: true, isStandalone: false, rank: nil, rankRole: nil, isGiftMessageComposerPreview: false, activateGiftMessageInput: nil)
            return EliteHistoryBubbleItem(native: native, label: label, presentationData: data, open: { [weak self] in self?.select(item) })
        }
        let commonCount = min(self.displayedCount, rows.count)
        let deletions = (rows.count ..< max(rows.count, self.displayedCount)).map { ListViewDeleteItem(index: $0, directionHint: nil) }
        let insertions = (commonCount ..< rows.count).map { ListViewInsertItem(index: $0, previousIndex: nil, item: rows[$0], directionHint: nil) }
        let updates = (0 ..< commonCount).map { ListViewUpdateItem(index: $0, previousIndex: $0, item: rows[$0], directionHint: nil) }
        let scroll = self.displayedCount == 0 && !rows.isEmpty ? ListViewScrollToItem(index: rows.count - 1, position: .bottom(0.0), animated: false, curve: .Default(duration: nil), directionHint: .Down) : nil
        self.displayedCount = rows.count
        self.emptyNode.isHidden = !rows.isEmpty
        self.listNode.transaction(deleteIndices: deletions, insertIndicesAndItems: insertions, updateIndicesAndItems: updates, options: [.Synchronous, .LowLatency], scrollToItem: scroll, updateSizeAndInsets: nil, updateOpaqueState: nil, completion: { _ in })
    }

    private func select(_ item: EliteMessageHistoryItem) {
        guard self.revisions, item.canApplyLocally else {
            self.open(item.message)
            return
        }
        var actions: [(String, Bool, () -> Void)] = [
            (self.l("Применить эту версию у меня", "Apply this version locally"), false, { [weak self] in
                guard let self else { return }
                self.applyRequest.set((self.context.engine.messages.eliteApplyLocalRevision(item) |> deliverOnMainQueue).start(next: { [weak self] applied in
                    guard let self else { return }
                    if applied {
                        HapticFeedback().success()
                    } else {
                        eliteAlert(self, context: self.context, title: self.l("Версия недоступна", "Version unavailable"), text: self.l("Сообщение или эта версия больше недоступны на устройстве.", "The message or this version is no longer available on this device."))
                    }
                }))
            })
        ]
        if !item.message.media.isEmpty {
            actions.append((self.l("Открыть вложение", "Open attachment"), false, { [weak self] in self?.open(item.message) }))
        }
        if !item.message.text.isEmpty {
            actions.append((self.presentationData.strings.Conversation_ContextMenuCopy, false, { UIPasteboard.general.string = item.message.text }))
        }
        eliteActions(self, context: self.context, title: "", actions: actions)
    }

    private func open(_ message: EngineMessage) {
        let raw = message._asMessage()
        let opened = self.context.sharedContext.openChatMessage(OpenChatMessageParams(
            context: self.context, chatLocation: nil, chatFilterTag: nil, chatLocationContextHolder: nil,
            message: raw, standalone: true, reverseMessageGalleryOrder: false,
            navigationController: self.navigationController as? NavigationController,
            dismissInput: {}, present: { [weak self] controller, arguments, _ in self?.present(controller, in: .window(.root), with: arguments) },
            transitionNode: { _, _, _ in nil }, addToTransitionSurface: { _ in },
            openUrl: { [weak self] url in
                guard let self else { return }
                self.context.sharedContext.openExternalUrl(context: self.context, urlContext: .generic, url: url, forceExternal: false, presentationData: self.context.sharedContext.currentPresentationData.with { $0 }, navigationController: self.navigationController as? NavigationController, dismissInput: {})
            }, openPeer: { _, _ in }, callPeer: { _, _ in }, openConferenceCall: { _ in }, enqueueMessage: { _ in },
            sendSticker: nil, sendEmoji: nil, setupTemporaryHiddenMedia: { _, _, _ in }, chatAvatarHiddenMedia: { _, _ in },
            gallerySource: .standaloneMessage(raw, nil)
        ))
        if !opened, !raw.text.isEmpty {
            eliteActions(self, context: self.context, title: "", actions: [(self.l("Копировать", "Copy"), false, { UIPasteboard.general.string = raw.text })])
        }
    }
}

/// Native chat items are rotated for the chat's bottom-up list. A container
/// cancels that transform in this ordinary top-down history list.
private final class EliteHistoryBubbleNode: ListViewItemNode {
    let container = ASDisplayNode()
    let labelNode = ImmediateTextNode()
    let labelBackground = ASDisplayNode()
    var messageNode: ListViewItemNode?
    private var viewport: (rect: CGRect, size: CGSize)?
    private var activate: (() -> Void)?
    override var visibility: ListViewItemNodeVisibility {
        didSet { self.messageNode?.visibility = self.visibility }
    }
    init() {
        super.init(layerBacked: false)
        self.container.subnodeTransform = CATransform3DMakeRotation(.pi, 0, 0, 1)
        self.addSubnode(self.container)
        self.labelNode.maximumNumberOfLines = 2
        self.labelNode.textAlignment = .center
        self.addSubnode(self.labelBackground)
        self.addSubnode(self.labelNode)
        self.container.isUserInteractionEnabled = false
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }
    override func accessibilityActivate() -> Bool {
        guard let activate else { return false }
        activate()
        return true
    }
    override func updateAbsoluteRect(_ rect: CGRect, within containerSize: CGSize) {
        self.viewport = (rect, containerSize)
        guard let messageNode else { return }
        // Native chat cells live in a bottom-up list and invert y when sampling the wallpaper.
        let childRect = self.container.frame.offsetBy(dx: rect.minX, dy: rect.minY)
        let nativeRect = CGRect(x: childRect.minX, y: containerSize.height - childRect.maxY, width: childRect.width, height: childRect.height)
        messageNode.updateAbsoluteRect(nativeRect, within: containerSize)
    }
    func install(_ node: ListViewItemNode, size: CGSize, label: String, presentationData: PresentationData, open: @escaping () -> Void) {
        self.messageNode?.extractedBackgroundNode?.removeFromSupernode()
        self.messageNode?.removeFromSupernode()
        self.messageNode = node
        self.activate = open
        self.accessibilityLabel = [label, node.accessibilityLabel].compactMap { $0 }.joined(separator: ". ")
        let colors = serviceMessageColorComponents(theme: presentationData.theme, wallpaper: presentationData.chatWallpaper)
        self.labelNode.attributedText = NSAttributedString(string: label, font: Font.regular(12.0), textColor: colors.primaryText)
        let labelSize = self.labelNode.updateLayout(CGSize(width: max(0, size.width - 56.0), height: 40.0))
        self.labelNode.frame = CGRect(x: floor((size.width - labelSize.width) / 2.0), y: 10.0, width: labelSize.width, height: labelSize.height)
        self.labelBackground.backgroundColor = colors.fill
        self.labelBackground.cornerRadius = 12.0
        self.labelBackground.frame = self.labelNode.frame.insetBy(dx: -10.0, dy: -4.0)
        let messageSize = CGSize(width: size.width, height: size.height - 60.0)
        self.container.frame = CGRect(origin: CGPoint(x: 0.0, y: 52.0), size: messageSize)
        if let shadow = node.extractedBackgroundNode {
            self.container.addSubnode(shadow)
        }
        self.container.addSubnode(node)
        node.updateFrame(CGRect(origin: .zero, size: messageSize), within: messageSize)
        if let viewport {
            self.updateAbsoluteRect(viewport.rect, within: viewport.size)
        }
        node.visibility = self.visibility
    }
}

private final class EliteHistoryBubbleItem: ListViewItem {
    var neighborDescriptor: AnyEquatable { .noNeighborInfluence }
    var selectable: Bool { true }
    let native: ListViewItem
    let label: String
    let presentationData: PresentationData
    let open: () -> Void
    init(native: ListViewItem, label: String, presentationData: PresentationData, open: @escaping () -> Void) {
        self.native = native; self.label = label; self.presentationData = presentationData; self.open = open
    }
    func selected(listView: ListView) { self.open() }
    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        self.native.nodeConfiguredForParams(async: async, params: params, synchronousLoads: synchronousLoads, neighbors: ListViewItemNeighbors(previous: nil, next: nil), completion: { message, apply in
            let node = EliteHistoryBubbleNode()
            let size = CGSize(width: params.width, height: message.contentSize.height + message.insets.top + message.insets.bottom + 60.0)
            node.contentSize = size; node.insets = .zero
            completion(node, {
                let (ready, applyMessage) = apply()
                return (ready, { value in applyMessage(value); node.install(message, size: size, label: self.label, presentationData: self.presentationData, open: self.open) })
            })
        })
    }
    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        self.native.nodeConfiguredForParams(async: async, params: params, synchronousLoads: false, neighbors: ListViewItemNeighbors(previous: nil, next: nil), completion: { message, apply in
            let size = CGSize(width: params.width, height: message.contentSize.height + message.insets.top + message.insets.bottom + 60.0)
            completion(ListViewItemNodeLayout(contentSize: size, insets: .zero), { value in
                apply().1(value)
                (node() as? EliteHistoryBubbleNode)?.install(message, size: size, label: self.label, presentationData: self.presentationData, open: self.open)
            })
        })
    }
}
