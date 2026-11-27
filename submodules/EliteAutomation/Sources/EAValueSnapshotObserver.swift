import Foundation

public struct EAValueSnapshotChange: Equatable {
    public let previous: [String: EAValue]
    public let current: [String: EAValue]
    public let changedKeys: [String]
}

/// A thread-confined observer for locally committed views. Initial loading and background updates
/// update the baseline without generating synthetic events on launch or foreground re-entry.
public struct EAValueSnapshotObserver {
    private var previous: [String: EAValue]?
    public init() {}

    public mutating func update(_ values: [String: EAValue]?, isForeground: Bool) -> EAValueSnapshotChange? {
        let previous = self.previous
        self.previous = values
        guard isForeground, let previous = previous, let values = values else { return nil }
        let keys = Set(previous.keys).union(values.keys).filter { previous[$0] != values[$0] }.sorted()
        guard !keys.isEmpty else { return nil }
        return EAValueSnapshotChange(previous: previous, current: values, changedKeys: keys)
    }
}
