import UIKit
import ComponentFlow
import AvatarBackground
import AccountContext
import TelegramPresentationData

/// Standalone host for the two controls used by the emoji profile-photo editor.
public final class AvatarBackgroundPickerController: UIViewController {
    private let context: AccountContext
    private let backgrounds: [AvatarBackground]
    private let finished: ([UInt32]) -> Void
    private let originalColors: [UInt32]
    private let swatches = ComponentView<Empty>()
    private var picker = ComponentView<Empty>()
    private let preview = UIImageView()
    private let editColorsButton = UIButton(type: .system)
    private var selected: AvatarBackground
    private var custom: AvatarBackground?
    private var previous: AvatarBackground?
    private var rendered: AvatarBackground?
    private var editingColors = false

    public init(context: AccountContext, title: String, colors: [UInt32], presets: [[UInt32]] = [], finished: @escaping ([UInt32]) -> Void) {
        self.context = context
        self.finished = finished
        self.originalColors = colors.map { $0 & 0xffffff }
        let backgrounds = presets.filter { !$0.isEmpty }.map { AvatarBackground.gradient($0.prefix(4).map { $0 | 0xff000000 }, false) } + AvatarBackground.defaultBackgrounds
        self.backgrounds = backgrounds
        let colors = colors.prefix(4).map { $0 | 0xff000000 }
        self.selected = colors.isEmpty ? backgrounds[0] : (backgrounds.first(where: { $0.colors == colors }) ?? .gradient(colors, true))
        self.custom = backgrounds.contains(self.selected) ? nil : self.selected
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }
    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        self.updateNavigationButtons()
        self.preview.clipsToBounds = true
        self.view.addSubview(self.preview)
        self.editColorsButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        self.editColorsButton.titleLabel?.adjustsFontForContentSizeCategory = true
        self.editColorsButton.addTarget(self, action: #selector(self.editColors), for: .touchUpInside)
        self.view.addSubview(self.editColorsButton)
    }
    @objc private func cancel() { self.dismiss(animated: true) }
    @objc private func done() {
        let colors = self.selected.colors.map { $0 & 0xffffff }
        // Telegram's picker edits four stops. Opening it and confirming a longer
        // automation palette unchanged must preserve all of its original stops.
        self.finished(colors == Array(self.originalColors.prefix(4)) ? self.originalColors : colors)
        self.dismiss(animated: true)
    }
    private func updateNavigationButtons() {
        self.navigationItem.leftBarButtonItem = self.editingColors ? nil : UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        self.navigationItem.rightBarButtonItem = self.editingColors ? nil : UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(done))
    }
    @objc private func editColors() {
        self.picker.view?.removeFromSuperview()
        self.picker = ComponentView<Empty>()
        self.previous = self.selected
        self.editingColors = true
        self.updateNavigationButtons()
        self.view.setNeedsLayout()
    }
    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let data = self.context.sharedContext.currentPresentationData.with { $0 }
        self.navigationController?.overrideUserInterfaceStyle = data.theme.overallDarkAppearance ? .dark : .light
        self.view.backgroundColor = data.theme.list.blocksBackgroundColor
        self.navigationController?.navigationBar.tintColor = data.theme.list.itemAccentColor
        let bounds = self.view.safeAreaLayoutGuide.layoutFrame
        guard bounds.width > 0, bounds.height > 0 else { return }
        let width = min(bounds.width, 520)
        let side = min(width * 0.65, bounds.height * 0.32)
        self.preview.frame = CGRect(x: bounds.midX - side / 2, y: bounds.minY, width: side, height: side)
        self.preview.layer.cornerRadius = side / 2
        if self.rendered != self.selected {
            self.rendered = self.selected
            self.preview.image = self.selected.generateImage(size: CGSize(width: 256, height: 256))
        }
        self.swatches.view?.isHidden = self.editingColors
        self.picker.view?.isHidden = !self.editingColors
        self.editColorsButton.isHidden = self.editingColors
        let top = self.preview.frame.maxY + 12
        let size: CGSize
        let control: UIView?
        if self.editingColors {
            size = self.picker.update(transition: .immediate, component: AnyComponent(ColorPickerComponent(
                theme: data.theme, strings: data.strings, isVisible: true, bottomInset: 0, colors: self.selected.colors,
                colorsChanged: { [weak self] values in self?.selected = .gradient(values, true); self?.view.setNeedsLayout() },
                cancel: { [weak self] in
                    guard let self else { return }
                    if let previous = self.previous { self.selected = previous }
                    self.editingColors = false
                    self.updateNavigationButtons()
                    self.view.setNeedsLayout()
                }, done: { [weak self] in
                    self?.done()
                }
            )), environment: {}, containerSize: CGSize(width: width, height: bounds.maxY - top + width + 88))
            control = self.picker.view
        } else {
            size = self.swatches.update(transition: .immediate, component: AnyComponent(BackgroundColorComponent(
                theme: data.theme, isPremium: true, values: self.backgrounds,
                selectedValue: self.selected, customValue: self.custom,
                updateValue: { [weak self] value in self?.selected = value; self?.view.setNeedsLayout() },
                openColorPicker: { [weak self] in self?.editColors() }
            )), environment: {}, containerSize: CGSize(width: width, height: bounds.height))
            control = self.swatches.view
            let ru = data.strings.baseLanguageCode.lowercased().hasPrefix("ru")
            self.editColorsButton.setTitle(ru ? "Настроить цвета…" : "Customize Colors…", for: .normal)
            self.editColorsButton.tintColor = data.theme.list.itemAccentColor
            let height = max(44, ceil(self.editColorsButton.intrinsicContentSize.height))
            self.editColorsButton.frame = CGRect(x: bounds.midX - width / 2, y: top + size.height, width: width, height: height)
        }
        if let control {
            if control.superview == nil { self.view.addSubview(control) }
            control.isHidden = false
            control.frame = CGRect(origin: CGPoint(x: bounds.midX - width / 2, y: top), size: size)
        }
    }
}
