import Foundation
import EliteAutomation

extension EliteAutomationService {
    public func buttons(peer: EnginePeer) -> [EAButton] {
        guard let snapshot = self.store?.snapshot() else { return [] }
        let event = self.event(kind: "button.pressed", values: self.peerValues(peer))
        var variables = snapshot.variables
        variables.merge(self.liveValues(), uniquingKeysWith: { _, live in live })
        for (name, value) in snapshot.chatVariables[String(peer.id.toInt64())] ?? [:] { variables["chat." + name] = value }
        let context = EAExecutionContext(accountId: event.accountId, event: event, variables: variables)
        let evaluator = EAEvaluator(registry: self.registry)
        return snapshot.buttons.map { $0.resolvingAppearance(variables: variables) }.filter { button in
            guard button.visible, button.position == "chatQuickActions" else { return false }
            if let condition = button.visibility { return (try? evaluator.evaluate(condition, context: context)) == true }
            return true
        }.sorted { $0.order == $1.order ? $0.id < $1.id : $0.order < $1.order }
    }

    @discardableResult public func pressButton(_ id: String, gesture: String, peer: EnginePeer, completion: @escaping (EARunRecord) -> Void) -> EACancellation? {
        guard let button = self.buttons(peer: peer).first(where: { $0.id == id }), button.enabled, button.state != .disabled, button.state != .loading else { return nil }
        let target: String?
        switch gesture { case "long": target = button.longPressAutomationId; case "double": target = button.doublePressAutomationId; default: target = button.automationId }
        guard let target = target, !target.isEmpty, self.store?.snapshot().automations.contains(where: { $0.id == target && $0.enabled }) == true else { return nil }
        var values = self.peerValues(peer)
        values["buttonId"] = .text(button.id)
        values["buttonState"] = .text(button.state.rawValue)
        values["gesture"] = .text(gesture)
        let event = self.event(kind: "button.pressed", values: values)
        return self.runtime?.run(automationId: target, event: event, dryRun: false, completion: completion)
    }
}
