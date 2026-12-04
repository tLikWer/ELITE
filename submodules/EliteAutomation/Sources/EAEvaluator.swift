import Foundation

public struct EAExecutionContext {
    public var accountId: String
    public var event: EAEvent
    public var automationId: String
    public var runId: String
    public var dryRun: Bool
    public var variables: [String: EAValue]
    var unavailablePreviewResults: [String: String] = [:]
    public var results: [String: EAValue]
    public init(accountId: String, event: EAEvent, automationId: String = "", runId: String = UUID().uuidString, dryRun: Bool = false, variables: [String: EAValue] = [:], results: [String: EAValue] = [:]) { self.accountId = accountId; self.event = event; self.automationId = automationId; self.runId = runId; self.dryRun = dryRun; self.variables = variables; self.results = results }
}

public final class EAEvaluator {
    public let registry: EARegistry
    public init(registry: EARegistry) { self.registry = registry }
    private func property(_ key: String, values: [String: EAValue]) -> EAValue {
        if let direct = values[key] { return direct }
        var current = EAValue.object(values)
        for part in key.split(separator: ".") { guard case let .object(fields) = current, let next = fields[String(part)] else { return .null }; current = next }
        return current
    }
    public func evaluate(_ expression: EAExpression, context: EAExecutionContext) throws -> EAValue { return try self.value(expression, context: context, depth: 0) }
    private func result(_ key: String, context: EAExecutionContext) throws -> EAValue {
        if let action = context.unavailablePreviewResults[key] {
            throw EAError.unavailable("The result of “\(action)” is only available during a live run")
        }
        return context.results[key] ?? .null
    }
    private func value(_ expression: EAExpression, context: EAExecutionContext, depth: Int) throws -> EAValue {
        guard depth < 64 else { throw EAError.limit("Expression is nested too deeply") }
        switch expression {
        case let .literal(value): return value
        case let .variable(key):
            if let value = context.variables[key] { return value }
            switch key { case "currentTime", "currentDate": return .date(Date().timeIntervalSince1970); case "weekday": return .number(Double(Calendar.current.component(.weekday, from: Date()))); case "lastResult": return try self.result("last", context: context); default: return self.property(key, values: context.variables) }
        case let .event(key): return self.property(key, values: context.event.values)
        case let .result(key): return try self.result(key, context: context)
        case let .transform(input, id, arguments): return try self.registry.transform(id, value: self.value(input, context: context, depth: depth + 1), arguments: arguments.map { try self.value($0, context: context, depth: depth + 1) })
        case let .interpolate(parts):
            var result = ""
            for part in parts { let value = try self.value(part, context: context, depth: depth + 1); guard let text = value.string else { throw EAError.invalid("Choose a text-compatible variable or add a conversion") }; result += text; guard result.utf8.count <= 1_048_576 else { throw EAError.limit("Generated text exceeds the execution memory limit") } }
            return .text(result)
        }
    }
    public func evaluate(_ condition: EACondition, context: EAExecutionContext) throws -> Bool { try self.test(condition, context: context, depth: 0) }
    private func test(_ condition: EACondition, context: EAExecutionContext, depth: Int) throws -> Bool {
        guard depth < 64 else { throw EAError.limit("Condition is nested too deeply") }
        switch condition {
        case let .all(items): for item in items { if try !self.test(item, context: context, depth: depth + 1) { return false } }; return true
        case let .any(items): for item in items { if try self.test(item, context: context, depth: depth + 1) { return true } }; return false
        case let .not(item): return try !self.test(item, context: context, depth: depth + 1)
        case let .compare(left, operation, right, caseSensitive):
            let lhs = try self.evaluate(left, context: context), rhs = try self.evaluate(right, context: context)
            return try Self.compare(lhs, operation: operation, rhs, caseSensitive: caseSensitive)
        }
    }
    /// Typed comparison shared by visual conditions and list filtering.
    public static func compare(_ lhs: EAValue, operation: EAComparison, _ rhs: EAValue, caseSensitive: Bool) throws -> Bool {
            if operation == .equal || operation == .notEqual {
                let equal: Bool
                if case let .text(a) = lhs, case let .text(b) = rhs { equal = caseSensitive ? a == b : a.compare(b, options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX")) == .orderedSame } else { equal = lhs == rhs }
                return operation == .equal ? equal : !equal
            }
            switch operation {
            case .contains, .notContains, .beginsWith, .endsWith:
                if case let .list(values) = lhs, operation == .contains || operation == .notContains { return operation == .contains ? values.contains(rhs) : !values.contains(rhs) }
                guard case let .text(a) = lhs, case let .text(b) = rhs else { throw EAError.invalid("Text comparison requires text") }
                let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
                switch operation { case .contains: return a.range(of: b, options: options) != nil; case .notContains: return a.range(of: b, options: options) == nil; case .beginsWith: return a.range(of: b, options: options.union(.anchored)) != nil; default: return a.range(of: b, options: options.union([.anchored, .backwards])) != nil }
            default:
                let a: Double, b: Double
                if case let .date(x) = lhs, case let .date(y) = rhs { a = x; b = y } else if let x = lhs.number, let y = rhs.number { a = x; b = y } else { throw EAError.invalid("Compare values of the same numeric or date type") }
                guard a.isFinite && b.isFinite else { throw EAError.invalid("Comparison requires finite values") }
                switch operation { case .greater: return a > b; case .less: return a < b; case .greaterOrEqual: return a >= b; case .lessOrEqual: return a <= b; default: return false }
            }
    }
}
