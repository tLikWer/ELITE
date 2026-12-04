import Foundation
#if !ELITE_EDITOR_VALUES_STANDALONE
import EliteAutomation
#endif

/// The editor uses runtime value types; a duration is represented by a number,
/// and a time by a date. Unknown dynamic values remain selectable.
func eaEditorAccepts(_ source: EAValueType, types: [EAValueType]) -> Bool {
    source == .any || source.isCompatible(with: types)
}

/// UITextView selections use UTF-16 offsets, including across emoji and variable attachments.
func eaEditorClampedSelection(_ range: NSRange, textLength: Int) -> NSRange {
    let start = max(0, min(textLength, range.location))
    return NSRange(location: start, length: max(0, min(range.length, textLength - start)))
}

/// A single numeric/date token must still produce text in a composed message.
func eaEditorMessageExpression(_ parts: [EAExpression], type: (EAExpression) -> EAValueType) -> EAExpression {
    guard let first = parts.first else { return .literal(.text("")) }
    if parts.count == 1, type(first) == .text { return first }
    return .interpolate(parts)
}

/// Editable date tokens use the same date.add and date.format operations as the runtime.
struct EAEditorClockToken {
    let source: EAExpression
    var shift: Double = 0
    var format: String

    init?(_ expression: EAExpression) {
        var input = expression
        var pattern: String?
        if case let .transform(base, "date.format", args) = input {
            guard args.count == 1, case let .literal(.text(value)) = args[0] else { return nil }
            pattern = value
            input = base
        }
        if case let .transform(base, "date.add", args) = input {
            guard args.count == 1, case let .literal(.number(seconds)) = args[0], seconds.isFinite else { return nil }
            self.shift = seconds
            input = base
        }
        guard input == .variable("currentTime") || input == .variable("currentDate") else { return nil }
        self.source = input
        self.format = pattern ?? (input == .variable("currentDate") ? "dd.MM.yyyy" : "HH:mm")
    }
    var expression: EAExpression {
        let date = self.shift == 0 ? self.source : .transform(self.source, "date.add", [.literal(.number(self.shift))])
        return .transform(date, "date.format", [.literal(.text(self.format))])
    }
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
            if block.kind == .action || block.kind == .call || block.kind == .setVariable { previous.append(block) }
        }
        return nil
    }
    return find(blocks, previous: []) ?? []
}

