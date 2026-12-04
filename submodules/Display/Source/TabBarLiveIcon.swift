import UIKit
import ObjectiveC

/// An image remains the snapshot for transitions. A tab that renders it on screen
/// can also host a live view in the part of the bitmap occupied by the artwork.
public final class TabBarLiveIcon {
    private static var association: UInt8 = 0
    fileprivate let frame: CGRect
    fileprivate final class Artwork {
        let makeView: () -> UIView
        init(makeView: @escaping () -> UIView) { self.makeView = makeView }
    }

    fileprivate let artwork: Artwork

    private init(frame: CGRect, artwork: Artwork) {
        self.frame = frame
        self.artwork = artwork
    }

    public static func attach(to image: UIImage, rect: CGRect, makeView: @escaping () -> UIView) {
        self.attach(to: image, rect: rect, artwork: Artwork(makeView: makeView))
    }

    private static func attach(to image: UIImage, rect: CGRect, artwork: Artwork) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let unit = CGRect(x: rect.minX / image.size.width, y: rect.minY / image.size.height,
                          width: rect.width / image.size.width, height: rect.height / image.size.height)
        objc_setAssociatedObject(image, &association, TabBarLiveIcon(frame: unit, artwork: artwork), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private static func artwork(_ image: UIImage?) -> TabBarLiveIcon? {
        guard let image else { return nil }
        return objc_getAssociatedObject(image, &association) as? TabBarLiveIcon
    }

    public static func copy(from source: UIImage?, drawnIn rect: CGRect, to image: UIImage) {
        guard let icon = artwork(source) else { return }
        let f = icon.frame
        let mapped = CGRect(x: rect.minX + f.minX * rect.width, y: rect.minY + f.minY * rect.height, width: f.width * rect.width, height: f.height * rect.height)
        attach(to: image, rect: mapped, artwork: icon.artwork)
    }

    private static func liveView(in host: UIView?) -> TabBarLiveIconView? {
        return host?.subviews.first { $0 is TabBarLiveIconView } as? TabBarLiveIconView
    }

    /// A context preview can take the live view from the tab while its original bitmap fades out.
    public static func display(_ image: UIImage?, in host: UIView, reusingFrom previousHost: UIView? = nil) {
        let current = liveView(in: host)
        let previous = previousHost === host ? nil : liveView(in: previousHost)
        guard let icon = artwork(image) else {
            current?.removeFromSuperview()
            previous?.removeFromSuperview()
            return
        }
        if let current, current.artwork === icon.artwork {
            previous?.removeFromSuperview()
            current.updateArtworkFrame(icon.frame)
            return
        }
        current?.removeFromSuperview()
        if let previous, previous.artwork === icon.artwork {
            previous.frame = host.bounds
            previous.updateArtworkFrame(icon.frame)
            host.addSubview(previous)
        } else {
            previous?.removeFromSuperview()
            host.addSubview(TabBarLiveIconView(icon: icon, frame: host.bounds))
        }
    }
}

private final class TabBarLiveIconView: UIView {
    let artwork: TabBarLiveIcon.Artwork
    private var artworkFrame: CGRect
    let content: UIView
    init(icon: TabBarLiveIcon, frame: CGRect) {
        self.artwork = icon.artwork
        self.artworkFrame = icon.frame
        self.content = icon.artwork.makeView()
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.accessibilityElementsHidden = true
        self.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.addSubview(self.content)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func updateArtworkFrame(_ frame: CGRect) {
        guard self.artworkFrame != frame else { return }
        self.artworkFrame = frame
        self.setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let f = self.artworkFrame
        self.content.frame = CGRect(x: f.minX * self.bounds.width, y: f.minY * self.bounds.height, width: f.width * self.bounds.width, height: f.height * self.bounds.height)
        self.content.layer.cornerRadius = min(self.content.bounds.width, self.content.bounds.height) / 2
    }
}
