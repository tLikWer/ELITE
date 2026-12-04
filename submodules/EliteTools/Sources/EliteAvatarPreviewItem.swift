import UIKit
import AccountContext
import Display
import ItemListUI
import TelegramCore
import SwiftSignalKit
import AvatarNode

final class EliteAvatarPreviewItem: ListViewItem, ItemListItem {
    static let headerDiameter: CGFloat = 88
    let data: ItemListPresentationData
    let title: String
    let image: UIImage?
    let gradient: EliteAvatarGradientAnimation?
    let peerId: Int64?
    let sectionId: ItemListSectionId
    let action: (() -> Void)?
    let checked: Bool?
    var selectable: Bool { self.action != nil }

    init(data: ItemListPresentationData, title: String, image: UIImage?, gradient: EliteAvatarGradientAnimation? = nil, peerId: Int64? = nil, sectionId: ItemListSectionId = 0, checked: Bool? = nil, action: (() -> Void)? = nil) {
        self.data = data
        self.title = title
        self.image = image
        self.gradient = gradient
        self.peerId = peerId
        self.sectionId = sectionId
        self.checked = checked
        self.action = action
    }

    fileprivate var diameter: CGFloat { self.action == nil ? Self.headerDiameter : 38 }
    fileprivate var titleFont: UIFont {
        let size = self.data.fontSize.itemListBaseFontSize
        return self.action == nil ? Font.semibold(size + 4) : Font.regular(size)
    }
    private func layout(_ params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        let line = ceil(self.titleFont.lineHeight)
        let height = self.action == nil ? self.diameter + 36 + line : max(self.diameter, line) + 14
        return ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: height), insets: .zero)
    }

    func selected(listView: ListView) { listView.clearHighlightAnimated(true); self.action?() }
    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        Queue.mainQueue().async {
            let node = EliteAvatarPreviewNode()
            let layout = self.layout(params)
            node.configure(self, params, height: layout.contentSize.height)
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            completion(node, { (nil, { _ in }) })
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? EliteAvatarPreviewNode else { return }
            let layout = self.layout(params)
            completion(layout, { _ in node.configure(self, params, height: layout.contentSize.height) })
        }
    }
}

private final class EliteAvatarPreviewNode: ListViewItemNode, ItemListItemNode {
    var tag: ItemListItemTag? { nil }
    private let photo = UIImageView()
    private var motion: EliteAvatarGradientView?
    private let name = UILabel()
    private let accessory = UIImageView()
    private var activate: (() -> Void)?
    override func accessibilityActivate() -> Bool {
        guard let activate else { return super.accessibilityActivate() }
        activate()
        return true
    }
    override var visibility: ListViewItemNodeVisibility {
        didSet { self.motion?.hierarchyVisible = self.visibility != .none }
    }

    init() {
        super.init(layerBacked: false)
        self.photo.contentMode = .scaleAspectFill
        self.photo.clipsToBounds = true
        self.view.addSubview(self.photo)
        self.view.addSubview(self.name)
        self.view.addSubview(self.accessory)
        self.isAccessibilityElement = true
    }

    func configure(_ item: EliteAvatarPreviewItem, _ params: ListViewItemLayoutParams, height: CGFloat) {
        let header = item.action == nil
        let side = item.diameter
        self.name.font = item.titleFont
        let line = ceil(self.name.font.lineHeight)
        let left = params.leftInset + 16
        let right = params.width - params.rightInset - 16
        self.photo.frame = CGRect(x: header ? floor((left + right - side) / 2) : left, y: header ? 12 : (height - side) / 2, width: side, height: side)
        self.photo.layer.cornerRadius = side / 2
        self.photo.image = item.image
        self.photo.backgroundColor = item.data.theme.list.blocksBackgroundColor
        if let gradient = item.gradient {
            let motion = self.motion ?? EliteAvatarGradientView(frame: self.photo.bounds)
            if self.motion == nil { self.photo.addSubview(motion); self.motion = motion }
            motion.frame = self.photo.bounds
            motion.update(descriptor: gradient, foreground: item.image, peerId: item.peerId)
            motion.hierarchyVisible = self.visibility != .none
        } else {
            self.motion?.removeFromSuperview()
            self.motion = nil
        }
        self.name.text = item.title
        self.name.textColor = item.data.theme.list.itemPrimaryTextColor
        self.name.textAlignment = header ? .center : .natural
        let x = header ? left : self.photo.frame.maxX + 12
        self.name.frame = CGRect(x: x, y: header ? self.photo.frame.maxY + 8 : (height - line) / 2, width: max(0, right - x - (header ? 0 : 32)), height: line)
        self.accessory.tintColor = item.checked == nil ? item.data.theme.list.itemSecondaryTextColor : item.data.theme.list.itemAccentColor
        self.accessory.contentMode = .right
        self.accessory.image = UIImage(systemName: item.checked == nil ? "chevron.right" : "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        self.accessory.frame = CGRect(x: right - 22, y: (height - 20) / 2, width: 20, height: 20)
        self.accessory.isHidden = header || item.checked == false
        self.activate = item.action
        self.backgroundColor = header ? item.data.theme.list.blocksBackgroundColor : item.data.theme.list.itemBlocksBackgroundColor
        self.accessibilityLabel = item.title
        self.accessibilityTraits = header ? .header : item.checked == true ? [.button, .selected] : .button
    }
}

private final class EliteMotionPicker: EliteListController {
    let gradient: EliteAvatarGradientAnimation
    let updated: (EliteAvatarGradientAnimation.Mode) -> Void
    init(context: AccountContext, gradient: EliteAvatarGradientAnimation, updated: @escaping (EliteAvatarGradientAnimation.Mode) -> Void) {
        self.gradient = gradient
        self.updated = updated
        super.init(context: context, title: eliteText(context, "Движение", "Motion"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        [EliteAvatarGradientAnimation.Mode.allCases.map { mode in
            var sample = self.gradient
            sample.mode = mode
            let title = self.avatarMotionTitle(mode)
            let checked = self.gradient.mode == mode
            return .custom { [weak self] data in
                EliteAvatarPreviewItem(data: data, title: title, image: nil, gradient: sample, checked: checked, action: { [weak self] in
                    guard let self else { return }
                    self.updated(mode)
                    (self.navigationController as? NavigationController)?.filterController(self, animated: true)
                })
            }
        }]
    }
}

extension EliteListController {
    func avatarBackgroundRow(_ gradient: EliteAvatarGradientAnimation, action: @escaping () -> Void) -> EliteRow {
        let title = self.l("Цвета фона", "Background Colors")
        let swatch = EliteAvatarGradientAnimation(mode: .still, colors: gradient.resolvedColors)
        return .custom { data in
            EliteAvatarPreviewItem(data: data, title: title, image: nil, gradient: swatch, action: action)
        }
    }

    func avatarMotionTitle(_ mode: EliteAvatarGradientAnimation.Mode) -> String {
        switch mode {
        case .still: return self.l("Без движения", "Still")
        case .shift: return self.l("Смена цветов", "Color Flow")
        case .rotate: return self.l("Вращение", "Rotation")
        case .aurora: return self.l("Северное сияние", "Aurora")
        case .pulse: return self.l("Пульсация", "Pulse")
        case .rainbow: return self.l("Радуга", "Rainbow")
        }
    }

    func chooseAvatarMotion(_ gradient: EliteAvatarGradientAnimation, updated: @escaping (EliteAvatarGradientAnimation.Mode) -> Void) {
        self.push(EliteMotionPicker(context: self.context, gradient: gradient, updated: updated))
    }
}
