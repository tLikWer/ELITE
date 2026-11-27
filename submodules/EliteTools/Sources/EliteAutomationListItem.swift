import UIKit
import Display

/// Shared by workflow lists, button lists and the event picker.
/// Rendered once per row; Telegram owns the row's layout, selection and accessibility.
func eaAutomationIcon(name: String, color: UInt32) -> UIImage? {
    let size = CGSize(width: 36, height: 36)
    return generateImage(size, rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.setFillColor(UIColor(rgb: color).cgColor)
        context.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 9).cgPath)
        context.fillPath()
        UIGraphicsPushContext(context)
        let configuration = UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        let image = (UIImage(systemName: name, withConfiguration: configuration) ?? UIImage(systemName: "bolt.fill", withConfiguration: configuration))?.withTintColor(.white, renderingMode: .alwaysOriginal)
        if let image {
            let factor = min(22 / image.size.width, 22 / image.size.height)
            let iconSize = CGSize(width: image.size.width * factor, height: image.size.height * factor)
            image.draw(in: CGRect(x: (size.width - iconSize.width) / 2, y: (size.height - iconSize.height) / 2, width: iconSize.width, height: iconSize.height))
        }
        UIGraphicsPopContext()
    })
}
