import Foundation
import SwiftSignalKit

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

private final class Fixture {
    let queue = Queue(name: "elite-device-test")
    var stored = EliteDeviceIdentity(values: ["deviceModel": "Verified"])
    var applied: [EliteDeviceIdentity] = []
    var writes = 0
    var acceptsWrites = true
    var probe: Signal<Bool, NoError> = .single(true)
    let probeStarted = DispatchSemaphore(value: 0)
    let timeoutSeconds: Double
    init(timeoutSeconds: Double = 10.0) { self.timeoutSeconds = timeoutSeconds }
    lazy var coordinator = EliteDeviceIdentityCoordinator(queue: self.queue, timeoutSeconds: self.timeoutSeconds, read: { [unowned self] in
        self.stored
    }, write: { [unowned self] value in
        if self.acceptsWrites { self.stored = value }
        self.writes += 1
    }, apply: { [unowned self] value, completion in
        self.applied.append(value)
        completion()
    }, probe: { [unowned self] in
        self.probeStarted.signal()
        return self.probe
    })

    func check(_ f: () -> Void) { self.queue.sync(f) }
    func result(_ value: EliteDeviceIdentity) -> EliteDeviceIdentityUpdateResult {
        let done = DispatchSemaphore(value: 0)
        var result: EliteDeviceIdentityUpdateResult?
        let disposable = self.coordinator.update(value).start(next: { result = $0; done.signal() })
        expect(done.wait(timeout: .now() + 3) == .success, "Update must finish")
        disposable.dispose()
        return result!
    }
}

@main struct EliteDeviceIdentityCoordinatorTests {
    static func main() {
        let candidate = EliteDeviceIdentity(values: ["deviceModel": "None", "systemVersion": "18.5", "appVersion": "13.2"])
        let accepted = Fixture()
        expect(accepted.result(candidate) == .saved, "Save only after a successful RPC")
        accepted.check {
            expect(accepted.stored == candidate && accepted.writes == 1, "Persist a verified candidate exactly once")
            expect(accepted.applied.first == candidate, "Probe follows applying candidate")
        }

        for signal in [Signal<Bool, NoError>.single(false), .complete(), .never()] {
            let failed = Fixture(timeoutSeconds: 0.05)
            failed.probe = signal
            expect(failed.result(candidate) == .restored, "RPC rejection, empty completion and timeout restore connection")
            failed.check {
                expect(failed.writes == 0, "A failed candidate is never persisted")
                expect(failed.applied.last == failed.stored, "Rollback restores committed identity")
            }
        }

        let unavailableStorage = Fixture()
        unavailableStorage.acceptsWrites = false
        expect(unavailableStorage.result(candidate) == .restored, "A successful RPC cannot report a discarded profile as saved")
        expect(unavailableStorage.result(EliteDeviceIdentity()) == .restored, "A failed reset restores the stored value")

        let cancelled = Fixture()
        cancelled.probe = .never()
        let pending = cancelled.coordinator.update(candidate).start()
        expect(cancelled.probeStarted.wait(timeout: .now() + 3) == .success, "Trial started")
        cancelled.check { expect(cancelled.stored != candidate, "An app termination during a trial would load the old metadata") }
        pending.dispose()
        cancelled.check {
            expect(cancelled.writes == 0 && cancelled.applied.last == cancelled.stored, "Leaving the screen cancels and rolls back")
        }

        let reset = Fixture()
        let late = ValuePipe<Bool>()
        reset.probe = late.signal()
        let inFlight = reset.coordinator.update(candidate).start()
        expect(reset.probeStarted.wait(timeout: .now() + 3) == .success, "Pending custom trial")
        expect(reset.result(EliteDeviceIdentity()) == .saved, "Reset must finish even with no network response")
        late.putNext(true)
        reset.check {
            expect(reset.stored.values.isEmpty && reset.applied.last?.values.isEmpty == true, "Late replies cannot undo a manual reset")
            expect(reset.writes == 1, "Only the offline reset is committed")
        }
        inFlight.dispose()
        print("PASS device metadata trial, commit, timeout, cancellation and offline recovery (unit tests, no Telegram server)")
    }
}
