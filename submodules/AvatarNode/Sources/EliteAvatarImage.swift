import Foundation
import UIKit
import TelegramCore

private let eliteAvatarCache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 12 * 1024 * 1024
    return cache
}()

public func eliteAvatarImage(style: EliteAvatarStyle, first: String, last: String, title: String, size: CGSize, round: Bool = false) -> UIImage {
    let label = style.label(first: first, last: last, title: title)
    let side = max(1, min(256, max(size.width, size.height)))
    let key = "\(label)|\(style.foreground)|\(style.background)|\(style.secondary)|\(style.gradient)|\(style.fontScale)|\(side)|\(round)" as NSString
    if let image = eliteAvatarCache.object(forKey: key) { return image }
    func color(_ rgb: UInt32) -> UIColor {
        return UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    let format = UIGraphicsImageRendererFormat(); format.opaque = !round; format.scale = 2
    let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
        if round {
            renderer.cgContext.addEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
            renderer.cgContext.clip()
        }
        color(style.background).setFill()
        renderer.fill(CGRect(x: 0, y: 0, width: side, height: side))
        if style.gradient, let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color(style.background).cgColor, color(style.secondary).cgColor] as CFArray, locations: [0, 1]) {
            renderer.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
        }
        let text = label as NSString
        var font = UIFont.systemFont(ofSize: side * 0.4 * CGFloat(min(1.5, max(0.5, style.fontScale))), weight: .semibold)
        while text.size(withAttributes: [.font: font]).width > side * 0.82 && font.pointSize > 0.5 {
            font = UIFont.systemFont(ofSize: font.pointSize - 0.5, weight: .semibold)
        }
        let measured = text.size(withAttributes: [.font: font])
        text.draw(at: CGPoint(x: (side - measured.width) * 0.5, y: (side - measured.height) * 0.5), withAttributes: [.font: font, .foregroundColor: color(style.foreground)])
    }
    eliteAvatarCache.setObject(image, forKey: key, cost: Int(side * side * 16))
    return image
}
