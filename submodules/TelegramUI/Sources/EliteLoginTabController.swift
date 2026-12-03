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
    private var detached = false

    init(login: UnauthorizedApplicationContext, navigation: NavigationController) {
        self.login = login
        self.tabNavigation = navigation
        let data = login.rootController.presentationData
        self.backgroundColor = data.theme.list.plainBackgroundColor
        super.init(navigationBarPresentationData: nil)
        self.title = data.strings.Settings_AddAccount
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
                self.removeLoginView()
            } else {
                self.requestLayout(transition: .immediate)
            }
        }
    }

    override func displayNodeDidLoad() {
        self.displayNode.backgroundColor = self.backgroundColor
        super.displayNodeDidLoad()
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        guard !self.detached, !self.isMinimized, let controller = self.login?.rootController else { return }
        if controller.parent !== self {
            self.addChild(controller)
            self.displayNode.view.addSubview(controller.view)
            controller.didMove(toParent: self)
        }
        controller.view.frame = CGRect(origin: .zero, size: layout.size)
        controller.containerLayoutUpdated(layout, transition: transition)
    }

    private func removeLoginView() {
        guard let controller = self.login?.rootController, controller.parent === self else { return }
        controller.view.endEditing(true)
        controller.willMove(toParent: nil)
        controller.view.removeFromSuperview()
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
        navigation.minimizeViewController(self, topEdgeOffset: topEdgeOffset, velocity: velocity, beforeMaximize: { _, completion in
            completion()
        }, setupContainer: { current in
            return current ?? MinimizedContainerImpl(sharedContext: login.sharedContext)
        }, animated: animated)
    }

    func makeContentSnapshotView() -> UIView? {
        // The carousel retains previews. Never give it a number, password, or code.
        let preview = UIView(frame: self.displayNode.bounds)
        preview.backgroundColor = self.backgroundColor
        return preview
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
