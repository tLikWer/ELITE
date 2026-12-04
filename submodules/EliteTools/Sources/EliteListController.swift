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
    case colorSwatch(String, UInt32, () -> Void)
    case check(String, Bool, () -> Void)
    case input(String, String, (String) -> Void)
    case namedInput(String, String, String, (String) -> Void)
    case info(String)
    case preview(String, UIImage?)
    case custom((ItemListPresentationData) -> ListViewItem)

    func item(presentationData: ItemListPresentationData, section: ItemListSectionId) -> ListViewItem {
        switch self {
        case let .header(title):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: title, sectionId: section)
        case let .toggle(title, value, updated):
            return ItemListSwitchItem(presentationData: presentationData, title: title, value: value, maximumNumberOfLines: 3, sectionId: section, style: .blocks, updated: updated)
        case let .action(title, detail, action):
            return ItemListDisclosureItem(presentationData: presentationData, title: title, label: detail, labelStyle: .multilineDetailText, sectionId: section, style: .blocks, disclosureStyle: action == nil ? .none : .arrow, action: action)
        case let .colorSwatch(title, color, action):
            return ItemListDisclosureItem(presentationData: presentationData, title: title, label: "", labelStyle: .color(UIColor(rgb: color)), sectionId: section, style: .blocks, action: action)
        case let .check(title, value, action):
            return ItemListCheckboxItem(presentationData: presentationData, title: title, style: .right, checked: value, zeroSeparatorInsets: false, sectionId: section, action: action)
        case let .input(placeholder, value, updated):
            return inputItem(title: "", placeholder: placeholder, value: value, updated: updated, data: presentationData, section: section)
        case let .namedInput(title, placeholder, value, updated):
            return inputItem(title: title, placeholder: placeholder, value: value, updated: updated, data: presentationData, section: section)
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: section)
        case let .preview(title, image):
            return EliteAvatarPreviewItem(data: presentationData, title: title, image: image, sectionId: section)
        case let .custom(makeItem):
            return makeItem(presentationData)
        }
    }
    private func inputItem(title: String, placeholder: String, value: String, updated: @escaping (String) -> Void, data: ItemListPresentationData, section: ItemListSectionId) -> ListViewItem {
        return ItemListSingleLineInputItem(presentationData: data, title: NSAttributedString(string: title), text: value, placeholder: placeholder, type: .regular(capitalization: false, autocorrection: false), returnKeyType: .done, clearType: .always, sectionId: section, textUpdated: updated, action: {
            _ = UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        })
    }

}

private struct EliteListEntryId: Hashable {
    let position: Int
    let itemType: ObjectIdentifier
}

private struct EliteListEntry: ItemListNodeEntry {
    let section: ItemListSectionId
    let stableId: EliteListEntryId
    let revision: Int
    let row: EliteRow
    let presentation: ItemListPresentationData
    let preparedItem: ListViewItem

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.stableId.position < rhs.stableId.position }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.stableId == rhs.stableId && lhs.revision == rhs.revision }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        if self.presentation == presentationData { return self.preparedItem }
        return self.row.item(presentationData: presentationData, section: self.section)
    }
}

private struct EliteListSnapshot {
    var footer: ItemListControllerFooterItem? = nil
    var focusTag: ItemListItemTag? = nil
    let entries: [EliteListEntry]
    let button: ItemListNavigationButton?
    let secondaryButton: ItemListNavigationButton?
    let title: String
}

/// The same list, switches, separators and navigation used by Telegram settings.
class EliteSharedListController: ItemListController {
    let listContext: SharedAccountContext
    private let snapshot: Promise<EliteListSnapshot>
    private var revision = 0
    private var themeDisposable: Disposable?
    private let initialTitle: String

