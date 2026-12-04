import AccountContext
import Display
import EliteAutomation
import Foundation
import TelegramCore

private extension EAAudience {
    func title(context: AccountContext, forChats: Bool) -> String {
        switch self {
        case .everyone: return forChats ? eliteText(context, "Все чаты", "All Chats") : eliteText(context, "Все", "Everyone")
        case .contacts: return eliteText(context, "Контакты", "Contacts")
        case .nonContacts: return eliteText(context, "Люди вне контактов", "People Outside Contacts")
        case .bots: return eliteText(context, "Боты", "Bots")
        case .privateChats: return eliteText(context, "Личные чаты", "Private Chats")
        case .groups: return eliteText(context, "Группы", "Groups")
        case .channels: return eliteText(context, "Каналы", "Channels")
        case .communities: return eliteText(context, "Сообщества", "Communities")
        case .secretChats: return eliteText(context, "Секретные чаты", "Secret Chats")
        case .savedMessages: return eliteText(context, "Избранное", "Saved Messages")
        case let .selected(ids):
            let label = forChats ? eliteText(context, "Выбранные чаты", "Selected Chats") : eliteText(context, "Выбранные люди и чаты", "Selected People and Chats")
            return ids.isEmpty ? label : label + " (\(ids.count))"
        case let .except(ids):
            let label = eliteText(context, "Все кроме выбранных", "All Except Selected")
            return ids.isEmpty ? label : label + " (\(ids.count))"
        }
    }
}

func eaAudienceTitle(_ condition: EACondition?, context: AccountContext, forChats: Bool = false) -> String? {
    EAAudience.recognize(condition)?.title(context: context, forChats: forChats)
}

func eaChooseAudience(_ presenter: EliteListController, title: String, condition: EACondition?, forChats: Bool, custom: (() -> Void)? = nil, apply: @escaping (EACondition?) -> Void) {
    presenter.push(EliteAudienceController(context: presenter.context, title: title, condition: condition, forChats: forChats, custom: custom, apply: apply))
}

private final class EliteAudienceController: EliteListController {
    private let current: EAAudience?
    private let forChats: Bool
    private let custom: (() -> Void)?
    private let apply: (EACondition?) -> Void

    init(context: AccountContext, title: String, condition: EACondition?, forChats: Bool, custom: (() -> Void)?, apply: @escaping (EACondition?) -> Void) {
        self.current = EAAudience.recognize(condition)
        self.forChats = forChats
        self.custom = custom
        self.apply = apply
        super.init(context: context, title: title)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [[EliteRow]] {
        let included: [String]
        let excluded: [String]
        if case let .selected(ids)? = self.current { included = ids } else { included = [] }
        if case let .except(ids)? = self.current { excluded = ids } else { excluded = [] }
        var groups: [[EAAudience]] = [[.everyone, .contacts, .nonContacts, .bots]]
        if self.forChats { groups.append([.privateChats, .groups, .channels, .communities, .secretChats, .savedMessages]) }
        groups.append([.selected(included), .except(excluded)])
        var sections: [[EliteRow]] = groups.map { group in
            group.map { preset in
                let title = preset.title(context: self.context, forChats: self.forChats)
                return .check(title, self.current == preset, { [weak self] in self?.choose(preset) })
            }
        }
        if let custom {
            sections.append([.action(self.l("Настроить условие", "Custom Condition"), "", { [weak self] in
                guard let self else { return }
                (self.navigationController as? NavigationController)?.filterController(self, animated: false)
                custom()
            })])
        }
        return sections
    }

    private func choose(_ preset: EAAudience) {
        switch preset {
        case let .selected(ids), let .except(ids):
            eaSelectAudiencePeers(self, title: preset.title(context: self.context, forChats: self.forChats), selectedIds: ids) { [weak self] peers in
                guard let self, !peers.isEmpty else { return }
                let selected = peers.map { String($0.id.toInt64()) }
                if preset == self.current && Set(selected) == Set(ids) {
                    self.close()
                    return
                }
                let users = Set(peers.compactMap { peer -> String? in
                    if case .user = peer { return String(peer.id.toInt64()) }
                    return nil
                })
                let audience: EAAudience
                if case .except = preset { audience = .except(selected) } else { audience = .selected(selected) }
                self.finish(audience.condition(forChats: self.forChats, userIds: users))
            }
        default:
            if preset == self.current {
                // A legacy condition can have different matching rules. Reopening or reselecting
                // its checked row leaves the original expression exactly as it was stored.
                self.close()
            } else {
                self.finish(preset.condition(forChats: self.forChats))
            }
        }
    }

    private func finish(_ condition: EACondition?) {
        self.apply(condition)
        self.close()
    }

    private func close() {
        (self.navigationController as? NavigationController)?.filterController(self, animated: true)
    }
}
