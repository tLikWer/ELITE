import Foundation

@main
struct EliteAutomationEditorValuesTests {
    static func main() throws {
        func expect(_ value: Bool) { precondition(value) }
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
        expect(eaEditorAccepts(.media, types: [.media]))
        expect(!eaEditorAccepts(.message, types: [.media]))
        expect(!eaEditorAccepts(.emoji, types: [.media]))
        expect(!eaEditorAccepts(.media, types: [.emoji]))
        expect(!eaEditorAccepts(.text, types: [.chat, .user]))
        expect(eaEditorAccepts(.number, types: [.duration]))
        expect(eaEditorAccepts(.date, types: [.time]))
        expect(eaEditorAccepts(.any, types: [.media]))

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

        var values = context(6, 25)
        let caption = EAExpression.interpolate([.literal(.text("Published at ")), .transform(.variable("currentTime"), "date.format", [.literal(.text("HH:mm"))])])
        expect(try evaluator.evaluate(caption, context: values) == .text("Published at 06:25"))
        values.results[first.id] = .reference(type: .message, id: "opaque-message")
        values.results[branchFirst.id] = .reference(type: .media, id: "opaque-media")
        expect(try evaluator.evaluate(.result(first.id), context: values).type == .message)
        expect(try evaluator.evaluate(.result(branchFirst.id), context: values).type == .media)
        print("PASS editor result visibility, typed value sources, local time ranges and caption interpolation")
    }
}
