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
    private let request = MetaDisposable()
    private var themeRequest: Disposable?
    private var previewTimer: Foundation.Timer?
    private var cards: [UIView] = []
    private var style: EliteTextAnimationStyle = .typing
    private var running = false
    private var backgroundObserver: NSObjectProtocol?

    init(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?, replyToMessageId: EngineMessageReplySubject?, text: String, entities: [MessageTextEntity], animation: Bool) {
        self.context = context; self.peerId = peerId; self.threadId = threadId
        self.text = text; self.animation = animation
        self.replyToMessageId = replyToMessageId; self.entities = entities
        let data = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: data))
        self.title = animation ? self.l("Анимация", "Animation") : "Spam"
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(title: data.strings.Common_Close, style: .plain, target: self, action: #selector(closePressed))
        self.backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.stop() }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        self.request.dispose(); self.themeRequest?.dispose(); self.previewTimer?.invalidate()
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
            ? self.l("Одно текстовое сообщение, затем его правки. Работает, пока открыт этот экран. Черновик сохраняется.", "One text message, then edits to it. Runs while this screen stays open. Your draft is kept.")
            : self.l("Текстовая серия. Следующее сообщение — после доставки предыдущего. Работает, пока открыт этот экран. Черновик сохраняется.", "A text series. Each message waits for the previous delivery. Runs while this screen stays open. Your draft is kept.")
        self.stack.addArrangedSubview(self.statusLabel)
        self.startButton.titleLabel?.font = Font.semibold(17)
        self.startButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        self.startButton.layer.cornerRadius = 12
        self.startButton.addTarget(self, action: #selector(startPressed), for: .touchUpInside)
        self.stack.addArrangedSubview(self.startButton)
        self.sliderChanged(); self.updateControls()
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
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); self.stop() }
    @objc private func closePressed() { self.stop(); self.dismiss() }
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
        var index = 0
        self.preview.text = self.text
        self.previewTimer = Foundation.Timer.scheduledTimer(withTimeInterval: max(0.05, Double(self.delaySlider.value) / 1000), repeats: true, block: { [weak self] timer in
            guard let self, index < frames.count else { timer.invalidate(); return }
            self.preview.text = frames[index]; index += 1
        })
    }
    private func updateControls() {
        self.countSlider.isEnabled = !self.running; self.delaySlider.isEnabled = !self.running
        self.styleButton.isEnabled = !self.running; self.previewButton.isEnabled = !self.running
        self.startButton.setTitle(self.running ? self.l("Остановить", "Stop") : self.l("Начать отправку", "Start sending"), for: .normal)
    }
    private func stop() {
        self.previewTimer?.invalidate(); self.previewTimer = nil
        if self.running {
            self.request.set(nil); self.running = false
            self.statusLabel.text = self.l("Остановлено. Уже доставленное сообщение или последняя правка остаются в чате.", "Stopped. Delivered messages or the last edit stay in the chat.")
            self.updateControls()
        }
    }
    @objc private func startPressed() {
        if self.running { self.stop(); return }
        self.previewTimer?.invalidate(); self.previewTimer = nil
        self.running = true; self.updateControls()
        self.statusLabel.text = self.l("Ожидание Telegram…", "Waiting for Telegram…")
        let configuration = EliteTextSequenceConfiguration(count: Int(self.countSlider.value), intervalMilliseconds: Int(self.delaySlider.value), animation: self.animation ? self.style : nil)
        self.request.set((self.context.engine.messages.runEliteTextSequence(peerId: self.peerId, threadId: self.threadId, replyToMessageId: self.replyToMessageId, text: self.text, entities: self.entities, configuration: configuration) |> deliverOnMainQueue).start(next: { [weak self] progress in
            self?.preview.text = progress.text
            self?.statusLabel.text = "\(progress.completed) / \(progress.total)"
        }, error: { [weak self] error in
            guard let self else { return }
            self.running = false; self.updateControls()
            switch error {
            case .deliveryMode: self.statusLabel.text = self.l("Сначала выберите обычную отправку вместо «После ответа» или «Когда онлайн».", "Select normal delivery instead of After reply or When online first.")
            case .unavailable: self.statusLabel.text = self.l("Недоступно: нужен текст до 4096 символов и чат без оплаты за сообщения.", "Unavailable: use text up to 4096 characters in a chat without paid messages.")
            case .timeout: self.statusLabel.text = self.l("Telegram не подтвердил доставку. Серия остановлена.", "Telegram did not confirm delivery. The series stopped.")
            case .sendFailed, .editFailed: self.statusLabel.text = self.l("Telegram отклонил отправку или правку. Серия остановлена; проверьте ограничения чата.", "Telegram rejected a send or edit. The series stopped; check this chat's restrictions.")
            }
        }, completed: { [weak self] in
            guard let self else { return }
            self.running = false; self.statusLabel.text = self.l("Готово", "Done"); self.updateControls()
        }))
    }
}
