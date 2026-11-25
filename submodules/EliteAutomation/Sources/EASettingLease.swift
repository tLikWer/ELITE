import Foundation

/// One scoped request to temporarily present a setting value. The underlying setting is still owned
/// by its existing implementation; the lease manager only decides which value the adapter should apply.
public struct EASettingLease<Value: Equatable>: Equatable {
    public let owner: String
    public let scope: String
    public let priority: Int
    public let value: Value
    fileprivate let order: UInt64
}

/// Resolves temporary, overlapping settings without losing the user's prior preference.
///
/// Call a mutation and apply its returned value on the same serial queue as the real setting. A nil
/// result means no write is needed. Internal locking makes inspection safe from other queues; it does
/// not turn the caller's separate setting write into an atomic transaction.
///
/// Highest priority wins; the latest acquisition breaks ties. Updating the same owner/scope replaces
/// its claim, preserving the original baseline. The final release restores that baseline only if the
/// actual setting still matches the manager's last decision. A detected external change cancels all
/// claims. Call externalChange explicitly for same-valued manual writes that comparison cannot detect.
///
/// Leases are intentionally ephemeral. The host releases them before background/account shutdown;
/// they are never replayed after restart as if their chat were still open.
public final class EASettingLeaseManager<Value: Equatable> {
    private let lock = NSLock()
    private var leases: [EASettingLease<Value>] = []
    private var baseline: Value?
    private var expected: Value?
    private var sequence: UInt64 = 0

    public init() {}

    public var activeLeases: [EASettingLease<Value>] {
        self.lock.lock(); defer { self.lock.unlock() }
        return self.leases.sorted(by: Self.precedes)
    }

    public var effectiveValue: Value? {
        self.lock.lock(); defer { self.lock.unlock() }
        return self.winner()?.value
    }

    @discardableResult public func acquire(owner: String, scope: String, priority: Int, value: Value, current: Value) -> Value? {
        self.lock.lock(); defer { self.lock.unlock() }
        self.reconcile(current)
        if self.leases.isEmpty { self.baseline = current; self.expected = current }
        self.leases.removeAll { $0.owner == owner && $0.scope == scope }
        // Rebase only on theoretical counter overflow, without limiting the number of user leases.
        if self.sequence == UInt64.max {
            let ordered = self.leases.sorted { $0.order < $1.order }
            self.leases = ordered.enumerated().map { index, lease in
                EASettingLease(owner: lease.owner, scope: lease.scope, priority: lease.priority, value: lease.value, order: UInt64(index))
            }
            self.sequence = UInt64(self.leases.count)
        }
        self.sequence += 1
        self.leases.append(EASettingLease(owner: owner, scope: scope, priority: priority, value: value, order: self.sequence))
        return self.decision(current)
    }

    @discardableResult public func release(owner: String, scope: String, current: Value) -> Value? {
        self.lock.lock(); defer { self.lock.unlock() }
        self.reconcile(current)
        guard self.leases.contains(where: { $0.owner == owner && $0.scope == scope }) else { return nil }
        self.leases.removeAll { $0.owner == owner && $0.scope == scope }
        return self.decision(current)
    }

    @discardableResult public func releaseScope(_ scope: String, current: Value) -> Value? {
        self.lock.lock(); defer { self.lock.unlock() }
        self.reconcile(current)
        guard self.leases.contains(where: { $0.scope == scope }) else { return nil }
        self.leases.removeAll { $0.scope == scope }
        return self.decision(current)
    }

    @discardableResult public func releaseAll(current: Value) -> Value? {
        self.lock.lock(); defer { self.lock.unlock() }
        self.reconcile(current)
        guard !self.leases.isEmpty else { return nil }
        self.leases.removeAll()
        return self.decision(current)
    }

    /// An explicit user change wins even when it selects the value already shown by an automation.
    public func externalChange(_ current: Value) {
        self.lock.lock(); defer { self.lock.unlock() }
        self.leases.removeAll()
        self.baseline = nil
        self.expected = current
    }

    private static func precedes(_ lhs: EASettingLease<Value>, _ rhs: EASettingLease<Value>) -> Bool {
        return lhs.priority == rhs.priority ? lhs.order > rhs.order : lhs.priority > rhs.priority
    }

    private func winner() -> EASettingLease<Value>? {
        return self.leases.min(by: Self.precedes)
    }

    private func reconcile(_ current: Value) {
        if !self.leases.isEmpty, let expected = self.expected, expected != current {
            self.leases.removeAll()
            self.baseline = nil
            self.expected = current
        }
    }

    private func decision(_ current: Value) -> Value? {
        let desired = self.winner()?.value ?? self.baseline
        guard let desired else { return nil }
        self.expected = desired
        if self.leases.isEmpty { self.baseline = nil }
        return desired == current ? nil : desired
    }
}
