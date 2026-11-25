import Foundation
import TelegramCore
import UIKit

/// Compositor-only animations: no bitmap regeneration, timers, per-frame Swift work or networking.
/// The avatar's hierarchy owner controls visibility; background and Reduce Motion suspend motion too.
final class EliteAvatarGradientView: UIView {
    private let gradient = CAGradientLayer()
    private let foreground = CALayer()
    private var descriptor: EliteAvatarGradientAnimation?
    private var observers: [NSObjectProtocol] = []
    var hierarchyVisible = false { didSet { self.updateAnimation() } }

    override init(frame: CGRect) {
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
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.observers.forEach(NotificationCenter.default.removeObserver) }

    func update(descriptor: EliteAvatarGradientAnimation, foreground: UIImage) {
        let changed = self.descriptor != descriptor
        self.descriptor = descriptor
        self.foreground.contents = foreground.cgImage
        self.foreground.contentsScale = foreground.scale
        self.gradient.colors = descriptor.resolvedColors.map { value in
            UIColor(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1).cgColor
        }
        self.gradient.startPoint = .zero
        self.gradient.endPoint = CGPoint(x: 1, y: 1)
        self.gradient.opacity = descriptor.mode == .still ? 1 : Float(descriptor.resolvedIntensity)
        if #available(iOS 12.0, *) {
            self.gradient.type = descriptor.mode == .rainbow ? .conic : (descriptor.mode == .aurora ? .radial : .axial)
        }
        if changed { self.gradient.removeAllAnimations(); self.updateAnimation() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // A rotating square is overscanned so the clipped circle never reveals a corner.
        let side = max(self.bounds.width, self.bounds.height) * 1.5
        self.gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        self.gradient.position = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        self.foreground.frame = self.bounds
        CATransaction.commit()
    }
    override func didMoveToWindow() { super.didMoveToWindow(); self.updateAnimation() }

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
        animation.repeatCount = .infinity
        if descriptor.mode != .rotate && descriptor.mode != .rainbow { animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut) }
        self.gradient.add(animation, forKey: "elite.gradient")
    }
}
