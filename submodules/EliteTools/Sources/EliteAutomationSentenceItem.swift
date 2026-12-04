import Foundation
import UIKit
import Display
import ItemListUI
import SwiftSignalKit
import EliteAutomation

/// Each line is a sentence of independently accessible controls; tokens wrap at the card edge.
enum EASentencePart {
    case words(String, (() -> Void)?)
    case chip(String, () -> Void)
    case command(String, String, () -> Void)
    case symbol(String, String, () -> Void)
    case message(EASentenceMessage)
}

struct EASentenceMessage {
    let id: String
    let placeholder: String
    let variableTitle: String
    let askTitle: String
    let doneTitle: String
    let session: EliteAutomationEditorSession
    let pick: (@escaping (EAExpression) -> Void) -> Void
    let ask: ((EAExpression) -> (text: EAExpression, caret: Int)?) -> Void
    let edit: (EAExpression, @escaping (EAExpression) -> Void) -> Void
    let resume: (Int) -> Void
    let takeSelection: () -> NSRange?
    let refresh: () -> Void

    func changed(_ insertion: (text: EAExpression, caret: Int), resumeEditing: Bool) {
        self.session.updateBlock(self.id) { $0.parameters["text"] = insertion.text }
        if resumeEditing { self.resume(insertion.caret) } else { self.refresh() }
    }

    var value: EAExpression { self.session.block(self.id)?.parameters["text"] ?? .literal(.text("")) }
}

final class EASentenceItem: ListViewItem, ItemListItem {
    let sectionId: ItemListSectionId = 0
    let data: ItemListPresentationData
    let lines: [[EASentencePart]]
    let depth: Int
    let icon: String?
    let reorderable: Bool
    let trailing: EASentencePart?
    var selectable: Bool { false }

    init(data: ItemListPresentationData, lines: [[EASentencePart]], depth: Int = 0, icon: String?, reorderable: Bool = false, trailing: EASentencePart? = nil) {
        self.data = data; self.lines = lines; self.depth = depth; self.icon = icon
        self.reorderable = reorderable; self.trailing = trailing
    }
    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        Queue.mainQueue().async {
            let node = EASentenceNode()
            let layout = node.layoutItem(self, params, apply: true)
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            completion(node, { (nil, { _ in }) })
        }
    }
    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? EASentenceNode else { return }
            completion(node.layoutItem(self, params, apply: false), { _ in _ = node.layoutItem(self, params, apply: true) })
        }
    }
}

private final class EASentenceButton: UIButton {
    var perform: (() -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func pressed() { self.perform?() }
}

struct EAMessageFieldTag: ItemListItemTag {
    let blockId: String
    var requestId: UUID? = nil
    static func request(_ blockId: String) -> EAMessageFieldTag { EAMessageFieldTag(blockId: blockId, requestId: UUID()) }
    func isEqual(to other: ItemListItemTag) -> Bool {
        guard let other = other as? EAMessageFieldTag, self.blockId == other.blockId else { return false }
        // An item identifies the field. Two explicit requests to focus it must stay distinct.
        if let left = self.requestId, let right = other.requestId { return left == right }
        return true
    }
}

private final class EASentenceNode: ListViewItemNode, ItemListItemNode, ItemListItemFocusableNode {
    var tag: ItemListItemTag? { self.message.map { EAMessageFieldTag(blockId: $0.spec.id) } }
    func focus() {
        guard let editor = self.message, editor.window != nil, UIApplication.shared.applicationState == .active,
              let range = editor.spec.takeSelection() else { return }
        editor.selectedRange = eaEditorClampedSelection(range, textLength: editor.textStorage.length)
        editor.becomeFirstResponder()
    }
    func selectAll() { self.message?.selectAll(nil) }
    private let card = UIView()
    private let icon = UIImageView()
    private var controls: [UIView] = []
    private var message: EASentenceTextView?
    private var reorderFrame = CGRect.zero

    init() {
        super.init(layerBacked: false)
        self.view.addSubview(self.card)
        self.card.layer.cornerRadius = 18
        self.card.addSubview(self.icon)
        self.icon.contentMode = .scaleAspectFit
    }

