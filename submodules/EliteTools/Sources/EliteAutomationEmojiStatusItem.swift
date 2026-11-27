import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramPresentationData
import SwiftSignalKit
import ItemListUI
import ComponentFlow
import EmojiStatusComponent

func eliteAutomationEmojiStatusRow(context: AccountContext, fileId: Int64, action: @escaping () -> Void) -> EliteRow {
    return .custom { data in EliteAutomationEmojiStatusItem(context: context, presentation: data, fileId: fileId, action: action) }
}

private final class EliteAutomationEmojiStatusItem: ListViewItem, ItemListItem {
    let context: AccountContext
    let presentation: ItemListPresentationData
    let fileId: Int64
    let action: () -> Void
    let sectionId: ItemListSectionId = 0
    var selectable: Bool { true }

    init(context: AccountContext, presentation: ItemListPresentationData, fileId: Int64, action: @escaping () -> Void) {
        self.context = context; self.presentation = presentation; self.fileId = fileId; self.action = action
    }
    func selected(listView: ListView) { listView.clearHighlightAnimated(true); self.action() }
    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        Queue.mainQueue().async {
            let node = EliteAutomationEmojiStatusNode()
            let layout = node.configure(self, params: params)
            node.contentSize = layout.contentSize; node.insets = layout.insets
            completion(node, { (nil, { _ in }) })
        }
    }
    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? EliteAutomationEmojiStatusNode else { return }
            completion(EliteAutomationEmojiStatusNode.layout(params), { _ in _ = node.configure(self, params: params) })
        }
    }
}

/// Uses the same file resolution, cache and renderer as Telegram's profile emoji status.
private final class EliteAutomationEmojiStatusNode: ListViewItemNode, ItemListItemNode {
    var tag: ItemListItemTag? { nil }
    private let emoji = ComponentView<Empty>()
    private let title = UILabel()
    private let chevron = UIImageView()
    private var item: EliteAutomationEmojiStatusItem?
    private var visible = false
    private var hierarchyVisible = false
    override var visibility: ListViewItemNodeVisibility {
        didSet {
            if case .none = self.visibility { self.visible = false } else { self.visible = true }
            self.updateEmoji()
        }
    }

    init() {
        super.init(layerBacked: false)
        self.view.addSubview(self.title); self.view.addSubview(self.chevron)
        self.title.font = Font.regular(17)
        self.chevron.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        self.chevron.contentMode = .scaleAspectFit
        self.isAccessibilityElement = true; self.accessibilityTraits = .button
    }
    static func layout(_ params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: 54), insets: .zero)
    }
    func configure(_ item: EliteAutomationEmojiStatusItem, params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        self.item = item
        self.backgroundColor = item.presentation.theme.list.itemBlocksBackgroundColor
        self.title.font = Font.regular(item.presentation.fontSize.itemListBaseFontSize)
        self.title.text = eliteText(item.context, "Эмодзи статуса", "Status Emoji")
        self.title.textColor = item.presentation.theme.list.itemPrimaryTextColor
        self.title.frame = CGRect(x: params.leftInset + 16, y: 0, width: max(1, params.width - params.leftInset - params.rightInset - 112), height: 54)
        self.chevron.tintColor = item.presentation.theme.list.itemSecondaryTextColor
        self.chevron.frame = CGRect(x: params.width - params.rightInset - 28, y: 20, width: 10, height: 14)
        self.updateEmoji()
        self.emoji.view?.frame = CGRect(x: params.width - params.rightInset - 76, y: 11, width: 32, height: 32)
        self.accessibilityLabel = self.title.text
        return Self.layout(params)
    }
    override func didEnterHierarchy() { super.didEnterHierarchy(); self.hierarchyVisible = true; self.updateEmoji() }
    override func didExitHierarchy() { super.didExitHierarchy(); self.hierarchyVisible = false; self.updateEmoji() }
    private func updateEmoji() {
        guard let item = self.item else { return }
        let _ = self.emoji.update(transition: .immediate, component: AnyComponent(EmojiStatusComponent(
            context: item.context, animationCache: item.context.animationCache, animationRenderer: item.context.animationRenderer,
            content: .animation(content: .customEmoji(fileId: item.fileId), size: CGSize(width: 32, height: 32), placeholderColor: item.presentation.theme.list.itemSecondaryTextColor.withAlphaComponent(0.15), themeColor: item.presentation.theme.list.itemAccentColor, loopMode: .count(1)),
            isVisibleForAnimations: self.visible && self.hierarchyVisible, action: nil
        )), environment: {}, containerSize: CGSize(width: 32, height: 32))
        if let view = self.emoji.view, view.superview == nil { view.isUserInteractionEnabled = false; self.view.addSubview(view) }
    }
}
