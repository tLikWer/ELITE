import Foundation
import SwiftSignalKit

public enum EliteDeviceIdentityUpdateResult: Equatable {
    case saved
    case restored
}

/// Serializes trials. Unverified metadata never becomes the next launch's configuration.
final class EliteDeviceIdentityCoordinator {
    private final class Trial {
        let id: UUID
        let value: EliteDeviceIdentity
        let subscriber: Subscriber<EliteDeviceIdentityUpdateResult, NoError>
        init(id: UUID, value: EliteDeviceIdentity, subscriber: Subscriber<EliteDeviceIdentityUpdateResult, NoError>) {
            self.id = id; self.value = value; self.subscriber = subscriber
        }
    }

    private let queue: Queue
    private let read: () -> EliteDeviceIdentity
    private let write: (EliteDeviceIdentity) -> Void
    private let apply: (EliteDeviceIdentity, @escaping () -> Void) -> Void
    private let probe: () -> Signal<Bool, NoError>
    private let timeoutSeconds: Double
    private let request = MetaDisposable()
    private var trial: Trial?

    init(queue: Queue, timeoutSeconds: Double = 20.0, read: @escaping () -> EliteDeviceIdentity, write: @escaping (EliteDeviceIdentity) -> Void, apply: @escaping (EliteDeviceIdentity, @escaping () -> Void) -> Void, probe: @escaping () -> Signal<Bool, NoError>) {
        self.queue = queue; self.timeoutSeconds = timeoutSeconds
        self.read = read; self.write = write; self.apply = apply; self.probe = probe
    }

    deinit { self.request.dispose() }

    func storedIdentityDidChange() {
        self.queue.async {
            // Cross-process updates must not make a trial's probe run with the wrong identity.
            guard self.trial == nil else { return }
            self.apply(self.read(), {})
        }
    }

    func update(_ value: EliteDeviceIdentity) -> Signal<EliteDeviceIdentityUpdateResult, NoError> {
        return Signal { subscriber in
            let id = UUID()
            self.queue.async {
                if let previous = self.trial { self.finish(previous.id, accepted: false) }
                if value.values.isEmpty {
                    // The escape hatch must work offline, without waiting for Telegram.
                    self.write(value)
                    let saved = self.read()
                    self.apply(saved, {
                        subscriber.putNext(saved == value ? .saved : .restored)
                        subscriber.putCompletion()
                    })
                    return
                }
                self.trial = Trial(id: id, value: value, subscriber: subscriber)
                self.apply(value, {
                    self.queue.async {
                        guard self.trial?.id == id else { return }
                        self.request.set((self.probe()
                        |> then(.single(false))
                        |> take(1)
                        |> timeout(self.timeoutSeconds, queue: self.queue, alternate: .single(false))
                        |> deliverOn(self.queue)).start(next: { accepted in
                            self.finish(id, accepted: accepted)
                        }))
                    }
                })
            }
            return ActionDisposable {
                self.queue.async { self.finish(id, accepted: false) }
            }
        }
    }

    private func finish(_ id: UUID, accepted: Bool) {
        guard let trial = self.trial, trial.id == id else { return }
        self.trial = nil
        self.request.set(nil)
        if accepted { self.write(trial.value) }
        // On failure/cancel use the latest committed value, including extension changes.
        let saved = self.read()
        self.apply(saved, {
            trial.subscriber.putNext(accepted && saved == trial.value ? .saved : .restored)
            trial.subscriber.putCompletion()
        })
    }
}
