import UIKit
import Display
import ItemListUI
import SwiftSignalKit
import EliteAutomation

public final class EliteAutomationQuickButton: UIButton {
    public static let preferredSize = CGSize(width: 54, height: 38)
    private let definition: EAButton
    private let pressed: (String, String) -> Void
    private let gradient = CAGradientLayer()
    private let badge = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var animatedAppearance = false
    private let shouldAnimate: Bool

    public init(definition: EAButton, animate: Bool, pressed: @escaping (String, String) -> Void) {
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
    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        return self.bounds.insetBy(dx: -3, dy: -3).contains(point)
    }
    public override func accessibilityActivate() -> Bool {
        guard self.isEnabled else { return false }
        self.fire("tap")
        return true
    }
    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true); self.gradient.frame = self.bounds; CATransaction.commit()
        let badgeWidth = min(self.bounds.width, max(13, self.badge.intrinsicContentSize.width + 5))
        self.badge.frame = CGRect(x: self.bounds.width - badgeWidth, y: 0, width: badgeWidth, height: 13)
        self.spinner.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
    }
    public override func didMoveToWindow() {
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

/// Display the same control as the chat toolbar, without connecting a chat action.
final class EliteButtonPreviewItem: ListViewItem, ItemListItem {
    let sectionId: ItemListSectionId = 0
    let button: EAButton
    let background: UIColor
    var selectable: Bool { false }

    init(button: EAButton, background: UIColor) {
        self.button = button
        self.background = background
    }

    private func layout(_ params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: EliteAutomationQuickButton.preferredSize.height + 24), insets: .zero)
    }
    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        Queue.mainQueue().async {
            let node = EliteButtonPreviewNode(layerBacked: false)
            let layout = self.layout(params)
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            completion(node, { (nil, { _ in node.update(self, params: params) }) })
        }
    }
    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? EliteButtonPreviewNode else { return }
            completion(self.layout(params), { _ in node.update(self, params: params) })
        }
    }
}

private final class EliteButtonPreviewNode: ListViewItemNode, ItemListItemNode {
    var tag: ItemListItemTag? { nil }
    private var definition: EAButton?
    private var control: EliteAutomationQuickButton?

    func update(_ item: EliteButtonPreviewItem, params: ListViewItemLayoutParams) {
        self.backgroundColor = item.background
        if self.definition != item.button {
            self.control?.removeFromSuperview()
            let changedMotion = self.definition?.appearance["animation"] != item.button.appearance["animation"]
            let control = EliteAutomationQuickButton(definition: item.button, animate: changedMotion, pressed: { _, _ in })
            control.isUserInteractionEnabled = false
            control.isAccessibilityElement = false
            self.view.addSubview(control)
            self.control = control
            self.definition = item.button
        }
        let size = EliteAutomationQuickButton.preferredSize
        self.control?.frame = CGRect(x: (params.width + params.leftInset - params.rightInset - size.width) / 2, y: 12, width: size.width, height: size.height)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .image
        self.accessibilityLabel = item.button.title
        self.accessibilityValue = item.button.badge
    }
}
