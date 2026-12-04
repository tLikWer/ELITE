import Foundation

public enum EAComponentKind: String, Codable, CaseIterable { case action, trigger, variable, transformation, condition }
public enum EAAvailability: String, Codable, CaseIterable { case foreground, backgroundWhenAllowed, notificationExtension, requiresApp, userInteraction }
public struct EAParameterDescriptor: Codable, Equatable {
    public var id: String
    public var title: String
    public var types: [EAValueType]
    public var defaultValue: EAValue
    public var required: Bool
    public init(id: String, title: String, types: [EAValueType], defaultValue: EAValue = .null, required: Bool = true) { self.id = id; self.title = title; self.types = types; self.defaultValue = defaultValue; self.required = required }
}
public struct EAComponentDescriptor: Codable, Equatable {
    public var id: String
    public var title: String
    public var category: String
    public var kind: EAComponentKind
    public var parameters: [EAParameterDescriptor]
    public var output: EAValueType
    public var inputTypes: [EAValueType]
    public var availability: [EAAvailability]
    public var permissions: Set<String>
    public init(id: String, title: String, category: String, kind: EAComponentKind, parameters: [EAParameterDescriptor] = [], output: EAValueType = .any, availability: [EAAvailability] = [.foreground], permissions: Set<String> = [], inputTypes: [EAValueType] = [.any]) {
        self.id = id; self.title = title; self.category = category; self.kind = kind; self.parameters = parameters; self.output = output; self.availability = availability; self.permissions = permissions; self.inputTypes = inputTypes
    }
}
public struct EAValidationIssue: Equatable {
    public enum Severity { case error, warning }
    public let severity: Severity
    public let message: String
    public let path: String
    public init(severity: Severity, message: String, path: String) { self.severity = severity; self.message = message; self.path = path }
}
public extension EAComponentDescriptor {
    /// Registered by hosts that can present and cancel an interactive text field.
    static var askForText: EAComponentDescriptor {
        EAComponentDescriptor(id: "local.askText", title: "Ask for Text", category: "Device", kind: .action,
            parameters: [.init(id: "text", title: "Question", types: [.text], defaultValue: .text("Enter text")),
                         .init(id: "previewResult", title: "Test Answer", types: [.text], defaultValue: .text("Example answer"))],
            output: .text, availability: [.foreground, .userInteraction])
    }
}

public enum EAError: Error, LocalizedError, Equatable {
    case invalid(String), unavailable(String), permission(String), limit(String), cancelled, expired, duplicate, storage(String), floodWait(Double)
    public var errorDescription: String? {
        switch self { case let .invalid(value), let .unavailable(value), let .permission(value), let .limit(value), let .storage(value): return value; case .cancelled: return "Execution cancelled"; case .expired: return "The event is too old to run safely"; case .duplicate: return "This event or operation was already handled"; case let .floodWait(value): return "Telegram requires waiting \(Int(value)) seconds" }
    }
}

