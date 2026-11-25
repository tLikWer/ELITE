import Foundation

public extension EAStore {
    /// Retain causation across a pending send and process restart. These internal values are not exported.
    func recordMessageOrigins(ids: [String], causation: [String], now: Date = Date()) throws {
        guard !ids.isEmpty, !causation.isEmpty else { return }
        try self.update { state in
            var origins: [String: EAValue] = [:]
            if case let .object(stored)? = state.variables["__outgoingCausation"] {
                origins = stored.filter { _, value in guard case let .object(fields) = value, case let .date(timestamp)? = fields["date"] else { return false }; return now.timeIntervalSince1970 - timestamp < 86400 * 7 }
            }
            let origin = EAValue.object(["date": .date(now.timeIntervalSince1970), "causation": .list(causation.map(EAValue.text))])
            for id in ids { origins[id] = origin }
            state.variables["__outgoingCausation"] = .object(origins)
        }
    }
    func messageOrigin(id: String, now: Date = Date()) -> [String]? {
        guard case let .object(origins)? = self.snapshot().variables["__outgoingCausation"], case let .object(origin)? = origins[id], case let .date(timestamp)? = origin["date"], now.timeIntervalSince1970 - timestamp < 86400 * 7, case let .list(values)? = origin["causation"] else { return nil }
        return values.compactMap(\.string)
    }
}
