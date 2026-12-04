import Foundation

public struct EAActionRequest {
    public let action: String
    public let parameters: [String: EAValue]
    public let context: EAExecutionContext
    public let idempotencyKey: String
    public init(action: String, parameters: [String: EAValue], context: EAExecutionContext, idempotencyKey: String) { self.action = action; self.parameters = parameters; self.context = context; self.idempotencyKey = idempotencyKey }
}
public protocol EAActionHost: AnyObject {
    func execute(_ request: EAActionRequest, completion: @escaping (Result<EAValue, Error>) -> Void) -> EACancellation?
    /// Fresh local feature states, read immediately before conditions and actions.
    func values(for context: EAExecutionContext) -> [String: EAValue]
    func networkCost(for request: EAActionRequest) -> Int
    /// Exactly once for a real run, before its completion. Release temporary effects on failure
    /// or cancellation. Called on the executor queue; adapters marshal to their owning queue.
    func didFinish(context: EAExecutionContext, status: EARunStatus)
}
public extension EAActionHost {
    func values(for context: EAExecutionContext) -> [String: EAValue] { [:] }
    func networkCost(for request: EAActionRequest) -> Int { 1 }
    func didFinish(context: EAExecutionContext, status: EARunStatus) {}
}
public struct EAExecutionLimits {
    public var steps: Int
    public var recursion: Int
    public var networkOperations: Int
    public var duration: TimeInterval
    public var pendingEvents: Int
    public init(steps: Int = 1000, recursion: Int = 16, networkOperations: Int = 60, duration: TimeInterval = 120, pendingEvents: Int = 256) { self.steps = max(1, steps); self.recursion = max(1, recursion); self.networkOperations = max(1, networkOperations); self.duration = max(1, duration); self.pendingEvents = max(1, pendingEvents) }
}
private final class EARun {
    var automation: EAAutomation
    var context: EAExecutionContext
    var record: EARunRecord
    var steps = 0
    var networkOperations = 0
    var cancelled = false
    var finished = false
    var operation: EACancellation?
    var operationToken: String?
    var timeout: DispatchWorkItem?
    var state: EAState
    let completion: (EARunRecord) -> Void
    init(automation: EAAutomation, event: EAEvent, dryRun: Bool, state: EAState, completion: @escaping (EARunRecord) -> Void) {
        self.automation = automation; self.record = EARunRecord(automationId: automation.id, event: event, dryRun: dryRun); self.state = state; self.completion = completion
        var event = event; event.causation.append(automation.id)
        var variables = state.variables
        if let chat = (event.values["chat.id"] ?? event.values["chat"])?.string, let chatValues = state.chatVariables[chat] { for (key, value) in chatValues { variables["chat.\(key)"] = value } }
        self.context = EAExecutionContext(accountId: event.accountId, event: event, automationId: automation.id, runId: self.record.id, dryRun: dryRun, variables: variables)
    }
}
private struct EAReturn: Error { let value: EAValue }
private final class EACancelFlag {
    private let lock = NSLock()
    private var value = false
    func cancel() { self.lock.lock(); self.value = true; self.lock.unlock() }
    var isCancelled: Bool { self.lock.lock(); defer { self.lock.unlock() }; return self.value }
}

/// One serial executor per account. Queued runs are ordered by priority, with stable arrival order at equal priority.
/// Timers yield the queue; cancellation stops the retained host operation and every continuation checks its run token.
public final class EARuntime {
    public let store: EAStore
    public let registry: EARegistry
    public let limits: EAExecutionLimits
    public var availability: EAAvailability = .foreground
    private weak var host: EAActionHost?
    private let evaluator: EAEvaluator
    private let queue = DispatchQueue(label: "Elite.Automation.Executor")
    private var pending: [EARun] = []
    private var active: EARun?
    private var lastNetworkDate = Date.distantPast
    public init(store: EAStore, registry: EARegistry, host: EAActionHost, limits: EAExecutionLimits = EAExecutionLimits()) { self.store = store; self.registry = registry; self.host = host; self.limits = limits; self.evaluator = EAEvaluator(registry: registry) }

