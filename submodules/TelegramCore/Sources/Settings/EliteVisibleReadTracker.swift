/// Deduplicate visible reads only within the current foreground/policy interval.
/// A local cursor must not suppress a new read after anti-read mode is disabled.
public struct EliteVisibleReadTracker<Namespace: Hashable, Index: Comparable> {
    private var maxima: [Namespace: Index] = [:]
    private var previousSuppression: Bool?

    public init() {}

    public mutating func update(namespace: Namespace, index: Index, canRead: Bool, suppressed: Bool) -> Bool {
        if self.previousSuppression != suppressed || !canRead {
            self.previousSuppression = suppressed
            self.maxima.removeAll()
        }
        guard canRead else { return false }
        if let previous = self.maxima[namespace], index <= previous { return false }
        self.maxima[namespace] = index
        return true
    }
}
