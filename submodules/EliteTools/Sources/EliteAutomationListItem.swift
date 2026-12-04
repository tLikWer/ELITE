import UIKit
import Display

public func eliteButtonIcon(_ name: String, configuration: UIImage.SymbolConfiguration) -> UIImage? {
    if name.hasPrefix("elite-png:") {
        guard name.utf8.count < 65536, let data = Data(base64Encoded: String(name.dropFirst(10))),
              data.count > 24, data.prefix(8).elementsEqual([137, 80, 78, 71, 13, 10, 26, 10]),
              data[12..<16].elementsEqual([73, 72, 68, 82]),
              data[16..<24].elementsEqual([0, 0, 0, 63, 0, 0, 0, 63]) else { return nil }
        return UIImage(data: data, scale: 3)?.withRenderingMode(.alwaysOriginal)
    }
    return UIImage(systemName: name, withConfiguration: configuration)
}

// Changing a search query rebuilds the rows while most of their icons stay the same.
private let automationIconCache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 4 * 1024 * 1024
    return cache
}()

func eaAutomationIcon(name: String, color: UInt32) -> UIImage? {
    let key = (String(color) + "/" + name) as NSString
    if let image = automationIconCache.object(forKey: key) { return image }
    let size = CGSize(width: 36, height: 36)
    let rendered = generateImage(size, rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.setFillColor(UIColor(rgb: color).cgColor)
        context.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 9).cgPath)
        context.fillPath()
        UIGraphicsPushContext(context)
        let configuration = UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        let original = eliteButtonIcon(name, configuration: configuration) ?? UIImage(systemName: "bolt.fill", withConfiguration: configuration)
        let image = name.hasPrefix("elite-png:") ? original : original?.withTintColor(.white, renderingMode: .alwaysOriginal)
        if let image {
            let factor = min(22 / image.size.width, 22 / image.size.height)
            let iconSize = CGSize(width: image.size.width * factor, height: image.size.height * factor)
            image.draw(in: CGRect(x: (size.width - iconSize.width) / 2, y: (size.height - iconSize.height) / 2, width: iconSize.width, height: iconSize.height))
        }
        UIGraphicsPopContext()
    })
    if let rendered, let bitmap = rendered.cgImage {
        automationIconCache.setObject(rendered, forKey: key, cost: bitmap.bytesPerRow * bitmap.height + key.length * 2)
    }
    return rendered
}
