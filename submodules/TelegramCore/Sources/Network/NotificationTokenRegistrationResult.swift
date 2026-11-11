import Foundation
import SwiftSignalKit

public enum NotificationTokenRegistrationResult: Equatable {
    case registered
    case invalidated
    case failed(code: Int32, reason: String)

    public var requiresNewToken: Bool {
        if case .invalidated = self { return true }
        return false
    }
}

struct NotificationTokenRegistrationError {
    let code: Int32
    let reason: String

    init(code: Int32, description: String) {
        self.code = code
        // RPC identifiers only: never put a server-supplied free-form string in diagnostics.
        let known: Set<String> = ["TOKEN_WAS_INVALIDATED", "TOKEN_INVALID", "TOKEN_EMPTY", "TOKEN_TYPE_INVALID", "AUTH_KEY_UNREGISTERED", "SESSION_REVOKED", "USER_DEACTIVATED", "INTERNAL", "TIMEOUT"]
        if known.contains(description) {
            self.reason = description
        } else if description.hasPrefix("FLOOD_WAIT_"), Int(description.dropFirst(11)) != nil {
            self.reason = "FLOOD_WAIT"
        } else {
            self.reason = "RPC_ERROR"
        }
    }
}

/// A failed registration is visible, and only actual token invalidation asks APNs for a new token.
/// Transport reconnection/flood waits remain owned by Network; retry escaped transient RPC errors.
func notificationTokenRegistration(
    request: @escaping () -> Signal<Bool, NotificationTokenRegistrationError>,
    wait: @escaping (Double) -> Signal<Void, NoError> = { seconds in .single(()) |> delay(seconds, queue: .concurrentDefaultQueue()) }
) -> Signal<NotificationTokenRegistrationResult, NoError> {
    func attempt(_ index: Int) -> Signal<NotificationTokenRegistrationResult, NoError> {
        return deferred { request() }
        |> map { accepted -> NotificationTokenRegistrationResult in
            return accepted ? .registered : .failed(code: 0, reason: "REGISTRATION_REJECTED")
        }
        |> `catch` { error -> Signal<NotificationTokenRegistrationResult, NoError> in
            if error.reason == "TOKEN_WAS_INVALIDATED" {
                return .single(.invalidated)
            }
            return .single(.failed(code: error.code, reason: error.reason))
        }
        |> mapToSignal { result -> Signal<NotificationTokenRegistrationResult, NoError> in
            if case let .failed(code, _) = result, (code >= 500 || code < 0), index < 3 {
                let seconds = [5.0, 30.0, 120.0][index]
                return .single(result) |> then(wait(seconds) |> mapToSignal { attempt(index + 1) })
            }
            return .single(result)
        }
    }
    return attempt(0)
}
