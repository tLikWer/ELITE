import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import ItemListUI
import SwiftSignalKit

public func eliteMessageHistoryController(context: AccountContext, peerId: EnginePeer.Id, messageId: EngineMessage.Id? = nil, threadId: Int64? = nil) -> ViewController {
    return EliteHistoryController(context: context, peerId: peerId, messageId: messageId, threadId: threadId)
}

private final class EliteHistoryController: EliteListController {
    private let request = MetaDisposable()
    private var items: [EliteMessageHistoryItem] = []
    private let revisions: Bool
    init(context: AccountContext, peerId: EnginePeer.Id, messageId: EngineMessage.Id?, threadId: Int64?) {
        self.revisions = messageId != nil
        super.init(context: context, title: messageId == nil ? eliteText(context, "Удалённые сообщения", "Deleted Messages") : eliteText(context, "История изменений", "Edit History"))
        self.request.set((context.engine.messages.eliteMessageHistory(peerId: peerId, messageId: messageId, threadId: threadId) |> deliverOnMainQueue).start(next: { [weak self] items in
            self?.items = items; self?.reloadEntries()
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose() }
    override func sections() -> [[EliteRow]] {
        guard !self.items.isEmpty else { return [[.info(self.l("Сохранённых сообщений пока нет", "No saved messages yet"))]] }
        let context = self.context
        let ordered = self.revisions ? self.items : Array(self.items.reversed())
        return ordered.map { item in
            let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(item.date)), dateStyle: .short, timeStyle: .short)
            let label = item.isCurrent ? self.l("Сейчас", "Current") : (self.revisions ? self.l("До изменения", "Before edit") : self.l("Удалено", "Deleted")) + " · " + date + (item.author.isEmpty ? "" : " · " + item.author)
            return [.header(label), .custom { [weak self] _ in
                let data = context.sharedContext.currentPresentationData.with { $0 }
                let native = context.sharedContext.makeChatMessagePreviewItem(context: context, messages: [item.message], theme: data.theme, strings: data.strings, wallpaper: data.chatWallpaper, fontSize: data.chatFontSize, chatBubbleCorners: data.chatBubbleCorners, dateTimeFormat: data.dateTimeFormat, nameOrder: data.nameDisplayOrder, forcedResourceStatus: nil, tapMessage: nil, clickThroughMessage: nil, backgroundNode: nil, availableReactions: nil, accountPeer: nil, isCentered: false, isPreview: true, isStandalone: true, rank: nil, rankRole: nil, isGiftMessageComposerPreview: false, activateGiftMessageInput: nil)
                return EliteHistoryBubbleItem(native: native, open: { [weak self] in self?.open(item.message) })
            }]
        }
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
    var messageNode: ListViewItemNode?
    override var visibility: ListViewItemNodeVisibility {
        didSet { self.messageNode?.visibility = self.visibility }
    }
    init() {
        super.init(layerBacked: false)
        self.container.subnodeTransform = CATransform3DMakeRotation(.pi, 0, 0, 1)
        self.addSubnode(self.container)
        self.isUserInteractionEnabled = false
    }
    func install(_ node: ListViewItemNode, size: CGSize) {
        self.messageNode?.removeFromSupernode()
        self.messageNode = node
        self.container.frame = CGRect(origin: .zero, size: size)
        self.container.addSubnode(node)
        node.frame = CGRect(origin: .zero, size: size)
        node.updateFrame(node.frame, within: size)
        node.visibility = self.visibility
    }
}

private final class EliteHistoryBubbleItem: ListViewItem {
    var neighborDescriptor: AnyEquatable { .noNeighborInfluence }
    var selectable: Bool { true }
    let native: ListViewItem
    let open: () -> Void
    init(native: ListViewItem, open: @escaping () -> Void) { self.native = native; self.open = open }
    func selected(listView: ListView) { self.open() }
    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        self.native.nodeConfiguredForParams(async: async, params: params, synchronousLoads: synchronousLoads, neighbors: ListViewItemNeighbors(previous: nil, next: nil), completion: { message, apply in
            let node = EliteHistoryBubbleNode()
            let size = CGSize(width: params.width, height: message.contentSize.height + message.insets.top + message.insets.bottom)
            node.contentSize = size; node.insets = .zero
            completion(node, {
                let (ready, applyMessage) = apply()
                return (ready, { value in applyMessage(value); node.install(message, size: size) })
            })
        })
    }
    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        self.native.nodeConfiguredForParams(async: async, params: params, synchronousLoads: false, neighbors: ListViewItemNeighbors(previous: nil, next: nil), completion: { message, apply in
            let size = CGSize(width: params.width, height: message.contentSize.height + message.insets.top + message.insets.bottom)
            completion(ListViewItemNodeLayout(contentSize: size, insets: .zero), { value in
                apply().1(value)
                (node() as? EliteHistoryBubbleNode)?.install(message, size: size)
            })
        })
    }
}
