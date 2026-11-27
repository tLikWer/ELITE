import Foundation
import XCTest
@testable import EliteAutomation

private final class LifecycleHost: EAActionHost {
    var finished: [(String, EARunStatus)] = []
    var operation: ((EAActionRequest, @escaping (Result<EAValue, Error>) -> Void) -> EACancellation?)?
    func execute(_ request: EAActionRequest, completion: @escaping (Result<EAValue, Error>) -> Void) -> EACancellation? {
        if let operation { return operation(request, completion) }
        completion(.success(.bool(true)))
        return nil
    }
    func didFinish(context: EAExecutionContext, status: EARunStatus) {
        self.finished.append((context.runId, status))
    }
}

final class EAHostLifecycleTests: XCTestCase {
    private func fixture(host: LifecycleHost, blocks: [EABlock]) throws -> (EARuntime, EAAutomation) {
        let store = EAStore.inMemory(accountId: "account")
        let registry = EARegistry()
        registry.register(.init(id: "temporary", title: "Temporary effect", category: "Test", kind: .action))
        let automation = EAAutomation(name: "Scoped effect", blocks: blocks)
        try store.update { $0.automations = [automation] }
        return (EARuntime(store: store, registry: registry, host: host), automation)
    }

    func testSuccessNotifiesBeforeCompletionExactlyOnce() throws {
        let host = LifecycleHost()
        host.operation = { _, completion in
            completion(.success(.bool(true)))
            completion(.failure(EAError.invalid("late duplicate")))
            return nil
        }
        let (runtime, automation) = try self.fixture(host: host, blocks: [.init(kind: .action, component: "temporary")])
        let done = self.expectation(description: "finished")
        runtime.run(automationId: automation.id, event: EAEvent(kind: "manual", accountId: "account")) { record in
            XCTAssertEqual(host.finished.count, 1)
            XCTAssertEqual(host.finished.first?.0, record.id)
            XCTAssertEqual(host.finished.first?.1, .succeeded)
            done.fulfill()
        }
        self.wait(for: [done], timeout: 3)
        withExtendedLifetime(runtime) {}
    }

    func testFailureReportsCleanupStatus() throws {
        let host = LifecycleHost()
        host.operation = { _, completion in completion(.failure(EAError.invalid("failed effect"))); return nil }
        let (runtime, automation) = try self.fixture(host: host, blocks: [.init(kind: .action, component: "temporary")])
        let done = self.expectation(description: "failed")
        runtime.run(automationId: automation.id, event: EAEvent(kind: "manual", accountId: "account")) { record in
            XCTAssertEqual(record.status, .failed)
            XCTAssertEqual(host.finished.count, 1)
            XCTAssertEqual(host.finished.first?.1, .failed)
            done.fulfill()
        }
        self.wait(for: [done], timeout: 3)
        withExtendedLifetime(runtime) {}
    }

    func testCancellationReleasesAnActiveHostOperationOnce() throws {
        let host = LifecycleHost()
        let started = self.expectation(description: "host started")
        let cancelled = self.expectation(description: "host operation cancelled")
        host.operation = { _, completion in
            started.fulfill()
            return EACancellation {
                cancelled.fulfill()
                completion(.success(.bool(true))) // Late completion cannot resurrect a cancelled lease.
            }
        }
        let (runtime, automation) = try self.fixture(host: host, blocks: [.init(kind: .action, component: "temporary")])
        let done = self.expectation(description: "cancelled run")
        let token = runtime.run(automationId: automation.id, event: EAEvent(kind: "manual", accountId: "account")) { record in
            XCTAssertEqual(record.status, .cancelled)
            XCTAssertEqual(host.finished.count, 1)
            XCTAssertEqual(host.finished.first?.1, .cancelled)
            done.fulfill()
        }
        self.wait(for: [started], timeout: 3)
        token.cancel()
        token.cancel()
        self.wait(for: [cancelled, done], timeout: 3)
        withExtendedLifetime(runtime) {}
    }

    func testPreviewDoesNotInvokeHostCleanup() throws {
        let host = LifecycleHost()
        let (runtime, automation) = try self.fixture(host: host, blocks: [.init(kind: .action, component: "temporary")])
        let done = self.expectation(description: "preview")
        runtime.preview(automation: automation, event: EAEvent(kind: "manual", accountId: "account")) { record in
            XCTAssertEqual(record.status, .succeeded)
            XCTAssertTrue(host.finished.isEmpty)
            done.fulfill()
        }
        self.wait(for: [done], timeout: 3)
        withExtendedLifetime(runtime) {}
    }
}
