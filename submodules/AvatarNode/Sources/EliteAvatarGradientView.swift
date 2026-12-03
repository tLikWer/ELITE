import Foundation
import TelegramCore
import UIKit

/// Compositor-only animations: no bitmap regeneration, timers, per-frame Swift work or networking.
/// The avatar's hierarchy owner controls visibility; background and Reduce Motion suspend motion too.
public final class EliteAvatarGradientView: UIView {
    private static let animationEpoch = CACurrentMediaTime()
    private let gradient = CAGradientLayer()
    private let foreground = CALayer()
    private var descriptor: EliteAvatarGradientAnimation?
    private var observers: [NSObjectProtocol] = []
    public var hierarchyVisible = false {
        didSet { if self.hierarchyVisible != oldValue { self.updateAnimation() } }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.layer.addSublayer(self.gradient)
        self.layer.addSublayer(self.foreground)
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.willResignActiveNotification, UIAccessibility.reduceMotionStatusDidChangeNotification] {
            self.observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                if notification.name == UIApplication.willResignActiveNotification { self?.gradient.removeAllAnimations() } else { self?.updateAnimation() }
            })
        }
    }
    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.observers.forEach(NotificationCenter.default.removeObserver) }

    public func update(descriptor: EliteAvatarGradientAnimation, foreground: UIImage?) {
        let changed = self.descriptor != descriptor
        self.descriptor = descriptor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        self.foreground.contents = foreground?.cgImage
        self.foreground.contentsScale = foreground?.scale ?? 1
        guard changed else { return }
        let colors = descriptor.resolvedColors.map { value in
            UIColor(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        // Use the same opaque canvas in previews and live avatars. Intensity blends
        // against the selected base color, independent of the bitmap underneath.
        self.layer.backgroundColor = colors.first?.cgColor
        if descriptor.mode != .still, let first = colors.first, colors.dropFirst().allSatisfy({ $0.isEqual(first) }) {
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            _ = first.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            let second = UIColor(hue: (hue + 0.10).truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: brightness > 0.55 ? brightness * 0.62 : min(1, brightness + 0.35), alpha: alpha)
            self.gradient.colors = [first.cgColor, second.cgColor]
        } else {
            self.gradient.colors = colors.map(\.cgColor)
        }
        self.gradient.startPoint = (descriptor.mode == .rainbow || descriptor.mode == .aurora) ? CGPoint(x: 0.5, y: 0.5) : .zero
        self.gradient.endPoint = CGPoint(x: 1, y: 1)
        self.gradient.opacity = descriptor.mode == .still ? 1 : Float(descriptor.resolvedIntensity)
        if #available(iOS 12.0, *) {
            self.gradient.type = descriptor.mode == .rainbow ? .conic : (descriptor.mode == .aurora ? .radial : .axial)
        }
        self.gradient.removeAllAnimations()
        self.updateAnimation()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // A rotating square is overscanned so the clipped circle never reveals a corner.
        let side = max(self.bounds.width, self.bounds.height) * 1.5
        self.gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        self.gradient.position = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        self.foreground.frame = self.bounds
        CATransaction.commit()
    }
    public override func didMoveToWindow() { super.didMoveToWindow(); self.updateAnimation() }

    private func updateAnimation() {
        guard let descriptor, descriptor.mode != .still, self.hierarchyVisible, self.window != nil, !self.isHidden,
              UIApplication.shared.applicationState == .active, !UIAccessibility.isReduceMotionEnabled else {
            self.gradient.removeAllAnimations()
            return
        }
        guard self.gradient.animation(forKey: "elite.gradient") == nil else { return }
        let animation: CAAnimation
        switch descriptor.mode {
        case .still: return
        case .rotate, .rainbow:
            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            rotation.fromValue = 0
            rotation.toValue = (descriptor.clockwise ? 1 : -1) * Double.pi * 2
            animation = rotation
        case .pulse:
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = descriptor.resolvedIntensity
            pulse.toValue = descriptor.resolvedIntensity * (1 - descriptor.resolvedIntensity * 0.65)
            pulse.autoreverses = true
            animation = pulse
        case .shift, .aurora:
            let colors = CAKeyframeAnimation(keyPath: "colors")
            let values = self.gradient.colors ?? []
            var frames: [[Any]] = []
            for offset in 0...values.count {
                let index = descriptor.clockwise ? offset % values.count : (values.count - offset % values.count) % values.count
                frames.append(Array(values[index...] + values[..<index]))
            }
            colors.values = frames
            colors.calculationMode = .linear
            animation = colors
        }
        animation.duration = descriptor.resolvedDuration
        // A header and a chat row can show the same avatar during the push transition.
        // Give their layers the same phase even when one of them has just entered the window.
        animation.beginTime = self.gradient.convertTime(Self.animationEpoch, from: nil)
        animation.repeatCount = .infinity
        if descriptor.mode != .rotate && descriptor.mode != .rainbow { animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut) }
        self.gradient.add(animation, forKey: "elite.gradient")
    }
}
