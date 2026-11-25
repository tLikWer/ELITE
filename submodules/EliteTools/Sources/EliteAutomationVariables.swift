import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import EliteAutomation

func eaVariableExpression(_ id: String) -> EAExpression {
    if ["currentTime", "currentDate", "weekday", "lastResult", "loop.index", "loop.item", "anonymous"].contains(id) || id.hasPrefix("elite.") { return .variable(id) }
    return .event(id)
}

final class EliteAutomationExpressionController: EliteListController {
    private let session: EliteAutomationEditorSession
    private var value: EAExpression
    private let types: [EAValueType]
    private let literalOnly: Bool
    private let updated: (EAExpression) -> Void
    init(context: AccountContext, session: EliteAutomationEditorSession, title: String, value: EAExpression, types: [EAValueType], literalOnly: Bool = false, updated: @escaping (EAExpression) -> Void) {
        self.session = session; self.value = value; self.types = types; self.literalOnly = literalOnly; self.updated = updated
        super.init(context: context, title: title)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func set(_ value: EAExpression) { self.value = value; self.updated(value); self.reloadEntries() }
    private func accepts(_ type: EAValueType) -> Bool { self.types.contains(.any) || self.types.contains(type) }
    override func sections() -> [[EliteRow]] {
        var rows: [EliteRow] = []
        if self.accepts(.text) {
            rows.append(.action(self.literalOnly ? self.l("Текст", "Text") : self.l("Текст с переменными", "Text with Variables"), "", { [weak self] in
                guard let self else { return }
                if self.literalOnly {
                    let text: String
                    if case let .literal(.text(value)) = self.value { text = value } else { text = "" }
                    eliteAutomationEditText(self, context: self.context, title: self.l("Текст", "Text"), value: text) { [weak self] in self?.set(.literal(.text($0))) }
                } else { self.push(EliteAutomationTextController(context: self.context, session: self.session, expression: self.value) { [weak self] value in self?.set(value) }) }
            }))
        }
        if self.accepts(.number) || self.accepts(.duration) {
            rows.append(.action(self.l("Число", "Number"), "", { [weak self] in
                guard let self else { return }
                let initial: String
                if case let .literal(value) = self.value { initial = value.number.map { eaValueTitle(.number($0)) } ?? "0" } else { initial = "0" }
                eliteAutomationEditText(self, context: self.context, title: self.l("Число", "Number"), value: initial) { [weak self] text in
                    guard let self else { return }
                    guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else { eliteAlert(self, context: self.context, title: self.l("Введите число", "Enter a number"), text: ""); return }
                    self.set(.literal(.number(value)))
                }
            }))
        }
        if self.accepts(.boolean) { rows += [.action(self.l("Да", "True"), "", { [weak self] in self?.set(.literal(.bool(true))) }), .action(self.l("Нет", "False"), "", { [weak self] in self?.set(.literal(.bool(false))) })] }
        if self.accepts(.date) || self.accepts(.time) {
            rows.append(.action(self.l("Дата и время", "Date and Time"), "", { [weak self] in
                guard let self else { return }
                let date: Date
                if case let .literal(.date(value)) = self.value { date = Date(timeIntervalSince1970: value) } else { date = Date() }
                self.push(EliteAutomationDateController(context: self.context, date: date) { [weak self] in self?.set(.literal(.date($0.timeIntervalSince1970))) })
            }))
        }
        if self.accepts(.chat) || self.accepts(.user) {
            rows.append(.action(self.l("Выбрать чат или человека", "Select a Chat or Person"), "", { [weak self] in
                guard let self else { return }
                eliteAutomationSelectPeer(self, context: self.context) { [weak self] peer in guard let self else { return }; self.set(.literal(.reference(type: self.types == [.user] ? .user : .chat, id: String(peer.id.toInt64())))) }
            }))
        }
        if self.accepts(.color) { rows.append(.action(self.l("Цвет", "Color"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationColorController(context: self.context, color: 0x2481cc) { [weak self] in self?.set(.literal(.reference(type: .color, id: eaColorText($0)))) }) })) }
        if self.accepts(.icon) { rows.append(.action(self.l("Значок", "Icon"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationIconController(context: self.context) { [weak self] in self?.set(.literal(.reference(type: .icon, id: $0))) }) })) }
        if self.accepts(.list) { rows.append(.action(self.l("Список значений", "List of Values"), "", { [weak self] in
            guard let self else { return }
            let values: [EAValue]
            if case let .literal(.list(current)) = self.value { values = current } else { values = [] }
            self.push(EliteAutomationValueListController(context: self.context, session: self.session, values: values) { [weak self] in self?.set(.literal(.list($0))) })
        })) }
        var result: [[EliteRow]] = [[.info(eaExpressionTitle(self.value, registry: self.session.registry)), .info(self.preview())], rows]
        if !self.literalOnly { result.append([
            .action(self.l("Magic Variable", "Magic Variable"), "", { [weak self] in guard let self else { return }; self.push(EliteAutomationVariablePicker(context: self.context, session: self.session, types: self.types) { [weak self] in self?.set($0) }) }),
            .action(self.l("Преобразовать значение", "Transform Value"), "", { [weak self] in self?.addTransformation() })]) }
        if case let .transform(input, id, arguments) = self.value, let descriptor = self.session.registry.descriptor(id: id) {
            result.append([.header(descriptor.title), .action(self.l("Исходное значение", "Input Value"), eaExpressionTitle(input, registry: self.session.registry), { [weak self] in
                guard let self else { return }
                self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("Исходное значение", "Input Value"), value: input, types: [.any]) { [weak self] value in self?.set(.transform(value, id, arguments)) })
            })] + descriptor.parameters.enumerated().map { index, parameter in
                .action(parameter.title, index < arguments.count ? eaExpressionTitle(arguments[index], registry: self.session.registry) : eaValueTitle(parameter.defaultValue), { [weak self] in
                    guard let self else { return }
                    let value = index < arguments.count ? arguments[index] : .literal(parameter.defaultValue)
                    let update: (EAExpression) -> Void = { [weak self] value in var values = arguments; while values.count <= index { values.append(.literal(.null)) }; values[index] = value; self?.set(.transform(input, id, values)) }
                    if id == "date.add" {
                        self.choices(self.l("Прибавить время", "Add Time"), labels: [self.l("1 минута", "1 Minute"), self.l("15 минут", "15 Minutes"), self.l("1 час", "1 Hour"), self.l("2 часа", "2 Hours"), self.l("1 день", "1 Day"), self.l("Другое значение", "Custom Value")]) { [weak self] choice in
                            guard let self else { return }
                            if choice < 5 { update(.literal(.number([60, 900, 3600, 7200, 86400][choice]))) }
                            else { self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: parameter.title, value: value, types: parameter.types, updated: update)) }
                        }
                    } else if id == "list.filter" && parameter.id == "operation" {
                        self.choices(self.l("Сравнение", "Comparison"), labels: [self.l("Равно", "Equals"), self.l("Не равно", "Does Not Equal"), self.l("Содержит", "Contains"), self.l("Не содержит", "Does Not Contain")]) { update(.literal(.text(["equal", "notEqual", "contains", "notContains"][$0]))) }
                    } else if id == "date.format" {
                        let formats = ["HH:mm", "HH:mm:ss", "dd.MM.yyyy", "EEEE", "d MMMM", "yyyy-MM-dd HH:mm"]
                        self.choices(self.l("Формат", "Format"), labels: formats.map { let formatter = DateFormatter(); formatter.dateFormat = $0; return formatter.string(from: Date()) }) { update(.literal(.text(formats[$0]))) }
                    } else { self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: parameter.title, value: value, types: parameter.types, updated: update)) }
                })
            } + [.action(self.l("Убрать преобразование", "Remove Transformation"), "", { [weak self] in self?.set(input) })])
        }
        return result
    }
    private func preview() -> String {
        let event = self.context.engine.automations.event(kind: "manual", values: ["text": .text(self.l("Привет", "Hello")), "firstName": .text(self.l("Анна", "Anna")), "chatType": .text("private")])
        var variables = self.session.store.snapshot().variables
        variables["anonymous"] = .bool(self.context.account.network.eliteSettings.isEnabled)
        do { return self.l("Предпросмотр: ", "Preview: ") + eaValueTitle(try EAEvaluator(registry: self.session.registry).evaluate(self.value, context: .init(accountId: event.accountId, event: event, variables: variables))) }
        catch { return error.localizedDescription }
    }
    private func addTransformation() {
        self.push(EliteAutomationCatalogController(context: self.context, store: self.session.store, kind: .transformation, inputType: eaExpressionType(self.value, session: self.session)) { [weak self] descriptor in
            guard let self else { return }
            self.set(.transform(self.value, descriptor.id, descriptor.parameters.map { .literal($0.defaultValue) }))
        })
    }
}

