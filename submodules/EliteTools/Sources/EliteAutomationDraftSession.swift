import Foundation
#if !ELITE_EDITOR_VALUES_STANDALONE
import EliteAutomation
#endif

func eaCloneBlocks(_ source: [EABlock]) -> [EABlock] {
    var mapping: [String: String] = [:]
    func collect(_ blocks: [EABlock]) { for block in blocks { mapping[block.id] = UUID().uuidString; collect(block.children); collect(block.otherwise) } }
    collect(source)
    func expression(_ value: EAExpression) -> EAExpression {
        switch value {
        case let .result(id): return .result(mapping[id] ?? id)
        case let .transform(input, component, arguments): return .transform(expression(input), component, arguments.map(expression))
        case let .interpolate(parts): return .interpolate(parts.map(expression))
        default: return value
        }
    }
    func condition(_ value: EACondition) -> EACondition {
        switch value {
        case let .compare(left, operation, right, sensitive): return .compare(expression(left), operation, expression(right), caseSensitive: sensitive)
        case let .all(values): return .all(values.map(condition))
        case let .any(values): return .any(values.map(condition))
        case let .not(value): return .not(condition(value))
        }
    }
    func clone(_ values: [EABlock]) -> [EABlock] {
        values.map { original in
            var value = original; value.id = mapping[value.id] ?? UUID().uuidString
            value.parameters = value.parameters.mapValues(expression)
            value.condition = value.condition.map(condition)
            value.children = clone(value.children); value.otherwise = clone(value.otherwise)
            return value
        }
    }
    return clone(source)
}

/// One document session backs the automation canvas, conditions, parameter editors and buttons.
class EliteAutomationDraftSession {
    let store: EAStore
    let registry: EARegistry
    var peerTitles: [String: String] = [:]
    private(set) var document: EAAutomation
    private struct Revision {
        let document: EAAutomation
        let scheduleDraft: EAScheduleDraft?
    }
    private var scheduleDraft: EAScheduleDraft?
    private var revision: Revision { Revision(document: self.document, scheduleDraft: self.scheduleDraft) }
    private var undoStack: [Revision] = []
    private var redoStack: [Revision] = []
    private var typingBlockId: String?
    private var pendingTextSave: DispatchWorkItem?
    private var hasUnwrittenText = false
    var prepareDraft: ((inout EAState) -> Void)?
    var canUndo: Bool { !self.undoStack.isEmpty }
    var canRedo: Bool { !self.redoStack.isEmpty }
    var error: String?
    init(store: EAStore, registry: EARegistry, document: EAAutomation) {
        self.store = store
        self.registry = registry
        let state = store.snapshot()
        self.document = state.drafts[document.id] ?? document
        self.scheduleDraft = state.draftSchedules?[document.id]
    }
    func change(_ body: (inout EAAutomation) -> Void) {
        let previous = self.revision
        body(&self.document)
        guard previous.document != self.document else { return }
        self.recordChange(from: previous)
    }
    private func recordChange(from previous: Revision) {
        self.typingBlockId = nil
        self.undoStack.append(previous); self.redoStack.removeAll()
        self.persistDraft()
    }
    func undo() { guard let previous = self.undoStack.popLast() else { return }; self.redoStack.append(self.revision); self.restore(previous) }
    func redo() { guard let next = self.redoStack.popLast() else { return }; self.undoStack.append(self.revision); self.restore(next) }
    private func restore(_ revision: Revision) {
        self.typingBlockId = nil
        self.document = revision.document
        self.scheduleDraft = revision.scheduleDraft
        self.persistDraft()
    }
    var schedules: [EASchedule] {
        self.scheduleDraft?.edited ?? self.store.snapshot().schedules.filter { $0.automationId == self.document.id }
    }
    func changeSchedules(_ change: (inout [EASchedule]) -> Void) {
        var draft = self.scheduleDraft ?? EAScheduleDraft(schedules: self.schedules)
        let previous = self.revision
        let before = draft.edited
        change(&draft.edited)
        guard before != draft.edited else { return }
        self.scheduleDraft = draft.original == draft.edited ? nil : draft
        self.recordChange(from: previous)
    }
    func finishInlineEditing(blockId: String? = nil) {
        if let blockId, self.typingBlockId != blockId { return }
        self.typingBlockId = nil
        if self.hasUnwrittenText { self.persistDraft() }
    }

