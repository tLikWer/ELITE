import Foundation

public enum EAValueType: String, Codable, CaseIterable { case null, text, number, boolean, date, time, duration, user, chat, message, media, emoji, list, object, color, icon, any }

public indirect enum EAValue: Codable, Equatable {
    case null, text(String), number(Double), bool(Bool), date(Double), list([EAValue]), object([String: EAValue]), reference(type: EAValueType, id: String)
    public var type: EAValueType {
        switch self { case .null: return .null; case .text: return .text; case .number: return .number; case .bool: return .boolean; case .date: return .date; case .list: return .list; case .object: return .object; case let .reference(type, _): return type }
    }
    public var string: String? {
        switch self { case let .text(value): return value; case let .number(value): return value.isFinite ? String(value) : nil; case let .bool(value): return value ? "true" : "false"; case let .reference(_, id): return id; default: return nil }
    }
    public var number: Double? { if case let .number(value) = self { return value }; return nil }
    public var bool: Bool? { if case let .bool(value) = self { return value }; return nil }
}

public indirect enum EAExpression: Codable, Equatable {
    case literal(EAValue), variable(String), event(String), result(String), transform(EAExpression, String, [EAExpression]), interpolate([EAExpression])
}
public enum EAComparison: String, Codable, CaseIterable { case equal, notEqual, contains, notContains, beginsWith, endsWith, greater, less, greaterOrEqual, lessOrEqual }
public indirect enum EACondition: Codable, Equatable {
    case compare(EAExpression, EAComparison, EAExpression, caseSensitive: Bool), all([EACondition]), any([EACondition]), not(EACondition)
}
public enum EABlockKind: String, Codable, CaseIterable { case action, condition, repeatCount, forEach, call, setVariable, wait, stop, returnValue, random }
public struct EABlock: Codable, Equatable {
    public var id: String
    public var kind: EABlockKind
    public var component: String
    public var parameters: [String: EAExpression]
    public var children: [EABlock]
    public var otherwise: [EABlock]
    public var condition: EACondition?
    public var collapsed: Bool
    public init(id: String = UUID().uuidString, kind: EABlockKind, component: String = "", parameters: [String: EAExpression] = [:], children: [EABlock] = [], otherwise: [EABlock] = [], condition: EACondition? = nil, collapsed: Bool = false) {
        self.id = id; self.kind = kind; self.component = component; self.parameters = parameters; self.children = children; self.otherwise = otherwise; self.condition = condition; self.collapsed = collapsed
    }
}
public struct EAAutomation: Codable, Equatable {
    public var id: String
    public var name: String
    public var trigger: String
    public var enabled: Bool
    public var blocks: [EABlock]
    public var description: String
    public var icon: String
    public var color: String
    public var folder: String
    public var priority: Int
    public var cooldown: Double
    public var permissions: Set<String>
    public var condition: EACondition?
    /// Events older than this are discarded. Manual execution is never silently replayed.
    public var maximumEventAge: Double
    public init(id: String = UUID().uuidString, name: String, trigger: String = "manual", enabled: Bool = false, blocks: [EABlock] = [], description: String = "", icon: String = "bolt.fill", color: String = "#2481cc", folder: String = "", priority: Int = 0, cooldown: Double = 0, permissions: Set<String> = [], condition: EACondition? = nil, maximumEventAge: Double = 60) {
        self.id = id; self.name = name; self.trigger = trigger; self.enabled = enabled; self.blocks = blocks; self.description = description; self.icon = icon; self.color = color; self.folder = folder; self.priority = priority; self.cooldown = cooldown; self.permissions = permissions; self.condition = condition; self.maximumEventAge = maximumEventAge
    }
}
public enum EAButtonState: String, Codable, CaseIterable { case normal, active, disabled, loading, success, error }
public struct EAButton: Codable, Equatable {
    public var id: String
    public var title: String
    public var icon: String
    public var color: String
    public var background: String
    public var gradient: [String]
    public var opacity: Double
    public var position: String
    public var order: Int
    public var visible: Bool
    public var enabled: Bool
    public var state: EAButtonState
    public var badge: String
    public var automationId: String
    public var longPressAutomationId: String?
    public var doublePressAutomationId: String?
    public var visibility: EACondition?
    public var appearance: [String: EAValue]
    public init(id: String = UUID().uuidString, title: String, icon: String = "bolt.fill", color: String = "#2481cc", background: String = "#00000000", gradient: [String] = [], opacity: Double = 1, position: String = "chatQuickActions", order: Int = 0, visible: Bool = true, enabled: Bool = true, state: EAButtonState = .normal, badge: String = "", automationId: String = "", longPressAutomationId: String? = nil, doublePressAutomationId: String? = nil, visibility: EACondition? = nil, appearance: [String: EAValue] = [:]) {
        self.id = id; self.title = title; self.icon = icon; self.color = color; self.background = background; self.gradient = gradient; self.opacity = opacity; self.position = position; self.order = order; self.visible = visible; self.enabled = enabled; self.state = state; self.badge = badge; self.automationId = automationId; self.longPressAutomationId = longPressAutomationId; self.doublePressAutomationId = doublePressAutomationId; self.visibility = visibility; self.appearance = appearance
    }
}
public struct EAEvent: Codable, Equatable {
    public var id: String
    public var kind: String
    public var accountId: String
    public var values: [String: EAValue]
    public var date: Date
    public var causation: [String]
    public init(id: String = UUID().uuidString, kind: String, accountId: String, values: [String: EAValue] = [:], date: Date = Date(), causation: [String] = []) { self.id = id; self.kind = kind; self.accountId = accountId; self.values = values; self.date = date; self.causation = causation }
}
public enum EARunStatus: String, Codable { case running, succeeded, failed, cancelled, skipped }
public struct EAStepRecord: Codable, Equatable {
    public var blockId: String
    public var action: String
    public var input: [String: EAValue]
    public var result: EAValue
    public var error: String?
    public var date: Date
    public init(blockId: String, action: String, input: [String: EAValue] = [:], result: EAValue = .null, error: String? = nil, date: Date = Date()) { self.blockId = blockId; self.action = action; self.input = input; self.result = result; self.error = error; self.date = date }
}
public struct EARunRecord: Codable, Equatable {
    public var id: String
    public var automationId: String
    public var event: EAEvent
    public var startedAt: Date
    public var finishedAt: Date?
    public var status: EARunStatus
    public var dryRun: Bool
    public var result: EAValue
    public var error: String?
    public var steps: [EAStepRecord]
    public init(id: String = UUID().uuidString, automationId: String, event: EAEvent, dryRun: Bool) { self.id = id; self.automationId = automationId; self.event = event; self.startedAt = Date(); self.finishedAt = nil; self.status = .running; self.dryRun = dryRun; self.result = .null; self.error = nil; self.steps = [] }
}
public struct EASchedule: Codable, Equatable {
    public var id: String
    public var automationId: String
    public var nextDate: Date
    public var interval: Double?
    public var maximumLateness: Double
    public init(id: String = UUID().uuidString, automationId: String, nextDate: Date, interval: Double? = nil, maximumLateness: Double = 60) { self.id = id; self.automationId = automationId; self.nextDate = nextDate; self.interval = interval; self.maximumLateness = maximumLateness }
}
public struct EAState: Codable, Equatable {
    public func runHistory(for automationId: String?) -> [EARunRecord] {
        history.reversed().filter { automationId == nil || $0.automationId == automationId }
    }

    public mutating func clearCompletedRuns(_ selected: Set<String>, for automationId: String?) {
        history.removeAll { record in
            selected.contains(record.id) && record.status != .running && (automationId == nil || record.automationId == automationId)
        }
    }

    public var version = 1
    public var automations: [EAAutomation] = []
    public var variables: [String: EAValue] = [:]
    public var chatVariables: [String: [String: EAValue]] = [:]
    public var buttons: [EAButton] = []
    public var history: [EARunRecord] = []
    public var schedules: [EASchedule] = []
    public var drafts: [String: EAAutomation] = [:]
    public var favoriteComponents: Set<String> = []
    public var recentComponents: [String] = []
    public var claimedEffects: [String: Date] = [:]
    public var eventReceipts: [String: Date] = [:]
    public var networkReservations: [Date] = []
    public init() {}
}
