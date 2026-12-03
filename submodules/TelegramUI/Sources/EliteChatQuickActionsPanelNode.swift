import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import ChatPresentationInterfaceState
import LegacyChatHeaderPanelComponent
import EliteAutomation
import EliteTools

/// A separate header panel, so pinned messages, calls and translation keep their own height.
final class EliteChatQuickActionsPanelNode: ChatTitleAccessoryPanelNode {
    let actions: [EliteChatQuickAction]
    private let buttons: [UIButton]
    private let perform: (EliteChatQuickAction, @escaping () -> Void) -> Void
    private(set) var customActions: [EAButton]
    private var customButtons: [EliteAutomationQuickButton] = []
    private let performCustom: (String, String) -> Void
    private let showOverflow: ([EAButton]) -> Void
    private let overflow = UIButton(type: .system)
    private var overflowActions: [EAButton] = []
    private var busy = false
    private var pendingAnimations = Set<String>()

    init(actions: [EliteChatQuickAction], customActions: [EAButton] = [], performCustom: @escaping (String, String) -> Void = { _, _ in }, showOverflow: @escaping ([EAButton]) -> Void = { _ in }, perform: @escaping (EliteChatQuickAction, @escaping () -> Void) -> Void) {
        self.actions = actions
        self.buttons = actions.map { _ in UIButton(type: .system) }
        self.customActions = customActions
        self.performCustom = performCustom
        self.showOverflow = showOverflow
        self.perform = perform
        super.init()
        for (index, button) in self.buttons.enumerated() {
            button.tag = index
            button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
            self.view.addSubview(button)
        }
        self.overflow.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
        self.overflow.addTarget(self, action: #selector(overflowPressed), for: .touchUpInside)
        self.view.addSubview(self.overflow)
    }

    @objc private func overflowPressed() { self.showOverflow(self.overflowActions) }

    /// Updating an automation must not reset an in-flight built-in quick action's busy state.
    func updateCustomActions(_ customActions: [EAButton]) {
        guard self.customActions != customActions else { return }
        let previous = Dictionary(uniqueKeysWithValues: self.customActions.map { ($0.id, $0.appearance["animationToken"] ?? .null) })
        for definition in customActions {
            if let token = definition.appearance["animationToken"], token != previous[definition.id] {
                self.pendingAnimations.insert(definition.id)
            }
        }
        self.pendingAnimations.formIntersection(Set(customActions.map(\.id)))
        self.customActions = customActions
        for button in self.customButtons { button.removeFromSuperview() }
        self.customButtons.removeAll()
    }

    @objc private func pressed(_ button: UIButton) {
        guard !self.busy, self.actions.indices.contains(button.tag) else { return }
        self.busy = true
        self.buttons.forEach { $0.isEnabled = false }
        self.perform(self.actions[button.tag], { [weak self] in
            self?.busy = false
            self?.buttons.forEach { $0.isEnabled = true }
        })
    }

    override func updateLayout(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition, interfaceState: ChatPresentationInterfaceState) -> LayoutResult {
        let ru = interfaceState.strings.baseLanguageCode.hasPrefix("ru")
        let capacity = max(self.buttons.count + 1, Int((width - leftInset - rightInset) / 44.0))
        let hasOverflow = self.buttons.count + self.customActions.count > capacity
        let visibleCustom = min(self.customActions.count, max(0, capacity - self.buttons.count - (hasOverflow ? 1 : 0)))
        while self.customButtons.count < visibleCustom {
            let definition = self.customActions[self.customButtons.count]
            let animated = definition.appearance["animationToken"] == nil || self.pendingAnimations.remove(definition.id) != nil
            let button = EliteAutomationQuickButton(definition: definition, animate: animated, pressed: self.performCustom)
            self.customButtons.append(button)
            self.view.addSubview(button)
        }
        let total = self.buttons.count + visibleCustom + (hasOverflow ? 1 : 0)
        let buttonWidth: CGFloat = min(EliteAutomationQuickButton.preferredSize.width + 6, max(44.0, (width - leftInset - rightInset) / CGFloat(max(1, total))))
        let startX = leftInset + max(0, (width - leftInset - rightInset - buttonWidth * CGFloat(total)) / 2.0)
        for (index, button) in self.buttons.enumerated() {
            let action = self.actions[index]
            let symbol: String
            let label: String
            switch action {
            case .deleteIncoming:
                symbol = "trash"
                label = ru ? "Удалить последнее сообщение собеседника" : "Delete contact's last message"
            case .deleteOutgoing:
                symbol = "trash"
                label = ru ? "Удалить своё последнее сообщение" : "Delete my last message"
            case .clearForEveryone:
                symbol = "trash.fill"
                label = ru ? "Очистить чат для всех" : "Clear chat for everyone"
            case .toggleBlock:
                symbol = interfaceState.peerIsBlocked ? "lock.open" : "hand.raised"
                label = interfaceState.peerIsBlocked ? (ru ? "Разблокировать" : "Unblock") : (ru ? "Заблокировать" : "Block")
            }
            let base = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 21.0, weight: .regular))
            var icon = base
            if action == .deleteIncoming || action == .deleteOutgoing {
                // Direction badges distinguish the two delete actions without visible text.
                let arrow = UIImage(systemName: action == .deleteIncoming ? "arrow.down" : "arrow.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.0, weight: .semibold))
                icon = UIGraphicsImageRenderer(size: CGSize(width: 34.0, height: 26.0)).image { _ in
                    base?.withTintColor(.black).draw(in: CGRect(x: 0, y: 2, width: 20, height: 23))
                    arrow?.withTintColor(.black).draw(in: CGRect(x: 23, y: 7, width: 9, height: 12))
                }.withRenderingMode(.alwaysTemplate)
            }
            button.setImage(icon, for: .normal)
            button.accessibilityLabel = label
            button.tintColor = action == .toggleBlock ? interfaceState.theme.rootController.navigationBar.accentTextColor : interfaceState.theme.list.itemDestructiveColor
            transition.updateFrame(view: button, frame: CGRect(x: startX + CGFloat(index) * buttonWidth, y: 0, width: buttonWidth, height: 44.0))
        }
        for (index, button) in self.customButtons.enumerated() {
            button.isHidden = index >= visibleCustom
            if !button.isHidden {
                transition.updateFrame(view: button, frame: CGRect(x: startX + CGFloat(self.buttons.count + index) * buttonWidth + 3, y: 3, width: buttonWidth - 6, height: EliteAutomationQuickButton.preferredSize.height))
            }
        }
        self.overflow.isHidden = !hasOverflow
        self.overflow.tintColor = interfaceState.theme.rootController.navigationBar.accentTextColor
        self.overflow.accessibilityLabel = ru ? "Другие кнопки" : "More buttons"
        self.overflowActions = Array(self.customActions.dropFirst(visibleCustom))
        transition.updateFrame(view: self.overflow, frame: CGRect(x: startX + CGFloat(total - 1) * buttonWidth, y: 0, width: buttonWidth, height: 44))
        return LayoutResult(backgroundHeight: 44.0, insetHeight: 44.0, hitTestSlop: 0.0)
    }
}
