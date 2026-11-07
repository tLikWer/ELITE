import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit

/// A draft preview and explicit Start/Stop, never an automatic send on opening.
final class EliteTextSequenceController: ViewController {
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let threadId: Int64?
    private let replyToMessageId: EngineMessageReplySubject?
    private let entities: [MessageTextEntity]
    private let text: String
    private let animation: Bool
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let preview = UILabel()
    private let statusLabel = UILabel()
    private let countLabel = UILabel()
    private let delayLabel = UILabel()
    private let countSlider = UISlider()
    private let delaySlider = UISlider()
    private let startButton = UIButton(type: .system)
    private let styleButton = UIButton(type: .system)
    private let previewButton = UIButton(type: .system)
    private var themeRequest: Disposable?
    private var previewTimer: Foundation.Timer?
    private var cards: [UIView] = []
    private var style: EliteTextAnimationStyle = .typing
    private var started = false
    private var backgroundObserver: NSObjectProtocol?

    init(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?, replyToMessageId: EngineMessageReplySubject?, text: String, entities: [MessageTextEntity], animation: Bool) {
        self.context = context; self.peerId = peerId; self.threadId = threadId
        self.text = text; self.animation = animation
        self.replyToMessageId = replyToMessageId; self.entities = entities
        let data = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: data))
        self.title = animation ? self.l("Анимация", "Animation") : "Spam"
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(title: data.strings.Common_Close, style: .plain, target: self, action: #selector(closePressed))
        self.backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.stopPreview() }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        self.themeRequest?.dispose(); self.previewTimer?.invalidate()
        if let observer = self.backgroundObserver { NotificationCenter.default.removeObserver(observer) }
    }
    private func l(_ ru: String, _ en: String) -> String {
        return self.context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru") ? ru : en
    }
    private var styleNames: [String] {
        return [self.l("Печатная машинка", "Typewriter"), self.l("Курсор ▒", "Cursor ▒"), self.l("По словам", "Word by word"), self.l("Раскрытие ░", "Uncover ░"), self.l("Стереть и набрать", "Erase and retype")]
    }
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode(); self.displayNodeDidLoad()
        self.view.addSubview(self.scroll)
        self.stack.axis = .vertical; self.stack.spacing = 16
        self.stack.translatesAutoresizingMaskIntoConstraints = false
        self.scroll.addSubview(self.stack)
        NSLayoutConstraint.activate([
            self.stack.leadingAnchor.constraint(equalTo: self.scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            self.stack.trailingAnchor.constraint(equalTo: self.scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            self.stack.topAnchor.constraint(equalTo: self.scroll.contentLayoutGuide.topAnchor, constant: 16),
            self.stack.bottomAnchor.constraint(equalTo: self.scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            self.stack.widthAnchor.constraint(equalTo: self.scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        for label in [self.preview, self.statusLabel, self.countLabel, self.delayLabel] {
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true; label.numberOfLines = 0
        }
        self.preview.text = self.text; self.preview.numberOfLines = 6
        self.preview.heightAnchor.constraint(equalToConstant: self.preview.font.lineHeight * 6).isActive = true
        self.preview.accessibilityLabel = self.l("Предпросмотр сообщения", "Message preview")
        self.addCard([self.preview])
        if self.animation {
            self.styleButton.contentHorizontalAlignment = .left
            self.styleButton.setTitle(self.styleNames[self.style.rawValue] + "  ›", for: .normal)
            self.styleButton.addTarget(self, action: #selector(selectStyle), for: .touchUpInside)
            self.previewButton.setTitle(self.l("Предпросмотр", "Preview"), for: .normal)
            self.previewButton.addTarget(self, action: #selector(playPreview), for: .touchUpInside)
            self.addCard([self.styleButton, self.previewButton])
        }
        self.countSlider.minimumValue = 1; self.countSlider.maximumValue = self.animation ? 5 : 100
        self.countSlider.value = self.animation ? 1 : 5
        self.delaySlider.minimumValue = 0; self.delaySlider.maximumValue = 5000; self.delaySlider.value = self.animation ? 500 : 1000
        self.countSlider.accessibilityLabel = self.l("Количество", "Count")
        self.delaySlider.accessibilityLabel = self.l("Интервал, миллисекунды", "Interval, milliseconds")
        for slider in [self.countSlider, self.delaySlider] { slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged) }
        self.addCard([self.countLabel, self.countSlider])
        self.addCard([self.delayLabel, self.delaySlider])
        self.statusLabel.font = .preferredFont(forTextStyle: .footnote)
        self.statusLabel.text = self.animation
            ? self.l("Раскрывает текст прямо в чате. Остановка — на плашке или в меню чата.", "Reveals text in the chat. Stop from the banner or chat menu.")
            : self.l("Отправляет серию с выбранным интервалом. После запуска вы вернётесь в чат.", "Queues a series at the selected interval. Returns to the chat on start.")
        self.stack.addArrangedSubview(self.statusLabel)
        self.startButton.titleLabel?.font = Font.semibold(17)
        self.startButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        self.startButton.layer.cornerRadius = 12
        self.startButton.addTarget(self, action: #selector(startPressed), for: .touchUpInside)
        self.stack.addArrangedSubview(self.startButton)
        self.sliderChanged(); self.startButton.setTitle(self.l("Начать отправку", "Start sending"), for: .normal)
        self.themeRequest = (self.context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.displayNode.backgroundColor = data.theme.list.blocksBackgroundColor
            for card in self.cards { card.backgroundColor = data.theme.list.itemBlocksBackgroundColor }
            for label in [self.preview, self.countLabel, self.delayLabel] { label.textColor = data.theme.list.itemPrimaryTextColor }
            self.statusLabel.textColor = data.theme.list.itemSecondaryTextColor
            for slider in [self.countSlider, self.delaySlider] { slider.tintColor = data.theme.list.itemAccentColor }
            self.styleButton.tintColor = data.theme.list.itemAccentColor; self.previewButton.tintColor = data.theme.list.itemAccentColor
            self.startButton.backgroundColor = data.theme.list.itemAccentColor
            self.startButton.setTitleColor(data.theme.list.itemCheckColors.foregroundColor, for: .normal)
            self.overrideUserInterfaceStyle = data.theme.overallDarkAppearance ? .dark : .light
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
        })
    }
    private func addCard(_ views: [UIView]) {
        let card = UIStackView(arrangedSubviews: views)
        card.axis = .vertical; card.spacing = 8; card.isLayoutMarginsRelativeArrangement = true
        card.layoutMargins = UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        card.layer.cornerRadius = 12; card.clipsToBounds = true
        self.cards.append(card); self.stack.addArrangedSubview(card)
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.scroll.frame = CGRect(x: layout.safeInsets.left, y: top, width: layout.size.width - layout.safeInsets.left - layout.safeInsets.right, height: max(0, layout.size.height - top - layout.insets(options: []).bottom))
    }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); self.stopPreview() }
    @objc private func closePressed() { self.stopPreview(); self.dismiss() }
    @objc private func sliderChanged() {
        self.countSlider.value = self.countSlider.value.rounded()
        self.delaySlider.value = (self.delaySlider.value / 50).rounded() * 50
        self.countLabel.text = self.l(self.animation ? "Повторов" : "Сообщений", self.animation ? "Loops" : "Messages") + ": \(Int(self.countSlider.value))"
        self.delayLabel.text = self.l("Интервал", "Interval") + ": \(Int(self.delaySlider.value)) " + self.l("мс", "ms")
        self.countSlider.accessibilityValue = "\(Int(self.countSlider.value))"
        self.delaySlider.accessibilityValue = "\(Int(self.delaySlider.value)) ms"
        self.previewTimer?.invalidate(); self.previewTimer = nil; self.preview.text = self.text
    }
    @objc private func selectStyle() {
        let sheet = ActionSheetController(presentationData: self.context.sharedContext.currentPresentationData.with { $0 })
        sheet.setItemGroups([ActionSheetItemGroup(items: self.styleNames.enumerated().map { index, title in
            ActionSheetButtonItem(title: title, color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                guard let self, let style = EliteTextAnimationStyle(rawValue: index) else { return }
                self.style = style; self.styleButton.setTitle(title + "  ›", for: .normal); self.playPreview()
            })
        }), ActionSheetItemGroup(items: [ActionSheetButtonItem(title: self.l("Отмена", "Cancel"), color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])])
        self.present(sheet, in: .window(.root))
    }
    @objc private func playPreview() {
        self.previewTimer?.invalidate()
        let frames = self.style.frames(text: self.text)
        var index = 1
        self.preview.text = frames.first ?? ""
        self.previewTimer = Foundation.Timer.scheduledTimer(withTimeInterval: max(0.05, Double(self.delaySlider.value) / 1000), repeats: true, block: { [weak self] timer in
            guard let self, index < frames.count else { timer.invalidate(); return }
            self.preview.text = frames[index]; index += 1
        })
    }
    private func stopPreview() {
        self.previewTimer?.invalidate(); self.previewTimer = nil
    }
    @objc private func startPressed() {
        guard !self.started else { return }
        guard let host = (self.navigationController as? NavigationController)?.viewControllers.dropLast().last as? ViewController else {
            self.statusLabel.text = self.l("Откройте отправку из чата", "Open sending from the chat")
            return
        }
        self.started = true
        self.startButton.isEnabled = false
        self.stopPreview()
        let configuration = EliteTextSequenceConfiguration(count: Int(self.countSlider.value), intervalMilliseconds: Int(self.delaySlider.value), animation: self.animation ? self.style : nil)
        // The retained session owns the job. Closing this screen only stops its
        // local preview; it cannot dispose the actual send/edit operation.
        self.dismiss()
        EliteTextSequenceSession.start(context: self.context, peerId: self.peerId, threadId: self.threadId, replyToMessageId: self.replyToMessageId, text: self.text, entities: self.entities, configuration: configuration, present: { [weak host] overlay in
            host?.present(overlay, in: .current)
        })
    }
}
