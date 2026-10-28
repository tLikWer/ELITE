import Foundation

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

@main struct EliteLocalOptionsTests {
    static func main() throws {
        var style = EliteAvatarStyle()
        expect(!style.applies(to: 1, hasPhoto: false), "Avatars must remain unchanged by default")
        style.enabled = true
        expect(style.applies(to: 1, hasPhoto: true), "Everyone includes existing photos")
        style.peerIds = [1, -200]; style.scope = "selected"
        expect(style.applies(to: -200, hasPhoto: true) && !style.applies(to: 2, hasPhoto: true), "Selected chat identities include namespaces")
        style.scope = "except"
        expect(!style.applies(to: 1, hasPhoto: false) && style.applies(to: 2, hasPhoto: true), "Exclude list reverses selection")
        style.onlyMissingPhotos = true
        expect(!style.applies(to: 2, hasPhoto: true) && style.applies(to: 2, hasPhoto: false), "Optional missing-photo-only policy")
        expect(style.label(first: "Анна", last: "Иванова", title: "Анна Иванова") == "АИ", "Cyrillic initials")
        style.text = "firstLetter"
        expect(style.label(first: "👩🏽‍💻 Anna", last: "", title: "") == "👩🏽‍💻", "Do not split extended Unicode graphemes")
        style.text = "last"
        expect(style.label(first: "", last: "", title: "News") == "NEWS", "Groups and channels have a title fallback")
        style.text = "full"; style.uppercase = false
        expect(style.label(first: "", last: "", title: "My channel") == "My channel", "Full name preserves case on request")
        style.text = "none"
        expect(style.label(first: "A", last: "B", title: "A B").isEmpty, "Color-only avatar")
        style.customText = String(repeating: "é", count: 100); style.text = "custom"
        expect(style.label(first: "", last: "", title: "").count == 80, "Bound rendering cost of custom text")
        let encoded = try JSONEncoder().encode(style)
        let decoded = try JSONDecoder().decode(EliteAvatarStyle.self, from: encoded)
        expect(decoded == style, "Every avatar option survives app restart")

        expect(!EliteReplyTrigger.matches(incomingId: 10, incomingTimestamp: 100, afterId: 10, createdAt: 100), "An existing message or edit cannot release a queue")
        expect(!EliteReplyTrigger.matches(incomingId: 11, incomingTimestamp: 99, afterId: 10, createdAt: 100), "An older message fetched late cannot release a queue")
        expect(EliteReplyTrigger.matches(incomingId: 11, incomingTimestamp: 100, afterId: 10, createdAt: 100), "A new message in the same second counts")
        expect(EliteReplyTrigger.matches(incomingId: 12, incomingTimestamp: 1000, afterId: 10, createdAt: 100), "A reply received after restart counts")
        expect(!EliteReplyTrigger.matches(incomingId: 11, incomingTimestamp: 1000, afterId: Int32.max, createdAt: Int32.max), "Corrupt trigger metadata fails closed")
        print("PASS native Elite avatar and reply trigger tests")
    }
}