    func typeMessage(_ value: EAExpression, in id: String, errorChanged: @escaping () -> Void) {
        guard let block = self.block(id), block.parameters["text"] != value else { return }
        if self.typingBlockId != id {
            self.undoStack.append(self.revision)
            self.redoStack.removeAll()
            self.typingBlockId = id
        }
        Self.updateBlock(id, in: &self.document.blocks) { $0.parameters["text"] = value }

        // Persist a burst of typing as one draft. The live document is always current.
        self.hasUnwrittenText = true
        self.pendingTextSave?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let previousError = self.error
            self.persistDraft()
            if self.error != previousError { errorChanged() }
        }
        self.pendingTextSave = task
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350), execute: task)
    }

    private func persistDraft() {
        self.pendingTextSave?.cancel()
        self.pendingTextSave = nil
        do {
            try self.store.update { state in
                self.prepareDraft?(&state)
                state.storeDraft(self.document, schedule: self.scheduleDraft)
            }
            self.hasUnwrittenText = false
            self.error = nil
        }
        catch { self.error = error.localizedDescription }
    }
    func save(document: EAAutomation, in state: inout EAState) throws {
        let issues = self.registry.validate(document).filter { $0.severity == .error }
        guard issues.isEmpty else { throw EAError.invalid(issues.map(\.message).joined(separator: "\n")) }
        if document.id == self.document.id { state.storeDraft(document, schedule: self.scheduleDraft) }
        state.publish(document)
    }
    func save(onSave: (inout EAState) throws -> Void = { _ in }) throws {
        self.finishInlineEditing()
        try self.store.update { state in
            try self.save(document: self.document, in: &state)
            try onSave(&state)
        }
        self.scheduleDraft = nil
        self.hasUnwrittenText = false
        self.undoStack.removeAll()
        self.redoStack.removeAll()
        self.error = nil
    }
    func requiredPermissions(editing documents: [EAAutomation] = []) -> Set<String> {
        var workflows = Dictionary(uniqueKeysWithValues: self.store.snapshot().automations.map { ($0.id, $0) })
        for document in documents { workflows[document.id] = document }
        var visited = Set<String>()
        var permissions = Set<String>()
        func visit(_ document: EAAutomation) {
            guard visited.insert(document.id).inserted else { return }
            permissions.formUnion(self.registry.permissions(for: document))
            func blocks(_ values: [EABlock]) {
                for block in values {
                    if block.kind == .call, case let .literal(.text(id)) = block.parameters["automationId"], let target = workflows[id] { visit(target) }
                    blocks(block.children); blocks(block.otherwise)
                }
            }
            blocks(document.blocks)
        }
        visit(self.document)
        return permissions
    }
    func block(_ id: String) -> EABlock? {
        func find(_ values: [EABlock]) -> EABlock? {
            for block in values {
                if block.id == id { return block }
                if let result = find(block.children) ?? find(block.otherwise) { return result }
            }
            return nil
        }
        return find(self.document.blocks)
    }
    @discardableResult
    private static func updateBlock(_ id: String, in blocks: inout [EABlock], _ body: (inout EABlock) -> Void) -> Bool {
        for index in blocks.indices {
            if blocks[index].id == id { body(&blocks[index]); return true }
            if Self.updateBlock(id, in: &blocks[index].children, body) { return true }
            if Self.updateBlock(id, in: &blocks[index].otherwise, body) { return true }
        }
        return false
    }

    func updateBlock(_ id: String, _ body: (inout EABlock) -> Void) {
        self.change { Self.updateBlock(id, in: &$0.blocks, body) }
    }
    @discardableResult
    func appendBlock(_ block: EABlock, parentId: String? = nil, otherwise: Bool = false) -> Bool {
        guard let parentId else {
            self.change { $0.blocks.append(block) }
            return true
        }
        var inserted = false
        self.change { document in
            Self.updateBlock(parentId, in: &document.blocks) { parent in
                if otherwise {
                    guard parent.kind == .condition else { return }
                    parent.otherwise.append(block)
                } else {
                    guard [.condition, .repeatCount, .forEach, .random].contains(parent.kind) else { return }
                    parent.children.append(block)
                }
                inserted = true
            }
        }
        return inserted
    }
    func removeBlock(_ id: String) {
        func remove(_ blocks: inout [EABlock]) {
            blocks.removeAll { $0.id == id }
            for index in blocks.indices { remove(&blocks[index].children); remove(&blocks[index].otherwise) }
        }
        self.change { remove(&$0.blocks) }
    }
    func duplicateBlock(_ id: String) {
        func duplicate(_ blocks: inout [EABlock]) {
            if let index = blocks.firstIndex(where: { $0.id == id }), let copy = eaCloneBlocks([blocks[index]]).first { blocks.insert(copy, at: index + 1); return }
            for index in blocks.indices { duplicate(&blocks[index].children); duplicate(&blocks[index].otherwise) }
        }
        self.change { duplicate(&$0.blocks) }
    }
    func moveBlock(_ source: String, before target: String) {
        guard source != target, let sourceBlock = self.block(source) else { return }
        func contains(_ blocks: [EABlock], _ id: String) -> Bool { blocks.contains { $0.id == id || contains($0.children, id) || contains($0.otherwise, id) } }
        guard !contains(sourceBlock.children + sourceBlock.otherwise, target) else { return }
        var order: [String] = []
        func collect(_ blocks: [EABlock]) { for block in blocks { order.append(block.id); collect(block.children); collect(block.otherwise) } }
        collect(self.document.blocks)
        let after = (order.firstIndex(of: source) ?? 0) < (order.firstIndex(of: target) ?? 0)
        func remove(_ blocks: inout [EABlock]) -> EABlock? {
            if let index = blocks.firstIndex(where: { $0.id == source }) { return blocks.remove(at: index) }
            for index in blocks.indices {
                if let value = remove(&blocks[index].children) { return value }
                if let value = remove(&blocks[index].otherwise) { return value }
            }
            return nil
        }
        func insert(_ value: EABlock, into blocks: inout [EABlock]) -> Bool {
            if let index = blocks.firstIndex(where: { $0.id == target }) { blocks.insert(value, at: index + (after ? 1 : 0)); return true }
            for index in blocks.indices {
                if insert(value, into: &blocks[index].children) { return true }
                if insert(value, into: &blocks[index].otherwise) { return true }
            }
            return false
        }
        var blocks = self.document.blocks
        if let value = remove(&blocks), insert(value, into: &blocks) { self.change { $0.blocks = blocks } }
    }
}
