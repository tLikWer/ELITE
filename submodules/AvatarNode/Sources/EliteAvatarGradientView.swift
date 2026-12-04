import Foundation
import TelegramCore
import UIKit

/// Compositor-only animations: no bitmap regeneration, timers, per-frame Swift work or networking.
/// The avatar's hierarchy owner controls visibility; background and Reduce Motion suspend motion too.
public final class EliteAvatarGradientView: UIView {
    private static let animationEpoch = CACurrentMediaTime()
    private let gradient = CAGradientLayer()
    private let light = CAGradientLayer()
    private let foreground = CALayer()
    private var descriptor: EliteAvatarGradientAnimation?
    private var peerId: Int64?
    private var motion: CAAnimation?
    private var observers: [NSObjectProtocol] = []
    public var hierarchyVisible = false {
        didSet { if self.hierarchyVisible != oldValue { self.updateAnimation() } }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.layer.addSublayer(self.gradient)
        self.layer.addSublayer(self.light)
        self.layer.addSublayer(self.foreground)
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.willResignActiveNotification, UIAccessibility.reduceMotionStatusDidChangeNotification] {
            self.observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                if notification.name == UIApplication.willResignActiveNotification {
                    self?.stopAnimation()
                } else {
                    self?.updateAnimation()
                }
            })
        }
    }
    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.observers.forEach(NotificationCenter.default.removeObserver) }

    public func update(descriptor: EliteAvatarGradientAnimation, foreground: UIImage?, peerId: Int64? = nil) {
        let changed = self.descriptor != descriptor || self.peerId != peerId
        self.descriptor = descriptor
        self.peerId = peerId
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        self.foreground.contents = foreground?.cgImage
        self.foreground.contentsScale = foreground?.scale ?? 1
        guard changed else { return }
        var colors = descriptor.resolvedColors.map { value in
            UIColor(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        // Use the same opaque canvas in previews and live avatars. Intensity blends
        // against the selected base color, independent of the bitmap underneath.
        self.layer.backgroundColor = colors.first?.cgColor
        if descriptor.mode != .still, let first = colors.first, colors.dropFirst().allSatisfy({ $0.isEqual(first) }) {
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            _ = first.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            let second = UIColor(hue: (hue + 0.10).truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: brightness > 0.55 ? brightness * 0.62 : min(1, brightness + 0.35), alpha: alpha)
            colors = [first, second]
        }
        let glow = descriptor.mode == .aurora || descriptor.mode == .pulse
        self.light.isHidden = !glow
        self.light.opacity = Float(descriptor.resolvedIntensity * 0.72)
        let tint = colors[colors.count / 2]
        self.light.colors = [tint.cgColor, tint.withAlphaComponent(0).cgColor]
        if descriptor.mode == .aurora && colors.count > 2 {
            // Carry this stop with the moving light instead of painting the same
            // bright stripe into the stationary backdrop as well.
            colors.remove(at: colors.count / 2)
        }
        self.light.startPoint = CGPoint(x: 0.32, y: 0.36)
        self.light.endPoint = CGPoint(x: 1, y: 1)
        // The conic gradient wraps in angle. Close its palette too, otherwise the
        // jump from the final stop to the first draws a hard spinning seam.
        if descriptor.mode == .rainbow, let first = colors.first { colors.append(first) }
        self.gradient.colors = colors.map(\.cgColor)
        self.gradient.startPoint = .zero
        self.gradient.endPoint = CGPoint(x: 1, y: 1)
        self.gradient.opacity = (descriptor.mode == .rainbow || descriptor.mode == .rotate) ? Float(descriptor.resolvedIntensity) : 1
        if #available(iOS 12.0, *) {
            self.gradient.type = descriptor.mode == .rainbow ? .conic : .axial
            self.light.type = .radial
        }
        self.stopAnimation()
        self.motion = self.makeMotion(descriptor)
        self.updateAnimation()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        self.gradient.frame = self.bounds
        self.light.frame = self.bounds
        self.foreground.frame = self.bounds
        CATransaction.commit()
    }
    public override func didMoveToWindow() { super.didMoveToWindow(); self.updateAnimation() }

    private var movingLayer: CAGradientLayer {
        self.light.isHidden ? self.gradient : self.light
    }

    private func makeMotion(_ descriptor: EliteAvatarGradientAnimation) -> CAAnimation? {
        let axis = descriptor.axis(at: 0)
        func point(_ value: SIMD2<Double>) -> CGPoint { CGPoint(x: CGFloat(value.x), y: CGFloat(value.y)) }
        if descriptor.mode != .pulse {
            self.movingLayer.startPoint = point(axis.start)
            self.movingLayer.endPoint = point(axis.end)
        }
        guard descriptor.resolvedIntensity > 0 else { return nil }
        let animation: CAAnimation
        switch descriptor.mode {
        case .still: return nil
        case .pulse:
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [self.light.opacity, self.light.opacity * 0.12, self.light.opacity]
            pulse.keyTimes = [0, 0.5, 1]
            pulse.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 2)
            animation = pulse
        case .shift, .rotate, .aurora, .rainbow:
            let samples = (0...32).map { descriptor.axis(at: Double($0) / 32.0) }
            let start = CAKeyframeAnimation(keyPath: "startPoint")
            let end = CAKeyframeAnimation(keyPath: "endPoint")
            start.values = samples.map { NSValue(cgPoint: point($0.start)) }
            end.values = samples.map { NSValue(cgPoint: point($0.end)) }
            start.duration = descriptor.resolvedDuration
            end.duration = descriptor.resolvedDuration
            let group = CAAnimationGroup()
            group.animations = descriptor.mode == .rainbow ? [end] : [start, end]
            animation = group
        }
        animation.duration = descriptor.resolvedDuration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.repeatCount = .infinity
        if let peerId = self.peerId {
            // Adjacent rows start at different points; two views of one peer stay in phase.
            let mixed = UInt64(bitPattern: peerId) &* 11_400_714_819_323_198_485
            let fraction = Double(mixed >> 32) / 4_294_967_296.0
            animation.timeOffset = descriptor.resolvedDuration * fraction
        }
        return animation
    }

    private func stopAnimation() {
        self.gradient.removeAnimation(forKey: "elite.gradient")
        self.light.removeAnimation(forKey: "elite.gradient")
    }

    private func updateAnimation() {
        guard let motion, self.hierarchyVisible, self.window != nil, !self.isHidden,
              UIApplication.shared.applicationState == .active, !UIAccessibility.isReduceMotionEnabled else {
            self.stopAnimation()
            return
        }
        let layer = self.movingLayer
        guard layer.animation(forKey: "elite.gradient") == nil else { return }
        motion.beginTime = layer.convertTime(Self.animationEpoch, from: nil)
        layer.add(motion, forKey: "elite.gradient")
    }
}
