import AccountContext
import AsyncDisplayKit
import Display
import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import UIKit

public func eliteMessageMetadataController(context: AccountContext, message: EngineMessage, peerCopyProtectionEnabled: Bool) -> ViewController {
    return EliteMessageMetadataController(context: context, message: message, peerCopyProtectionEnabled: peerCopyProtectionEnabled)
}

private final class EliteMessageMetadataController: ViewController {
    private let context: AccountContext
    private let message: EngineMessage
    private let peerCopyProtectionEnabled: Bool
    private let textView = UITextView()
    private var json: String?
    private var presentationDisposable: Disposable?
    private var presentationData: PresentationData

    init(context: AccountContext, message: EngineMessage, peerCopyProtectionEnabled: Bool) {
        self.context = context
        self.message = message
        self.peerCopyProtectionEnabled = peerCopyProtectionEnabled
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.title = "Metadata"
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Conversation_ContextMenuCopy, style: .plain, target: self, action: #selector(copyJSON))
        self.navigationItem.rightBarButtonItem?.isEnabled = false
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.presentationDisposable?.dispose() }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNodeDidLoad()
        self.textView.isEditable = false
        self.textView.isSelectable = true
        self.textView.alwaysBounceVertical = true
        self.textView.contentInsetAdjustmentBehavior = .never
        self.textView.font = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        self.textView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 20, right: 12)
        self.textView.accessibilityLabel = "Message metadata JSON"
        self.textView.text = eliteText(self.context, "Загрузка…", "Loading…")
        self.view.addSubview(self.textView)
        self.presentationDisposable = (self.context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.presentationData = data
            self.setNavigationBarPresentationData(NavigationBarPresentationData(presentationData: data), animated: false)
            self.displayNode.backgroundColor = data.theme.list.plainBackgroundColor
            self.textView.backgroundColor = data.theme.list.plainBackgroundColor
            self.textView.textColor = data.theme.list.itemPrimaryTextColor
            self.textView.tintColor = data.theme.list.itemAccentColor
            self.navigationItem.rightBarButtonItem?.title = data.strings.Conversation_ContextMenuCopy
        })

        let message = self.message
        let peerCopyProtectionEnabled = self.peerCopyProtectionEnabled
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try message.eliteMetadataJSON(peerCopyProtectionEnabled: peerCopyProtectionEnabled) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch result {
                case let .success(json):
                    self.json = json
                    self.textView.text = json
                    self.navigationItem.rightBarButtonItem?.isEnabled = true
                case let .failure(error):
                    self.textView.text = eliteText(self.context, "Не удалось создать JSON: ", "Could not create JSON: ") + error.localizedDescription
                }
            }
        }
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        let bottom = layout.insets(options: []).bottom
        transition.updateFrame(view: self.textView, frame: CGRect(x: layout.safeInsets.left, y: top, width: max(0, layout.size.width - layout.safeInsets.left - layout.safeInsets.right), height: max(0, layout.size.height - top - bottom)))
    }

    @objc private func copyJSON() {
        guard let json else { return }
        UIPasteboard.general.string = json
        eliteAlert(self, context: self.context, title: "Metadata", text: eliteText(self.context, "JSON скопирован", "JSON copied"))
    }
}
