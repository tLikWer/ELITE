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
        let buttonWidth: CGFloat = min(60.0, max(44.0, (width - leftInset - rightInset) / CGFloat(max(1, total))))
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
                transition.updateFrame(view: button, frame: CGRect(x: startX + CGFloat(self.buttons.count + index) * buttonWidth + 3, y: 3, width: buttonWidth - 6, height: 38))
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

private final class EliteAutomationQuickButton: UIButton {
    private let definition: EAButton
    private let pressed: (String, String) -> Void
    private let gradient = CAGradientLayer()
    private let badge = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var animatedAppearance = false
    private let shouldAnimate: Bool

    init(definition: EAButton, animate: Bool, pressed: @escaping (String, String) -> Void) {
        self.definition = definition
        self.shouldAnimate = animate
        self.pressed = pressed
        super.init(frame: .zero)
        self.layer.cornerRadius = 9
        self.layer.masksToBounds = true
        self.layer.insertSublayer(self.gradient, at: 0)
        self.tintColor = Self.color(definition.color)
        self.backgroundColor = Self.color(definition.background)
        self.gradient.colors = definition.gradient.map { Self.color($0).cgColor }
        self.gradient.startPoint = CGPoint(x: 0, y: 0)
        self.gradient.endPoint = CGPoint(x: 1, y: 1)
        self.alpha = CGFloat(definition.opacity.isFinite ? min(1, max(0, definition.opacity)) : 1)
        if !definition.enabled || definition.state == .disabled { self.alpha *= 0.45 }
        self.isEnabled = definition.enabled && definition.state != .disabled && definition.state != .loading
        self.isSelected = definition.state == .active
        if self.isSelected { self.layer.borderWidth = 1.5; self.layer.borderColor = self.tintColor.cgColor }
        self.accessibilityLabel = definition.title
        self.accessibilityValue = definition.badge + " " + definition.state.rawValue
        let icon = definition.state == .success ? "checkmark" : definition.state == .error ? "exclamationmark.triangle" : definition.icon
        self.setImage(eliteButtonIcon(icon, configuration: UIImage.SymbolConfiguration(pointSize: 21)), for: .normal)
        self.badge.text = definition.badge
        self.badge.textColor = .white
        self.badge.backgroundColor = .systemRed
        self.badge.font = .systemFont(ofSize: 10, weight: .semibold)
        self.badge.textAlignment = .center
        self.badge.layer.cornerRadius = 6
        self.badge.clipsToBounds = true
        self.badge.isHidden = definition.badge.isEmpty
        self.badge.isUserInteractionEnabled = false
        self.addSubview(self.badge)
        self.spinner.color = self.tintColor
        self.addSubview(self.spinner)
        if definition.state == .loading { self.setImage(nil, for: .normal); self.spinner.startAnimating() }
        let single = UITapGestureRecognizer(target: self, action: #selector(singleTap))
        self.addGestureRecognizer(single)
        if definition.doublePressAutomationId != nil {
            let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap))
            double.numberOfTapsRequired = 2
            self.addGestureRecognizer(double)
            single.require(toFail: double)
        }
        if definition.longPressAutomationId != nil {
            self.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:))))
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        return self.bounds.insetBy(dx: -3, dy: -3).contains(point)
    }
    override func accessibilityActivate() -> Bool {
        guard self.isEnabled else { return false }
        self.fire("tap")
        return true
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true); self.gradient.frame = self.bounds; CATransaction.commit()
        let badgeWidth = min(self.bounds.width, max(13, self.badge.intrinsicContentSize.width + 5))
        self.badge.frame = CGRect(x: self.bounds.width - badgeWidth, y: 0, width: badgeWidth, height: 13)
        self.spinner.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard self.window != nil, self.shouldAnimate, !self.animatedAppearance, !UIAccessibility.isReduceMotionEnabled,
              let style = self.definition.appearance["animation"]?.string else { return }
        self.animatedAppearance = true
        let animation: CAAnimation
        switch style {
        case "pulse":
            let value = CABasicAnimation(keyPath: "transform.scale")
            value.fromValue = 1; value.toValue = 1.12; value.autoreverses = true; value.duration = 0.18
            animation = value
        case "bounce":
            let value = CAKeyframeAnimation(keyPath: "transform.translation.y")
            value.values = [0, -4, 0, -2, 0]; value.duration = 0.45
            animation = value
        case "shake":
            let value = CAKeyframeAnimation(keyPath: "transform.translation.x")
            value.values = [0, -3, 3, -2, 2, 0]; value.duration = 0.35
            animation = value
        default: return
        }
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        self.layer.add(animation, forKey: "elite.button.feedback")
    }
    private func fire(_ gesture: String) {
        guard self.isEnabled else { return }
        if self.definition.appearance["haptic"]?.bool == true { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        self.pressed(self.definition.id, gesture)
    }
    @objc private func singleTap() { self.fire("tap") }
    @objc private func doubleTap() { self.fire("double") }
    @objc private func longPress(_ recognizer: UILongPressGestureRecognizer) { if recognizer.state == .began { self.fire("long") } }
    private static func color(_ text: String) -> UIColor {
        let hex = text.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard let number = UInt32(hex, radix: 16) else { return .systemBlue }
        if hex.count == 8 { return UIColor(red: CGFloat((number >> 24) & 255) / 255, green: CGFloat((number >> 16) & 255) / 255, blue: CGFloat((number >> 8) & 255) / 255, alpha: CGFloat(number & 255) / 255) }
        return UIColor(red: CGFloat((number >> 16) & 255) / 255, green: CGFloat((number >> 8) & 255) / 255, blue: CGFloat(number & 255) / 255, alpha: 1)
    }
}
