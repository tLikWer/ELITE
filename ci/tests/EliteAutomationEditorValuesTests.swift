import Foundation

@main
struct EliteAutomationEditorValuesTests {
    static func main() throws {
        try testInlineMessageDraftSession()
        func expect(_ value: Bool, line: UInt = #line) { precondition(value, "Editor value assertion failed", line: line) }
        let emojiText = "A🙂B" as NSString
        let emojiSelection = emojiText.range(of: "🙂")
        expect(eaEditorClampedSelection(emojiSelection, textLength: emojiText.length) == emojiSelection)
        expect(eaEditorClampedSelection(NSRange(location: 2, length: 5), textLength: 4) == NSRange(location: 2, length: 2))
        expect(eaEditorClampedSelection(NSRange(location: NSNotFound, length: 0), textLength: 4) == NSRange(location: 4, length: 0))
        let first = EABlock(id: "first", kind: .action, component: "latest")
        let branchFirst = EABlock(id: "branchFirst", kind: .action, component: "media")
        let editing = EABlock(id: "editing", kind: .action, component: "send")
        let other = EABlock(id: "other", kind: .action, component: "send")
        let branch = EABlock(id: "condition", kind: .condition, children: [branchFirst, editing], otherwise: [other])
        let after = EABlock(id: "after", kind: .action, component: "send")
        let blocks = [first, branch, after]
        expect(eaEditorResultSources(blocks: blocks, before: "editing").map(\.id) == ["first", "branchFirst"])
        expect(eaEditorResultSources(blocks: blocks, before: "other").map(\.id) == ["first"])
        expect(eaEditorResultSources(blocks: blocks, before: "after").map(\.id) == ["first"])
        expect(eaEditorResultSources(blocks: blocks, before: "first").isEmpty)
        expect(eaEditorResultSources(blocks: blocks, before: nil).isEmpty)
        expect(eaEditorResultSources(blocks: blocks, before: "removed").isEmpty)
        var nested = blocks
        let prompt = EABlock(id: "question", kind: .action, component: EAComponentDescriptor.askForText.id)
        expect(eaEditorInsertPrompt(prompt, before: other.id, text: .result(prompt.id), in: &nested))
        expect(nested[1].children == branch.children)
        expect(nested[1].otherwise.map(\.id) == [prompt.id, other.id])
        expect(nested[1].otherwise.last?.parameters["text"] == .result(prompt.id))
        let unchanged = nested
        expect(!eaEditorInsertPrompt(prompt, before: "deleted", text: .result(prompt.id), in: &nested))
        expect(nested == unchanged)
        expect(eaEditorAccepts(.media, types: [.media]))
        expect(!eaEditorAccepts(.message, types: [.media]))
        expect(!eaEditorAccepts(.emoji, types: [.media]))
        expect(!eaEditorAccepts(.media, types: [.emoji]))
        expect(!eaEditorAccepts(.text, types: [.chat, .user]))
        expect(eaEditorAccepts(.number, types: [.duration]))
        expect(eaEditorAccepts(.date, types: [.time]))
        expect(eaEditorAccepts(.any, types: [.media]))

        let person: [String: EAValue] = ["user": .reference(type: .user, id: "alex"), "isBot": .bool(false), "isContact": .bool(true), "firstName": .text("Alex")]
        let group: [String: EAValue] = ["chat": .reference(type: .chat, id: "group"), "chatType": .text("group")]
        let incoming = eaEditorRunPeerValues(chat: group, sender: person, incoming: true)
        expect(incoming["chat"] == group["chat"] && incoming["sender"] == person["user"])
        expect(incoming["isContact"] == .bool(true) && incoming["senderIsBot"] == .bool(false) && incoming["user"] == nil)
        expect(eaEditorRunPeerValues(chat: group, sender: person, incoming: false) == group)
        expect(eaEditorRunPeerValues(chat: person, sender: [:], incoming: true)["isContact"] == nil)
        expect(eaEditorRunPeerValues(chat: [:], sender: [:], incoming: false)["chat"] == .null)
        let own = eaEditorRunPeerValues(chat: group, sender: person, incoming: false, outgoing: true)
        expect(own["sender"] == person["user"] && own["chat"] == group["chat"] && own["isContact"] == nil)
        for kind in ["app.foreground", "schedule.due", "manual", "variable.changed"] { expect(!eaEditorEventHasChat(kind)) }
        for kind in ["message.sent", "button.pressed", "chat.switched", "call.incoming"] { expect(eaEditorEventHasChat(kind)) }
        let previous = EAValue.reference(type: .chat, id: "old")
        let snapshot = group.merging(["currentChat": previous, "currentChatType": .text("private"), "currentChatUser": person["user"]!, "previousChat": previous]) { _, new in new }
        func preview(_ kind: String) -> [String: EAValue] {
            eaEditorPreviewEvent(EAEvent(kind: kind, accountId: "a", values: snapshot), previousChat: previous).values
        }
        expect(preview("chat.switched")["currentChat"] == group["chat"] && preview("chat.switched")["previousChat"] == previous)
        expect(preview("chat.opened")["currentChatType"] == .text("group") && preview("chat.opened")["currentChatUser"] == nil)
        expect(preview("chat.closed")["currentChat"] == nil && preview("chat.closed")["previousChat"] == group["chat"])
        expect(preview("app.foreground")["currentChat"] == nil && preview("message.received")["previousChat"] == nil)

        let evaluator = EAEvaluator(registry: EARegistry())
        func context(_ hour: Int, _ minute: Int) -> EAExecutionContext {
            let date = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: hour, minute: minute))!
            return EAExecutionContext(accountId: "test", event: EAEvent(kind: "manual", accountId: "test"), variables: ["currentTime": .date(date.timeIntervalSince1970)])
        }
        let morning = eaEditorTimeCondition(start: 6 * 60 + 25, end: 12 * 60)
        expect(try evaluator.evaluate(morning, context: context(6, 25)))
        expect(try !evaluator.evaluate(morning, context: context(6, 24)))
        expect(try !evaluator.evaluate(morning, context: context(12, 0)))
        let overnight = eaEditorTimeCondition(start: 22 * 60, end: 6 * 60 + 25)
        expect(try evaluator.evaluate(overnight, context: context(23, 40)))
        expect(try evaluator.evaluate(overnight, context: context(0, 10)))
        expect(try !evaluator.evaluate(overnight, context: context(6, 25)))
        expect(try evaluator.evaluate(eaEditorTimeCondition(start: 300, end: 300), context: context(12, 0)))
        expect(eaEditorTimeRange(morning)?.start == 385)
        expect(eaEditorTimeRange(overnight)?.end == 385)
        expect(eaEditorTimeRange(.not(morning)) == nil)
        let roundtrip = try JSONDecoder().decode(EACondition.self, from: JSONEncoder().encode(morning))
        expect(eaEditorTimeRange(roundtrip)?.start == 385)

