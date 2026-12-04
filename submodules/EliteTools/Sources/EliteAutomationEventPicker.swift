import Foundation
import UIKit
import AccountContext
import Display
import EliteAutomation
import ItemListUI
import TelegramCore

/// Choosing an event either creates a document or edits the current one.
/// Navigation and draft persistence belong to the caller in both cases.
final class EliteAutomationEventPicker: EliteListController {
    private let selected: (EliteAutomationEventPicker, EATriggerCatalogEntry, NavigationController) -> Void
    private var query = ""
    private var category: EATriggerCatalogCategory?

    init(context: AccountContext, selected: @escaping (EliteAutomationEventPicker, EATriggerCatalogEntry, NavigationController) -> Void) {
        self.selected = selected
        super.init(context: context, title: eliteText(context, "Когда запускать", "When to Run"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.category?.title ?? self.l("Категории", "Categories")), style: .regular, enabled: true, action: { [weak self] in
            guard let self else { return }
            let language = self.context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }
            let categories = EATriggerCatalog.categories(registry: self.context.engine.automations.registry, languageCode: language)
            self.choices("", labels: [self.l("Все события", "All Events")] + categories.map(\.title)) { [weak self] index in
                self?.category = index == 0 ? nil : categories[index - 1]
                self?.reloadEntries()
            }
        })
    }

    override func sections() -> [[EliteRow]] {
        let language = self.context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }
        let query = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = EATriggerCatalog.entries(registry: self.context.engine.automations.registry, languageCode: language, query: query, categoryId: self.category?.id)
        let mediaTypes = Set(eaIncomingTypes.dropFirst().map(\.id))
        let visible = query.isEmpty ? entries.filter { !mediaTypes.contains($0.id) } : entries
        var sections: [[EliteRow]] = [[.input(self.l("Найти событие", "Find an Event"), self.query, { [weak self] text in
            self?.query = text
            self?.reloadEntries()
        })]]
        if visible.isEmpty {
            sections.append([.info(self.l("События не найдены", "No Events Found"))])
            return sections
        }
        var groups = Dictionary(grouping: visible, by: \.categoryId)
        if query.isEmpty && self.category == nil {
            let first = ["message.received", "chat.opened", "message.sent", "app.launched"].compactMap { id in visible.first { $0.id == id } }
            if !first.isEmpty {
                let ids = Set(first.map(\.id))
                groups = groups.mapValues { $0.filter { !ids.contains($0.id) } }
                let section = ItemListSectionId(sections.count)
                sections.append(first.map { self.row($0, section: section) })
            }
        }
        for event in visible {
            guard let group = groups.removeValue(forKey: event.categoryId), !group.isEmpty else { continue }
            let section = ItemListSectionId(sections.count)
            sections.append([.header(event.category)] + group.map { self.row($0, section: section) })
        }
        return sections
    }

    private func row(_ event: EATriggerCatalogEntry, section: ItemListSectionId) -> EliteRow {
        let icon = eaAutomationIcon(name: event.icon, color: event.color)
        return .custom { [weak self] data in
            ItemListDisclosureItem(presentationData: data, icon: icon, title: event.title, label: "", sectionId: section, style: .blocks, action: { [weak self] in
                guard let self, let navigation = self.navigationController as? NavigationController,
                      navigation.viewControllers.last === self else { return }
                self.viewIfLoaded?.endEditing(true)
                self.selected(self, event, navigation)
            })
        }
    }
}