    func layoutItem(_ item: EASentenceItem, _ params: ListViewItemLayoutParams, apply: Bool) -> ListViewItemNodeLayout {
        let left = params.leftInset + 16 + 12 * CGFloat(min(item.depth, 6))
        let width = max(70, params.width - left - params.rightInset - 16)
        let font = Font.medium(item.data.fontSize.itemListBaseFontSize)
        let lineHeight = max(44, ceil(font.lineHeight) + 12)
        let inset: CGFloat = item.icon == nil ? 0 : 14
        let color = item.data.theme.list.itemAccentColor
        var y: CGFloat = 6
        var hasMessage = false
        if apply {
            self.controls.forEach { $0.removeFromSuperview() }
            self.controls.removeAll(keepingCapacity: true)
            self.card.backgroundColor = item.icon == nil ? .clear : item.data.theme.list.itemBlocksBackgroundColor
            self.icon.image = item.icon.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)) }
            self.icon.tintColor = item.icon == "message.fill" ? .systemGreen : color
            self.icon.frame = CGRect(x: inset, y: y, width: 23, height: lineHeight)
            self.reorderFrame = .zero
        }
        func add(_ control: UIView, frame: CGRect) {
            control.frame = frame
            self.card.addSubview(control)
            self.controls.append(control)
        }
        func symbolButton(_ name: String, _ label: String, _ action: @escaping () -> Void) -> EASentenceButton {
            let button = EASentenceButton(frame: .zero)
            button.setImage(UIImage(systemName: name), for: .normal)
            button.tintColor = color
            button.accessibilityLabel = label
            button.perform = action
            return button
        }
        for (lineIndex, parts) in item.lines.enumerated() {
            if lineIndex != 0 {
                if apply {
                    let separator = UIView()
                    separator.backgroundColor = item.data.theme.list.itemBlocksSeparatorColor
                    add(separator, frame: CGRect(x: 0, y: y, width: width, height: UIScreenPixel))
                }
                y += 3
            }
            var x = lineIndex == 0 && item.icon != nil ? inset + 30 : inset
            let limit = max(inset + 36, width - inset - ((lineIndex == 0 && item.trailing != nil) ? 30 : 0))
            var occupied = false
            var rowHeight = lineHeight
            for part in parts {
                let title: String
                let padding: CGFloat
                switch part {
                case let .words(text, _): title = text; padding = 0
                case let .chip(text, _): title = text; padding = 12
                case let .command(_, text, _): title = text; padding = 42
                case .symbol: title = ""; padding = 38
                case let .message(spec):
                    title = eaMessageDisplayTitle(spec.value, session: spec.session, empty: spec.placeholder)
                    padding = 21
                }
                let activeEditor: EASentenceTextView?
                if case let .message(spec) = part, let editor = self.message, editor.spec.id == spec.id, editor.isFirstResponder {
                    activeEditor = editor
                } else {
                    activeEditor = nil
                }
                let natural = activeEditor == nil ? ceil((title as NSString).size(withAttributes: [.font: font]).width) + padding : limit - inset
                if occupied && x + natural > limit + 0.5 {
                    x = inset
                    y += rowHeight
                    rowHeight = lineHeight
                }
                let w = min(max(24, natural), max(20, limit - x))
                let contentWidth = max(12, w - padding)
                let measured = (title as NSString).boundingRect(with: CGSize(width: contentWidth, height: font.lineHeight * 4), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil).height
                let textHeight = activeEditor.map { CGFloat($0.visibleLines) * font.lineHeight } ?? measured
                let h = max(lineHeight, ceil(min(textHeight, font.lineHeight * 4)) + 12)
                rowHeight = max(rowHeight, h)
                let frame = CGRect(x: x, y: y, width: w, height: h)
                if apply {
                    switch part {
                    case let .words(text, action):
                        if let action {
                            let button = EASentenceButton(frame: .zero)
                            button.perform = action; button.titleLabel?.font = font
                            button.setTitle(text, for: .normal); button.setTitleColor(item.data.theme.list.itemPrimaryTextColor, for: .normal)
                            button.titleLabel?.numberOfLines = 4; button.titleLabel?.lineBreakMode = .byWordWrapping
                            add(button, frame: frame)
                        } else {
                            let label = UILabel()
                            label.numberOfLines = 4; label.text = text; label.font = font; label.textColor = item.data.theme.list.itemPrimaryTextColor
                            add(label, frame: frame)
                        }
                    case let .chip(text, action):
                        let button = EASentenceButton(frame: .zero)
                        button.perform = action; button.titleLabel?.font = font; button.setTitle(text, for: .normal)
                        button.setTitleColor(color, for: .normal); button.backgroundColor = color.withAlphaComponent(0.11)
                        button.titleLabel?.numberOfLines = 4; button.titleLabel?.lineBreakMode = .byWordWrapping; button.layer.cornerRadius = 7
                        add(button, frame: frame.insetBy(dx: 0, dy: 3))
                    case let .symbol(name, label, action):
                        add(symbolButton(name, label, action), frame: frame)
                    case let .command(name, title, action):
                        let button = symbolButton(name, title, action)
                        let symbol = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
                        button.setImage(symbol, for: .normal)
                        button.setTitle(" " + title, for: .normal)
                        button.setTitleColor(color, for: .normal)
                        button.titleLabel?.font = font
                        button.titleLabel?.numberOfLines = 4
                        button.titleLabel?.lineBreakMode = .byWordWrapping
                        button.backgroundColor = color.withAlphaComponent(0.1)
                        button.layer.cornerRadius = min(18, frame.height / 2)
                        add(button, frame: frame)
                    case let .message(spec):
                        hasMessage = true
                        let editor: EASentenceTextView
                        if let current = self.message, current.spec.id == spec.id { editor = current }
                        else {
                            self.message?.removeFromSuperview()
                            editor = EASentenceTextView(spec: spec)
                            self.card.addSubview(editor); self.message = editor
                        }
                        editor.configure(spec, data: item.data, font: font)
                        editor.frame = frame.insetBy(dx: 0, dy: 2)
                    }
                }
                x += w + 5
                occupied = true
            }
            y += rowHeight + 3
        }
        if apply {
            if !hasMessage { self.message?.removeFromSuperview(); self.message = nil }
            if case let .symbol(name, label, action)? = item.trailing {
                let frame = CGRect(x: width - 41, y: 5, width: 39, height: lineHeight)
                add(symbolButton(name, label, action), frame: frame)
                if item.reorderable { self.reorderFrame = frame.offsetBy(dx: left, dy: 5) }
            }
            self.card.frame = CGRect(x: left, y: 5, width: width, height: y + 4)
        }
        return ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: y + 14), insets: .zero)
    }
    override func isReorderable(at point: CGPoint) -> Bool { self.reorderFrame.contains(point) }
}