/// Metadata and implementations share IDs. Registering a component immediately makes it discoverable by every editor.
public final class EARegistry {
    private let lock = NSRecursiveLock()
    private var descriptors: [String: EAComponentDescriptor] = [:]
    private var transformations: [String: (EAValue, [EAValue]) throws -> EAValue] = [:]
    public typealias PreviewAction = ([String: EAValue], inout EAExecutionContext) throws -> EAValue
    private var previewActions: [String: PreviewAction] = [:]
    private var parameterValidators: [String: [String: (EAValue) -> String?]] = [:]
    private var importValidators: [String: (EABlock) -> String?] = [:]
    public init() { self.registerBuiltins() }
    public func register(_ descriptor: EAComponentDescriptor) { self.lock.lock(); defer { self.lock.unlock() }; self.descriptors[descriptor.id] = descriptor }
    public func registerTransformation(_ descriptor: EAComponentDescriptor, evaluate: @escaping (EAValue, [EAValue]) throws -> EAValue) { self.lock.lock(); defer { self.lock.unlock() }; self.descriptors[descriptor.id] = descriptor; self.transformations[descriptor.id] = evaluate }
    /// Preview adapters compute with the execution snapshot, without applying an effect.
    public func registerPreview(for action: String, _ preview: @escaping PreviewAction) {
        self.lock.lock(); defer { self.lock.unlock() }
        self.previewActions[action] = preview
    }
    public func registerParameterValidator(for action: String, parameter: String, _ validator: @escaping (EAValue) -> String?) {
        self.lock.lock(); defer { self.lock.unlock() }
        self.parameterValidators[action, default: [:]][parameter] = validator
    }
    func parameterIssue(for action: String, parameter: EAParameterDescriptor, value: EAValue) -> String? {
        if value == .null { return parameter.required ? "Choose \(parameter.title)" : nil }
        guard value.type.isCompatible(with: parameter.types) else { return "\(parameter.title) has an incompatible value" }
        self.lock.lock()
        let validate = self.parameterValidators[action]?[parameter.id]
        self.lock.unlock()
        return validate?(value)
    }
    func preview(_ action: String, parameters: [String: EAValue], context: inout EAExecutionContext) throws -> EAValue? {
        self.lock.lock(); let preview = self.previewActions[action]; self.lock.unlock()
        return try preview?(parameters, &context)
    }
    /// Hosts validate device-local references (for example retained media) during package review.
    public func registerImportValidator(actionId: String, validator: @escaping (EABlock) -> String?) { self.lock.lock(); defer { self.lock.unlock() }; self.importValidators[actionId] = validator }
    public func importIssues(for automation: EAAutomation) -> [EAValidationIssue] {
        self.lock.lock(); let validators = self.importValidators; self.lock.unlock()
        var issues: [EAValidationIssue] = []
        func visit(_ blocks: [EABlock]) { for block in blocks { if let message = validators[block.component]?(block) { issues.append(.init(severity: .error, message: message, path: block.id)) }; visit(block.children); visit(block.otherwise) } }
        visit(automation.blocks); return issues
    }
    public func descriptor(id: String) -> EAComponentDescriptor? { self.lock.lock(); defer { self.lock.unlock() }; return self.descriptors[id] }
    public func components(kind: EAComponentKind? = nil) -> [EAComponentDescriptor] { self.lock.lock(); defer { self.lock.unlock() }; return self.descriptors.values.filter { kind == nil || $0.kind == kind }.sorted { ($0.category, $0.title) < ($1.category, $1.title) } }
    public func transform(_ id: String, value: EAValue, arguments: [EAValue]) throws -> EAValue {
        self.lock.lock(); let operation = self.transformations[id]; self.lock.unlock()
        guard let operation else { throw EAError.unavailable("Unknown transformation: \(id)") }; return try operation(value, arguments)
    }
    public func validate(_ automation: EAAutomation) -> [EAValidationIssue] {
        var issues: [EAValidationIssue] = []
        if automation.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.init(severity: .error, message: "Give the automation a name", path: "name")) }
        if self.descriptor(id: automation.trigger)?.kind != .trigger { issues.append(.init(severity: .error, message: "This trigger is unavailable on this device", path: "trigger")) }
        if !automation.cooldown.isFinite || automation.cooldown < 0 || !automation.maximumEventAge.isFinite || automation.maximumEventAge <= 0 { issues.append(.init(severity: .error, message: "Invalid time policy", path: "timing")) }
        var ids = Set<String>()
        func visit(_ blocks: [EABlock], _ depth: Int) {
            guard depth <= 64 else { issues.append(.init(severity: .error, message: "Blocks are nested too deeply to execute safely", path: "blocks")); return }
            for block in blocks {
                if !ids.insert(block.id).inserted { issues.append(.init(severity: .error, message: "Duplicate block identifier", path: block.id)) }
                if block.kind == .action {
                    guard let descriptor = self.descriptor(id: block.component), descriptor.kind == .action else { issues.append(.init(severity: .error, message: "Unavailable action: \(block.component)", path: block.id)); continue }
                    for parameter in descriptor.parameters {
                        let expression = block.parameters[parameter.id] ?? .literal(parameter.defaultValue)
                        if case let .literal(value) = expression, let message = self.parameterIssue(for: descriptor.id, parameter: parameter, value: value) {
                            issues.append(.init(severity: .error, message: message, path: block.id))
                        }
                    }
                    for permission in descriptor.permissions.subtracting(automation.permissions) { issues.append(.init(severity: .warning, message: "Requires permission: \(permission)", path: block.id)) }
                }
                if block.kind == .condition && block.condition == nil { issues.append(.init(severity: .error, message: "Choose a condition", path: block.id)) }
                if block.kind == .setVariable, case let .literal(.text(name))? = block.parameters["name"], name.hasPrefix("__") || name.hasPrefix("system.") { issues.append(.init(severity: .error, message: "This variable name is reserved for application settings", path: block.id)) }
                visit(block.children, depth + 1); visit(block.otherwise, depth + 1)
            }
        }
        visit(automation.blocks, 0)
        return issues
    }
    public func permissions(for automation: EAAutomation) -> Set<String> {
        var permissions = Set<String>()
        func visit(_ blocks: [EABlock]) { for block in blocks { if let descriptor = self.descriptor(id: block.component) { permissions.formUnion(descriptor.permissions) }; visit(block.children); visit(block.otherwise) } }
        visit(automation.blocks); return permissions
    }
    private func registerBuiltins() {
        self.registerTransformation(.init(id: "message.chat", title: "Get Chat of Message", category: "Messages", kind: .transformation, output: .chat, inputTypes: [.message])) { value, _ in
            guard let message = value.messageCoordinates else { throw EAError.invalid("Choose a Message variable") }
            return .reference(type: .chat, id: String(message.peerId))
        }
        self.register(.init(id: "manual", title: "Run manually", category: "App", kind: .trigger))
        self.register(.init(id: "button.pressed", title: "Button pressed", category: "App", kind: .trigger))
        self.register(.init(id: "button.anyPressed", title: "Any custom button pressed", category: "App", kind: .trigger))
        self.register(.init(id: "schedule.due", title: "Scheduled time", category: "Time", kind: .trigger, availability: [.foreground, .backgroundWhenAllowed]))
        self.register(.init(id: "variable.changed", title: "Variable changed", category: "App", kind: .trigger))
        for (id, title, type) in [("currentTime", "Current Time", EAValueType.date), ("currentDate", "Current Date", .date), ("weekday", "Day of Week", .number), ("lastResult", "Previous Result", .any), ("loop.index", "Repeat Index", .number), ("loop.item", "Repeat Item", .any)] { self.register(.init(id: id, title: title, category: "Variables", kind: .variable, output: type)) }
        func add(_ id: String, _ title: String, _ output: EAValueType, _ parameters: [EAParameterDescriptor] = [], _ body: @escaping (EAValue, [EAValue]) throws -> EAValue) {
            let inputTypes: [EAValueType]
            switch id.split(separator: ".").first { case "number": inputTypes = [.number]; case "text": inputTypes = [.text]; case "list": inputTypes = [.list]; case "object": inputTypes = [.object]; case "date": inputTypes = [.date]; default: inputTypes = [.any] }
            self.registerTransformation(.init(id: id, title: title, category: "Transformations", kind: .transformation, parameters: parameters, output: output, inputTypes: inputTypes), evaluate: body)
        }
        let operand = EAParameterDescriptor(id: "value", title: "Value", types: [.number], defaultValue: .number(1))
        add("number.add", "Add", .number, [operand]) { value, args in guard let a = value.number, let b = args.first?.number, (a + b).isFinite else { throw EAError.invalid("Add requires finite numbers") }; return .number(a + b) }
        add("number.subtract", "Subtract", .number, [operand]) { value, args in guard let a = value.number, let b = args.first?.number, (a - b).isFinite else { throw EAError.invalid("Subtract requires finite numbers") }; return .number(a - b) }
        add("number.multiply", "Multiply", .number, [operand]) { value, args in guard let a = value.number, let b = args.first?.number, (a * b).isFinite else { throw EAError.invalid("Multiply requires finite numbers") }; return .number(a * b) }
        add("number.divide", "Divide", .number, [operand]) { value, args in guard let a = value.number, let b = args.first?.number, b != 0, (a / b).isFinite else { throw EAError.invalid("Cannot divide by zero or a non-number") }; return .number(a / b) }
        add("number.round", "Round", .number) { value, _ in guard let a = value.number, a.isFinite else { throw EAError.invalid("Round requires a number") }; return .number(a.rounded()) }
        self.registerTransformation(.init(id: "number.random", title: "Random Number", category: "Transformations", kind: .transformation, parameters: [.init(id: "minimum", title: "Minimum", types: [.number], defaultValue: .number(0)), .init(id: "maximum", title: "Maximum", types: [.number], defaultValue: .number(100))], output: .number, inputTypes: [.any])) { _, arguments in
            guard arguments.count == 2, let minimum = arguments[0].number, let maximum = arguments[1].number, minimum.isFinite, maximum.isFinite, minimum <= maximum, (maximum - minimum).isFinite else { throw EAError.invalid("Choose a finite minimum and maximum in order") }
            return .number(minimum == maximum ? minimum : Double.random(in: minimum ... maximum))
        }
        add("text.uppercase", "Uppercase", .text) { value, _ in guard let value = value.string else { throw EAError.invalid("Choose text") }; return .text(value.uppercased()) }
        add("text.lowercase", "Lowercase", .text) { value, _ in guard let value = value.string else { throw EAError.invalid("Choose text") }; return .text(value.lowercased()) }
        add("text.trim", "Trim Text", .text) { value, _ in guard let value = value.string else { throw EAError.invalid("Choose text") }; return .text(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
        add("text.length", "Text Length", .number) { value, _ in guard let value = value.string else { throw EAError.invalid("Choose text") }; return .number(Double(value.count)) }
        add("text.append", "Append Text", .text, [.init(id: "text", title: "Text to Append", types: [.text], defaultValue: .text(""))]) { value, arguments in
            guard case let .text(first) = value, case let .text(second)? = arguments.first else { throw EAError.invalid("Append Text requires two text values") }
            guard first.utf8.count <= 1_048_576 - second.utf8.count else { throw EAError.limit("Generated text exceeds the execution memory limit") }
            return .text(first + second)
        }
        add("text.replace", "Replace Text", .text, [.init(id: "find", title: "Find", types: [.text]), .init(id: "replacement", title: "Replace With", types: [.text], defaultValue: .text(""))]) { value, args in guard let value = value.string, args.count == 2, let find = args[0].string, let replacement = args[1].string else { throw EAError.invalid("Choose text to replace") }; return .text(value.replacingOccurrences(of: find, with: replacement)) }
        add("text.split", "Split Text", .list, [.init(id: "separator", title: "Separator", types: [.text], defaultValue: .text(","))]) { value, args in guard let value = value.string, let separator = args.first?.string, !separator.isEmpty else { throw EAError.invalid("Choose a separator") }; return .list(value.components(separatedBy: separator).map(EAValue.text)) }
        add("list.join", "Combine Text", .text, [.init(id: "separator", title: "Separator", types: [.text], defaultValue: .text(" "))]) { value, args in guard case let .list(items) = value else { throw EAError.invalid("Choose a list") }; return .text(items.compactMap(\.string).joined(separator: args.first?.string ?? " ")) }
        add("list.count", "Count Items", .number) { value, _ in guard case let .list(items) = value else { throw EAError.invalid("Choose a list") }; return .number(Double(items.count)) }
        add("list.item", "Get Item", .any, [.init(id: "index", title: "Item Number", types: [.number], defaultValue: .number(1))]) { value, args in guard case let .list(items) = value, let number = args.first?.number, number.isFinite, number >= 1, number <= Double(items.count), number.rounded(.down) == number else { throw EAError.invalid("Item number is outside the list") }; return items[Int(number) - 1] }
        add("list.sort", "Sort List", .list) { value, _ in guard case let .list(items) = value else { throw EAError.invalid("Choose a list") }; return .list(items.sorted { if let a = $0.number, let b = $1.number { return a < b }; return ($0.string ?? "") < ($1.string ?? "") }) }
        add("list.random", "Random List Item", .any) { value, _ in guard case let .list(items) = value, let item = items.randomElement() else { throw EAError.invalid("Choose a list with at least one item") }; return item }
        add("list.filter", "Filter List", .list, [.init(id: "operation", title: "Comparison", types: [.text], defaultValue: .text("equal")), .init(id: "value", title: "Value to Compare", types: [.any]), .init(id: "caseSensitive", title: "Case Sensitive", types: [.boolean], defaultValue: .bool(false))]) { value, arguments in
            guard case let .list(items) = value, arguments.count == 3, let operationText = arguments[0].string, let operation = EAComparison(rawValue: operationText), [.equal, .notEqual, .contains, .notContains].contains(operation), let sensitive = arguments[2].bool else { throw EAError.invalid("Choose Equal, Not Equal, Contains or Does Not Contain and a comparison value") }
            return .list(try items.filter { try EAEvaluator.compare($0, operation: operation, arguments[1], caseSensitive: sensitive) })
        }
        add("object.property", "Get Property", .any, [.init(id: "name", title: "Property", types: [.text])]) { value, args in guard case let .object(items) = value, let key = args.first?.string else { throw EAError.invalid("Choose an object and property") }; return items[key] ?? .null }
        add("date.add", "Add Time", .date, [.init(id: "seconds", title: "Seconds", types: [.number], defaultValue: .number(3600))]) { value, args in guard case let .date(date) = value, let seconds = args.first?.number, (date + seconds).isFinite else { throw EAError.invalid("Choose a date and duration") }; return .date(date + seconds) }
        add("date.format", "Format Date", .text, [.init(id: "format", title: "Format", types: [.text], defaultValue: .text("HH:mm"))]) { value, args in guard case let .date(timestamp) = value, timestamp.isFinite else { throw EAError.invalid("Choose a date") }; let formatter = DateFormatter(); formatter.dateFormat = args.first?.string ?? "HH:mm"; return .text(formatter.string(from: Date(timeIntervalSince1970: timestamp))) }
        add("date.weekday", "Day of Week (Sunday = 1)", .number) { value, _ in guard case let .date(timestamp) = value, timestamp.isFinite else { throw EAError.invalid("Choose a date") }; return .number(Double(Calendar.current.component(.weekday, from: Date(timeIntervalSince1970: timestamp)))) }
        add("date.hour", "Hour of Day (0–23)", .number) { value, _ in guard case let .date(timestamp) = value, timestamp.isFinite else { throw EAError.invalid("Choose a date") }; return .number(Double(Calendar.current.component(.hour, from: Date(timeIntervalSince1970: timestamp)))) }
        add("date.minuteOfDay", "Time of Day in Minutes", .number) { value, _ in
            guard case let .date(timestamp) = value, timestamp.isFinite else { throw EAError.invalid("Choose a date") }
            let parts = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: timestamp))
            return .number(Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)))
        }
        add("value.text", "Convert to Text", .text) { value, _ in guard let result = value.string else { throw EAError.invalid("This value cannot be converted to text") }; return .text(result) }
        add("value.number", "Convert to Number", .number) { value, _ in guard let text = value.string, let result = Double(text), result.isFinite else { throw EAError.invalid("This value is not a number") }; return .number(result) }
        add("value.boolean", "Convert to Boolean", .boolean) { value, _ in
            switch value {
            case .bool: return value
            case let .number(number): guard number.isFinite else { throw EAError.invalid("Choose a finite number") }; return .bool(number != 0)
            case let .text(text):
                switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() { case "true", "yes", "1": return .bool(true); case "false", "no", "0": return .bool(false); default: throw EAError.invalid("Use True or False, Yes or No, or 1 or 0") }
            default: throw EAError.invalid("This value cannot be converted to Boolean")
            }
        }
        for (id, title, parameters) in [("button.get", "Get Button State", [EAParameterDescriptor(id: "buttonId", title: "Button", types: [.text], required: false)]), ("button.set", "Set Button Appearance", [.init(id: "buttonId", title: "Button", types: [.text], required: false), .init(id: "property", title: "Property", types: [.text], defaultValue: .text("state")), .init(id: "value", title: "Value", types: [.any])]), ("button.reset", "Reset Button Appearance", [.init(id: "buttonId", title: "Button", types: [.text], required: false)]), ("automation.setEnabled", "Enable or Disable Automation", [.init(id: "automationId", title: "Automation", types: [.text]), .init(id: "enabled", title: "Enabled", types: [.boolean], defaultValue: .bool(true))])] { self.register(.init(id: id, title: title, category: "Automation", kind: .action, parameters: parameters)) }
        self.register(.init(id: "button.current", title: "Get Pressed Button", category: "Buttons", kind: .action, output: .object))
        let buttonActions: [(String, String, [EAValueType])] = [("setIcon", "Set Button Icon", [.text, .icon]), ("setColor", "Set Button Color", [.text, .color]), ("setBackground", "Set Button Background", [.text, .color]), ("setGradient", "Set Button Gradient", [.list]), ("setTitle", "Set Button Title", [.text]), ("setBadge", "Set Button Badge", [.text, .number]), ("setVisibility", "Set Button Visibility", [.boolean]), ("setEnabled", "Set Button Enabled", [.boolean]), ("setState", "Set Button State", [.text]), ("animate", "Animate Button", [.text])]
        for (id, title, types) in buttonActions { self.register(.init(id: "button.\(id)", title: title, category: "Buttons", kind: .action, parameters: [.init(id: "buttonId", title: "Button", types: [.text], required: false), .init(id: "value", title: "Value", types: types)], output: types.count == 1 ? types[0] : .any)) }
    }
}