/// Insert the producer and its token together, inside the same branch as the message.
@discardableResult
func eaEditorInsertPrompt(_ prompt: EABlock, before target: String, text: EAExpression, in blocks: inout [EABlock]) -> Bool {
    for index in blocks.indices {
        if blocks[index].id == target {
            blocks[index].parameters["text"] = text
            blocks.insert(prompt, at: index)
            return true
        }
        if eaEditorInsertPrompt(prompt, before: target, text: text, in: &blocks[index].children) { return true }
        if eaEditorInsertPrompt(prompt, before: target, text: text, in: &blocks[index].otherwise) { return true }
    }
    return false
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

// Paths are used only in the editor. The stored condition and its evaluator remain unchanged.
extension EACondition {
    var eaSenderId: String? {
        guard case let .compare(.event("sender"), .equal, .literal(.reference(.user, id)), _) = self else { return nil }
        return id
    }

    /// A preview can match a specific person only if that identity is mandatory.
    /// Alternatives and negations do not identify one particular sender.
    var eaPreviewSenderId: Int64? {
        var ids = Set<String>()
        func collect(_ condition: EACondition) {
            if let id = condition.eaSenderId { ids.insert(id) }
            else if case let .all(rules) = condition { rules.forEach(collect) }
        }
        collect(self)
        guard ids.count == 1, let raw = ids.first, let id = Int64(raw), id > 0 else { return nil }
        return id
    }

    func eaReplacingEditorRule(at path: ArraySlice<Int>, with value: EACondition?) -> EACondition? {
        guard let index = path.first else { return value }
        switch self {
        case let .all(children), let .any(children):
            guard children.indices.contains(index) else { return self }
            var next = children
            if let child = children[index].eaReplacingEditorRule(at: path.dropFirst(), with: value) {
                next[index] = child
            } else {
                next.remove(at: index)
                if next.count <= 1 { return next.first }
            }
            if case .all = self { return .all(next) }
            return .any(next)
        case let .not(child):
            guard index == 0 else { return self }
            return child.eaReplacingEditorRule(at: path.dropFirst(), with: value).map(EACondition.not)
        case .compare:
            return self
        }
    }
}

/// Chat fields belong to the destination; sender fields belong to the author, including in groups.
func eaEditorRunPeerValues(chat: [String: EAValue], sender: [String: EAValue], incoming: Bool, outgoing: Bool = false) -> [String: EAValue] {
    var values = chat
    // An explicit absence prevents the host from assigning its open chat to a manual run.
    if values["chat"] == nil { values["chat"] = .null }
    if incoming || outgoing {
        values["sender"] = sender["user"]
        values["senderFirstName"] = sender["firstName"]
        values["senderLastName"] = sender["lastName"]
        values["senderUsername"] = sender["username"]
        values["senderIsBot"] = sender["isBot"]
        if incoming { values["isContact"] = sender["isContact"] }
    }
    return values
}

func eaEditorEventHasChat(_ kind: String) -> Bool {
    kind.hasPrefix("message.") || kind.hasPrefix("chat.") || kind.hasPrefix("typing.") || kind.hasPrefix("call.")
        || ["reaction.received", "profile.opened", "profile.closed", "button.anyPressed", "button.pressed"].contains(kind)
}

/// Suggestions create ordinary, editable blocks. Only use a reply when the event supplies a message.
enum EAEditorQuickAction: Equatable {
    case reply, send, saveToSavedMessages, hideReadReceiptsInChat, haptic, showText

    static func suggestions(for trigger: String, incomingMessage: Bool) -> [Self] {
        guard !trigger.isEmpty else { return [] }
        if incomingMessage { return [.reply, .send] }
        if trigger == "chat.opened" { return [.send, .hideReadReceiptsInChat] }
        if eaEditorEventHasChat(trigger) { return [.send, .haptic] }
        return [.saveToSavedMessages, .showText]
    }
    var component: String {
        switch self {
        case .reply: return "telegram.reply"
        case .send, .saveToSavedMessages: return "telegram.sendText"
        case .hideReadReceiptsInChat: return "anonymous.scope"
        case .haptic: return "local.haptic"
        case .showText: return "local.alert"
        }
    }
    func makeBlock() -> EABlock {
        var parameters: [String: EAExpression] = [:]
        switch self {
        case .reply: parameters["message"] = .event("message")
        case .saveToSavedMessages: parameters["chat"] = .event("savedMessages")
        case .hideReadReceiptsInChat: parameters["enabled"] = .literal(.bool(true))
        default: break
        }
        return EABlock(kind: .action, component: self.component, parameters: parameters)
    }
}

extension EABlock {
    /// An imported fixed recipient is a constraint. A derived recipient follows the reply source.
    var eaReplyChatRestriction: EAExpression? {
        guard self.component == "telegram.reply", let chat = self.parameters["chat"] else { return nil }
        let source = self.parameters["message"] ?? .event("message")
        return chat == .transform(source, "message.chat", []) ? nil : chat
    }

    mutating func eaSetReplySource(_ message: EAExpression, followSource: Bool) {
        self.parameters["message"] = message
        if followSource { self.parameters["chat"] = .transform(message, "message.chat", []) }
    }
}

func eaEditorPreviewEvent(_ event: EAEvent, previousChat: EAValue?) -> EAEvent {
    var event = event
    for key in ["currentChat", "currentChatType", "currentChatUser", "previousChat"] { event.values.removeValue(forKey: key) }
    if event.kind == "chat.closed" {
        event.values["previousChat"] = event.values["chat"]
    } else if event.kind.hasPrefix("chat.") || event.kind.hasPrefix("typing.") || event.kind == "button.anyPressed" || event.kind == "button.pressed" {
        event.values["currentChat"] = event.values["chat"]
        event.values["currentChatType"] = event.values["chatType"]
        event.values["currentChatUser"] = event.values["user"]
        if event.kind == "chat.switched" { event.values["previousChat"] = previousChat }
    }
    return event
}