private final class EASentenceTextView: UITextView, UITextViewDelegate, UIGestureRecognizerDelegate {
    private(set) var spec: EASentenceMessage
    private let hint = UILabel()
    private var rendered: EAExpression?
    private var ink: UIColor?
    private var accent: UIColor?
    private var renderedFont: UIFont?
    private var hasUncommittedComposition = false
    private(set) var visibleLines = 1
    private var measuredWidth: CGFloat = 0

    init(spec: EASentenceMessage) {
        self.spec = spec
        super.init(frame: .zero, textContainer: nil)
        self.delegate = self
        self.textContainer.lineFragmentPadding = 0
        self.clipsToBounds = true; self.layer.cornerRadius = 7
        self.textContainerInset = UIEdgeInsets(top: 5, left: 5, bottom: 3, right: 5)
        self.hint.isUserInteractionEnabled = false
        self.addSubview(self.hint)
        let accessory = UIToolbar()
        accessory.sizeToFit()
        accessory.items = [UIBarButtonItem(title: spec.variableTitle, style: .plain, target: self, action: #selector(selectVariable)),
                           UIBarButtonItem(title: spec.askTitle, style: .plain, target: self, action: #selector(askEachTime)),
                           UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
                           UIBarButtonItem(title: spec.doneTitle, style: .plain, target: self, action: #selector(finish))]
        self.inputAccessoryView = accessory
        let tap = UITapGestureRecognizer(target: self, action: #selector(self.editToken(_:)))
        tap.cancelsTouchesInView = false; tap.delegate = self
        self.addGestureRecognizer(tap)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        self.hint.frame = self.bounds.insetBy(dx: 5, dy: 0)
        if self.isFirstResponder, self.bounds.width != self.measuredWidth {
            self.measuredWidth = self.bounds.width
            DispatchQueue.main.async { [weak self] in self?.updateVisibleLines() }
        }
    }
    func configure(_ spec: EASentenceMessage, data: ItemListPresentationData, font: UIFont) {
        self.spec = spec
        let color = data.theme.list.itemPrimaryTextColor
        let accent = data.theme.list.itemAccentColor
        let value = spec.value
        if self.markedTextRange == nil {
            if self.rendered != value || self.ink != color || self.accent != accent || self.renderedFont != font {
                let range = self.selectedRange
                self.attributedText = eaAttributedMessage(value, session: spec.session, font: font, color: color, accent: accent)
                self.selectedRange = eaEditorClampedSelection(range, textLength: self.textStorage.length)
                self.rendered = value
                self.ink = color
                self.accent = accent
                self.renderedFont = font
                self.typingAttributes = [.font: font, .foregroundColor: color]
            }
        }
        self.tintColor = accent
        self.accessibilityLabel = spec.placeholder
        self.backgroundColor = accent.withAlphaComponent(0.08)
        self.hint.text = spec.placeholder; self.hint.font = font; self.hint.textColor = data.theme.list.itemSecondaryTextColor
        self.hint.isHidden = self.textStorage.length > 0
    }
    func textViewDidBeginEditing(_ textView: UITextView) {
        NotificationCenter.default.addObserver(self, selector: #selector(self.applicationWillResignActive(_:)), name: UIApplication.willResignActiveNotification, object: nil)
        self.spec.refresh()
    }

    func textViewDidChange(_ textView: UITextView) {
        self.hint.isHidden = self.textStorage.length > 0
        self.hasUncommittedComposition = self.markedTextRange != nil
        guard !self.hasUncommittedComposition else { return }
        let value = eaMessageExpression(self.textStorage, session: self.spec.session)
        self.rendered = value
        self.spec.session.typeMessage(value, in: self.spec.id, errorChanged: self.spec.refresh)
        self.updateVisibleLines()
    }

    private func updateVisibleLines() {
        guard self.isFirstResponder, let font = self.renderedFont, self.bounds.width > 0 else { return }
        let height = self.sizeThatFits(CGSize(width: self.bounds.width, height: .greatestFiniteMagnitude)).height
        let lines = min(4, max(1, Int(ceil((height - self.textContainerInset.top - self.textContainerInset.bottom) / font.lineHeight))))
        if lines != self.visibleLines {
            self.visibleLines = lines
            self.spec.refresh()
        }
    }

    @objc private func applicationWillResignActive(_ notification: Notification) {
        self.flushText()
    }

    private func flushText() {
        if self.hasUncommittedComposition {
            self.unmarkText()
            self.textViewDidChange(self)
        }
        self.spec.session.finishInlineEditing(blockId: self.spec.id)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        NotificationCenter.default.removeObserver(self, name: UIApplication.willResignActiveNotification, object: nil)
        self.flushText()
        self.spec.refresh()
    }
    @objc private func finish() { self.resignFirstResponder() }
    @objc private func selectVariable() {
        self.flushText()
        let insert = self.replacement(at: self.selectedRange)
        self.resignFirstResponder()
        let spec = self.spec
        spec.pick { value in
            if let result = insert(value) { spec.changed(result, resumeEditing: true) }
        }
    }
    @objc private func askEachTime() {
        self.flushText()
        let insert = self.replacement(at: self.selectedRange)
        self.resignFirstResponder()
        self.spec.ask(insert)
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    @objc private func editToken(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: self)
        let location = CGPoint(x: point.x - self.textContainerInset.left, y: point.y - self.textContainerInset.top)
        let manager = self.layoutManager
        let glyph = manager.glyphIndex(for: location, in: self.textContainer)
        guard glyph < manager.numberOfGlyphs, manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: self.textContainer).contains(location) else { return }
        let index = manager.characterIndexForGlyph(at: glyph)
        guard index < self.textStorage.length, let token = self.textStorage.attribute(.attachment, at: index, effectiveRange: nil) as? EAVariableAttachment else { return }
        guard self.markedTextRange == nil else { return }
        let update = self.replacement(at: NSRange(location: index, length: 1))
        let resumeEditing = self.isFirstResponder
        self.resignFirstResponder()
        let spec = self.spec
        spec.edit(token.expression) { value in
            if let result = update(value) { spec.changed(result, resumeEditing: resumeEditing) }
        }
    }

    // The controller above the list can outlive its source cell.
    private func replacement(at selectedRange: NSRange) -> (EAExpression) -> (text: EAExpression, caret: Int)? {
        let spec = self.spec
        let working = NSMutableAttributedString(attributedString: self.textStorage)
        let font = self.hint.font ?? UIFont.preferredFont(forTextStyle: .body)
        let ink = self.ink ?? UIColor.label
        let accent = self.tintColor ?? UIColor.systemBlue
        var range = eaEditorClampedSelection(selectedRange, textLength: working.length)
        var original = spec.value
        return { [weak self] value in
            guard spec.session.block(spec.id) != nil, spec.value == original else { return nil }
            let token = eaAttributedMessage(value, session: spec.session, font: font, color: ink, accent: accent)
            working.replaceCharacters(in: range, with: token)
            range.length = token.length
            let expression = eaMessageExpression(working, session: spec.session)
            original = expression
            if let self, self.spec.id == spec.id {
                self.attributedText = working
                self.rendered = expression
                self.selectedRange = NSRange(location: NSMaxRange(range), length: 0)
                self.hint.isHidden = working.length > 0
            }
            return (expression, NSMaxRange(range))
        }
    }
}