    public func dispatch(event: EAEvent) {
        self.queue.async { self.deliver(event) }
    }
    /// Route one recognized chat gesture. Only explicitly subscribed workflows and the assigned
    /// gesture share this delivery; old, unlinked button.pressed documents are never broadcast.
    @discardableResult public func dispatchButtonPress(event: EAEvent, completion: @escaping (EARunRecord) -> Void) -> EACancellation {
        let token = UUID().uuidString
        let cancellation = EACancelFlag()
        self.queue.async { self.deliver(event, gestureRun: (token, cancellation, completion)) }
        return self.cancellation(for: token, flag: cancellation)
    }
    private func deliver(_ event: EAEvent, gestureRun: (id: String, flag: EACancelFlag, completion: (EARunRecord) -> Void)? = nil) {
        guard event.accountId == self.store.accountId else { return }
        let state = self.store.snapshot()
        guard state.eventReceipts[event.id] == nil else { return }
        var targetId: String?
        var reserved: Set<String> = []
        if event.kind == "button.anyPressed" {
            guard gestureRun != nil, let id = event.values["buttonId"]?.string,
                  let button = state.buttons.first(where: { $0.id == id }) else { return }
            switch event.values["gesture"]?.string {
            case "tap": targetId = button.automationId
            case "long": targetId = button.longPressAutomationId
            case "double": targetId = button.doublePressAutomationId
            default: return
            }
            reserved = EAAutomationLibrary.buttonAutomationIds(in: state)
        } else if gestureRun != nil || event.kind == "button.pressed" {
            return
        }
        let automations = state.automations.enumerated().filter { _, automation in
            guard automation.enabled, !event.causation.contains(automation.id) else { return false }
            return automation.id == targetId || (automation.trigger == event.kind && !reserved.contains(automation.id))
        }.sorted { a, b in a.element.priority == b.element.priority ? a.offset < b.offset : a.element.priority > b.element.priority }.map(\.element)
        guard !automations.isEmpty else { return }
        do {
            try self.store.update { state in
                state.eventReceipts[event.id] = Date()
                state.eventReceipts = state.eventReceipts.filter { Date().timeIntervalSince($0.value) < 86400 }
            }
        } catch {
            if let gestureRun, let targetId {
                var record = EARunRecord(id: gestureRun.id, automationId: targetId, event: event, dryRun: false)
                record.status = .failed
                record.finishedAt = Date()
                record.error = error.localizedDescription
                gestureRun.completion(record)
            }
            return
        }
        for automation in automations {
            let gesture = automation.id == targetId ? gestureRun : nil
            var input = event
            if gesture != nil { input.kind = "button.pressed" }
            let run = EARun(automation: automation, event: input, dryRun: false, state: state, completion: gesture?.completion ?? { _ in })
            if let gesture {
                run.record.id = gesture.id
                run.context.runId = gesture.id
                run.cancelled = gesture.flag.isCancelled
            }
            self.enqueue(run)
        }
    }
    @discardableResult public func run(automationId: String, event: EAEvent, dryRun: Bool = false, completion: @escaping (EARunRecord) -> Void = { _ in }) -> EACancellation {
        return self.requestRun(automationId: automationId, draft: nil, event: event, dryRun: dryRun, completion: completion)
    }
    /// Tests an unsaved editor draft without replacing an enabled automation or any persisted state.
    @discardableResult public func preview(automation: EAAutomation, event: EAEvent, completion: @escaping (EARunRecord) -> Void = { _ in }) -> EACancellation {
        return self.requestRun(automationId: automation.id, draft: automation, event: event, dryRun: true, completion: completion)
    }
    private func requestRun(automationId: String, draft: EAAutomation?, event: EAEvent, dryRun: Bool, completion: @escaping (EARunRecord) -> Void) -> EACancellation {
        let token = UUID().uuidString
        let cancellation = EACancelFlag()
        self.queue.async {
            let state = self.store.snapshot()
            guard let automation = draft ?? state.automations.first(where: { $0.id == automationId }) else { var record = EARunRecord(id: token, automationId: automationId, event: event, dryRun: dryRun); record.status = .failed; record.error = "Automation no longer exists"; record.finishedAt = Date(); completion(record); return }
            let run = EARun(automation: automation, event: event, dryRun: dryRun, state: state, completion: completion); run.record.id = token; run.context.runId = token
            run.cancelled = cancellation.isCancelled
            self.enqueue(run)
        }
        return self.cancellation(for: token, flag: cancellation)
    }
    private func cancellation(for token: String, flag cancellation: EACancelFlag) -> EACancellation {
        return EACancellation { [weak self] in
            cancellation.cancel()
            guard let self else { return }
            self.queue.async { if let run = self.active, run.record.id == token { run.cancelled = true; run.operation?.cancel(); self.finish(run, error: EAError.cancelled) }; for run in self.pending where run.record.id == token { run.cancelled = true } }
        }
    }
    public func cancelAll() { self.queue.async { let pending = self.pending; self.pending = []; for run in pending { run.cancelled = true; self.finish(run, error: EAError.cancelled) }; if let run = self.active { run.cancelled = true; run.operation?.cancel(); self.finish(run, error: EAError.cancelled) } } }
    public func tick(now: Date = Date()) { self.pollSchedules(now: now) }
    /// Call only while the app has genuine execution time. Missed deadlines are advanced, never replayed as a burst.
    public func pollSchedules(now: Date = Date()) {
        self.queue.async {
            guard self.store.snapshot().schedules.contains(where: { $0.nextDate <= now }) else { return }
            var due: [EASchedule] = []
            do { try self.store.update { state in
                for index in state.schedules.indices where state.schedules[index].nextDate <= now {
                    let schedule = state.schedules[index]
                    if now.timeIntervalSince(schedule.nextDate) <= schedule.maximumLateness { due.append(schedule) }
                    if let interval = schedule.interval, interval.isFinite, interval >= 60 { let skipped = floor(now.timeIntervalSince(schedule.nextDate) / interval) + 1; state.schedules[index].nextDate = schedule.nextDate.addingTimeInterval(skipped * interval) } else { state.schedules[index].nextDate = .distantFuture }
                }
            } } catch { return }
            for schedule in due where self.store.snapshot().automations.contains(where: { $0.id == schedule.automationId && $0.enabled && $0.trigger == "schedule.due" }) { let event = EAEvent(id: "schedule:\(schedule.id):\(schedule.nextDate.timeIntervalSince1970)", kind: "schedule.due", accountId: self.store.accountId, date: schedule.nextDate); _ = self.run(automationId: schedule.automationId, event: event) }
        }
    }
    private func enqueue(_ run: EARun) {
        guard self.pending.count < self.limits.pendingEvents else { self.finish(run, error: EAError.limit("Execution queue is full")); return }
        self.pending.append(run)
        self.pending = self.pending.enumerated().sorted { a, b in a.element.automation.priority == b.element.automation.priority ? a.offset < b.offset : a.element.automation.priority > b.element.automation.priority }.map(\.element)
        self.startNext()
    }
    private func startNext() {
        guard self.active == nil, !self.pending.isEmpty else { return }
        let run = self.pending.removeFirst(); self.active = run
        do {
            // A queued counter must observe writes made by the run before it.
            run.state = self.store.snapshot(); run.context.variables = run.state.variables
            if let chat = (run.context.event.values["chat.id"] ?? run.context.event.values["chat"])?.string { for (key, value) in run.state.chatVariables[chat] ?? [:] { run.context.variables["chat.\(key)"] = value } }
            try self.check(run)
            guard run.context.accountId == self.store.accountId else { throw EAError.invalid("Account mismatch") }
            guard !run.record.event.causation.contains(run.automation.id) else { throw EAError.limit("Cyclic automation trigger") }
            if !run.context.dryRun, run.context.event.kind == "schedule.due" {
                guard self.store.snapshot().automations.contains(where: { $0.id == run.automation.id && $0.enabled && $0.trigger == "schedule.due" }) else { self.finish(run, status: .skipped); return }
            }
            let issues = self.registry.validate(run.automation).filter { $0.severity == .error }
            guard issues.isEmpty else { throw EAError.invalid(issues.map(\.message).joined(separator: "; ")) }
            if !run.context.dryRun {
                let age = Date().timeIntervalSince(run.context.event.date)
                guard age <= run.automation.maximumEventAge, age >= -300 else { throw EAError.expired }
                if let previous = self.store.snapshot().history.last(where: { $0.automationId == run.automation.id && !$0.dryRun && $0.status == .succeeded }), Date().timeIntervalSince(previous.startedAt) < run.automation.cooldown { throw EAError.limit("Automation is cooling down") }
            }
            self.refresh(run)
            if let condition = run.automation.condition, try !self.evaluator.evaluate(condition, context: run.context) { self.finish(run, status: .skipped); return }
            if !run.context.dryRun { try self.store.update { $0.history.append(run.record) } }
            let timeout = DispatchWorkItem { [weak self, weak run] in guard let self, let run, !run.finished else { return }; run.operation?.cancel(); self.finish(run, error: EAError.limit("Execution exceeded its time budget")) }
            run.timeout = timeout; self.queue.asyncAfter(deadline: .now() + self.limits.duration, execute: timeout)
            self.execute(run.automation.blocks, index: 0, run: run, stack: [run.automation.id]) { [weak self, weak run] error in guard let self, let run else { return }; if let returned = error as? EAReturn { run.record.result = returned.value; self.finish(run) } else { self.finish(run, error: error) } }
        } catch { self.finish(run, error: error) }
    }
    private func check(_ run: EARun) throws { if run.finished || run.cancelled { throw EAError.cancelled }; guard run.steps < self.limits.steps else { throw EAError.limit("Execution reached its action limit") }; guard Date().timeIntervalSince(run.record.startedAt) <= self.limits.duration else { throw EAError.limit("Execution exceeded its time budget") } }
    private func refresh(_ run: EARun) { if let host = self.host { for (key, value) in host.values(for: run.context) { run.context.variables[key] = value } } }
    private func execute(_ blocks: [EABlock], index: Int, run: EARun, stack: [String], completion: @escaping (Error?) -> Void) {
        guard !run.finished else { return }
        guard index < blocks.count else { completion(nil); return }
        self.queue.async { [self, run] in
            guard !run.finished else { return }
            do {
                try self.check(run); run.steps += 1
                if !run.context.dryRun { self.refresh(run) }
                let block = blocks[index]
                let parameters = try block.parameters.mapValues { try self.evaluator.evaluate($0, context: run.context) }
                let next: (Error?) -> Void = { [weak self, weak run] error in guard let self, let run, !run.finished else { return }; if let error { completion(error) } else { self.execute(blocks, index: index + 1, run: run, stack: stack, completion: completion) } }
                switch block.kind {
                case .condition:
                    guard let condition = block.condition else { throw EAError.invalid("Choose a condition") }
                    let match = try self.evaluator.evaluate(condition, context: run.context)
                    run.record.steps.append(.init(blockId: block.id, action: "condition", result: .bool(match)))
                    self.execute(match ? block.children : block.otherwise, index: 0, run: run, stack: stack, completion: next)
                case .repeatCount:
                    guard let number = parameters["count"]?.number, number.isFinite, number >= 0, number <= Double(self.limits.steps), number.rounded(.down) == number else { throw EAError.limit("Repeat count exceeds the execution budget") }
                    self.repeatBlocks(block.children, items: (0..<Int(number)).map { .number(Double($0 + 1)) }, index: 0, itemName: "loop.item", run: run, stack: stack, completion: next)
                case .forEach:
                    guard case let .list(items)? = parameters["list"], items.count <= self.limits.steps else { throw EAError.limit("Choose a list within the execution budget") }
                    self.repeatBlocks(block.children, items: items, index: 0, itemName: parameters["item"]?.string ?? "loop.item", run: run, stack: stack, completion: next)
                case .random:
                    if let child = block.children.randomElement() { self.execute([child], index: 0, run: run, stack: stack, completion: next) } else { next(nil) }
                case .call:
                    guard let id = parameters["automationId"]?.string, let target = self.store.snapshot().automations.first(where: { $0.id == id }) else { throw EAError.invalid("Choose an automation to run") }
                    guard !stack.contains(id), stack.count < self.limits.recursion else { throw EAError.limit("Automation calls form a cycle or exceed the nesting budget") }
                    guard run.context.dryRun || self.registry.permissions(for: target).isSubset(of: run.automation.permissions) else { throw EAError.permission("Calling this automation requires additional permissions") }
                    let causation = run.context.event.causation
                    run.context.event.causation.append(id)
                    self.execute(target.blocks, index: 0, run: run, stack: stack + [id]) { error in
                        run.context.event.causation = causation
                        if let returned = error as? EAReturn { self.record(block: block, parameters: parameters, value: returned.value, run: run); next(nil) } else { next(error) }
                    }
                case .setVariable:
                    guard let name = parameters["name"]?.string, !name.isEmpty, !name.hasPrefix("__"), !name.hasPrefix("system."), let value = parameters["value"] else { throw EAError.invalid("Choose a non-reserved variable name and value") }
                    let scope = parameters["scope"]?.string ?? "run"
                    let previous = run.context.variables[name]
                    run.context.variables[name] = value
                    if scope != "run" { try self.mutate(run) { state in if scope == "chat" { guard let chat = (run.context.event.values["chat.id"] ?? run.context.event.values["chat"])?.string else { throw EAError.invalid("This event has no chat") }; state.chatVariables[chat, default: [:]][name] = value; run.context.variables["chat.\(name)"] = value } else if scope == "account" { state.variables[name] = value } else { throw EAError.invalid("Unknown variable scope") } } }
                    self.record(block: block, parameters: parameters, value: value, run: run, action: "variable.set")
                    if !run.context.dryRun && scope != "run" && previous != value { self.dispatch(event: EAEvent(kind: "variable.changed", accountId: self.store.accountId, values: ["variable.name": .text(name), "variable.value": value], causation: run.context.event.causation)) }
                    next(nil)
                case .wait:
                    guard let duration = parameters["duration"]?.number, duration.isFinite, duration >= 0, duration <= self.limits.duration else { throw EAError.limit("Wait exceeds this run's execution budget; use a schedule for long delays") }
                    run.record.steps.append(.init(blockId: block.id, action: "wait", input: parameters))
                    self.queue.asyncAfter(deadline: .now() + (run.context.dryRun ? 0 : duration)) { if !run.finished { next(nil) } }
                case .stop: self.finish(run)
                case .returnValue: completion(EAReturn(value: parameters["value"] ?? .null))
                case .action: try self.action(block, parameters: parameters, run: run, completion: next)
                }
            } catch { completion(error) }
        }
    }
    private func repeatBlocks(_ blocks: [EABlock], items: [EAValue], index: Int, itemName: String, run: EARun, stack: [String], completion: @escaping (Error?) -> Void) {
        guard !run.finished else { return }; guard index < items.count else { completion(nil); return }
        let keys: Set<String> = ["loop.index", "loop.item", itemName]
        let previous = keys.map { ($0, run.context.variables[$0]) }
        run.context.variables["loop.index"] = .number(Double(index + 1)); run.context.variables["loop.item"] = items[index]; run.context.variables[itemName] = items[index]
        self.execute(blocks, index: 0, run: run, stack: stack) { [weak self, weak run] error in guard let self, let run else { return }
            for (key, value) in previous { run.context.variables[key] = value }
            if let error { completion(error) }
            else { self.repeatBlocks(blocks, items: items, index: index + 1, itemName: itemName, run: run, stack: stack, completion: completion) }
        }
    }
    private func mutate(_ run: EARun, _ mutation: (inout EAState) throws -> Void) throws { if run.context.dryRun { try mutation(&run.state) } else { try self.store.update(mutation); run.state = self.store.snapshot() } }
    private func action(_ block: EABlock, parameters: [String: EAValue], run: EARun, completion: @escaping (Error?) -> Void) throws {
        guard let descriptor = self.registry.descriptor(id: block.component), descriptor.kind == .action else { throw EAError.unavailable("This action is unavailable") }
        var parameters = parameters
        for parameter in descriptor.parameters {
            if parameters[parameter.id] == nil, parameter.defaultValue != .null { parameters[parameter.id] = parameter.defaultValue }
            if let issue = self.registry.parameterIssue(for: descriptor.id, parameter: parameter, value: parameters[parameter.id] ?? .null) {
                throw EAError.invalid(issue)
            }
        }
        guard run.context.dryRun || descriptor.permissions.isSubset(of: run.automation.permissions) else { throw EAError.permission("Approve permissions for \(descriptor.title)") }
        guard run.context.dryRun || descriptor.availability.contains(self.availability) || (self.availability == .foreground && descriptor.availability.contains(.userInteraction)) else { throw EAError.unavailable("\(descriptor.title) requires opening the app") }
        if let value = try self.internalAction(block.component, parameters: parameters, run: run) { self.record(block: block, parameters: parameters, value: value, run: run); completion(nil); return }
        if run.context.dryRun {
            let result = try self.registry.preview(block.component, parameters: parameters, context: &run.context) ?? parameters["previewResult"]
            self.record(block: block, parameters: parameters, value: result ?? .null, run: run)
            if result == nil {
                run.context.unavailablePreviewResults[block.id] = descriptor.title
                run.context.unavailablePreviewResults["last"] = descriptor.title
            }
            completion(nil)
            return
        }
        guard let host = self.host else { throw EAError.unavailable("The account is no longer available") }
        let network = descriptor.permissions.contains("telegram.write") || descriptor.permissions.contains(where: { $0.hasPrefix("network.") })
        let key = "\(run.record.event.id):\(run.automation.id):\(block.id):\(run.steps)"
        let cost = network ? max(1, host.networkCost(for: EAActionRequest(action: block.component, parameters: parameters, context: run.context, idempotencyKey: key))) : 0
        if network {
            guard Date().timeIntervalSince(run.context.event.date) <= run.automation.maximumEventAge else { throw EAError.expired }
            if let until = self.store.snapshot().variables["__floodWaitUntil"]?.number, until > Date().timeIntervalSince1970 { throw EAError.floodWait(until - Date().timeIntervalSince1970) }
            let reservations = self.store.snapshot().networkReservations.filter { Date().timeIntervalSince($0) < 60 }
            guard cost <= self.limits.networkOperations - run.networkOperations, cost <= 60 - reservations.count else { throw EAError.limit("Network operation rate limit reached") }
            run.networkOperations += cost
        }
        try self.store.update { state in
            guard state.claimedEffects[key] == nil else { throw EAError.duplicate }
            state.claimedEffects[key] = Date(); state.claimedEffects = state.claimedEffects.filter { Date().timeIntervalSince($0.value) < 86400 * 7 }
            if network { state.networkReservations = state.networkReservations.filter { Date().timeIntervalSince($0) < 60 }; state.networkReservations.append(contentsOf: Array(repeating: Date(), count: cost)) }
        }
        let delay = network ? max(0, 1 - Date().timeIntervalSince(self.lastNetworkDate)) : 0
        let actionParameters = parameters
        self.queue.asyncAfter(deadline: .now() + delay) { [self, run] in
            guard !run.finished, !run.cancelled else { return }
            if network { self.lastNetworkDate = Date() }
            run.operationToken = key
            run.operation = host.execute(EAActionRequest(action: block.component, parameters: actionParameters, context: run.context, idempotencyKey: key)) { [weak self, weak run] result in
                guard let self, let run else { return }
                self.queue.async {
                    guard !run.finished, run.operationToken == key else { return }; run.operationToken = nil; run.operation = nil
                    switch result {
                    case let .success(value): self.record(block: block, parameters: actionParameters, value: value, run: run); completion(nil)
                    case let .failure(error):
                        if case let EAError.floodWait(seconds) = error, seconds.isFinite, seconds > 0 { do { try self.store.update { $0.variables["__floodWaitUntil"] = .number(Date().timeIntervalSince1970 + seconds) } } catch { self.finish(run, error: error); return } }
                        run.record.steps.append(.init(blockId: block.id, action: block.component, input: actionParameters, error: error.localizedDescription)); completion(error)
                    }
                }
            }
        }
    }
    private func record(block: EABlock, parameters: [String: EAValue], value: EAValue, run: EARun, action: String? = nil) {
        run.context.unavailablePreviewResults.removeValue(forKey: block.id)
        run.context.unavailablePreviewResults.removeValue(forKey: "last")
        run.context.results[block.id] = value
        run.context.results["last"] = value
        run.record.result = value
        run.record.steps.append(.init(blockId: block.id, action: action ?? block.component, input: parameters, result: value))
    }
    private func internalAction(_ id: String, parameters: [String: EAValue], run: EARun) throws -> EAValue? {
        if id == "automation.setEnabled" {
            guard let automationId = parameters["automationId"]?.string, let enabled = parameters["enabled"]?.bool else { throw EAError.invalid("Choose an automation and state") }
            try self.mutate(run) { state in guard let index = state.automations.firstIndex(where: { $0.id == automationId }) else { throw EAError.invalid("Automation no longer exists") }; state.automations[index].enabled = enabled }; return .bool(enabled)
        }
        guard id.hasPrefix("button.") else { return nil }
        let pressedButtonId = run.context.event.values["button.id"]?.string ?? run.context.event.values["buttonId"]?.string
        let buttonId = id == "button.current" ? pressedButtonId : parameters["buttonId"]?.string ?? pressedButtonId
        let state = run.context.dryRun ? run.state : self.store.snapshot()
        guard let buttonId, let button = state.buttons.first(where: { $0.id == buttonId }) else { throw EAError.invalid("Choose a button") }
        if id == "button.get" || id == "button.current" { let resolved = button.resolvingAppearance(variables: run.context.variables); return .object(["id": .text(resolved.id), "title": .text(resolved.title), "state": .text(resolved.state.rawValue), "visible": .bool(resolved.visible), "enabled": .bool(resolved.enabled), "badge": .text(resolved.badge), "icon": .text(resolved.icon), "color": .text(resolved.color), "background": .text(resolved.background), "gradient": .list(resolved.gradient.map(EAValue.text)), "opacity": .number(resolved.opacity)]) }
        if id == "button.reset" { try self.mutate(run) { state in guard let index = state.buttons.firstIndex(where: { $0.id == buttonId }) else { throw EAError.invalid("Button was removed") }; for key in ["icon", "color", "background", "gradient", "title", "badge", "visible", "enabled", "state", "opacity", "animation", "animationToken"] { state.buttons[index].appearance.removeValue(forKey: key) } }; return .bool(true) }
        let aliases = ["button.setIcon": "icon", "button.setColor": "color", "button.setBackground": "background", "button.setGradient": "gradient", "button.setTitle": "title", "button.setBadge": "badge", "button.setVisibility": "visible", "button.setEnabled": "enabled", "button.setState": "state", "button.animate": "animation"]
        guard let property = aliases[id] ?? parameters["property"]?.string, let value = parameters["value"] else { throw EAError.invalid("Choose a button property") }
        let allowed = ["icon", "color", "background", "gradient", "title", "badge", "visible", "enabled", "state", "opacity", "animation"]
        guard allowed.contains(property) else { throw EAError.invalid("Unknown button appearance property") }
        try self.mutate(run) { state in
            guard let index = state.buttons.firstIndex(where: { $0.id == buttonId }) else { throw EAError.invalid("Button was removed") }
            if property == "opacity" { guard let opacity = value.number, (0...1).contains(opacity) else { throw EAError.invalid("Opacity must be between 0 and 1") } }
            if property == "state" { guard let text = value.string, EAButtonState(rawValue: text) != nil else { throw EAError.invalid("Unknown button state") } }
            if property == "visible" || property == "enabled" { guard value.bool != nil else { throw EAError.invalid("Choose On or Off") } }
            if property == "animation" { guard let style = value.string, ["pulse", "bounce", "shake"].contains(style) else { throw EAError.invalid("Choose Pulse, Bounce or Shake") }; state.buttons[index].appearance["animationToken"] = .text(UUID().uuidString) }
            state.buttons[index].appearance[property] = value
        }
        return value
    }
    private func finish(_ run: EARun, error: Error? = nil, status: EARunStatus? = nil) {
        guard !run.finished else { return }; run.finished = true; run.timeout?.cancel(); run.timeout = nil; run.operation = nil
        run.record.finishedAt = Date(); run.record.error = error?.localizedDescription
        if let status { run.record.status = status } else if let error { run.record.status = (error as? EAError) == .cancelled ? .cancelled : .failed } else { run.record.status = .succeeded }
        // Dry runs retain a trace only; variables, buttons, histories and host operations remain untouched.
        if !run.context.dryRun {
            do { try self.store.update { state in if let index = state.history.firstIndex(where: { $0.id == run.record.id }) { state.history[index] = run.record } else { state.history.append(run.record) }; if state.history.count > 500 { state.history.removeFirst(state.history.count - 500) } } }
            catch { run.record.status = .failed; run.record.error = "Could not save execution history: \(error.localizedDescription)" }
            self.host?.didFinish(context: run.context, status: run.record.status)
        }
        if self.active === run { self.active = nil }
        run.completion(run.record)
        self.startNext()
    }
}
