import UIKit
import AvatarNode
import Display
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import TinyThumbnail

/// The offline contents of the personal-channel card. All media and text come from the snapshot.
public final class EliteArchivedChannelRow: UIView {
    private let avatar = UIImageView()
    private let gradient = CAGradientLayer()
    private let initials = UILabel()
    private let title = UILabel()
    private let preview = UILabel()
    private let date = UILabel()
    private var lastThumbnail: Data?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .staticText
        self.avatar.layer.masksToBounds = true
        self.avatar.contentMode = .scaleAspectFill
        self.avatar.layer.insertSublayer(self.gradient, at: 0)
        self.initials.textAlignment = .center
        self.initials.textColor = .white
        self.preview.numberOfLines = 2
        self.addSubview(self.avatar)
        self.addSubview(self.initials)
        self.addSubview(self.title)
        self.addSubview(self.preview)
        self.addSubview(self.date)
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @discardableResult
    public func update(channel: EliteProfileSnapshot.PersonalChannel, width: CGFloat, presentation: PresentationData, titleColor: UIColor, subtitleColor: UIColor) -> CGFloat {
        let fontSize = presentation.listsFontSize.baseDisplaySize
        let diameter = min(60.0, floor(fontSize * 60.0 / 17.0))
        self.title.font = Font.semibold(floor(fontSize * 16.0 / 17.0))
        self.preview.font = Font.regular(floor(fontSize * 15.0 / 17.0))
        self.date.font = Font.regular(floor(fontSize * 13.0 / 17.0))
        self.initials.font = avatarPlaceholderFont(size: floor(diameter * 26.0 / 60.0))
        self.title.textColor = titleColor
        self.preview.textColor = subtitleColor
        self.date.textColor = subtitleColor
        self.title.text = channel.title
        self.preview.text = channel.postPreview ?? channel.username.map { "@" + $0 }
        self.date.text = channel.postTimestamp.map { stringForRelativeTimestamp(strings: presentation.strings, relativeTimestamp: $0, relativeTo: Int32(clamping: Int64(Date().timeIntervalSince1970)), dateTimeFormat: presentation.dateTimeFormat) }
        if self.lastThumbnail != channel.avatarThumbnail {
            self.lastThumbnail = channel.avatarThumbnail
            self.avatar.image = channel.avatarThumbnail.flatMap { data in
                UIImage(data: data) ?? decodeTinyThumbnail(data: data).flatMap { UIImage(data: $0) }
            }
        }
        self.gradient.isHidden = self.avatar.image != nil
        self.initials.isHidden = self.avatar.image != nil
        self.initials.text = channel.avatarInitials ?? channel.title.first.map(String.init)
        self.gradient.colors = calculateAvatarColors(context: nil, explicitColorIndex: nil, peerId: EnginePeer.Id(channel.peerId), nameColor: nil, icon: .none, theme: presentation.theme).map(\.cgColor)
        let height = max(diameter + 12.0, ceil(self.title.font.lineHeight + self.preview.font.lineHeight * 2.0) + 12.0)
        let avatarFrame = CGRect(x: 10.0, y: floor((height - diameter) / 2.0), width: diameter, height: diameter)
        self.avatar.frame = avatarFrame
        self.avatar.layer.cornerRadius = diameter / 2.0
        self.gradient.frame = self.avatar.bounds
        self.initials.frame = avatarFrame
        let textX = avatarFrame.maxX + 10.0
        let textWidth = max(0.0, width - textX - 12.0)
        let titleHeight = ceil(self.title.font.lineHeight)
        let previewHeight = min(ceil(self.preview.font.lineHeight * 2.0), self.preview.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let y = floor((height - titleHeight - previewHeight) / 2.0)
        let dateWidth = max(0.0, min(ceil(self.date.intrinsicContentSize.width), textWidth * 0.4))
        self.date.frame = CGRect(x: textX + textWidth - dateWidth, y: y, width: dateWidth, height: titleHeight)
        self.title.frame = CGRect(x: textX, y: y, width: max(0.0, textWidth - (dateWidth > 0.0 ? dateWidth + 6.0 : 0.0)), height: titleHeight)
        self.preview.frame = CGRect(x: textX, y: y + titleHeight, width: textWidth, height: previewHeight)
        if self.effectiveUserInterfaceLayoutDirection == .rightToLeft {
            for view in [self.avatar, self.initials, self.title, self.date, self.preview] {
                view.frame.origin.x = width - view.frame.maxX
            }
        }
        self.accessibilityLabel = [channel.title, self.preview.text].compactMap { $0 }.joined(separator: ", ")
        return height
    }
}
