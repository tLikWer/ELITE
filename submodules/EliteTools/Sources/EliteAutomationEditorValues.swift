import Foundation
#if !ELITE_EDITOR_VALUES_STANDALONE
import EliteAutomation
#endif

/// The editor uses runtime value types; a duration is represented by a number,
/// and a time by a date. Unknown dynamic values remain selectable.
func eaEditorAccepts(_ source: EAValueType, types: [EAValueType]) -> Bool {
    if source == .any || types.contains(.any) || types.contains(source) { return true }
    if source == .number && types.contains(.duration) { return true }
    if source == .date && types.contains(.time) { return true }
    return false
}

/// Only completed actions on the path leading to the edited block can provide
/// a result. A sibling branch, loop body or later action may never have run.
func eaEditorResultSources(blocks: [EABlock], before blockId: String?) -> [EABlock] {
    guard let blockId else { return [] }
    func find(_ blocks: [EABlock], previous: [EABlock]) -> [EABlock]? {
        var previous = previous
        for block in blocks {
            if block.id == blockId { return previous }
            if let result = find(block.children, previous: previous) { return result }
            if let result = find(block.otherwise, previous: previous) { return result }
            if block.kind == .action || block.kind == .call { previous.append(block) }
        }
        return nil
    }
    return find(blocks, previous: []) ?? []
}

func eaEditorTimeCondition(start: Int, end: Int) -> EACondition {
    let time = EAExpression.transform(.variable("currentTime"), "date.minuteOfDay", [])
    let lower = EACondition.compare(time, .greaterOrEqual, .literal(.number(Double(start))), caseSensitive: false)
    let upper = EACondition.compare(time, .less, .literal(.number(Double(end))), caseSensitive: false)
    return start < end ? .all([lower, upper]) : .any([lower, upper])
}

func eaEditorTimeRange(_ condition: EACondition) -> (start: Int, end: Int)? {
    let values: [EACondition]
    switch condition { case let .all(items), let .any(items): values = items; default: return nil }
    let time = EAExpression.transform(.variable("currentTime"), "date.minuteOfDay", [])
    guard values.count == 2,
          case let .compare(left, .greaterOrEqual, .literal(.number(start)), false) = values[0], left == time,
          case let .compare(right, .less, .literal(.number(end)), false) = values[1], right == time,
          start.isFinite, end.isFinite, start >= 0, start < 1440, end >= 0, end < 1440,
          start.rounded() == start, end.rounded() == end,
          condition == eaEditorTimeCondition(start: Int(start), end: Int(end)) else { return nil }
    return (Int(start), Int(end))
}