final class EliteAutomationVariablePicker: EliteListController {
    private let session: EliteAutomationEditorSession
    private let types: [EAValueType]
    private let selected: (EAExpression) -> Void
    private var query = ""
    init(context: AccountContext, session: EliteAutomationEditorSession, types: [EAValueType], selected: @escaping (EAExpression) -> Void) {
        self.session = session; self.types = types; self.selected = selected
        super.init(context: context, title: "Magic Variables")
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func choose(_ expression: EAExpression) { self.selected(expression); (self.navigationController as? NavigationController)?.filterController(self, animated: true) }
    override func sections() -> [[EliteRow]] {
        let descriptors = self.session.registry.components(kind: .variable).filter { (self.types.contains(.any) || self.types.contains($0.output) || $0.output == .any) && (self.query.isEmpty || $0.title.localizedCaseInsensitiveContains(self.query)) }
        let variables = self.session.store.snapshot().variables.filter { !$0.key.hasPrefix("system.") && !$0.key.hasPrefix("__") && (self.query.isEmpty || $0.key.localizedCaseInsensitiveContains(self.query)) }
        var result: [[EliteRow]] = [[.input(self.l("Поиск переменных", "Search variables"), self.query, { [weak self] in self?.query = $0; self?.reloadEntries() })],
            [.header(self.l("Событие и приложение", "Event and App"))] + descriptors.map { descriptor in .action(descriptor.title, descriptor.output.rawValue.capitalized, { [weak self] in self?.choose(eaVariableExpression(descriptor.id)) }) },
            [.header(self.l("Ваши переменные", "Your Variables"))] + variables.keys.sorted().map { name in .action(name, eaValueTitle(variables[name]!), { [weak self] in self?.choose(.variable(name)) }) },
            [.action(self.l("Переменная запуска или чата", "Run or Chat Variable"), "", { [weak self] in
                guard let self else { return }
                eliteAutomationEditText(self, context: self.context, title: self.l("Имя переменной", "Variable Name"), value: "") { [weak self] name in guard !name.isEmpty else { return }; self?.choose(.variable(name)) }
            })]]
        var blocks: [EABlock] = []
        func visit(_ values: [EABlock]) { for value in values { blocks.append(value); visit(value.children); visit(value.otherwise) } }
        visit(self.session.document.blocks)
        var names: [String: String] = [:]
        for block in blocks {
            if block.kind == .setVariable, case let .literal(.text(name)) = block.parameters["name"] {
                let chat: Bool
                if case .literal(.text("chat")) = block.parameters["scope"] { chat = true } else { chat = false }
                names[chat ? "chat." + name : name] = name + (chat ? self.l(" · этот чат", " · this chat") : "")
            }
            if block.kind == .forEach, case let .literal(.text(name)) = block.parameters["item"] { names[name] = name }
        }
        for variables in self.session.store.snapshot().chatVariables.values { for name in variables.keys { names["chat." + name] = name + self.l(" · этот чат", " · this chat") } }
        if !names.isEmpty { result.append([.header(self.l("Переменные сценария и чатов", "Workflow and Chat Variables"))] + names.keys.sorted().filter { self.query.isEmpty || names[$0]!.localizedCaseInsensitiveContains(self.query) }.map { name in .action(names[name]!, "", { [weak self] in self?.choose(.variable(name)) }) }) }
        if !blocks.isEmpty { result.append([.header(self.l("Результаты действий", "Action Results"))] + blocks.map { block in .action(eaBlockTitle(block, context: self.context, registry: self.session.registry), "", { [weak self] in self?.choose(.result(block.id)) }) }) }
        return result
    }
}

private final class EliteAutomationValueListController: EliteListController {
    private let session: EliteAutomationEditorSession
    private var values: [EAValue]
    private let updated: ([EAValue]) -> Void
    init(context: AccountContext, session: EliteAutomationEditorSession, values: [EAValue], updated: @escaping ([EAValue]) -> Void) {
        self.session = session; self.values = values; self.updated = updated
        super.init(context: context, title: eliteText(context, "Список", "List"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func sections() -> [[EliteRow]] {
        [self.values.enumerated().map { index, value in .action(eaValueTitle(value), "", { [weak self] in
            guard let self else { return }
            self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: self.l("Элемент", "Item"), value: .literal(value), types: [.any], literalOnly: true) { [weak self] expression in
                guard let self, case let .literal(value) = expression, self.values.indices.contains(index) else { return }
                self.values[index] = value; self.updated(self.values); self.reloadEntries()
            })
        }) }, [.action(self.l("Добавить элемент", "Add Item"), "", { [weak self] in guard let self else { return }; self.values.append(.text("")); self.updated(self.values); self.reloadEntries() }),
            .action(self.l("Удалить элемент", "Remove Item"), "", { [weak self] in guard let self else { return }; self.choices(self.l("Удалить элемент", "Remove Item"), labels: self.values.map(eaValueTitle)) { [weak self] index in guard let self else { return }; self.values.remove(at: index); self.updated(self.values); self.reloadEntries() } })]]
    }
}

final class EliteAutomationVariablesController: EliteListController {
    private let store: EAStore
    init(context: AccountContext, store: EAStore) { self.store = store; super.init(context: context, title: eliteText(context, "Переменные аккаунта", "Account Variables")) }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Создать", "Create")), style: .bold, enabled: true, action: { [weak self] in
            guard let self else { return }
            eliteAutomationEditText(self, context: self.context, title: self.l("Имя переменной", "Variable Name"), value: "") { [weak self] name in
                guard let self, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !name.hasPrefix("system."), !name.hasPrefix("__") else { return }
                self.update(name: name, value: .text(""))
            }
        })
    }
    override func sections() -> [[EliteRow]] {
        let values = self.store.snapshot().variables.filter { !$0.key.hasPrefix("system.") && !$0.key.hasPrefix("__") }
        return [[.info(self.l("Значения сохраняются на устройстве отдельно для этого аккаунта.", "Values stay on this device, separately for this account."))], values.keys.sorted().map { name in .action(name, eaValueTitle(values[name]!), { [weak self] in
            guard let self else { return }
            let session = EliteAutomationEditorSession(context: self.context, store: self.store, document: EAAutomation(name: "Variables"))
            self.push(EliteAutomationExpressionController(context: self.context, session: session, title: name, value: .literal(values[name]!), types: [.any]) { [weak self] expression in
                guard let self else { return }
                let event = self.context.engine.automations.event(kind: "manual")
                do { self.update(name: name, value: try EAEvaluator(registry: session.registry).evaluate(expression, context: .init(accountId: event.accountId, event: event, variables: self.store.snapshot().variables))) }
                catch { eliteAlert(self, context: self.context, title: self.l("Не удалось вычислить значение", "Could not evaluate value"), text: error.localizedDescription) }
            })
        }) }, [.action(self.l("Удалить переменную", "Delete Variable"), "", { [weak self] in
            guard let self else { return }; let names = values.keys.sorted()
            self.choices(self.l("Удалить переменную", "Delete Variable"), labels: names) { [weak self] index in self?.update(name: names[index], value: nil) }
        })]]
    }
    private func update(name: String, value: EAValue?) {
        do { try self.store.update { $0.variables[name] = value }; self.context.engine.automations.dispatch(kind: "variable.changed", values: ["variable.name": .text(name), "variable.value": value ?? .null]); self.reloadEntries() }
        catch { eliteAlert(self, context: self.context, title: self.l("Ошибка сохранения", "Save failed"), text: error.localizedDescription) }
    }
}

