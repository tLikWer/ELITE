import Foundation

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

@main
struct EliteTextSequenceTests {
    static func main() {
        for blank in ["", " \t\n"] {
            expect(EliteTextSequenceConfiguration.messageTextError(for: blank) != nil, "Empty messages must fail before sending")
        }
        let atLimit = String(repeating: "🙂", count: 2048)
        expect(EliteTextSequenceConfiguration.messageTextError(for: atLimit) == nil, "Allow exactly 4096 UTF-16 units including emoji")
        expect(EliteTextSequenceConfiguration.messageTextError(for: atLimit + "!") != nil, "Reject overlong messages before sending")
        expect(EliteTextSequenceConfiguration.messageTextError(for: "\n Hello 🙂 \n") == nil, "Allow whitespace around real text")
        expect(EliteTextAnimationStyle.typing.frames(text: "Hello") == ["H", "He", "Hel", "Hell", "Hello"], "The initial send is H, not the complete secret text")
        expect(EliteTextAnimationStyle.cursor.frames(text: "Hi") == ["▒", "H", "H▒", "Hi"], "Cursor alternates with the revealed text")
        expect(EliteTextAnimationStyle.eraseAndType.frames(text: "Hi!") == ["H", "Hi", "Hi!", "Hi", "H", "Hi", "Hi!"], "Reveal before erasing; never begin with the complete draft")
        expect(EliteTextAnimationStyle.typing.frames(text: "👩🏽‍💻e\u{301}!") == ["👩🏽‍💻", "👩🏽‍💻e\u{301}", "👩🏽‍💻e\u{301}!"], "Never split a combined emoji or combining accent")
        for style in EliteTextAnimationStyle.allCases {
            for text in ["H", " H", " H ", "  Hello", "▒", "░", "🙂", "Hello", "Hello text", "  one\n two  ", "👨‍👩‍👧‍👦 hi", String(repeating: "word ", count: 800), String(repeating: "z", count: 4096)] {
                let frames = style.frames(text: text)
                expect(frames.count <= 122, "Bound edits for long drafts")
                expect(frames.first != text, "No style leaks the complete draft in its initial send/notification")
                expect(frames.last == text, "Every animation finishes with the exact draft")
                expect(frames.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf16.count <= 4096 }, "Do not send empty or oversized edits")
                var previous = text
                for frame in frames {
                    expect(previous != frame, "Do not trigger MESSAGE_NOT_MODIFIED")
                    previous = frame
                }
            }
            expect(style.frames(text: "").isEmpty, "Empty input has no edits")
        }
        let lower = EliteTextSequenceConfiguration(count: -5, intervalMilliseconds: -1, animation: nil)
        let upper = EliteTextSequenceConfiguration(count: Int.max, intervalMilliseconds: Int.max, animation: nil)
        expect(lower.count == 1 && lower.intervalMilliseconds == 0, "Clamp lower bounds without negative timing")
        expect(upper.count == 100 && upper.intervalMilliseconds == 5000, "A repeat job is finite")
        expect(EliteTextSequenceConfiguration(count: 100, intervalMilliseconds: 0, animation: .cursor).count == 5, "Bound animation loops independently")
        let timely = EliteTextSequenceTimeline.next(completedIndex: 1, frameCount: 10, elapsed: 0.6, intervalMilliseconds: 500)!
        expect(timely.index == 2 && abs(timely.delay - 0.4) < 0.001, "Only the remaining interval, not another whole pause after a response")
        let late = EliteTextSequenceTimeline.next(completedIndex: 1, frameCount: 10, elapsed: 1.7, intervalMilliseconds: 500)!
        expect(late.index == 3 && late.delay == 0, "Skip stale intermediate frames after a slow network request")
        let final = EliteTextSequenceTimeline.next(completedIndex: 1, frameCount: 10, elapsed: 100, intervalMilliseconds: 500)!
        expect(final.index == 9 && final.delay == 0, "Never skip the final text even after a long wait")
        let zero = EliteTextSequenceTimeline.next(completedIndex: 1, frameCount: 10, elapsed: 100, intervalMilliseconds: 0)!
        expect(zero.index == 2 && zero.delay == 0, "Zero interval has no extra delay and keeps frame order")
        expect(EliteTextSequenceTimeline.next(completedIndex: 9, frameCount: 10, elapsed: 100, intervalMilliseconds: 500) == nil, "No extra edit after completion")
        expect(EliteTextSequenceTimeline.next(completedIndex: 0, frameCount: 0, elapsed: 0, intervalMilliseconds: 0) == nil, "An empty timeline is finished")
        print("PASS real Swift text animation frames, Unicode, bounds, restoration and repeat configuration")
    }
}
