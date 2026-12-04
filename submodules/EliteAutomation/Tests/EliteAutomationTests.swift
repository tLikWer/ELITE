import Foundation
import XCTest
@testable import EliteAutomation

private final class TestHost: EAActionHost {
    var calls: [EAActionRequest] = []
    var live: [String: EAValue] = [:]
    var operation: ((EAActionRequest, @escaping (Result<EAValue, Error>) -> Void) -> EACancellation?)?
    func values(for context: EAExecutionContext) -> [String: EAValue] { self.live }
    func execute(_ request: EAActionRequest, completion: @escaping (Result<EAValue, Error>) -> Void) -> EACancellation? {
        self.calls.append(request)
        if let operation { return operation(request, completion) }
        completion(.success(request.parameters["value"] ?? .bool(true))); return nil
    }
}

final class EliteAutomationTests: XCTestCase {
    private func event(_ id: String = UUID().uuidString, values: [String: EAValue] = [:], date: Date = Date()) -> EAEvent { EAEvent(id: id, kind: "manual", accountId: "a", values: values, date: date) }
    private func registry() -> EARegistry { let registry = EARegistry(); registry.register(.init(id: "test", title: "Test", category: "Test", kind: .action, parameters: [.init(id: "value", title: "Value", types: [.any], required: false)])); registry.register(.init(id: "send", title: "Send", category: "Test", kind: .action, permissions: ["telegram.write"])); return registry }
    private func execute(_ automation: EAAutomation, store: EAStore? = nil, registry: EARegistry? = nil, host: TestHost = TestHost(), event: EAEvent? = nil, dryRun: Bool = false, limits: EAExecutionLimits = EAExecutionLimits()) throws -> EARunRecord {
        let store = store ?? EAStore.inMemory(accountId: "a")
        try store.update { state in state.automations.removeAll { $0.id == automation.id }; state.automations.append(automation) }
        let runtime = EARuntime(store: store, registry: registry ?? self.registry(), host: host, limits: limits)
        let done = self.expectation(description: "finished")
        var record: EARunRecord?
        runtime.run(automationId: automation.id, event: event ?? self.event(), dryRun: dryRun) { record = $0; done.fulfill() }
        self.wait(for: [done], timeout: 5)
        withExtendedLifetime(runtime) {}
        return try XCTUnwrap(record)
    }
    private func directory() throws -> URL { let path = FileManager.default.temporaryDirectory.appendingPathComponent("elite-tests-\(UUID().uuidString)", isDirectory: true); try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true); self.addTeardownBlock { try? FileManager.default.removeItem(at: path) }; return path }
    private func set(_ name: String, _ value: EAExpression, scope: String = "account") -> EABlock { EABlock(kind: .setVariable, parameters: ["name": .literal(.text(name)), "value": value, "scope": .literal(.text(scope))]) }

    func testTypedCodableRoundTripPreservesInt64Identifiers() throws {
        let value = EAValue.object(["chat": .reference(type: .chat, id: "9223372036854775807"), "list": .list([.number(4), .bool(false), .date(100), .null])])
        XCTAssertEqual(try JSONDecoder().decode(EAValue.self, from: JSONEncoder().encode(value)), value)
    }
    func testTimeTransformationAndInterpolation() throws {
        let evaluator = EAEvaluator(registry: self.registry()), context = EAExecutionContext(accountId: "a", event: self.event())
        let expression = EAExpression.transform(.literal(.date(100)), "date.add", [.literal(.number(3600))])
        XCTAssertEqual(try evaluator.evaluate(expression, context: context), .date(3700))
        XCTAssertEqual(try evaluator.evaluate(.interpolate([.literal(.text("Hello ")), .transform(.literal(.text("world")), "text.uppercase", [])]), context: context), .text("Hello WORLD"))
    }
    func testIncompatibleValuesFailInsteadOfCoercing() throws {
        let evaluator = EAEvaluator(registry: self.registry()), context = EAExecutionContext(accountId: "a", event: self.event())
        XCTAssertThrowsError(try evaluator.evaluate(.transform(.literal(.bool(true)), "number.add", [.literal(.number(1))]), context: context))
        XCTAssertThrowsError(try evaluator.evaluate(.compare(.literal(.text("10")), .greater, .literal(.number(2)), caseSensitive: true), context: context))
        XCTAssertThrowsError(try evaluator.evaluate(.transform(.literal(.number(1)), "number.divide", [.literal(.number(0))]), context: context))
    }
    func testUnicodeConditionsAndNestedBooleanGroups() throws {
        let evaluator = EAEvaluator(registry: self.registry()), context = EAExecutionContext(accountId: "a", event: self.event(values: ["text": .text("ПРИВЕТ, мир")]))
        let condition = EACondition.all([.compare(.event("text"), .contains, .literal(.text("привет")), caseSensitive: false), .not(.compare(.event("text"), .endsWith, .literal(.text("!")), caseSensitive: true))])
        XCTAssertTrue(try evaluator.evaluate(condition, context: context))
    }
    func testNestedObjectPropertiesAndListTransforms() throws {
        let evaluator = EAEvaluator(registry: self.registry()), context = EAExecutionContext(accountId: "a", event: self.event(values: ["sender": .object(["name": .text("Mom")])]))
        XCTAssertEqual(try evaluator.evaluate(.event("sender.name"), context: context), .text("Mom"))
        let list = EAExpression.transform(.literal(.text("b,a")), "text.split", [.literal(.text(","))])
        XCTAssertEqual(try evaluator.evaluate(.transform(.transform(list, "list.sort", []), "list.item", [.literal(.number(1))]), context: context), .text("a"))
        XCTAssertThrowsError(try evaluator.evaluate(.transform(list, "list.item", [.literal(.number(0))]), context: context))
    }
    func testAccountStorageRoundtripIsolationAndObserver() throws {
        let directory = try self.directory(), store = try EAStore(directory: directory, accountId: "a")
        var observed = 0
        let token = store.observe { observed += 1; _ = store.snapshot() }
        try store.update { $0.variables["name"] = .text("Alice") }
        XCTAssertEqual(observed, 1)
        XCTAssertEqual(try EAStore(directory: directory, accountId: "a").snapshot().variables["name"], .text("Alice"))
        XCTAssertNil(try EAStore(directory: directory, accountId: "b").snapshot().variables["name"])
        token.cancel(); try store.update { $0.variables["name"] = .text("Bob") }; XCTAssertEqual(observed, 1)
    }
    func testSavedValueIsAvailableAsPreviousResultAndNamedBlockResult() throws {
        let value = EABlock(id: "saved", kind: .setVariable, parameters: ["name": .literal(.text("score")), "value": .literal(.number(7))])
        for expression: EAExpression in [.result("saved"), .variable("lastResult")] {
            let workflow = EAAutomation(name: "Score", blocks: [value, .init(kind: .returnValue, parameters: ["value": expression])])
            XCTAssertEqual(try self.execute(workflow, dryRun: true).result, .number(7))
        }
    }

    func testNestedLoopsRestoreOuterItemAndIndex() throws {
        let store = EAStore.inMemory(accountId: "a")
        let inner = EABlock(kind: .forEach, parameters: ["list": .literal(.list([.text("inner")])), "item": .literal(.text("alias"))], children: [])
        let outer = EABlock(kind: .forEach, parameters: ["list": .literal(.list([.text("A"), .text("B")])), "item": .literal(.text("alias"))],
            children: [inner, self.set("seen", .interpolate([.variable("alias"), .variable("loop.item")])), self.set("index", .variable("loop.index"))])
        let workflow = EAAutomation(name: "Nested", blocks: [self.set("alias", .literal(.text("before")), scope: "run"), outer, .init(kind: .returnValue, parameters: ["value": .variable("alias")])])
        XCTAssertEqual(try self.execute(workflow, store: store).result, .text("before"))
        XCTAssertEqual(store.snapshot().variables["seen"], .text("BB"))
        XCTAssertEqual(store.snapshot().variables["index"], .number(2))
    }

    func testPreviewCanCallUnapprovedNetworkWorkflowWithoutSending() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost()
        let target = EAAutomation(name: "Send", blocks: [.init(kind: .action, component: "send")])
        try store.update { $0.automations = [target] }
        let caller = EAAutomation(name: "Caller", blocks: [.init(kind: .call, parameters: ["automationId": .literal(.text(target.id))])])
        XCTAssertEqual(try self.execute(caller, store: store, host: host, dryRun: true).status, .succeeded)
        XCTAssertEqual(try self.execute(caller, store: store, host: host).status, .failed)
        XCTAssertTrue(host.calls.isEmpty)
    }

    func testTimeAndDurationAcceptedByEditorAlsoValidateAndExecute() throws {
        let registry = self.registry()
        let parameters: [EAParameterDescriptor] = [.init(id: "seconds", title: "Duration", types: [.duration]), .init(id: "start", title: "Time", types: [.time])]
        registry.register(.init(id: "timing", title: "Timing", category: "Test", kind: .action, parameters: parameters))
        let block = EABlock(kind: .action, component: "timing", parameters: ["seconds": .literal(.number(2.5)), "start": .literal(.date(123))])
        let workflow = EAAutomation(name: "Timing", blocks: [block])
        XCTAssertTrue(registry.validate(workflow).isEmpty)
        XCTAssertEqual(try self.execute(workflow, registry: registry).status, .succeeded)
        XCTAssertFalse(EAValueType.text.isCompatible(with: [.time, .duration]))
    }

    func testActionParameterConstraintsApplyToDraftsPreviewsAndLiveValues() throws {
        let registry = self.registry()
        let parameter = EAParameterDescriptor(id: "text", title: "Message", types: [.text])
        registry.register(.init(id: "sendText", title: "Send", category: "Test", kind: .action, parameters: [parameter]))
        registry.registerParameterValidator(for: "sendText", parameter: "text") { value in
            guard case let .text(text) = value else { return "Unexpected type" }
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Add message text" : nil
        }
        func workflow(_ value: EAExpression) -> EAAutomation {
            EAAutomation(name: "Send", blocks: [.init(id: "send", kind: .action, component: "sendText", parameters: ["text": value])])
        }
        for (invalid, message): (EAValue, String) in [(.text(" \n"), "Add message text"), (.null, "Choose Message"), (.number(1), "Message has an incompatible value")] {
            let literal = workflow(.literal(invalid))
            XCTAssertEqual(registry.validate(literal), [.init(severity: .error, message: message, path: "send")])
            let dynamic = workflow(.event("input"))
            XCTAssertTrue(registry.validate(dynamic).isEmpty)
            for preview in [true, false] {
                let host = TestHost()
                let record = try self.execute(dynamic, registry: registry, host: host, event: self.event(values: ["input": invalid]), dryRun: preview)
                XCTAssertEqual(record.status, .failed)
                XCTAssertEqual(record.error, message)
                XCTAssertTrue(host.calls.isEmpty)
            }
        }
        let host = TestHost()
        for expression: EAExpression in [.literal(.text("Hello")), .event("input")] {
            let valid = workflow(expression)
            XCTAssertTrue(registry.validate(valid).isEmpty)
            for preview in [true, false] {
                let previousCalls = host.calls.count
                let record = try self.execute(valid, registry: registry, host: host, event: self.event(values: ["input": .text("Hello")]), dryRun: preview)
                XCTAssertEqual(record.status, .succeeded)
                XCTAssertEqual(record.steps.last?.input["text"], .text("Hello"))
                XCTAssertEqual(host.calls.count, previousCalls + (preview ? 0 : 1))
            }
        }
    }

    func testPreviewUsesOneSettingsSnapshotForLaterActions() throws {
        let registry = self.registry(), host = TestHost()
        host.live["muted"] = .bool(false)
        registry.registerPreview(for: "test") { values, context in
            if let value = values["value"] { context.variables["muted"] = value }
            return context.variables["muted"] ?? .null
        }
        let set = EABlock(kind: .action, component: "test", parameters: ["value": .literal(.bool(true))])
        let get = EABlock(kind: .action, component: "test")
        let workflow = EAAutomation(name: "Mute", blocks: [set, get, .init(kind: .returnValue, parameters: ["value": .variable("lastResult")])])
        let record = try self.execute(workflow, registry: registry, host: host, dryRun: true)
        XCTAssertEqual(record.status, .succeeded)
        XCTAssertEqual(record.result, .bool(true))
        XCTAssertEqual(host.live["muted"], .bool(false))
        XCTAssertTrue(host.calls.isEmpty)
    }

    func testAskEachTimeUsesSampleOnlyInPreviewAndCancelStopsTheSend() throws {
        let registry = self.registry()
        registry.register(.askForText)
        let host = TestHost()
        let prompt = EABlock(kind: .action, component: EAComponentDescriptor.askForText.id, parameters: ["previewResult": .literal(.text("Demo"))])
        let send = EABlock(kind: .action, component: "send", parameters: ["value": .interpolate([.literal(.text("Answer: ")), .result(prompt.id)])])
        let workflow = EAAutomation(name: "Ask and send", blocks: [prompt, send], permissions: ["telegram.write"])
        let preview = try self.execute(workflow, registry: registry, host: host, dryRun: true)
        XCTAssertEqual(preview.status, .succeeded)
        XCTAssertEqual(preview.steps.last?.input["value"], .text("Answer: Demo"))
        XCTAssertTrue(host.calls.isEmpty)
        host.operation = { request, complete in
            complete(.success(request.action == prompt.component ? .text("Actual") : .bool(true)))
            return nil
        }
        let live = try self.execute(workflow, registry: registry, host: host)
        XCTAssertEqual(live.status, .succeeded)
        XCTAssertEqual(host.calls.last?.parameters["value"], .text("Answer: Actual"))
        host.calls.removeAll()
        host.operation = { _, complete in complete(.failure(EAError.cancelled)); return nil }
        let cancelled = try self.execute(workflow, registry: registry, host: host)
        XCTAssertEqual(cancelled.status, .cancelled)
        XCTAssertEqual(host.calls.map(\.action), [prompt.component])
    }

    func testPreviewDoesNotTakeFalseBranchOnUnknownServerResult() throws {
        let send = EABlock(kind: .action, component: "send")
        let branch = EABlock(kind: .condition, condition: .compare(.result(send.id), .equal, .literal(.bool(true)), caseSensitive: false))
        let record = try self.execute(EAAutomation(name: "Server result", blocks: [send, branch]), dryRun: true)
        XCTAssertEqual(record.status, .failed)
        XCTAssertTrue(record.error?.contains("live run") == true)
        XCTAssertEqual(record.steps.map(\.blockId), [send.id])
    }

    func testFailedTransactionIsAtomic() throws {
        let store = EAStore.inMemory(accountId: "a")
        XCTAssertThrowsError(try store.update { $0.variables["x"] = .number(1); throw EAError.invalid("abort") })
        XCTAssertNil(store.snapshot().variables["x"])
    }
    func testCorruptionIsPreservedAndReported() throws {
        let directory = try self.directory(); _ = try EAStore(directory: directory, accountId: "a")
        let file = directory.appendingPathComponent("61/automations-v1.json")
        let bytes = Data("broken".utf8); try bytes.write(to: file)
        XCTAssertThrowsError(try EAStore(directory: directory, accountId: "a"))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
    func testImportRequiresPermissionsClonesAndDisables() throws {
        let source = EAStore.inMemory(accountId: "a"), destination = EAStore.inMemory(accountId: "b"), registry = self.registry()
        let automation = EAAutomation(name: "Sender", enabled: true, blocks: [.init(kind: .action, component: "send")], permissions: ["telegram.write"])
        try source.update { $0.automations = [automation] }
        let review = try destination.reviewImport(data: source.export(automationIds: [automation.id]), registry: registry)
        XCTAssertEqual(review.requiredPermissions, ["telegram.write"])
        XCTAssertThrowsError(try destination.importReviewed(review, permissions: []))
        try destination.importReviewed(review, permissions: ["telegram.write"])
        let imported = try XCTUnwrap(destination.snapshot().automations.first)
        XCTAssertNotEqual(imported.id, automation.id); XCTAssertFalse(imported.enabled); XCTAssertNotEqual(imported.blocks[0].id, automation.blocks[0].id)
    }
    func testClearingWorkflowHistoryKeepsOtherWorkflowsActiveRunsAndNewArrivals() {
        func run(_ id: String, workflow: String, status: EARunStatus) -> EARunRecord {
            var record = EARunRecord(id: id, automationId: workflow, event: self.event(), dryRun: false)
            record.status = status
            return record
        }
        var state = EAState()
        state.history = [run("old", workflow: "a", status: .succeeded), run("active", workflow: "a", status: .running),
                         run("other", workflow: "b", status: .failed)]
        XCTAssertEqual(state.runHistory(for: "a").map(\.id), ["active", "old"])
        let shown = Set(state.runHistory(for: nil).map(\.id))
        state.history.append(run("new", workflow: "a", status: .succeeded))
        state.clearCompletedRuns(shown, for: "a")
        XCTAssertEqual(state.runHistory(for: nil).map(\.id), ["new", "other", "active"])
    }

    func testExportFollowsEachGestureAndNestedButtonReferences() throws {
        let source = EAStore.inMemory(accountId: "a")
        let hold = EAAutomation(name: "Hold", trigger: "button.pressed")
        let twice = EAAutomation(name: "Twice", trigger: "button.pressed")
        let counter = EAButton(title: "Counter", longPressAutomationId: hold.id, doublePressAutomationId: twice.id)
        let reset = EABlock(kind: .action, component: "button.reset", parameters: ["buttonId": .literal(.text(counter.id))])
        let owner = EAAutomation(name: "Reset", blocks: [.init(kind: .condition, otherwise: [reset], condition: .all([]))])
        var doubleAction = twice
        doubleAction.blocks = [reset] // The gesture also edits its own button.
        let unrelated = EAButton(title: "Other")
        try source.update { $0.automations = [hold, doubleAction, owner]; $0.buttons = [counter, unrelated] }

        for root in [hold, twice, owner] {
            let target = EAStore.inMemory(accountId: "b")
            let review = try target.reviewImport(data: source.export(automationIds: [root.id]), registry: self.registry())
            try target.importReviewed(review, permissions: review.requiredPermissions)
            let state = target.snapshot()
            XCTAssertEqual(state.buttons.count, 1)
            let imported = try XCTUnwrap(state.buttons.first)
            XCTAssertEqual(imported.title, counter.title)
            XCTAssertNotEqual(imported.id, counter.id)
            XCTAssertEqual(imported.automationId, "")
            XCTAssertEqual(imported.longPressAutomationId, state.automations.first { $0.name == hold.name }?.id)
            let importedDouble = try XCTUnwrap(state.automations.first { $0.name == twice.name })
            XCTAssertEqual(imported.doublePressAutomationId, importedDouble.id)
            XCTAssertEqual(importedDouble.blocks.first?.parameters["buttonId"], .literal(.text(imported.id)))
            if root.id == owner.id {
                let workflow = try XCTUnwrap(state.automations.first { $0.name == owner.name })
                XCTAssertEqual(workflow.blocks.first?.otherwise.first?.parameters["buttonId"], .literal(.text(imported.id)))
            }
        }
        let target = EAStore.inMemory(accountId: "c")
        let standalone = try target.reviewImport(data: source.export(automationIds: [], buttonIds: [unrelated.id]), registry: self.registry())
        XCTAssertTrue(standalone.automations.isEmpty)
        XCTAssertEqual(standalone.buttons.map(\.id), [unrelated.id])
        try target.importReviewed(standalone, permissions: [])
        XCTAssertEqual(target.snapshot().buttons.map(\.title), [unrelated.title])
        XCTAssertThrowsError(try source.export(automationIds: [], buttonIds: ["removed"]))

    }

    func testSharingDraftIncludesLinkedWorkflowsAndLeavesLiveVersionUntouched() throws {
        let store = EAStore.inMemory(accountId: "a")
        let saved = EAAutomation(name: "Original", enabled: true, permissions: ["telegram.write"])
        let target = EAAutomation(name: "Called workflow")
        let long = EAAutomation(name: "Hold", trigger: "button.pressed")
        var draft = saved
        draft.name = "Unsaved title"
        draft.blocks = [EABlock(kind: .call, parameters: ["automationId": .literal(.text(target.id))])]
        try store.update { state in
            state.automations = [saved, target, long]
            state.drafts[saved.id] = draft
            state.buttons = [EAButton(title: "Chat button", automationId: saved.id, longPressAutomationId: long.id)]
        }
        let package = try store.export(automationIds: [saved.id], editing: draft)
        let review = try store.reviewImport(data: package, registry: self.registry())
        XCTAssertEqual(Set(review.automations.map(\.id)), [saved.id, target.id, long.id])
        let shared = try XCTUnwrap(review.automations.first { $0.id == saved.id })
        XCTAssertEqual(shared.name, draft.name)
        XCTAssertFalse(shared.enabled)
        XCTAssertTrue(shared.permissions.isEmpty)
        XCTAssertEqual(store.snapshot().automations.first, saved)
        XCTAssertEqual(store.snapshot().drafts[saved.id], draft)
    }

    func testDryRunDoesNotTouchHostOrPersistentState() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost()
        let automation = EAAutomation(name: "Dry", blocks: [self.set("x", .literal(.number(3))), .init(kind: .action, component: "send")])
        let record = try self.execute(automation, store: store, host: host, dryRun: true)
        XCTAssertEqual(record.status, .succeeded); XCTAssertEqual(record.steps.count, 2); XCTAssertTrue(host.calls.isEmpty); XCTAssertNil(store.snapshot().variables["x"]); XCTAssertTrue(store.snapshot().history.isEmpty)
    }
    func testConditionsAndLoopsShareTypedResults() throws {
        let store = EAStore.inMemory(accountId: "a")
        let automation = EAAutomation(name: "Loop", blocks: [self.set("count", .literal(.number(0))), .init(kind: .repeatCount, parameters: ["count": .literal(.number(3))], children: [self.set("count", .transform(.variable("count"), "number.add", [.literal(.number(1))]))]), .init(kind: .returnValue, parameters: ["value": .variable("count")])])
        let result = try self.execute(automation, store: store)
        XCTAssertEqual(result.status, .succeeded); XCTAssertEqual(result.result, .number(3)); XCTAssertEqual(store.snapshot().variables["count"], .number(3))
    }
    func testCallReturnsToCallerAndRecursionIsRejected() throws {
        let store = EAStore.inMemory(accountId: "a"), child = EAAutomation(name: "Child", blocks: [.init(kind: .returnValue, parameters: ["value": .literal(.text("returned"))])])
        try store.update { $0.automations = [child] }
        let call = EABlock(kind: .call, parameters: ["automationId": .literal(.text(child.id))])
        let parent = EAAutomation(name: "Parent", blocks: [call, self.set("value", .result(call.id))])
        XCTAssertEqual(try self.execute(parent, store: store).status, .succeeded); XCTAssertEqual(store.snapshot().variables["value"], .text("returned"))
        let cyclic = EAAutomation(id: "cycle", name: "Cycle", blocks: [.init(kind: .call, parameters: ["automationId": .literal(.text("cycle"))])])
        XCTAssertEqual(try self.execute(cyclic).status, .failed)
    }
    func testExecutionBudgetStopsLargeLoops() throws {
        let automation = EAAutomation(name: "Too much", blocks: [.init(kind: .repeatCount, parameters: ["count": .literal(.number(100000000000))], children: [.init(kind: .action, component: "test")])])
        let host = TestHost(); XCTAssertEqual(try self.execute(automation, host: host).status, .failed); XCTAssertTrue(host.calls.isEmpty)
    }
    func testPermissionsAndExpiredEventsStopNetwork() throws {
        let host = TestHost(), action = EABlock(kind: .action, component: "send")
        XCTAssertEqual(try self.execute(EAAutomation(name: "No grant", blocks: [action]), host: host).status, .failed)
        XCTAssertEqual(try self.execute(EAAutomation(name: "Expired", blocks: [action], permissions: ["telegram.write"]), host: host, event: self.event(date: Date().addingTimeInterval(-120))).status, .failed)
        XCTAssertTrue(host.calls.isEmpty)
    }
    func testEffectsAreClaimedBeforeCallingHostAndNeverReplayed() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), automation = EAAutomation(name: "Send", blocks: [.init(kind: .action, component: "send")], permissions: ["telegram.write"])
        host.operation = { request, complete in XCTAssertNotNil(store.snapshot().claimedEffects[request.idempotencyKey]); complete(.success(.bool(true))); return nil }
        XCTAssertEqual(try self.execute(automation, store: store, host: host, event: self.event("stable")).status, .succeeded)
        XCTAssertEqual(try self.execute(automation, store: store, host: host, event: self.event("stable")).status, .failed)
        XCTAssertEqual(host.calls.count, 1)
    }
    func testFloodWaitBlocksSubsequentRunsWithoutRetry() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), automation = EAAutomation(name: "Send", blocks: [.init(kind: .action, component: "send")], permissions: ["telegram.write"])
        host.operation = { _, complete in complete(.failure(EAError.floodWait(120))); return nil }
        XCTAssertEqual(try self.execute(automation, store: store, host: host).status, .failed)
        XCTAssertEqual(try self.execute(automation, store: store, host: host).status, .failed)
        XCTAssertEqual(host.calls.count, 1); XCTAssertNotNil(store.snapshot().variables["__floodWaitUntil"])
    }
    func testDuplicateHostCallbackOnlyAdvancesOnce() throws {
        let host = TestHost(); host.operation = { _, complete in complete(.success(.bool(true))); complete(.success(.bool(false))); return nil }
        let record = try self.execute(EAAutomation(name: "Callbacks", blocks: [.init(kind: .action, component: "test"), .init(kind: .action, component: "test")]), host: host)
        XCTAssertEqual(record.status, .succeeded); XCTAssertEqual(record.steps.count, 2); XCTAssertEqual(host.calls.count, 2)
    }
    func testButtonStateDryRunResetAndPressedContext() throws {
        let store = EAStore.inMemory(accountId: "a"), button = EAButton(title: "Eye")
        try store.update { $0.buttons = [button] }
        let automation = EAAutomation(name: "Button", blocks: [.init(kind: .action, component: "button.setState", parameters: ["value": .literal(.text("loading"))]), .init(kind: .action, component: "button.current")])
        XCTAssertEqual(try self.execute(automation, store: store, event: self.event(values: ["buttonId": .text(button.id)]), dryRun: true).status, .succeeded)
        XCTAssertEqual(store.snapshot().buttons[0].state, .normal)
        XCTAssertEqual(try self.execute(automation, store: store, event: self.event(values: ["buttonId": .text(button.id)])).status, .succeeded)
        XCTAssertEqual(store.snapshot().buttons[0].resolvingAppearance().state, .loading)
    }
    func testButtonOpacityActionAndReset() throws {
        let store = EAStore.inMemory(accountId: "a")
        let button = EAButton(title: "Opacity", opacity: 0.8)
        try store.update { $0.buttons = [button] }
        let event = self.event(values: ["buttonId": .text(button.id)])
        for (opacity, expected) in [(0.25, EARunStatus.succeeded), (2.0, .failed)] {
            let action = EABlock(kind: .action, component: "button.set", parameters: ["property": .literal(.text("opacity")), "value": .literal(.number(opacity))])
            XCTAssertEqual(try self.execute(EAAutomation(name: "Opacity", blocks: [action]), store: store, event: event).status, expected)
            XCTAssertEqual(store.snapshot().buttons[0].resolvingAppearance().opacity, 0.25)
        }
        let reset = EAAutomation(name: "Reset", blocks: [.init(kind: .action, component: "button.reset")])
        XCTAssertEqual(try self.execute(reset, store: store, event: event).status, .succeeded)
        XCTAssertEqual(store.snapshot().buttons[0].resolvingAppearance().opacity, 0.8)
    }
    func testChatVariablesAreAccountAndChatScoped() throws {
        let store = EAStore.inMemory(accountId: "a"), automation = EAAutomation(name: "Count", blocks: [self.set("count", .literal(.number(7)), scope: "chat")])
        XCTAssertEqual(try self.execute(automation, store: store, event: self.event(values: ["chat": .reference(type: .chat, id: "123")])).status, .succeeded)
        XCTAssertEqual(store.snapshot().chatVariables["123"]?["count"], .number(7)); XCTAssertNil(store.snapshot().chatVariables["456"]); XCTAssertNil(store.snapshot().variables["count"])
    }
    func testCancellationStopsWaitingContinuation() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), automation = EAAutomation(name: "Wait", blocks: [.init(kind: .wait, parameters: ["duration": .literal(.number(3))]), .init(kind: .action, component: "test")])
        try store.update { $0.automations = [automation] }
        let runtime = EARuntime(store: store, registry: self.registry(), host: host), done = self.expectation(description: "cancelled")
        let token = runtime.run(automationId: automation.id, event: self.event()) { XCTAssertEqual($0.status, .cancelled); done.fulfill() }
        token.cancel(); self.wait(for: [done], timeout: 3); XCTAssertTrue(host.calls.isEmpty); withExtendedLifetime(runtime) {}
    }
    func testFreshHostVariablesDriveBranchAtExecutionTime() throws {
        let host = TestHost(); host.live["anonymous"] = .bool(true)
        let branch = EABlock(kind: .condition, children: [.init(kind: .returnValue, parameters: ["value": .literal(.text("on"))])], otherwise: [.init(kind: .returnValue, parameters: ["value": .literal(.text("off"))])], condition: .compare(.variable("anonymous"), .equal, .literal(.bool(true)), caseSensitive: true))
        XCTAssertEqual(try self.execute(EAAutomation(name: "Live", blocks: [branch]), host: host).result, .text("on"))
    }
    func testWrongAccountAndCausalCycleCannotExecute() throws {
        let automation = EAAutomation(id: "causal", name: "Causal", blocks: [.init(kind: .action, component: "test")]), host = TestHost()
        var wrong = self.event(); wrong.accountId = "other"
        XCTAssertEqual(try self.execute(automation, host: host, event: wrong).status, .failed)
        var cycle = self.event(); cycle.causation = ["causal"]
        XCTAssertEqual(try self.execute(automation, host: host, event: cycle).status, .failed); XCTAssertTrue(host.calls.isEmpty)
    }
    func testQueuedCountersReadCommittedPreviousRun() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), automation = EAAutomation(name: "Counter", blocks: [self.set("count", .transform(.variable("count"), "number.add", [.literal(.number(1))]))])
        try store.update { $0.automations = [automation]; $0.variables["count"] = .number(0) }
        let runtime = EARuntime(store: store, registry: self.registry(), host: host), done = self.expectation(description: "two counters"); done.expectedFulfillmentCount = 2
        runtime.run(automationId: automation.id, event: self.event()) { XCTAssertEqual($0.status, .succeeded); done.fulfill() }
        runtime.run(automationId: automation.id, event: self.event()) { XCTAssertEqual($0.status, .succeeded); done.fulfill() }
        self.wait(for: [done], timeout: 3); XCTAssertEqual(store.snapshot().variables["count"], .number(2)); withExtendedLifetime(runtime) {}
    }
    func testDuplicateEventsAndSelfTriggeredVariableDoNotLoop() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost()
        let automation = EAAutomation(name: "Causal counter", trigger: "variable.changed", enabled: true, blocks: [self.set("value", .literal(.number(1))), .init(kind: .action, component: "test")])
        let marker = EAAutomation(name: "Marker")
        try store.update { $0.automations = [automation, marker] }
        let runtime = EARuntime(store: store, registry: self.registry(), host: host), done = self.expectation(description: "drained")
        let event = EAEvent(id: "same", kind: "variable.changed", accountId: "a")
        runtime.dispatch(event: event); runtime.dispatch(event: event)
        runtime.run(automationId: marker.id, event: self.event()) { _ in done.fulfill() }
        self.wait(for: [done], timeout: 3); XCTAssertEqual(host.calls.count, 1); XCTAssertEqual(store.snapshot().history.filter { $0.automationId == automation.id }.count, 1); withExtendedLifetime(runtime) {}
    }
    func testNetworkRateReservationSurvivesRuntimeReplacement() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), automation = EAAutomation(name: "Rate", blocks: [.init(kind: .action, component: "send")], permissions: ["telegram.write"])
        try store.update { $0.networkReservations = Array(repeating: Date(), count: 60) }
        XCTAssertEqual(try self.execute(automation, store: store, host: host).status, .failed); XCTAssertTrue(host.calls.isEmpty)
    }
    func testDisabledScheduleIsAdvancedButDoesNotRun() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), scheduled = EAAutomation(name: "Disabled", trigger: "schedule.due", enabled: false, blocks: [.init(kind: .action, component: "test")]), marker = EAAutomation(name: "Marker")
        try store.update { $0.automations = [scheduled, marker]; $0.schedules = [.init(automationId: scheduled.id, nextDate: Date().addingTimeInterval(-1), interval: 60)] }
        let runtime = EARuntime(store: store, registry: self.registry(), host: host), done = self.expectation(description: "ticked")
        runtime.tick(); runtime.run(automationId: marker.id, event: self.event()) { _ in done.fulfill() }
        self.wait(for: [done], timeout: 3); XCTAssertTrue(host.calls.isEmpty); XCTAssertGreaterThan(store.snapshot().schedules[0].nextDate, Date()); withExtendedLifetime(runtime) {}
    }
    func testSchemaVersionCannotBeSilentlyDowngraded() throws {
        let directory = try self.directory(), store = try EAStore(directory: directory, accountId: "a")
        try store.update { $0.variables["x"] = .number(1) }
        let file = directory.appendingPathComponent("61/automations-v1.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]); json["version"] = 99
        let bytes = try JSONSerialization.data(withJSONObject: json); try bytes.write(to: file)
        XCTAssertThrowsError(try EAStore(directory: directory, accountId: "a")); XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
    func testImportRemapsDependenciesButtonsAndMagicResults() throws {
        let store = EAStore.inMemory(accountId: "a"), destination = EAStore.inMemory(accountId: "b"), registry = self.registry()
        let child = EAAutomation(name: "Child", blocks: [.init(kind: .returnValue, parameters: ["value": .literal(.number(9))])])
        let first = EABlock(kind: .call, parameters: ["automationId": .literal(.text(child.id))])
        var button = EAButton(title: "Test")
        let parent = EAAutomation(name: "Parent", blocks: [first, .init(kind: .action, component: "button.setBadge", parameters: ["buttonId": .literal(.text(button.id)), "value": .transform(.result(first.id), "value.text", [])])])
        button.automationId = parent.id
        try store.update { $0.automations = [parent, child]; $0.buttons = [button] }
        let review = try destination.reviewImport(data: store.export(automationIds: [parent.id]), registry: registry)
        XCTAssertEqual(review.automations.count, 2)
        try destination.importReviewed(review, permissions: [])
        let imported = try XCTUnwrap(destination.snapshot().automations.first(where: { $0.name == "Parent" })), importedChild = try XCTUnwrap(destination.snapshot().automations.first(where: { $0.name == "Child" }))
        XCTAssertEqual(imported.blocks[0].parameters["automationId"], .literal(.text(importedChild.id)))
        XCTAssertEqual(imported.blocks[1].parameters["buttonId"], .literal(.text(destination.snapshot().buttons[0].id)))
        XCTAssertEqual(imported.blocks[1].parameters["value"], .transform(.result(imported.blocks[0].id), "value.text", []))
    }
    func testEditableSettingToggleUsesCurrentSettingAndOnlyThePressedButton() throws {
        let store = EAStore.inMemory(accountId: "a")
        let pressed = EAButton(title: "Privacy")
        let other = EAButton(title: "Other")
        try store.update { $0.buttons = [pressed, other] }
        let registry = self.registry()
        registry.register(.init(id: "anonymous.set", title: "Read receipts", category: "Elite", kind: .action, parameters: [.init(id: "enabled", title: "Enabled", types: [.boolean])], permissions: ["local.settings"]))
        let host = TestHost()
        host.live["anonymous"] = .bool(false)
        host.operation = { [weak host] request, complete in
            host?.live["anonymous"] = request.parameters["enabled"]
            complete(.success(request.parameters["enabled"] ?? .null))
            return nil
        }
        var toggle = EABlock.settingToggle(key: "anonymous")
        toggle.otherwise[1].parameters["value"] = .literal(.text("moon.fill"))
        var workflow = EAAutomation(name: "Privacy", trigger: "button.pressed", blocks: [toggle])
        XCTAssertEqual(registry.permissions(for: workflow), ["local.settings"])
        let press = { EAEvent(kind: "button.pressed", accountId: "a", values: pressed.pressValues(gesture: "tap")) }
        let denied = try self.execute(workflow, store: store, registry: registry, host: host, event: press())
        XCTAssertEqual(denied.status, .failed)
        XCTAssertTrue(host.calls.isEmpty)
        XCTAssertEqual(store.snapshot().buttons, [pressed, other])
        workflow.permissions = registry.permissions(for: workflow)
        for (enabled, icon) in [(true, "moon.fill"), (false, "eye")] {
            let record = try self.execute(workflow, store: store, registry: registry, host: host, event: press())
            XCTAssertEqual(record.status, .succeeded, record.error ?? "")
            XCTAssertEqual(host.live["anonymous"], .bool(enabled))
            XCTAssertEqual(store.snapshot().buttons[0].resolvingAppearance().icon, icon)
            XCTAssertEqual(store.snapshot().buttons[1], other)
        }
    }

    func testButtonDraftPreviewUsesGestureAndKeepsLiveButtonUntouched() throws {
        let store = EAStore.inMemory(accountId: "a")
        let saved = EAButton(title: "Toggle", state: .success)
        try store.update { $0.buttons = [saved] }
        let draft = EAAutomation(name: "Unsaved gesture", trigger: "button.pressed", blocks: [
            .init(kind: .action, component: "button.setTitle", parameters: ["value": .event("gesture")]),
            .init(kind: .action, component: "button.current")
        ])
        let host = TestHost(), runtime = EARuntime(store: store, registry: EARegistry(), host: host)
        for gesture in ["tap", "long", "double"] {
            let event = EAEvent(kind: "button.pressed", accountId: "a", values: saved.pressValues(gesture: gesture))
            let done = self.expectation(description: "preview " + gesture)
            runtime.preview(automation: draft, event: event) { record in
                XCTAssertEqual(record.status, .succeeded, record.error ?? "")
                XCTAssertEqual(record.event.values["buttonState"], .text("success"))
                guard case let .object(button)? = record.steps.last?.result else { XCTFail("Missing pressed button"); done.fulfill(); return }
                XCTAssertEqual(button["id"], .text(saved.id))
                XCTAssertEqual(button["title"], .text(gesture))
                done.fulfill()
            }
            self.wait(for: [done], timeout: 5)
        }
        XCTAssertEqual(store.snapshot().buttons, [saved])
        XCTAssertTrue(store.snapshot().history.isEmpty)
        XCTAssertTrue(store.snapshot().automations.isEmpty)
        XCTAssertTrue(host.calls.isEmpty)
    }

    func testChatButtonDispatchRunsOnlyTheAssignedGestureAndExplicitSubscribersInPriorityOrder() throws {
        let store = EAStore.inMemory(accountId: "a")
        let button = EAButton(title: "A", automationId: "tap", longPressAutomationId: "long", doublePressAutomationId: "double")
        let other = EAButton(title: "B", automationId: "foreign")
        func workflow(_ id: String, _ trigger: String, _ priority: Int = 0) -> EAAutomation {
            EAAutomation(id: id, name: id, trigger: trigger, enabled: true, priority: priority)
        }
        let documents = [
            workflow("tap", "button.pressed"), workflow("long", "button.pressed"),
            workflow("double", "button.anyPressed"), workflow("foreign", "button.anyPressed"),
            workflow("orphan", "button.pressed"), workflow("first", "button.anyPressed", 1),
            workflow("last", "button.anyPressed", -1),
            EAAutomation(id: "disabled", name: "Disabled", trigger: "button.anyPressed"),
            workflow("barrier", "manual", -100)
        ]
        try store.update { $0.buttons = [button, other]; $0.automations = documents }
        let host = TestHost(), runtime = EARuntime(store: store, registry: EARegistry(), host: host)
        for gesture in ["tap", "long", "double"] {
            let event = EAEvent(kind: "button.anyPressed", accountId: "a", values: button.pressValues(gesture: gesture))
            let handled = self.expectation(description: "bound " + gesture)
            runtime.dispatchButtonPress(event: event) { record in
                XCTAssertEqual(record.automationId, gesture)
                XCTAssertEqual(record.event.kind, "button.pressed")
                handled.fulfill()
            }
            runtime.dispatchButtonPress(event: event) { _ in XCTFail("Duplicate gesture") }
            let finished = self.expectation(description: "finished " + gesture)
            runtime.run(automationId: "barrier", event: self.event()) { _ in finished.fulfill() }
            self.wait(for: [handled, finished], timeout: 5)
            let records = store.snapshot().history.filter { $0.event.id == event.id }
            XCTAssertEqual(records.map(\.automationId), ["first", gesture, "last"])
            XCTAssertEqual(records.map(\.event.kind), ["button.anyPressed", "button.pressed", "button.anyPressed"])
            XCTAssertTrue(records.allSatisfy { $0.status == .succeeded && $0.event.values == event.values })
        }
        let unassigned = EAEvent(kind: "button.anyPressed", accountId: "a", values: other.pressValues(gesture: "double"))
        runtime.dispatchButtonPress(event: unassigned) { _ in XCTFail("No gesture is assigned") }
        let finished = self.expectation(description: "standalone subscribers")
        runtime.run(automationId: "barrier", event: self.event()) { _ in finished.fulfill() }
        self.wait(for: [finished], timeout: 5)
        XCTAssertEqual(store.snapshot().history.filter { $0.event.id == unassigned.id }.map(\.automationId), ["first", "last"])
    }

    func testButtonResetKeepsUserConfigurationAndReservedVariablesCannotChange() throws {
        let store = EAStore.inMemory(accountId: "a")
        var button = EAButton(title: "Eye"); button.appearance = ["bindAnonymous": .bool(true), "haptic": .bool(true), "color": .text("red")]
        try store.update { $0.buttons = [button] }
        let reset = EAAutomation(name: "Reset", blocks: [.init(kind: .action, component: "button.reset")])
        XCTAssertEqual(try self.execute(reset, store: store, event: self.event(values: ["buttonId": .text(button.id)])).status, .succeeded)
        XCTAssertEqual(store.snapshot().buttons[0].appearance, ["bindAnonymous": .bool(true), "haptic": .bool(true)])
        let invalid = EAAutomation(name: "Reserved", blocks: [self.set("system.consentedTestChats", .literal(.list([.text("123")])) )])
        XCTAssertEqual(try self.execute(invalid, store: store).status, .failed); XCTAssertNil(store.snapshot().variables["system.consentedTestChats"])
    }
    func testIdleSchedulerAndUnobservedEventsDoNotWriteStore() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), marker = EAAutomation(name: "Marker")
        try store.update { $0.automations = [marker] }
        let runtime = EARuntime(store: store, registry: self.registry(), host: host), done = self.expectation(description: "drained")
        runtime.tick(); runtime.dispatch(event: EAEvent(kind: "unused", accountId: "a"))
        runtime.run(automationId: marker.id, event: self.event(), dryRun: true) { _ in done.fulfill() }
        self.wait(for: [done], timeout: 3); XCTAssertTrue(store.snapshot().eventReceipts.isEmpty); XCTAssertTrue(store.snapshot().history.isEmpty); withExtendedLifetime(runtime) {}
    }
    func testButtonRemovalBetweenStepsFailsWithoutMutatingAnotherButton() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), target = EAButton(title: "Target"), other = EAButton(title: "Other")
        try store.update { $0.buttons = [target, other] }
        host.operation = { _, completion in try? store.update { $0.buttons.removeAll { $0.id == target.id } }; completion(.success(.bool(true))); return nil }
        let document = EAAutomation(name: "Button race", blocks: [.init(kind: .action, component: "test"), .init(kind: .action, component: "button.setState", parameters: ["value": .literal(.text("loading"))])])
        XCTAssertEqual(try self.execute(document, store: store, host: host, event: self.event(values: ["buttonId": .text(target.id)])).status, .failed)
        XCTAssertEqual(store.snapshot().buttons, [other])
    }
    func testPreviewDoesNotReplaceAnEnabledSavedDocument() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), saved = EAAutomation(id: "live", name: "Live", enabled: true, blocks: [self.set("live", .literal(.number(1)))])
        try store.update { $0.automations = [saved] }
        var draft = saved; draft.name = "Unsaved"; draft.blocks = [self.set("live", .literal(.number(99)))]
        let runtime = EARuntime(store: store, registry: self.registry(), host: host), done = self.expectation(description: "preview")
        runtime.preview(automation: draft, event: self.event()) { XCTAssertEqual($0.status, .succeeded); done.fulfill() }
        self.wait(for: [done], timeout: 3)
        XCTAssertEqual(store.snapshot().automations, [saved]); XCTAssertNil(store.snapshot().variables["live"]); XCTAssertTrue(store.snapshot().history.isEmpty); withExtendedLifetime(runtime) {}
    }
    func testOutgoingCausationPersistsAcrossRestartAndRemainsAccountScoped() throws {
        let directory = try self.directory(), store = try EAStore(directory: directory, accountId: "a")
        try store.recordMessageOrigins(ids: ["123:0:9"], causation: ["first", "second"])
        XCTAssertEqual(try EAStore(directory: directory, accountId: "a").messageOrigin(id: "123:0:9"), ["first", "second"])
        XCTAssertNil(try EAStore(directory: directory, accountId: "b").messageOrigin(id: "123:0:9"))
        XCTAssertNil(store.messageOrigin(id: "123:0:10"))
        XCTAssertNil(store.messageOrigin(id: "123:0:9", now: Date().addingTimeInterval(86400 * 8)))
    }
    func testOutgoingOriginWriteFailureKeepsCommittedMemoryAndDoesNotNotifyObservers() throws {
        let directory = try self.directory(), store = try EAStore(directory: directory, accountId: "a")
        try store.recordMessageOrigins(ids: ["123:0:9"], causation: ["committed"])
        let file = directory.appendingPathComponent("61/automations-v1.json")
        let backup = directory.appendingPathComponent("committed-backup.json")
        let committed = try Data(contentsOf: file)
        var notifications = 0
        let observation = store.observe { notifications += 1 }
        defer { observation.cancel() }

        // A non-empty directory at the destination makes the real atomic filesystem write fail
        // on every host, without depending on administrator privileges or disk exhaustion.
        try FileManager.default.moveItem(at: file, to: backup)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        try Data("block replacement".utf8).write(to: file.appendingPathComponent("blocker"))
        XCTAssertThrowsError(try store.recordMessageOrigins(ids: ["123:0:9", "123:0:10"], causation: ["uncommitted"]))
        XCTAssertEqual(store.messageOrigin(id: "123:0:9"), ["committed"])
        XCTAssertNil(store.messageOrigin(id: "123:0:10"))
        XCTAssertEqual(notifications, 0)
        XCTAssertEqual(try Data(contentsOf: backup), committed)

        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: backup, to: file)
        let reloaded = try EAStore(directory: directory, accountId: "a")
        XCTAssertEqual(reloaded.messageOrigin(id: "123:0:9"), ["committed"])
        XCTAssertNil(reloaded.messageOrigin(id: "123:0:10"))
        try store.recordMessageOrigins(ids: ["123:0:11"], causation: ["later-send"])
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(try EAStore(directory: directory, accountId: "a").messageOrigin(id: "123:0:11"), ["later-send"])
    }
    func testOutgoingOriginsAreExcludedFromExportAndManualSends() throws {
        let store = EAStore.inMemory(accountId: "a"), document = EAAutomation(name: "Empty")
        try store.update { $0.automations = [document] }
        try store.recordMessageOrigins(ids: ["sensitive-local-id"], causation: ["private-origin"])
        try store.recordMessageOrigins(ids: ["manual"], causation: [])
        XCTAssertNil(store.messageOrigin(id: "manual"))
        let export = String(decoding: try store.export(automationIds: [document.id]), as: UTF8.self)
        XCTAssertFalse(export.contains("sensitive-local-id")); XCTAssertFalse(export.contains("private-origin"))
    }
    func testTransformationMetadataReportsCompatibleInputTypes() {
        let registry = self.registry()
        XCTAssertEqual(registry.descriptor(id: "date.add")?.inputTypes, [.date])
        XCTAssertEqual(registry.descriptor(id: "number.add")?.inputTypes, [.number])
        XCTAssertEqual(registry.descriptor(id: "list.item")?.inputTypes, [.list])
        XCTAssertEqual(registry.descriptor(id: "value.text")?.inputTypes, [.any])
    }
    func testImportRejectsMissingHostAssetsBeforeInstallation() throws {
        let store = EAStore.inMemory(accountId: "a"), destination = EAStore.inMemory(accountId: "b"), registry = self.registry()
        registry.register(.init(id: "template.send", title: "Send Template", category: "Messages", kind: .action, parameters: [.init(id: "templateId", title: "Template", types: [.text])]))
        registry.registerImportValidator(actionId: "template.send") { block in block.parameters["templateId"] == .literal(.text("available")) ? nil : "Select a template stored on this device" }
        let document = EAAutomation(name: "Template", blocks: [.init(kind: .action, component: "template.send", parameters: ["templateId": .literal(.text("missing"))])])
        try store.update { $0.automations = [document] }
        let review = try destination.reviewImport(data: store.export(automationIds: [document.id]), registry: registry)
        XCTAssertTrue(review.issues.contains(where: { $0.severity == .error }))
        XCTAssertThrowsError(try destination.importReviewed(review, permissions: [])); XCTAssertTrue(destination.snapshot().automations.isEmpty)
    }
    func testAllImplementedButtonAliasesAreDiscoverableAndRepeatedAnimationsHaveDistinctTokens() throws {
        let registry = self.registry()
        for id in ["get", "current", "set", "reset", "setIcon", "setColor", "setBackground", "setGradient", "setTitle", "setBadge", "setVisibility", "setEnabled", "setState", "animate"] { XCTAssertEqual(registry.descriptor(id: "button." + id)?.kind, .action, id) }
        let store = EAStore.inMemory(accountId: "a"), button = EAButton(title: "Animate")
        try store.update { $0.buttons = [button] }
        var tokens = Set<String>()
        let observation = store.observe { if let token = store.snapshot().buttons.first?.appearance["animationToken"]?.string { tokens.insert(token) } }
        let animation = EABlock(kind: .action, component: "button.animate", parameters: ["value": .literal(.text("pulse"))])
        let document = EAAutomation(name: "Twice", blocks: [animation, .init(kind: .action, component: "button.animate", parameters: ["value": .literal(.text("pulse"))])])
        XCTAssertEqual(try self.execute(document, store: store, registry: registry, event: self.event(values: ["buttonId": .text(button.id)])).status, .succeeded)
        observation.cancel(); XCTAssertEqual(tokens.count, 2)
        let invalid = EAAutomation(name: "Invalid", blocks: [.init(kind: .action, component: "button.animate", parameters: ["value": .literal(.text("unknown"))])])
        XCTAssertEqual(try self.execute(invalid, store: store, event: self.event(values: ["buttonId": .text(button.id)])).status, .failed)
    }
    func testButtonBindingDoesNotOverrideLoadingAndResetRestoresConfiguredState() throws {
        var button = EAButton(title: "Bound", state: .disabled, appearance: ["bindAnonymous": .bool(true), "haptic": .bool(true)])
        XCTAssertEqual(button.resolvingAppearance(variables: ["anonymous": .bool(true)]).state, .disabled)
        button.state = .normal
        XCTAssertEqual(button.resolvingAppearance(variables: ["anonymous": .bool(true)]).state, .active)
        button.appearance["state"] = .text("loading")
        XCTAssertEqual(button.resolvingAppearance(variables: ["anonymous": .bool(true)]).state, .loading)
        button.state = .disabled
        let store = EAStore.inMemory(accountId: "a"); try store.update { $0.buttons = [button] }
        let reset = EAAutomation(name: "Reset", blocks: [.init(kind: .action, component: "button.reset")])
        XCTAssertEqual(try self.execute(reset, store: store, event: self.event(values: ["buttonId": .text(button.id)])).status, .succeeded)
        XCTAssertEqual(store.snapshot().buttons[0].resolvingAppearance().state, .disabled)
        XCTAssertEqual(store.snapshot().buttons[0].appearance["bindAnonymous"], .bool(true))
    }
    func testButtonStateReadUsesSameBindingAsPresentation() throws {
        let host = TestHost(); host.live["anonymous"] = .bool(true)
        let store = EAStore.inMemory(accountId: "a"), button = EAButton(title: "Bound", appearance: ["bindAnonymous": .bool(true)])
        try store.update { $0.buttons = [button] }
        let get = EAAutomation(name: "Get", blocks: [.init(kind: .action, component: "button.current")])
        let record = try self.execute(get, store: store, host: host, event: self.event(values: ["buttonId": .text(button.id)]))
        guard case let .object(fields) = record.result else { return XCTFail("Expected button state") }
        XCTAssertEqual(fields["state"], .text("active")); XCTAssertEqual(fields["icon"], .text("eye.slash"))
    }
    func testChoosingButtonAppearanceReplacesOnlyTheEditedOverride() {
        var button = EAButton(title: "Read receipts", icon: "eye", appearance: [
            "icon": .text("hourglass"), "title": .text("Working"), "badge": .text("3"), "haptic": .bool(true)
        ])
        XCTAssertEqual(button.resolvingAppearance().icon, "hourglass")
        button.editBaseAppearance(replacing: ["icon"]) { $0.icon = "eye" }
        let displayed = button.resolvingAppearance()
        XCTAssertEqual(displayed.icon, "eye")
        XCTAssertEqual(displayed.badge, "3")
        XCTAssertEqual(displayed.appearance["haptic"], .bool(true))
        XCTAssertEqual(displayed.pressValues(gesture: "long")["buttonTitle"], .text("Working"))
    }
    func testTypedMagicValuesAndPreviousResultsResolveToButtonAppearance() throws {
        let registry = self.registry(), store = EAStore.inMemory(accountId: "a"), button = EAButton(title: "Typed")
        let icon = EAValue.reference(type: .icon, id: "checkmark"), color = EAValue.reference(type: .color, id: "#123456")
        try store.update { $0.buttons = [button]; $0.variables["icon"] = icon; $0.variables["counter"] = .number(2.5) }
        let setColor = EABlock(kind: .action, component: "button.setColor", parameters: ["value": .literal(color)])
        let document = EAAutomation(name: "Magic appearance", blocks: [
            .init(kind: .action, component: "button.setIcon", parameters: ["value": .variable("icon")]),
            setColor,
            .init(kind: .action, component: "button.setBackground", parameters: ["value": .result(setColor.id)]),
            .init(kind: .action, component: "button.setBadge", parameters: ["value": .variable("counter")]),
            .init(kind: .action, component: "button.current")
        ])
        XCTAssertFalse(registry.validate(document).contains(where: { $0.severity == .error }))
        for (id, type) in [("button.setIcon", EAValueType.icon), ("button.setColor", .color), ("button.setBackground", .color), ("button.setBadge", .number)] {
            XCTAssertEqual(registry.descriptor(id: id)?.parameters.first(where: { $0.id == "value" })?.types, [.text, type])
        }
        let record = try self.execute(document, store: store, registry: registry, event: self.event(values: ["buttonId": .text(button.id)]))
        XCTAssertEqual(record.status, .succeeded)
        guard case let .object(result) = record.result else { return XCTFail("Expected resolved button appearance") }
        XCTAssertEqual(result["icon"], .text("checkmark")); XCTAssertEqual(result["color"], .text("#123456"))
        XCTAssertEqual(result["background"], .text("#123456")); XCTAssertEqual(result["badge"], .text("2.5"))
        XCTAssertEqual(store.snapshot().buttons[0].appearance["background"], color)
    }
    func testChangingTriggerDisarmsOldSchedule() throws {
        let store = EAStore.inMemory(accountId: "a"), host = TestHost(), changed = EAAutomation(name: "Changed", trigger: "manual", enabled: true, blocks: [.init(kind: .action, component: "test")]), marker = EAAutomation(name: "Marker")
        try store.update { $0.automations = [changed, marker]; $0.schedules = [.init(automationId: changed.id, nextDate: Date().addingTimeInterval(-1))] }
        let runtime = EARuntime(store: store, registry: self.registry(), host: host), done = self.expectation(description: "ticked")
        runtime.tick(); runtime.run(automationId: marker.id, event: self.event(), dryRun: true) { _ in done.fulfill() }
        self.wait(for: [done], timeout: 3); XCTAssertTrue(host.calls.isEmpty); withExtendedLifetime(runtime) {}
    }
    func testRandomNumberUsesExplicitBoundsAndRejectsInvalidRanges() throws {
        let registry = self.registry()
        for _ in 0 ..< 64 { let value = try registry.transform("number.random", value: .null, arguments: [.number(-2), .number(3)]); let number = try XCTUnwrap(value.number); XCTAssertGreaterThanOrEqual(number, -2); XCTAssertLessThanOrEqual(number, 3) }
        XCTAssertEqual(try registry.transform("number.random", value: .null, arguments: [.number(7), .number(7)]), .number(7))
        XCTAssertThrowsError(try registry.transform("number.random", value: .null, arguments: [.number(3), .number(2)]))
        XCTAssertThrowsError(try registry.transform("number.random", value: .null, arguments: [.number(0), .number(.infinity)]))
        XCTAssertEqual(registry.descriptor(id: "number.random")?.parameters.map(\.id), ["minimum", "maximum"])
    }
    func testRandomListItemPreservesTypeAndRejectsEmptyLists() throws {
        let registry = self.registry(), item = EAValue.reference(type: .chat, id: "123")
        XCTAssertEqual(try registry.transform("list.random", value: .list([item]), arguments: []), item)
        XCTAssertThrowsError(try registry.transform("list.random", value: .list([]), arguments: []))
        XCTAssertThrowsError(try registry.transform("list.random", value: .text("abc"), arguments: []))
    }
    func testListFilterSharesUnicodeAndTypedConditionSemantics() throws {
        let registry = self.registry(), values = EAValue.list([.text("ПРИВЕТ"), .text("привет, мир"), .text("Пока")])
        XCTAssertEqual(try registry.transform("list.filter", value: values, arguments: [.text("contains"), .text("привет"), .bool(false)]), .list([.text("ПРИВЕТ"), .text("привет, мир")]))
        XCTAssertEqual(try registry.transform("list.filter", value: values, arguments: [.text("equal"), .text("привет"), .bool(true)]), .list([]))
        XCTAssertEqual(try registry.transform("list.filter", value: .list([.number(1), .text("1"), .number(2)]), arguments: [.text("equal"), .number(1), .bool(false)]), .list([.number(1)]))
        XCTAssertThrowsError(try registry.transform("list.filter", value: .list([.number(1)]), arguments: [.text("contains"), .text("1"), .bool(false)]))
    }
    func testDateComponentsUseLocalCalendarWithoutParsingDisplayText() throws {
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 6, hour: 19, minute: 20)))
        let registry = self.registry(), value = EAValue.date(date.timeIntervalSince1970)
        XCTAssertEqual(try registry.transform("date.weekday", value: value, arguments: []), .number(2))
        XCTAssertEqual(try registry.transform("date.hour", value: value, arguments: []), .number(19))
        XCTAssertThrowsError(try registry.transform("date.hour", value: .text("19:20"), arguments: []))
    }
    func testBooleanConversionIsExplicitAndTextAppendKeepsUnicode() throws {
        let registry = self.registry()
        XCTAssertEqual(try registry.transform("value.boolean", value: .text(" YES "), arguments: []), .bool(true))
        XCTAssertEqual(try registry.transform("value.boolean", value: .text("false"), arguments: []), .bool(false))
        XCTAssertEqual(try registry.transform("value.boolean", value: .number(0), arguments: []), .bool(false))
        XCTAssertEqual(try registry.transform("value.boolean", value: .number(-1), arguments: []), .bool(true))
        XCTAssertThrowsError(try registry.transform("value.boolean", value: .text("maybe"), arguments: []))
        XCTAssertThrowsError(try registry.transform("value.boolean", value: .null, arguments: []))
        XCTAssertEqual(try registry.transform("text.append", value: .text("Привет "), arguments: [.text("👋🏽")]), .text("Привет 👋🏽"))
        XCTAssertThrowsError(try registry.transform("text.append", value: .text("one"), arguments: [.number(2)]))
    }
}