    init(listContext: SharedAccountContext, title: String) {
        self.listContext = listContext
        self.initialTitle = title
        let snapshot = Promise(EliteListSnapshot(entries: [], button: nil, secondaryButton: nil, title: title))
        self.snapshot = snapshot
        let initial = listContext.currentPresentationData.with { $0 }
        let presentation = listContext.presentationData
        let state = combineLatest(presentation, snapshot.get())
        |> map { data, snapshot -> (ItemListControllerState, (ItemListNodeState, Any)) in
            let data = ItemListPresentationData(data)
            return (ItemListControllerState(presentationData: data, title: .text(snapshot.title), leftNavigationButton: nil, rightNavigationButton: snapshot.button, secondaryRightNavigationButton: snapshot.secondaryButton, backNavigationButton: nil),
                (ItemListNodeState(presentationData: data, entries: snapshot.entries, style: .blocks, focusItemTag: snapshot.focusTag, ensureVisibleItemTag: snapshot.focusTag, footerItem: snapshot.footer, animateChanges: false), () as Any))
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
    var initialFocusTag: ItemListItemTag? { nil }
    func sections() -> [[EliteRow]] { [] }
    func editorFooter() -> ItemListControllerFooterItem? { nil }
    func navigationAction() -> ItemListNavigationButton? { nil }
    func secondaryNavigationAction() -> ItemListNavigationButton? { nil }
    func listTitle() -> String { self.initialTitle }
    func reorderEntries(from: Int, to: Int) -> Bool { false }
    func reloadEntries(focusing requestedFocus: ItemListItemTag? = nil) {
        self.revision += 1
        var entries: [EliteListEntry] = []
        let presentation = ItemListPresentationData(self.listContext.currentPresentationData.with { $0 })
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
                let sectionId = ItemListSectionId(section)
                let item = resolved.item(presentationData: presentation, section: sectionId)
                let stableId = EliteListEntryId(position: entries.count, itemType: ObjectIdentifier(type(of: item)))
                entries.append(EliteListEntry(section: sectionId, stableId: stableId, revision: self.revision, row: resolved, presentation: presentation, preparedItem: item))
            }
        }
        self.snapshot.set(.single(EliteListSnapshot(footer: self.editorFooter(), focusTag: requestedFocus ?? self.initialFocusTag, entries: entries, button: self.navigationAction(), secondaryButton: self.secondaryNavigationAction(), title: self.listTitle())))
    }
    func l(_ ru: String, _ en: String) -> String { eliteText(self.listContext, ru, en) }
}

class EliteListController: EliteSharedListController {
    let context: AccountContext
    private var onScreen = false
    private var insertionFocus: (tag: ItemListItemTag, selection: NSRange)?
    private var focusCancellation: NSObjectProtocol?

    init(context: AccountContext, title: String) {
        self.context = context
        super.init(listContext: context.sharedContext, title: title)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The picker reports a selection before it pops. Reopen only the field that requested it.
    func resumeInput(afterSelecting tag: ItemListItemTag, selection: NSRange) {
        guard UIApplication.shared.applicationState == .active else { return }
        self.clearInsertionFocus()
        self.insertionFocus = (tag, selection)
        self.focusCancellation = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.clearInsertionFocus()
        }
        if self.onScreen { self.reloadEntries(focusing: tag) }
    }

    func takeInsertionSelection(for tag: ItemListItemTag) -> NSRange? {
        guard let focus = self.insertionFocus, focus.tag.isEqual(to: tag) else { return nil }
        self.clearInsertionFocus()
        return focus.selection
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.onScreen = true
        if let focus = self.insertionFocus { self.reloadEntries(focusing: focus.tag) }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.onScreen = false
        self.clearInsertionFocus()
    }

    private func clearInsertionFocus() {
        self.insertionFocus = nil
        if let observer = self.focusCancellation { NotificationCenter.default.removeObserver(observer); self.focusCancellation = nil }
    }

    deinit {
        if let observer = self.focusCancellation { NotificationCenter.default.removeObserver(observer) }
    }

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