private final class EAVariableAttachment: NSTextAttachment {
    let expression: EAExpression
    init(expression: EAExpression, title: String, color: UIColor) {
        self.expression = expression
        super.init(data: nil, ofType: nil)
        let title = String(title.prefix(70))
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: color]
        let size = (title as NSString).size(withAttributes: attributes)
        self.image = UIGraphicsImageRenderer(size: CGSize(width: ceil(size.width) + 14, height: 27)).image { _ in
            color.withAlphaComponent(0.14).setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: ceil(size.width) + 14, height: 27), cornerRadius: 7).fill()
            (title as NSString).draw(at: CGPoint(x: 7, y: 4), withAttributes: attributes)
        }
        self.bounds = CGRect(x: 0, y: -6, width: ceil(size.width) + 14, height: 27)
    }
    required init?(coder: NSCoder) { return nil }
}

/// Text remains editable prose; variable attachments carry typed expressions rather than template code.
final class EliteAutomationTextController: ViewController, UITextViewDelegate, UIGestureRecognizerDelegate {
    private let context: AccountContext
    private let session: EliteAutomationEditorSession
    private let updated: (EAExpression) -> Void
    private let editor = UITextView()
    private let initial: EAExpression
    private var presentationDisposable: Disposable?
    init(context: AccountContext, session: EliteAutomationEditorSession, expression: EAExpression, updated: @escaping (EAExpression) -> Void) {
        self.context = context; self.session = session
        if case .literal(.null) = expression { self.initial = .literal(.text("")) } else { self.initial = expression }
        self.updated = updated
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: context.sharedContext.currentPresentationData.with { $0 }))
        self.title = eliteText(context, "Текст сообщения", "Message Text")
        self.navigationItem.rightBarButtonItems = [UIBarButtonItem(title: eliteText(context, "Готово", "Done"), style: .done, target: self, action: #selector(done)), UIBarButtonItem(title: "+ Variable", style: .plain, target: self, action: #selector(addVariable))]
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.presentationDisposable?.dispose() }
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode(); self.displayNodeDidLoad()
        self.editor.delegate = self
        self.editor.font = .preferredFont(forTextStyle: .body)
        self.editor.adjustsFontForContentSizeCategory = true
        self.editor.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        self.editor.attributedText = self.render(self.initial)
        let tokenTap = UITapGestureRecognizer(target: self, action: #selector(tokenTapped(_:)))
        tokenTap.cancelsTouchesInView = false
        tokenTap.delegate = self
        self.editor.addGestureRecognizer(tokenTap)
        self.view.addSubview(self.editor)
        self.presentationDisposable = (self.context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            self.editor.backgroundColor = data.theme.list.itemBlocksBackgroundColor
            let selection = self.editor.selectedRange
            self.editor.attributedText = self.render(self.expression())
            self.editor.selectedRange = NSRange(location: min(selection.location, self.editor.textStorage.length), length: 0)
            self.editor.textColor = data.theme.list.itemPrimaryTextColor
            self.editor.tintColor = data.theme.list.itemAccentColor
            self.editor.keyboardAppearance = data.theme.overallDarkAppearance ? .dark : .light
            self.displayNode.backgroundColor = data.theme.list.itemBlocksBackgroundColor
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: data), transition: .immediate)
        })
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.editor.frame = CGRect(x: 0, y: top, width: layout.size.width, height: max(0, layout.size.height - top - layout.insets(options: [.input]).bottom))
    }
    private func render(_ value: EAExpression) -> NSAttributedString {
        if case let .literal(.text(text)) = value { return NSAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)]) }
        if case let .interpolate(parts) = value { let output = NSMutableAttributedString(string: ""); for part in parts { output.append(self.render(part)) }; return output }
        let color = self.context.sharedContext.currentPresentationData.with { $0.theme.list.itemAccentColor }
        return NSAttributedString(attachment: EAVariableAttachment(expression: value, title: eaExpressionTitle(value, registry: self.session.registry), color: color))
    }
    private func expression() -> EAExpression {
        let text = self.editor.attributedText ?? NSAttributedString(string: "")
        var parts: [EAExpression] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { attachment, range, _ in
            if let attachment = attachment as? EAVariableAttachment { parts.append(attachment.expression) }
            else { parts.append(.literal(.text((text.string as NSString).substring(with: range)))) }
        }
        return parts.count == 1 ? parts[0] : .interpolate(parts)
    }
    func textViewDidChange(_ textView: UITextView) { self.updated(self.expression()) }
    @objc private func done() { self.updated(self.expression()); (self.navigationController as? NavigationController)?.filterController(self, animated: true) }
    @objc private func addVariable() {
        let selection = self.editor.selectedRange
        self.editor.resignFirstResponder()
        self.push(EliteAutomationVariablePicker(context: self.context, session: self.session, types: [.any]) { [weak self] value in
            guard let self else { return }
            self.editor.textStorage.replaceCharacters(in: selection, with: self.render(value))
            self.updated(self.expression())
        })
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    @objc private func tokenTapped(_ recognizer: UITapGestureRecognizer) {
        var point = recognizer.location(in: self.editor)
        point.x -= self.editor.textContainerInset.left
        point.y -= self.editor.textContainerInset.top
        let manager = self.editor.layoutManager
        let glyph = manager.glyphIndex(for: point, in: self.editor.textContainer)
        guard glyph < manager.numberOfGlyphs,
              manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: self.editor.textContainer).contains(point) else { return }
        let index = manager.characterIndexForGlyph(at: glyph)
        guard index < self.editor.textStorage.length,
              let attachment = self.editor.textStorage.attribute(.attachment, at: index, effectiveRange: nil) as? EAVariableAttachment else { return }
        self.editor.resignFirstResponder()
        var editRange = NSRange(location: index, length: 1)
        self.push(EliteAutomationExpressionController(context: self.context, session: self.session, title: "Magic Variable", value: attachment.expression, types: [.any]) { [weak self] value in
            guard let self, NSMaxRange(editRange) <= self.editor.textStorage.length else { return }
            let rendered = self.render(value)
            self.editor.textStorage.replaceCharacters(in: editRange, with: rendered)
            editRange.length = rendered.length
            self.updated(self.expression())
        })
    }
}
