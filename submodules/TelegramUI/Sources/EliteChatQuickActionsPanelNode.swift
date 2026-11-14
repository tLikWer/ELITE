import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import ChatPresentationInterfaceState
import LegacyChatHeaderPanelComponent

/// A separate header panel, so pinned messages, calls and translation keep their own height.
final class EliteChatQuickActionsPanelNode: ChatTitleAccessoryPanelNode {
    let actions: [EliteChatQuickAction]
    private let buttons: [UIButton]
    private let perform: (EliteChatQuickAction, @escaping () -> Void) -> Void
    private var busy = false

    init(actions: [EliteChatQuickAction], perform: @escaping (EliteChatQuickAction, @escaping () -> Void) -> Void) {
        self.actions = actions
        self.buttons = actions.map { _ in UIButton(type: .system) }
        self.perform = perform
        super.init()
        for (index, button) in self.buttons.enumerated() {
            button.tag = index
            button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
            self.view.addSubview(button)
        }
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
        let buttonWidth: CGFloat = min(60.0, max(44.0, (width - leftInset - rightInset) / CGFloat(max(1, self.buttons.count))))
        let startX = leftInset + max(0, (width - leftInset - rightInset - buttonWidth * CGFloat(self.buttons.count)) / 2.0)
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
        return LayoutResult(backgroundHeight: 44.0, insetHeight: 44.0, hitTestSlop: 0.0)
    }
}
