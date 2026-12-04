import UIKit
import Display
import ItemListUI
import TelegramPresentationData

final class EliteWorkflowTitleButton: UIControl, NavigationBarTitleView {
    private let icon = UIImageView()
    private let label = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.down.circle.fill"))
    private var symbol: String?
    private var color: UInt32?
    var requestUpdate: ((ContainedViewLayoutTransition) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.label.font = Font.semibold(17)
        self.label.lineBreakMode = .byTruncatingTail
        self.isAccessibilityElement = true
        self.accessibilityTraits = [.header, .button]
        for view in [self.icon, self.label, self.chevron] {
            view.isUserInteractionEnabled = false
            self.addSubview(view)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(name: String, symbol: String, color: UInt32, theme: PresentationTheme) {
        if self.symbol != symbol || self.color != color {
            self.symbol = symbol
            self.color = color
            self.icon.image = eaAutomationIcon(name: symbol, color: color)
        }
        self.label.textColor = theme.rootController.navigationBar.primaryTextColor
        self.chevron.tintColor = theme.rootController.navigationBar.secondaryTextColor
        if self.label.text != name {
            self.label.text = name
            self.accessibilityLabel = name
            self.requestUpdate?(.immediate)
        }
    }

    func updateLayout(availableSize: CGSize, transition: ContainedViewLayoutTransition) -> CGSize {
        let width = min(availableSize.width, ceil(self.label.intrinsicContentSize.width) + 48)
        return CGSize(width: max(0, width), height: min(44, availableSize.height))
    }
    func animateLayoutTransition() {}

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        self.icon.frame = CGRect(x: 0, y: floor(bounds.midY - 11), width: 22, height: 22)
        self.label.frame = CGRect(x: 27, y: 0, width: max(0, bounds.width - 48), height: bounds.height)
        self.chevron.frame = CGRect(x: max(0, bounds.width - 16), y: floor(bounds.midY - 8), width: 16, height: 16)
    }
}

final class EliteWorkflowFooter: ItemListControllerFooterItem {
    struct Tool {
        let symbol: String
        let title: String
        let enabled: Bool
        let action: () -> Void

        init(_ symbol: String, _ title: String, enabled: Bool = true, action: @escaping () -> Void) {
            self.symbol = symbol
            self.title = title
            self.enabled = enabled
            self.action = action
        }
    }

    let theme: PresentationTheme
    let search: String
    let tools: [Tool]
    let openSearch: () -> Void
    init(theme: PresentationTheme, search: String, tools: [Tool], openSearch: @escaping () -> Void) {
        self.theme = theme
        self.search = search
        self.tools = tools
        self.openSearch = openSearch
    }

    func isEqual(to other: ItemListControllerFooterItem) -> Bool {
        guard let other = other as? EliteWorkflowFooter else { return false }
        return self.theme === other.theme && self.search == other.search &&
            self.tools.elementsEqual(other.tools) { $0.symbol == $1.symbol && $0.title == $1.title && $0.enabled == $1.enabled }
    }

    func node(current: ItemListControllerFooterItemNode?) -> ItemListControllerFooterItemNode {
        let node = current as? EliteWorkflowFooterNode ?? EliteWorkflowFooterNode()
        node.configure(self)
        return node
    }
}

private final class EliteWorkflowFooterNode: ItemListControllerFooterItemNode {
    private let panel = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let search = UIButton(type: .system)
    private let buttons = UIStackView()
    private var item: EliteWorkflowFooter?

    override init() {
        super.init()
        self.panel.layer.cornerRadius = 26
        self.panel.clipsToBounds = true
        self.view.addSubview(self.panel)
        self.panel.contentView.addSubview(self.search)
        self.panel.contentView.addSubview(self.buttons)
        self.search.contentHorizontalAlignment = .leading
        self.search.layer.cornerRadius = 15
        self.search.titleLabel?.font = .preferredFont(forTextStyle: .body)
        self.search.addTarget(self, action: #selector(self.searchPressed), for: .touchUpInside)
        self.buttons.distribution = .fillEqually
    }

    func configure(_ item: EliteWorkflowFooter) {
        self.item = item
        self.panel.overrideUserInterfaceStyle = item.theme.overallDarkAppearance ? .dark : .light
        self.search.tintColor = item.theme.list.itemSecondaryTextColor
        self.search.setTitleColor(item.theme.list.itemPrimaryTextColor, for: .normal)
        let icon = UIImage(systemName: "magnifyingglass")
        if #available(iOS 15.0, *) {
            var configuration = UIButton.Configuration.plain()
            configuration.image = icon
            configuration.imagePadding = 8
            configuration.title = item.search
            configuration.baseForegroundColor = item.theme.list.itemPrimaryTextColor
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
            self.search.configuration = configuration
        } else {
            self.search.setImage(icon, for: .normal)
            self.search.setTitle("  " + item.search, for: .normal)
            self.search.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        }
        self.search.accessibilityLabel = item.search
        self.search.backgroundColor = item.theme.list.itemSecondaryTextColor.withAlphaComponent(0.12)
        for view in self.buttons.arrangedSubviews { view.removeFromSuperview() }
        for (index, tool) in item.tools.enumerated() {
            let button = UIButton(type: .system)
            button.tag = index
            button.setImage(UIImage(systemName: tool.symbol), for: .normal)
            button.tintColor = item.theme.list.itemPrimaryTextColor
            button.isEnabled = tool.enabled
            button.accessibilityLabel = tool.title
            button.addTarget(self, action: #selector(self.toolPressed(_:)), for: .touchUpInside)
            self.buttons.addArrangedSubview(button)
        }
    }

    @objc private func searchPressed() { self.item?.openSearch() }
    @objc private func toolPressed(_ button: UIButton) {
        guard let item, item.tools.indices.contains(button.tag) else { return }
        item.tools[button.tag].action()
    }

    override func updateLayout(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) -> CGFloat {
        self.panel.isHidden = (layout.inputHeight ?? 0) > 0
        if self.panel.isHidden { return 0 }
        let inset: CGFloat = 12
        let available = layout.size.width - layout.safeInsets.left - layout.safeInsets.right
        let width = max(0, min(460, available - 2 * inset))
        let searchHeight = max(44, ceil(UIFont.preferredFont(forTextStyle: .body).lineHeight) + 14)
        let height = searchHeight + 52
        let bottom = max(8, layout.intrinsicInsets.bottom)
        self.panel.frame = CGRect(x: layout.safeInsets.left + (available - width) / 2, y: layout.size.height - bottom - height, width: width, height: height)
        self.search.frame = CGRect(x: inset, y: 8, width: max(0, width - 2 * inset), height: searchHeight)
        self.buttons.frame = CGRect(x: inset, y: 8 + searchHeight, width: max(0, width - 2 * inset), height: 44)
        return height + bottom + 6
    }
}