        let one = EACondition.compare(.event("isContact"), .equal, .literal(.bool(true)), caseSensitive: false)
        let two = EACondition.compare(.event("text"), .contains, .literal(.text("Hello")), caseSensitive: false)
        let three = EACondition.not(one)
        let rules = EACondition.all([.not(.any([one, two])), morning])
        let senderRule = EACondition.compare(.event("sender"), .equal, .literal(.reference(type: .user, id: "alice")), caseSensitive: false)
        expect(senderRule.eaSenderId == "alice")
        expect(EACondition.not(senderRule).eaSenderId == nil)
        expect(EACondition.any([senderRule, morning]).eaSenderId == nil)
        expect(EACondition.all([morning, senderRule]).eaReplacingEditorRule(at: [1], with: nil) == morning)
        expect(senderRule.eaReplacingEditorRule(at: [], with: nil) == nil)
        func from(_ id: String) -> EACondition { .compare(.event("sender"), .equal, .literal(.reference(type: .user, id: id)), caseSensitive: false) }
        expect(from("101").eaPreviewSenderId == 101)
        expect(EACondition.all([morning, .all([from("101"), from("101")])]).eaPreviewSenderId == 101)
        expect(EACondition.any([from("101"), from("102")]).eaPreviewSenderId == nil)
        expect(EACondition.not(from("101")).eaPreviewSenderId == nil)
        expect(EACondition.all([from("101"), from("102")]).eaPreviewSenderId == nil)
        expect(from("missing").eaPreviewSenderId == nil)
        expect(rules.eaReplacingEditorRule(at: [0, 0, 0], with: three) == .all([.not(.any([three, two])), morning]))
        expect(rules.eaReplacingEditorRule(at: [0, 0, 0], with: nil) == .all([.not(two), morning]))
        expect(rules.eaReplacingEditorRule(at: [0, 0], with: nil) == morning)
        expect(rules.eaReplacingEditorRule(at: [], with: nil) == nil)
        expect(rules.eaReplacingEditorRule(at: [0, 1], with: nil) == rules)
        expect(EACondition.any([two]).eaReplacingEditorRule(at: [0], with: nil) == nil)
        expect(EACondition.any([]).eaReplacingEditorRule(at: [], with: one) == one)

