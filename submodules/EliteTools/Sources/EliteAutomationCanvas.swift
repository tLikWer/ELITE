import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ItemListUI
import AccountContext
import TelegramPresentationData
import SwiftSignalKit

struct EliteAutomationCanvasRow {
    var id: String
    var title: String
    var detail: String
    var icon: String
    var color: UInt32
    var depth: Int
    var role: String? = nil
    var canReorder: Bool = true
}

/// Telegram's ListView owns scrolling, selection and drag reordering, including accessibility.
final class EliteAutomationCanvasController: EliteListController {
    private let rows: () -> [EliteAutomationCanvasRow]
    private let selected: (String, ViewController) -> Void
    private let moved: (String, String) -> Void
    private let add: (ViewController) -> Void
    private let undo: () -> Void
    private let redo: () -> Void
    private let run: (ViewController) -> Void
    private var entries: [EliteAutomationCanvasRow] = []

    init(context: AccountContext, title: String, rows: @escaping () -> [EliteAutomationCanvasRow], selected: @escaping (String, ViewController) -> Void, moved: @escaping (String, String) -> Void, add: @escaping (ViewController) -> Void, undo: @escaping () -> Void, redo: @escaping () -> Void, run: @escaping (ViewController) -> Void) {
        self.rows = rows; self.selected = selected; self.moved = moved
        self.add = add; self.undo = undo; self.redo = redo; self.run = run
        super.init(context: context, title: title)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Добавить", "Add")), style: .bold, enabled: true, action: { [weak self] in guard let self else { return }; self.add(self) })
    }
    override func sections() -> [[EliteRow]] {
        self.entries = self.rows()
        let blocks: [EliteRow] = self.entries.map { row in
            .custom { [weak self] data in
                EliteAutomationBlockItem(presentation: data, row: row, action: { [weak self] in guard let self else { return }; self.selected(row.id, self) })
            }
        }
        return [blocks.isEmpty ? [.info(self.l("Добавьте первое действие", "Add your first action"))] : blocks,
            [.action(self.l("Отменить изменение", "Undo"), "", { [weak self] in self?.undo(); self?.reloadEntries() }),
             .action(self.l("Повторить изменение", "Redo"), "", { [weak self] in self?.redo(); self?.reloadEntries() }),
             .action(self.l("Тест без отправки", "Test without sending"), "", { [weak self] in guard let self else { return }; self.run(self) })]]
    }
    override func reorderEntries(from: Int, to: Int) -> Bool {
        guard self.entries.indices.contains(from), self.entries.indices.contains(to), from != to else { return false }
        self.moved(self.entries[from].id, self.entries[to].id)
        return true
    }
}

final class EliteAutomationBlockItem: ListViewItem, ItemListItem {
    let sectionId: ItemListSectionId = 0
    let presentation: ItemListPresentationData
    let row: EliteAutomationCanvasRow
    let action: () -> Void
    var selectable: Bool { true }
    init(presentation: ItemListPresentationData, row: EliteAutomationCanvasRow, action: @escaping () -> Void) {
        self.presentation = presentation; self.row = row; self.action = action
    }
    func selected(listView: ListView) { listView.clearHighlightAnimated(true); self.action() }
    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        Queue.mainQueue().async {
            let node = EliteAutomationBlockNode()
            let layout = node.configure(self, params: params)
            node.contentSize = layout.contentSize; node.insets = layout.insets
            completion(node, { (nil, { _ in }) })
        }
    }
    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? EliteAutomationBlockNode else { return }
            let layout = node.measure(self, params: params)
            completion(layout, { _ in _ = node.configure(self, params: params) })
        }
    }
}

