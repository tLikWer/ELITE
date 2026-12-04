import Foundation

public final class EACancellation {
    private let lock = NSLock()
    private var action: (() -> Void)?
    public init(_ action: @escaping () -> Void = {}) { self.action = action }
    public func cancel() { self.lock.lock(); let action = self.action; self.action = nil; self.lock.unlock(); action?() }
}
public struct EAImportReview {
    public let automations: [EAAutomation]
    public var schedules: [EASchedule] { package.schedules ?? [] }
    public var buttons: [EAButton] { package.buttons }
    public let requiredPermissions: Set<String>
    public let issues: [EAValidationIssue]
    fileprivate let package: EAPackage
}
private struct EAEnvelope: Codable { var version: Int; var accountId: String; var state: EAState }
fileprivate struct EAPackage: Codable { var version: Int; var automations: [EAAutomation]; var buttons: [EAButton]; var schedules: [EASchedule]? }

/// Atomic account-scoped snapshots. A corrupt file is reported; it is never silently replaced with empty data.
public final class EAStore {
    public let accountId: String
    private let lock = NSRecursiveLock()
    private let file: URL?
    private var state: EAState
    private var observers: [UUID: () -> Void] = [:]
    public init(directory: URL, accountId: String) throws {
        self.accountId = accountId
        // Hex encoding is injective and prevents IDs from escaping the designated account directory.
        let accountDirectory = directory.appendingPathComponent(accountId.utf8.map { String(format: "%02x", $0) }.joined(), isDirectory: true)
        try FileManager.default.createDirectory(at: accountDirectory, withIntermediateDirectories: true)
        self.file = accountDirectory.appendingPathComponent("automations-v1.json")
        self.state = EAState()
        if let file = self.file, FileManager.default.fileExists(atPath: file.path) {
            let data = try Data(contentsOf: file)
            do {
                let envelope = try JSONDecoder().decode(EAEnvelope.self, from: data)
                guard envelope.version == 1, envelope.state.version == 1 else { throw EAError.storage("This automation database needs a newer Elite version") }
                guard envelope.accountId == accountId else { throw EAError.storage("Automation account does not match") }
                self.state = envelope.state
                // Interrupted runs are history, not resumable network operations.
                for index in self.state.history.indices where self.state.history[index].status == .running { self.state.history[index].status = .cancelled; self.state.history[index].finishedAt = Date(); self.state.history[index].error = "Interrupted by app termination; not replayed" }
            } catch let error as EAError { throw error } catch { throw EAError.storage("The local automation database could not be read. Existing data was preserved.") }
        }
    }
    private init(accountId: String) { self.accountId = accountId; self.file = nil; self.state = EAState() }
    public static func inMemory(accountId: String) -> EAStore { EAStore(accountId: accountId) }
    public func snapshot() -> EAState { self.lock.lock(); defer { self.lock.unlock() }; return self.state }
    public func observe(_ action: @escaping () -> Void) -> EACancellation {
        let id = UUID(); self.lock.lock(); self.observers[id] = action; self.lock.unlock()
        return EACancellation { [weak self] in guard let self else { return }; self.lock.lock(); self.observers.removeValue(forKey: id); self.lock.unlock() }
    }
    public func update(_ update: (inout EAState) throws -> Void) throws {
        self.lock.lock()
        let actions: [() -> Void]
        do {
            var next = self.state; try update(&next)
            guard Set(next.automations.map(\.id)).count == next.automations.count, Set(next.buttons.map(\.id)).count == next.buttons.count else { throw EAError.invalid("Duplicate automation or button identifier") }
            if let file = self.file { let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; let data = try encoder.encode(EAEnvelope(version: 1, accountId: self.accountId, state: next)); try data.write(to: file, options: [.atomic]) }
            self.state = next; actions = Array(self.observers.values); self.lock.unlock()
        } catch { self.lock.unlock(); throw error }
        for action in actions { action() }
    }
    public func export(automationIds: [String], editing draft: EAAutomation? = nil, buttonIds: [String] = []) throws -> Data {
        var state = self.snapshot()
        if let draft {
            state.publish(draft)
        }
        let workflows = Dictionary(uniqueKeysWithValues: state.automations.map { ($0.id, $0) })
        let buttons = state.buttons.filter { $0.appearance["editorDraft"]?.bool != true }
        let buttonsById = Dictionary(uniqueKeysWithValues: buttons.map { ($0.id, $0) })
        var buttonsByGesture: [String: [EAButton]] = [:]
        for button in buttons {
            for gesture in button.gestureAutomationIds {
                buttonsByGesture[gesture, default: []].append(button)
            }
        }
        var pending = automationIds
        var ids = Set<String>()
        var includedButtons = Set<String>()
        func include(_ button: EAButton) {
            guard includedButtons.insert(button.id).inserted else { return }
            pending.append(contentsOf: button.gestureAutomationIds)
        }
        for id in buttonIds {
            guard let button = buttonsById[id] else { throw EAError.invalid("Save the button before exporting it") }
            include(button)
        }
        while let id = pending.popLast() {
            guard ids.insert(id).inserted, let workflow = workflows[id] else { continue }
            for button in buttonsByGesture[id] ?? [] { include(button) }
            var blocks = workflow.blocks
            while let block = blocks.popLast() {
                if case let .literal(.text(target))? = block.parameters["automationId"] { pending.append(target) }
                if case let .literal(.text(buttonId))? = block.parameters["buttonId"], let button = buttonsById[buttonId] { include(button) }
                blocks.append(contentsOf: block.children)
                blocks.append(contentsOf: block.otherwise)
            }
        }
        var automations = state.automations.filter { ids.contains($0.id) }
        for index in automations.indices { automations[index].enabled = false; automations[index].permissions = [] }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(EAPackage(version: 1, automations: automations, buttons: buttons.filter { includedButtons.contains($0.id) }, schedules: state.schedules.filter { ids.contains($0.automationId) }))
    }
    public func reviewImport(data: Data, registry: EARegistry) throws -> EAImportReview {
        guard data.count <= 8 * 1024 * 1024 else { throw EAError.limit("Import is too large to inspect safely") }
        // Reject pathological nesting before Codable recursively allocates the model.
        let object = try JSONSerialization.jsonObject(with: data)
        func depth(_ object: Any, _ level: Int) throws { guard level <= 128 else { throw EAError.limit("Import is nested too deeply") }; if let values = object as? [Any] { for value in values { try depth(value, level + 1) } } else if let values = object as? [String: Any] { for value in values.values { try depth(value, level + 1) } } }
        try depth(object, 0)
        let package = try JSONDecoder().decode(EAPackage.self, from: data)
        guard package.version == 1 else { throw EAError.invalid("Unsupported automation export version") }
        var issues = package.automations.flatMap { registry.validate($0) + registry.importIssues(for: $0) }
        if Set(package.automations.map(\.id)).count != package.automations.count { issues.append(.init(severity: .error, message: "Duplicate automation identifiers", path: "package")) }
        if Set(package.buttons.map(\.id)).count != package.buttons.count { issues.append(.init(severity: .error, message: "Duplicate button identifiers", path: "package")) }
        if let schedules = package.schedules {
            let owners = Set(package.automations.map(\.id))
            if Set(schedules.map(\.id)).count != schedules.count || schedules.contains(where: {
                !owners.contains($0.automationId) || !$0.nextDate.timeIntervalSince1970.isFinite ||
                !$0.maximumLateness.isFinite || $0.maximumLateness <= 0 ||
                ($0.interval.map { !$0.isFinite || $0 < 60 } ?? false)
            }) { issues.append(.init(severity: .error, message: "Invalid automation schedule", path: "schedules")) }
        }
        let required = package.automations.reduce(into: Set<String>()) { $0.formUnion(registry.permissions(for: $1)) }
        return EAImportReview(automations: package.automations, requiredPermissions: required, issues: issues, package: package)
    }
    public func importReviewed(_ review: EAImportReview, permissions: Set<String>) throws {
        guard !review.issues.contains(where: { $0.severity == .error }) else { throw EAError.invalid("Resolve import errors before importing") }
        guard review.requiredPermissions.isSubset(of: permissions) else { throw EAError.permission("Review and approve all required permissions") }
        let mapping = Dictionary(uniqueKeysWithValues: review.automations.map { ($0.id, UUID().uuidString) })
        let buttonMapping = Dictionary(uniqueKeysWithValues: review.package.buttons.map { ($0.id, UUID().uuidString) })
        func copied(_ blocks: [EABlock]) -> [EABlock] {
            var blockMapping: [String: String] = [:]
            func collect(_ items: [EABlock]) { for item in items { blockMapping[item.id] = UUID().uuidString; collect(item.children); collect(item.otherwise) } }
            collect(blocks)
            func expression(_ original: EAExpression) -> EAExpression {
                switch original { case let .result(id): return .result(blockMapping[id] ?? id); case let .transform(input, id, arguments): return .transform(expression(input), id, arguments.map(expression)); case let .interpolate(parts): return .interpolate(parts.map(expression)); default: return original }
            }
            func condition(_ original: EACondition) -> EACondition {
                switch original { case let .compare(a, operation, b, sensitive): return .compare(expression(a), operation, expression(b), caseSensitive: sensitive); case let .all(items): return .all(items.map(condition)); case let .any(items): return .any(items.map(condition)); case let .not(item): return .not(condition(item)) }
            }
            func visit(_ items: [EABlock]) -> [EABlock] { items.map { original in
            var block = original; block.id = blockMapping[original.id]!
            block.parameters = block.parameters.mapValues(expression); block.condition = block.condition.map(condition)
            if case let .literal(.text(id))? = block.parameters["automationId"], let new = mapping[id] { block.parameters["automationId"] = .literal(.text(new)) }
            if case let .literal(.text(id))? = block.parameters["buttonId"], let new = buttonMapping[id] { block.parameters["buttonId"] = .literal(.text(new)) }
            block.children = visit(block.children); block.otherwise = visit(block.otherwise); return block
            } }
            return visit(blocks)
        }
        try self.update { state in
            for original in review.automations { var automation = original; automation.id = mapping[original.id]!; automation.enabled = false; automation.permissions = review.requiredPermissions; automation.blocks = copied(automation.blocks); state.automations.append(automation) }
            for original in review.package.buttons { var button = original; button.id = buttonMapping[original.id]!; button.automationId = mapping[button.automationId] ?? ""; button.longPressAutomationId = button.longPressAutomationId.flatMap { mapping[$0] }; button.doublePressAutomationId = button.doublePressAutomationId.flatMap { mapping[$0] }; state.buttons.append(button) }
            for schedule in review.schedules {
                guard let owner = mapping[schedule.automationId] else { continue }
                state.schedules.append(EASchedule(automationId: owner, nextDate: schedule.nextDate, interval: schedule.interval, maximumLateness: schedule.maximumLateness))
            }
        }
    }
}
