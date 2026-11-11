import Foundation
import SwiftSignalKit

/// Current-process diagnostics. APNs tokens are kept in memory, never in preferences or logs.
public final class ElitePushDiagnostics {
    public struct Registration {
        public let result: NotificationTokenRegistrationResult?
        public let updatedAt: Date
        public let sandbox: Bool
    }

    public struct Snapshot {
        public var environment = "unknown"
        public var apiId: Int32 = 0
        public var deviceToken: Data?
        public var appleErrorCode: Int?
        public var registrations: [String: Registration] = [:]
    }

    public static let shared = ElitePushDiagnostics()
    private let lock = NSLock()
    private var value = Snapshot()
    private let changed = ValuePromise<Int>(0)
    private var revision = 0
    private let refresh = ValuePipe<Void>()

    public var updates: Signal<Int, NoError> { self.changed.get() }
    public var refreshRequested: Signal<Void, NoError> { self.refresh.signal() }

    public var snapshot: Snapshot {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.value
    }

    private func update(_ f: (inout Snapshot) -> Void) {
        self.lock.lock()
        f(&self.value)
        self.revision += 1
        let revision = self.revision
        self.lock.unlock()
        self.changed.set(revision)
    }

    public func configure(environment: String, apiId: Int32) {
        self.update { $0.environment = environment; $0.apiId = apiId }
    }

    public func receivedToken(_ token: Data) {
        self.update {
            if $0.deviceToken != token { $0.registrations = [:] }
            $0.deviceToken = token
            $0.appleErrorCode = nil
        }
    }

    public func failedToReceiveToken(code: Int) {
        self.update { $0.appleErrorCode = code }
    }

    public func record(accountId: Int64, tokenType: Int32, sandbox: Bool, result: NotificationTokenRegistrationResult?) {
        self.update {
            $0.registrations["\(accountId):\(tokenType)"] = Registration(result: result, updatedAt: Date(), sandbox: sandbox)
        }
    }

    public func requestRefresh() { self.refresh.putNext(()) }
}
