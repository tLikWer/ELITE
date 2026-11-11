import Foundation
import SwiftSignalKit

@main
struct ElitePushRegistrationTests {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError(message) }
    }

    static func main() {
        func run(_ request: @escaping () -> Signal<Bool, NotificationTokenRegistrationError>) -> ([NotificationTokenRegistrationResult], [Double]) {
            var values: [NotificationTokenRegistrationResult] = []
            var waits: [Double] = []
            var completed = false
            let disposable = notificationTokenRegistration(request: request, wait: { seconds in
                waits.append(seconds)
                return .single(())
            }).start(next: { values.append($0) }, completed: { completed = true })
            expect(completed, "Finite registration attempts complete")
            disposable.dispose()
            return (values, waits)
        }

        let accepted = run { .single(true) }
        expect(accepted.0 == [.registered] && accepted.1.isEmpty, "Accept only boolTrue")
        let rejected = run { .single(false) }
        expect(rejected.0 == [.failed(code: 0, reason: "REGISTRATION_REJECTED")], "boolFalse must not look successful")
        expect(!rejected.0[0].requiresNewToken, "Refusal must not cause an APNs refresh loop")

        let invalidated = run { .fail(NotificationTokenRegistrationError(code: 400, description: "TOKEN_WAS_INVALIDATED")) }
        expect(invalidated.0 == [.invalidated] && invalidated.0[0].requiresNewToken, "Preserve upstream token invalidation handling")
        for reason in ["TOKEN_INVALID", "TOKEN_EMPTY", "TOKEN_TYPE_INVALID", "AUTH_KEY_UNREGISTERED"] {
            let failed = run { .fail(NotificationTokenRegistrationError(code: 400, description: reason)) }
            expect(failed.0 == [.failed(code: 400, reason: reason)], "Expose permanent RPC failure")
            expect(failed.1.isEmpty && !failed.0[0].requiresNewToken, "No retries or APNs invalidation for permanent RPC error")
        }
        let redacted = run { .fail(NotificationTokenRegistrationError(code: 400, description: "unexpected server text with a token")) }
        expect(redacted.0 == [.failed(code: 400, reason: "RPC_ERROR")], "Never log free-form RPC data")
        expect(NotificationTokenRegistrationError(code: 420, description: "FLOOD_WAIT_55").reason == "FLOOD_WAIT", "Normalize flood errors")

        var attempts = 0
        let recovered = run {
            attempts += 1
            return attempts == 1 ? .fail(NotificationTokenRegistrationError(code: 500, description: "INTERNAL")) : .single(true)
        }
        expect(attempts == 2 && recovered.1 == [5], "Retry a transient RPC failure")
        expect(recovered.0 == [.failed(code: 500, reason: "INTERNAL"), .registered], "Recovery follows a visible failure")
        attempts = 0
        let exhausted = run {
            attempts += 1
            return .fail(NotificationTokenRegistrationError(code: -1, description: "TIMEOUT"))
        }
        expect(attempts == 4 && exhausted.1 == [5, 30, 120], "Backoff is bounded")
        expect(exhausted.0.count == 4 && exhausted.0.allSatisfy { !$0.requiresNewToken }, "Network failure never invalidates APNs token")

        let waiting = ValuePipe<Void>()
        attempts = 0
        let pendingRetry = notificationTokenRegistration(request: {
            attempts += 1
            return .fail(NotificationTokenRegistrationError(code: 500, description: "INTERNAL"))
        }, wait: { _ in waiting.signal() }).start()
        expect(attempts == 1, "Wait before retry")
        pendingRetry.dispose()
        waiting.putNext(())
        expect(attempts == 1, "Disposal cancels retry after token/account replacement")

        var cancelled = false
        let pendingRequest = notificationTokenRegistration(request: {
            Signal { _ in ActionDisposable { cancelled = true } }
        }).start()
        pendingRequest.dispose()
        expect(cancelled, "Disposal cancels the active request")

        let diagnostics = ElitePushDiagnostics()
        diagnostics.configure(environment: "production", apiId: 123)
        diagnostics.receivedToken(Data([1, 2]))
        diagnostics.record(accountId: 1, tokenType: 1, sandbox: false, result: .registered)
        diagnostics.record(accountId: 2, tokenType: 1, sandbox: false, result: .failed(code: 400, reason: "TOKEN_INVALID"))
        expect(diagnostics.snapshot.registrations.count == 2, "Account results remain separate")
        diagnostics.receivedToken(Data([1, 2]))
        expect(diagnostics.snapshot.registrations.count == 2, "Same token preserves current diagnostics")
        diagnostics.failedToReceiveToken(code: 3000)
        diagnostics.receivedToken(Data([3, 4]))
        expect(diagnostics.snapshot.registrations.isEmpty && diagnostics.snapshot.appleErrorCode == nil, "New token clears stale results and Apple errors")
        print("PASS native push registration policy tests (no live APNs/Telegram requests)")
    }
}
