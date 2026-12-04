import UIKit
import Display
import AuthorizationUI
import TelegramPresentationData
import MinimizedContainer

/// A native tab holding the existing, live authorization sequence.
final class EliteLoginTabController: ViewController, MinimizableController {
    private weak var login: UnauthorizedApplicationContext?
    private weak var tabNavigation: NavigationController?
    private let backgroundColor: UIColor
    private let handle = UIButton(type: .custom)
    private let indicator = UIImageView()
    private var detached = false

    init(login: UnauthorizedApplicationContext, navigation: NavigationController) {
        self.login = login
        self.tabNavigation = navigation
        let data = login.rootController.presentationData
        self.backgroundColor = data.theme.list.plainBackgroundColor
        super.init(navigationBarPresentationData: nil)
        self.title = data.strings.Settings_AddAccount
        self.indicator.image = generateStretchableFilledCircleImage(diameter: 5.0, color: .white)?.withRenderingMode(.alwaysTemplate)
        self.indicator.tintColor = data.theme.list.itemPrimaryTextColor.withMultipliedAlpha(data.theme.overallDarkAppearance ? 0.2 : 0.07)
        self.handle.accessibilityLabel = data.strings.Story_ContextMenuPip
        self.handle.accessibilityIdentifier = "Auth.Minimize"
        self.handle.addSubview(self.indicator)
        self.handle.addTarget(self, action: #selector(self.handlePressed), for: .touchUpInside)
        self.navigationPresentation = .modal
        self.statusBar.statusBarStyle = data.theme.rootController.statusBarStyle.style
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var isMinimizable: Bool { return !self.detached }
    var isMinimized = false {
        didSet {
            if self.detached {
                // A pending maximize animation can finish after an account switch.
                self.tabNavigation?.filterController(self, animated: false)
            } else if self.isMinimized {
                if let controller = self.login?.rootController, controller.parent === self {
                    controller.view.endEditing(true)
                    controller.view.isHidden = true
                }
            } else {
                self.prepareForMaximize()
                self.requestLayout(transition: .immediate)
            }
        }
    }

    override func displayNodeDidLoad() {
        self.displayNode.backgroundColor = self.backgroundColor
        self.displayNode.view.addSubview(self.handle)
        super.displayNodeDidLoad()
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        guard !self.detached, !self.isMinimized, let controller = self.attachLoginView() else { return }
        let headerHeight: CGFloat = 16.0
        let childSize = CGSize(width: layout.size.width, height: max(0.0, layout.size.height - headerHeight))
        controller.view.frame = CGRect(origin: CGPoint(x: 0.0, y: headerHeight), size: childSize)
        var childLayout = layout.withUpdatedSize(childSize)
        childLayout.reservedCorners = layout.reservedCorners.offsettingTop(by: headerHeight)
        childLayout.division = layout.division?.offsetBy(dx: 0.0, dy: -headerHeight)
        controller.containerLayoutUpdated(childLayout, transition: transition)
        self.handle.frame = CGRect(x: floor((layout.size.width - 64.0) / 2.0), y: 0.0, width: 64.0, height: 44.0)
        self.indicator.frame = CGRect(x: 14.0, y: 5.0, width: 36.0, height: 5.0)
    }

    private func attachLoginView() -> AuthorizationSequenceController? {
        guard let controller = self.login?.rootController else { return nil }
        if controller.parent !== self {
            guard controller.parent == nil else { return nil }
            self.addChild(controller)
            self.displayNode.view.insertSubview(controller.view, belowSubview: self.handle)
            controller.didMove(toParent: self)
        }
        return controller
    }

    func prepareForMaximize() {
        guard !self.detached else { return }
        self.attachLoginView()?.view.isHidden = false
    }

    @objc private func handlePressed() {
        self.minimize(animated: true)
    }

    private func removeLoginView() {
        guard let controller = self.login?.rootController, controller.parent === self else { return }
        controller.view.endEditing(true)
        controller.willMove(toParent: nil)
        controller.view.removeFromSuperview()
        controller.view.isHidden = false
        controller.removeFromParent()
    }

    func requestMinimize(topEdgeOffset: CGFloat?, initialVelocity: CGFloat?) {
        self.minimize(topEdgeOffset: topEdgeOffset, velocity: initialVelocity, animated: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // The side-swipe and iPad backdrop bypass the sheet's minimize gesture.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.detached, !self.isMinimized, let navigation = self.tabNavigation,
                  !navigation.viewControllers.contains(where: { $0 === self }) else { return }
            self.minimize(animated: false)
        }
    }

    func minimize(topEdgeOffset: CGFloat? = nil, velocity: CGFloat? = nil, animated: Bool) {
        guard !self.detached, !self.isMinimized, let login = self.login, let navigation = self.tabNavigation else { return }
        navigation.minimizeViewController(self, topEdgeOffset: topEdgeOffset, velocity: velocity, beforeMaximize: { [weak self] _, completion in
            self?.prepareForMaximize()
            completion()
        }, setupContainer: { current in
            return current ?? MinimizedContainerImpl(sharedContext: login.sharedContext)
        }, animated: animated)
    }

    func makeContentSnapshotView() -> UIView? {
        // The retained live view is hidden while collapsed. A snapshot would obscure the
        // first frames after restoring the tab and could retain sensitive login fields.
        return nil
    }

    func didCloseMinimizedTab() {
        guard !self.detached else { return }
        self.login?.cancelLoginTab()
    }

    func detach() {
        self.detached = true
        self.removeLoginView()
        guard let navigation = self.tabNavigation else { return }
        navigation.filterController(self, animated: false)
        if let container = navigation.minimizedContainer {
            if container.controllers.contains(where: { $0 === self }) {
                container.removeController(self)
            }
            if container.controllers.isEmpty {
                navigation.minimizedContainer = nil
                container.removeFromSupernode()
                navigation.requestLayout(transition: .immediate)
            }
        }
    }
}
