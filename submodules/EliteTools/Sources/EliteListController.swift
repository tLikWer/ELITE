import Foundation
import UIKit
import Display
import AccountContext
import TelegramPresentationData
import ItemListUI
import SwiftSignalKit

enum EliteRow {
    case header(String)
    case toggle(String, Bool, (Bool) -> Void)
    case action(String, String, (() -> Void)?)
    case check(String, Bool, () -> Void)
    case input(String, String, (String) -> Void)
    case info(String)
    case preview(String, UIImage)
    case custom((ItemListPresentationData) -> ListViewItem)
}

private struct EliteListEntryId: Hashable {
    let position: Int
    let itemType: String
}

private struct EliteListEntry: ItemListNodeEntry {
    let section: ItemListSectionId
    let stableId: EliteListEntryId
    let revision: Int
    let row: EliteRow

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.stableId.position < rhs.stableId.position }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.stableId == rhs.stableId && lhs.revision == rhs.revision }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        switch self.row {
        case let .header(title):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: title, sectionId: self.section)
        case let .toggle(title, value, updated):
            return ItemListSwitchItem(presentationData: presentationData, title: title, value: value, maximumNumberOfLines: 3, sectionId: self.section, style: .blocks, updated: updated)
        case let .action(title, detail, action):
            return ItemListDisclosureItem(presentationData: presentationData, title: title, label: detail, labelStyle: .multilineDetailText, sectionId: self.section, style: .blocks, disclosureStyle: action == nil ? .none : .arrow, action: action)
        case let .check(title, value, action):
            return ItemListCheckboxItem(presentationData: presentationData, title: title, style: .right, checked: value, zeroSeparatorInsets: false, sectionId: self.section, action: action)
        case let .input(placeholder, value, updated):
            return ItemListSingleLineInputItem(presentationData: presentationData, title: NSAttributedString(string: ""), text: value, placeholder: placeholder, type: .regular(capitalization: false, autocorrection: false), clearType: .always, sectionId: self.section, textUpdated: updated, action: {})
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .preview(title, image):
            return ItemListDisclosureItem(presentationData: presentationData, icon: image, title: title, label: "", sectionId: self.section, style: .blocks, disclosureStyle: .none, action: nil)
        case let .custom(makeItem):
            return makeItem(presentationData)
        }
    }
}

private struct EliteListSnapshot {
    let entries: [EliteListEntry]
    let button: ItemListNavigationButton?
    let secondaryButton: ItemListNavigationButton?
    let title: String
}

/// The same list, switches, separators and navigation used by Telegram settings.
class EliteListController: ItemListController {
    let context: AccountContext
    private let snapshot: Promise<EliteListSnapshot>
    private var revision = 0
    private var themeDisposable: Disposable?
    private let initialTitle: String

    init(context: AccountContext, title: String) {
        self.context = context
        self.initialTitle = title
        let snapshot = Promise(EliteListSnapshot(entries: [], button: nil, secondaryButton: nil, title: title))
        self.snapshot = snapshot
        let initial = context.sharedContext.currentPresentationData.with { $0 }
        let presentation = context.sharedContext.presentationData
        let state = combineLatest(presentation, snapshot.get())
        |> map { data, snapshot -> (ItemListControllerState, (ItemListNodeState, Any)) in
            let data = ItemListPresentationData(data)
            return (ItemListControllerState(presentationData: data, title: .text(snapshot.title), leftNavigationButton: nil, rightNavigationButton: snapshot.button, secondaryRightNavigationButton: snapshot.secondaryButton, backNavigationButton: nil),
                (ItemListNodeState(presentationData: data, entries: snapshot.entries, style: .blocks, animateChanges: false), () as Any))
        }
        super.init(presentationData: ItemListPresentationData(initial), updatedPresentationData: presentation |> map { ItemListPresentationData($0) }, state: state, tabBarItem: nil)
        self.setReorderEntry { [weak self] (from: Int, to: Int, _: [EliteListEntry]) -> Signal<Bool, NoError> in
            guard let self else { return .single(false) }
            let moved = self.reorderEntries(from: from, to: to)
            if moved { Queue.mainQueue().async { [weak self] in self?.reloadEntries() } }
            return .single(moved)
        }
        self.themeDisposable = (presentation |> deliverOnMainQueue).start(next: { [weak self] _ in
            // Run after subclass initialization; also rebuild localized labels.
            Queue.mainQueue().async { [weak self] in self?.reloadEntries() }
        })
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.themeDisposable?.dispose() }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); self.reloadEntries() }
    func sections() -> [[EliteRow]] { [] }
    func navigationAction() -> ItemListNavigationButton? { nil }
    func secondaryNavigationAction() -> ItemListNavigationButton? { nil }
    func listTitle() -> String { self.initialTitle }
    func reorderEntries(from: Int, to: Int) -> Bool { false }
    func reloadEntries() {
        self.revision += 1
        var entries: [EliteListEntry] = []
        let presentation = ItemListPresentationData(self.context.sharedContext.currentPresentationData.with { $0 })
        for (section, rows) in self.sections().enumerated() {
            for row in rows {
                let resolved: EliteRow
                if case let .toggle(title, value, updated) = row {
                    // Native switches also allow tapping the whole row. Publish
                    // the new value for both paths instead of relying on UISwitch.
                    resolved = .toggle(title, value, { [weak self] value in
                        updated(value); self?.reloadEntries()
                    })
                } else {
                    resolved = row
                }
                // A catalog row can become a card or an input after a choice. ListView's
                // updateNode implementations require the original concrete node type.
                // Preserve position for ordering, but replace the item when its type changes.
                let provisional = EliteListEntry(section: Int32(section), stableId: EliteListEntryId(position: entries.count, itemType: ""), revision: self.revision, row: resolved)
                let itemType = String(reflecting: type(of: provisional.item(presentationData: presentation, arguments: ())))
                entries.append(EliteListEntry(section: Int32(section), stableId: EliteListEntryId(position: entries.count, itemType: itemType), revision: self.revision, row: resolved))
            }
        }
        self.snapshot.set(.single(EliteListSnapshot(entries: entries, button: self.navigationAction(), secondaryButton: self.secondaryNavigationAction(), title: self.listTitle())))
    }
    func l(_ ru: String, _ en: String) -> String { eliteText(self.context, ru, en) }
    func choices(_ title: String, labels: [String], selected: @escaping (Int) -> Void) {
        eliteActions(self, context: self.context, title: title, actions: labels.enumerated().map { index, label in
            (label, false, { selected(index) })
        })
    }
}

func eliteActions(_ presenter: ViewController, context: AccountContext, title: String, actions: [(String, Bool, () -> Void)]) {
    let data = context.sharedContext.currentPresentationData.with { $0 }
    let sheet = ActionSheetController(presentationData: data)
    var items: [ActionSheetItem] = []
    if !title.isEmpty { items.append(ActionSheetTextItem(title: title, parseMarkdown: false)) }
    for (title, destructive, action) in actions {
        items.append(ActionSheetButtonItem(title: title, color: destructive ? .destructive : .accent, action: { [weak sheet] in
            sheet?.dismissAnimated(); action()
        }))
    }
    sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
        ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in sheet?.dismissAnimated() })
    ])])
    presenter.present(sheet, in: .window(.root))
}
