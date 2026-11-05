import Foundation

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

@main
struct EliteTextSequenceTests {
    static func main() {
        expect(EliteTextAnimationStyle.typing.frames(text: "Hello") == ["H", "He", "Hel", "Hell", "Hello"], "Typing changes the full message then restores it")
        expect(EliteTextAnimationStyle.cursor.frames(text: "Hi") == ["▒", "H", "H▒", "Hi"], "Cursor alternates with the revealed text")
        expect(EliteTextAnimationStyle.eraseAndType.frames(text: "Hi!") == ["Hi", "H", "Hi", "Hi!"], "Erase/retype skips identical intermediate frames")
        expect(EliteTextAnimationStyle.typing.frames(text: "👩🏽‍💻e\u{301}!") == ["👩🏽‍💻", "👩🏽‍💻e\u{301}", "👩🏽‍💻e\u{301}!"], "Never split a combined emoji or combining accent")
        for style in EliteTextAnimationStyle.allCases {
            for text in ["Hello text", "  one\n two  ", "👨‍👩‍👧‍👦 hi", String(repeating: "word ", count: 800), String(repeating: "z", count: 4096)] {
                let frames = style.frames(text: text)
                expect(frames.count <= 82, "Bound edits for long drafts")
                expect(frames.isEmpty || frames.last == text, "Every animation finishes with the exact draft")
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
        print("PASS real Swift text animation frames, Unicode, bounds, restoration and repeat configuration")
    }
}
