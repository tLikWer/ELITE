import Foundation
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import EliteAutomation

/// Consent is edited only by the user; the runtime rejects writes to the system variable namespace.
final class EliteAutomationTestChatsController: EliteListController {
    private let store: EAStore
    private let request = MetaDisposable()
    private var peers: [EnginePeer] = []
    private let key = "system.consentedTestChats"
    init(context: AccountContext, store: EAStore) { self.store = store; super.init(context: context, title: eliteText(context, "Тестовые чаты", "Test Chats")); self.loadPeers() }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose() }
    private var ids: [Int64] {
        if case let .list(values) = self.store.snapshot().variables[self.key] { return values.compactMap { $0.string.flatMap(Int64.init) } }
        return []
    }
    private func loadPeers() {
        let ids = self.ids
        if ids.isEmpty { self.peers = []; self.reloadEntries(); return }
        self.request.set((combineLatest(ids.map { self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id($0))) }) |> deliverOnMainQueue).start(next: { [weak self] peers in self?.peers = peers.compactMap { $0 }; self?.reloadEntries() }))
    }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Добавить", "Add")), style: .bold, enabled: true, action: { [weak self] in
            guard let self else { return }
            eliteAutomationSelectPeer(self, context: self.context) { [weak self] peer in
                guard let self else { return }
                eliteActions(self, context: self.context, title: self.l("Это ваш тестовый чат, или участники согласились на тестовые серии сообщений?\n", "Is this your test chat, or have its participants agreed to test message sequences?\n") + peer.debugDisplayTitle, actions: [(self.l("Да, разрешить тесты", "Yes, Allow Tests"), false, { [weak self] in self?.set(peer.id.toInt64(), enabled: true) })])
            }
        })
    }
    override func sections() -> [[EliteRow]] {
        [[.info(self.l("Spam доступен в Saved Messages и в явно разрешённых здесь тестовых чатах. Ограничения количества и скорости сохраняются.", "Spam is available in Saved Messages and in the test chats you explicitly allow here. Count and rate limits still apply."))], self.peers.map { peer in .action(peer.debugDisplayTitle, self.l("Убрать разрешение", "Revoke Permission"), { [weak self] in self?.set(peer.id.toInt64(), enabled: false) }) }]
    }
    private func set(_ id: Int64, enabled: Bool) {
        var ids = self.ids.filter { $0 != id }
        if enabled { ids.append(id) }
        do { try self.store.update { $0.variables[self.key] = .list(ids.map { .reference(type: .chat, id: String($0)) }) }; self.loadPeers() }
        catch { eliteAlert(self, context: self.context, title: self.l("Ошибка сохранения", "Save Failed"), text: error.localizedDescription) }
    }
}