private final class EliteAutomationBlockNode: ListViewItemNode, ItemListItemNode {
    var tag: ItemListItemTag? { nil }
    private let card = ASDisplayNode()
    private let heading = UILabel()
    private let detail = UILabel()
    private let symbol = UIImageView()
    private let symbolBackground = UIView()
    private let role = UILabel()
    private let chevron = UIImageView()
    private var reorder: ItemListEditableReorderControlNode?
    init() {
        super.init(layerBacked: false)
        self.card.cornerRadius = 14
        self.addSubnode(self.card)
        self.card.view.addSubview(self.heading)
        self.card.view.addSubview(self.detail)
        self.card.view.addSubview(self.symbolBackground)
        self.card.view.addSubview(self.symbol)
        self.card.view.addSubview(self.role)
        self.card.view.addSubview(self.chevron)
        self.heading.numberOfLines = 0
        self.detail.numberOfLines = 3
        self.symbol.contentMode = .scaleAspectFit
        self.symbolBackground.layer.cornerRadius = 10
        self.symbolBackground.isUserInteractionEnabled = false
        self.chevron.contentMode = .scaleAspectFit
        self.chevron.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }
    func measure(_ item: EliteAutomationBlockItem, params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        let left = params.leftInset + 16 + CGFloat(min(item.row.depth, 6)) * 14
        let width = max(60, params.width - left - params.rightInset - 100)
        let title = (item.row.title as NSString).boundingRect(with: CGSize(width: width, height: 300), options: .usesLineFragmentOrigin, attributes: [.font: Font.semibold(item.presentation.fontSize.itemListBaseFontSize)], context: nil).height
        let detail = (item.row.detail as NSString).boundingRect(with: CGSize(width: width, height: 72), options: .usesLineFragmentOrigin, attributes: [.font: Font.regular(item.presentation.fontSize.itemListBaseFontSize - 2)], context: nil).height
        let roleHeight: CGFloat = item.row.role == nil ? 0 : 18
        return ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: max(78, ceil(title + detail) + 35 + roleHeight)), insets: .zero)
    }
    @discardableResult func configure(_ item: EliteAutomationBlockItem, params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        let layout = self.measure(item, params: params)
        let left = params.leftInset + 16 + CGFloat(min(item.row.depth, 6)) * 14
        self.card.frame = CGRect(x: left, y: 5, width: max(60, params.width - left - params.rightInset - 16), height: layout.contentSize.height - 10)
        self.card.backgroundColor = item.presentation.theme.list.itemBlocksBackgroundColor
        let accent = UIColor(rgb: item.row.color)
        self.card.borderWidth = 0.5
        self.card.borderColor = accent.withAlphaComponent(0.22).cgColor
        self.heading.text = item.row.title
        self.heading.font = Font.semibold(item.presentation.fontSize.itemListBaseFontSize)
        self.heading.textColor = item.presentation.theme.list.itemPrimaryTextColor
        self.detail.text = item.row.detail
        self.detail.font = Font.regular(item.presentation.fontSize.itemListBaseFontSize - 2)
        self.detail.textColor = item.presentation.theme.list.itemSecondaryTextColor
        self.symbol.image = UIImage(systemName: item.row.icon)
        self.symbol.tintColor = accent
        self.symbolBackground.backgroundColor = accent.withAlphaComponent(0.13)
        self.symbolBackground.frame = CGRect(x: 12, y: 15, width: 34, height: 34)
        self.symbol.frame = self.symbolBackground.frame.insetBy(dx: 7, dy: 7)
        self.role.text = item.row.role?.uppercased()
        self.role.font = Font.semibold(11)
        self.role.textColor = accent
        self.role.isHidden = item.row.role == nil
        self.role.frame = CGRect(x: 56, y: 12, width: max(20, self.card.bounds.width - 90), height: 14)
        let width = max(20, self.card.bounds.width - 84)
        let titleHeight = self.heading.sizeThatFits(CGSize(width: width, height: 300)).height
        let titleTop: CGFloat = item.row.role == nil ? 13 : 30
        self.heading.frame = CGRect(x: 56, y: titleTop, width: width, height: titleHeight)
        self.detail.frame = CGRect(x: 56, y: titleTop + 5 + titleHeight, width: width, height: max(0, self.card.bounds.height - titleTop - titleHeight - 14))
        self.chevron.tintColor = item.presentation.theme.list.itemSecondaryTextColor
        self.chevron.isHidden = item.row.canReorder
        self.chevron.frame = CGRect(x: self.card.bounds.width - 22, y: (self.card.bounds.height - 16) / 2, width: 10, height: 16)
        if item.row.canReorder {
            let (_, apply) = ItemListEditableReorderControlNode.asyncLayout(self.reorder)(item.presentation.theme)
            let reorder = apply(self.card.bounds.height, false, .immediate)
            if reorder !== self.reorder { self.reorder = reorder; self.card.addSubnode(reorder) }
            reorder.isHidden = false
            reorder.frame = CGRect(x: self.card.bounds.width - 26, y: 0, width: 26, height: self.card.bounds.height)
        } else {
            self.reorder?.isHidden = true
        }
        self.accessibilityLabel = [item.row.role, item.row.title, item.row.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        return layout
    }
    override func isReorderable(at point: CGPoint) -> Bool {
        guard let reorder = self.reorder, !reorder.isHidden else { return false }
        return reorder.frame.offsetBy(dx: self.card.frame.minX, dy: self.card.frame.minY).insetBy(dx: -8, dy: 0).contains(point)
    }
}
