import UIKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import PeerInfoCommon

final class PeerInfoScreenArchivedChannelItem: PeerInfoScreenItem {
    let id: AnyHashable = "eliteSnapshot.personalChannel"
    let channel: EliteProfileSnapshot.PersonalChannel

    init(channel: EliteProfileSnapshot.PersonalChannel) { self.channel = channel }

    func node() -> PeerInfoScreenItemNode { ArchivedChannelNode() }
}

private final class ArchivedChannelNode: PeerInfoScreenItemNode {
    private let row = EliteArchivedChannelRow(frame: .zero)

    override func didLoad() {
        super.didLoad()
        self.view.addSubview(self.row)
    }

    override func update(context: AccountContext, width: CGFloat, safeInsets: UIEdgeInsets, presentationData: PresentationData, item: PeerInfoScreenItem, topItem: PeerInfoScreenItem?, bottomItem: PeerInfoScreenItem?, hasCorners: Bool, transition: ContainedViewLayoutTransition) -> CGFloat {
        guard let item = item as? PeerInfoScreenArchivedChannelItem else { return 0.0 }
        let rowWidth = max(0.0, width - safeInsets.left - safeInsets.right - 4.0)
        let height = self.row.update(channel: item.channel, width: rowWidth, presentation: presentationData, titleColor: presentationData.theme.list.itemPrimaryTextColor, subtitleColor: presentationData.theme.list.itemSecondaryTextColor)
        self.row.frame = CGRect(x: safeInsets.left, y: 4.0, width: rowWidth, height: height)
        return height + 8.0
    }
}
