import Foundation
import SwiftSignalKit

/// Cancel pending receipts on toggle-on, including requests waiting for connectivity.
/// This cannot recall a packet already sent to Telegram. Suppression is an error,
/// never a synthetic API success; existing operation error handlers retire the work.
func eliteReadReceiptGatedSignal<T, E>(method: String, suppressedError: E, signal: Signal<T, E>, isEnabled: @escaping () -> Bool, protectedMethods: Set<String> = EliteReadReceiptSettings.receiptMethods, observeChanges: @escaping (@escaping () -> Void) -> NSObjectProtocol = EliteReadReceiptSettings.observeChanges) -> Signal<T, E> {
    guard protectedMethods.contains(method) else {
        return signal
    }
    return Signal { subscriber in
        let lock = NSRecursiveLock()
        let pending = MetaDisposable()
        var stopped = false
        let observer = observeChanges {
            lock.lock()
            defer { lock.unlock() }
            if !stopped && isEnabled() {
                stopped = true
                pending.dispose()
                subscriber.putError(suppressedError)
            }
        }
        lock.lock()
        if isEnabled() {
            stopped = true
            subscriber.putError(suppressedError)
        } else if !stopped {
            pending.set(signal.start(next: { value in
                lock.lock()
                defer { lock.unlock() }
                if !stopped {
                    subscriber.putNext(value)
                }
            }, error: { error in
                lock.lock()
                defer { lock.unlock() }
                if !stopped {
                    stopped = true
                    subscriber.putError(error)
                }
            }, completed: {
                lock.lock()
                defer { lock.unlock() }
                if !stopped {
                    stopped = true
                    subscriber.putCompletion()
                }
            }))
        }
        lock.unlock()
        return ActionDisposable {
            lock.lock()
            stopped = true
            NotificationCenter.default.removeObserver(observer)
            pending.dispose()
            lock.unlock()
        }
    }
}
