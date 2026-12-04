import Foundation

/// Visual presets are views of the persisted condition. Opening the picker never rewrites it.
public enum EAAudience: Equatable {
    case everyone, contacts, nonContacts, bots
    case privateChats, groups, channels, communities, secretChats, savedMessages
    case selected([String]), except([String])

    private static func equals(_ key: String, _ value: EAValue) -> EACondition {
        .compare(.event(key), .equal, .literal(value), caseSensitive: false)
    }

    private static func exists(_ key: String) -> EACondition {
        .compare(.event(key), .notEqual, .literal(.null), caseSensitive: false)
    }

    public func condition(forChats: Bool, userIds: Set<String> = []) -> EACondition? {
        func chatType(_ type: String) -> EACondition { Self.equals("chatType", .text(type)) }
        switch self {
        case .everyone: return nil
        case .contacts, .nonContacts:
            let flag = Self.equals("isContact", .bool(self == .contacts))
            return forChats ? .all([flag, chatType("private"), Self.equals("isBot", .bool(false))])
                : .all([flag, Self.equals("senderIsBot", .bool(false))])
        case .bots: return Self.equals(forChats ? "isBot" : "senderIsBot", .bool(true))
        case .privateChats: return chatType("private")
        case .groups: return chatType("group")
        case .channels: return chatType("channel")
        case .communities: return chatType("community")
        case .secretChats: return chatType("secretChat")
        case .savedMessages: return chatType("savedMessages")
        case let .selected(ids), let .except(ids):
            let selected = EACondition.any(ids.map { id in
                let chat = Self.equals("chat", .reference(type: .chat, id: id))
                guard !forChats, userIds.contains(id) else { return chat }
                return .any([chat, Self.equals("sender", .reference(type: .user, id: id)), Self.equals("user", .reference(type: .user, id: id))])
            })
            if case .except = self { return .all([Self.exists("chat"), .not(selected)]) }
            return selected
        }
    }

    public static func recognize(_ condition: EACondition?) -> Self? {
        guard let condition, condition != .all([]) else { return .everyone }
        // Both variants were emitted by older versions of the two audience editors.
        let unknownContact = equals("isContact", .bool(false))
        let people = [exists("sender"), exists("user")]
        if condition == .all([unknownContact, .any(people)]) ||
            condition == .all([unknownContact, .any(people + [equals("chatType", .text("secretChat"))])]) {
            return .nonContacts
        }
        if condition == .any([equals("isBot", .bool(true)), equals("senderIsBot", .bool(true))]) { return .bots }
        if condition == equals("isContact", .bool(true)) { return .contacts }
        if condition == unknownContact { return .nonContacts }
        let presets: [Self] = [.contacts, .nonContacts, .bots, .privateChats, .groups, .channels, .communities, .secretChats, .savedMessages]
        for preset in presets where condition == preset.condition(forChats: true) || condition == preset.condition(forChats: false) { return preset }
        if case let .compare(.event("chat"), .notEqual, .literal(.reference(.chat, id)), _) = condition { return .except([id]) }
        if case let .all(parts) = condition, parts.count == 2, parts[0] == exists("chat"),
           case let .not(included) = parts[1], let ids = selectedIds(included) { return .except(ids) }
        if let ids = selectedIds(condition) { return .selected(ids) }
        // Older editors appended a fresh copy of a preset inside its own AND group.
        // Recognize the redundant wrapper for display without rewriting the stored predicate.
        if case let .all(parts) = condition {
            var pending = Array(parts.reversed())
            var unique: [EACondition] = []
            while let part = pending.popLast() {
                if case let .all(nested) = part { pending.append(contentsOf: nested.reversed()) }
                else if !unique.contains(part) { unique.append(part) }
                // Only known presets can be a simple choice; big custom groups stay custom.
                if unique.count > 3 { return nil }
            }
            let reduced = unique.count == 1 ? unique[0] : .all(unique)
            if reduced != condition { return recognize(reduced) }
        }
        return nil
    }

    private static func selectedIds(_ condition: EACondition) -> [String]? {
        func chatId(_ item: EACondition) -> String? {
            guard case let .compare(.event("chat"), .equal, .literal(.reference(.chat, id)), _) = item else { return nil }
            return id
        }
        if let id = chatId(condition) { return [id] }
        guard case let .any(parts) = condition, !parts.isEmpty else { return nil }
        var result: [String] = []
        var seen = Set<String>()
        for part in parts {
            let id: String
            if let value = chatId(part) { id = value }
            else if case let .any(values) = part, values.count == 3, let value = chatId(values[0]),
                    values[1] == equals("sender", .reference(type: .user, id: value)),
                    values[2] == equals("user", .reference(type: .user, id: value)) { id = value }
            else { return nil }
            if seen.insert(id).inserted { result.append(id) }
        }
        return result
    }
}
