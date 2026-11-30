import Foundation
import UIKit
import ImageIO
import TelegramCore

private let eliteAvatarCache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 12 * 1024 * 1024
    return cache
}()

/// Downsample at decode time; a large photograph never expands to its full size in a scrolling row.
public func eliteLocalAvatarImage(settings: EliteReadReceiptSettings, peerId: Int64, size: CGSize, round: Bool = false) -> UIImage? {
    guard let imageId = settings.localPresentationOverride(peerId: peerId)?.avatarImageId,
          let url = settings.localAvatarURL(imageId: imageId) else { return nil }
    let side = max(1, min(512, max(size.width, size.height) * 2))
    let key = "photo|\(url.path)|\(side)|\(round)" as NSString
    if let image = eliteAvatarCache.object(forKey: key) { return image }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true
          ] as CFDictionary) else { return nil }
    let bitmap = UIImage(cgImage: image)
    let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = !round
    let result = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        if round { renderer.cgContext.addEllipse(in: bounds); renderer.cgContext.clip() }
        let scale = max(side / bitmap.size.width, side / bitmap.size.height)
        let scaled = CGSize(width: bitmap.size.width * scale, height: bitmap.size.height * scale)
        bitmap.draw(in: CGRect(x: (side - scaled.width) / 2, y: (side - scaled.height) / 2, width: scaled.width, height: scaled.height))
    }
    eliteAvatarCache.setObject(result, forKey: key, cost: Int(side * side * 4))
    return result
}

public func eliteAvatarImage(style: EliteAvatarStyle, first: String, last: String, title: String, size: CGSize, round: Bool = false, drawBackground: Bool = true, colors: [UInt32]? = nil) -> UIImage {
    let label = style.label(first: first, last: last, title: title)
    let side = max(1, min(256, max(size.width, size.height)))
    let gradientColors = colors ?? [style.background, style.secondary]
    let key = "\(gradientColors)|\(label)|\(style.foreground)|\(style.background)|\(style.secondary)|\(style.gradient)|\(style.fontScale)|\(side)|\(round)|\(drawBackground)" as NSString
    if let image = eliteAvatarCache.object(forKey: key) { return image }
    func color(_ rgb: UInt32) -> UIColor {
        return UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    let format = UIGraphicsImageRendererFormat(); format.opaque = !round && drawBackground; format.scale = 2
    let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
        if round {
            renderer.cgContext.addEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
            renderer.cgContext.clip()
        }
        if drawBackground {
            color(style.background).setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        if drawBackground, style.gradient, let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gradientColors.map { color($0).cgColor } as CFArray, locations: nil) {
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