        var values = context(6, 25)
        // Select Message in the source canvas, then compose prose around the same event.
        let sentText = EAExpression.event("text")
        let run = EAExecutionContext(accountId: "a", event: EAEvent(kind: "message.received", accountId: "a", values: [
            "text": .text("Привет"), "message": .reference(type: .message, id: "opaque"), "sender": person["user"]!
        ]))
        let matches = EACondition.compare(.event("sender"), .equal, .literal(person["user"]!), caseSensitive: false)
        expect(try evaluator.evaluate(matches, context: run))
        expect(eaEditorMessageExpression([]) { _ in .text } == .literal(.text("")))
        expect(eaEditorMessageExpression([sentText]) { _ in .text } == sentText)
        expect(try evaluator.evaluate(eaEditorMessageExpression([.literal(.text("Получено: ")), sentText]) { _ in .text }, context: run) == .text("Получено: Привет"))
        let count = eaEditorMessageExpression([.literal(.number(7))]) { _ in .number }
        expect(try evaluator.evaluate(count, context: run) == .text("7.0"))
        var clock = EAEditorClockToken(.variable("currentTime"))!
        clock.shift = 3600
        expect(try evaluator.evaluate(clock.expression, context: values) == .text("07:25"))
        expect(EAEditorClockToken(clock.expression)?.expression == clock.expression)
        clock.shift = -1800
        expect(try evaluator.evaluate(clock.expression, context: values) == .text("05:55"))
        clock.format = "HH"
        expect(try evaluator.evaluate(clock.expression, context: values) == .text("05"))
        expect(EAEditorClockToken(.transform(.variable("currentTime"), "date.add", [.variable("delay")])) == nil)
        expect(EAEditorClockToken(.transform(.event("timestamp"), "date.format", [.literal(.text("HH:mm"))])) == nil)
        let caption = EAExpression.interpolate([.literal(.text("Published at ")), .transform(.variable("currentTime"), "date.format", [.literal(.text("HH:mm"))])])
        expect(try evaluator.evaluate(caption, context: values) == .text("Published at 06:25"))
        values.results[first.id] = .reference(type: .message, id: "opaque-message")
        values.results[branchFirst.id] = .reference(type: .media, id: "opaque-media")
        expect(try evaluator.evaluate(.result(first.id), context: values).type == .message)
        expect(try evaluator.evaluate(.result(branchFirst.id), context: values).type == .media)
        print("PASS editor result visibility, typed value sources, local time ranges, condition edits and caption interpolation")
    }
}
