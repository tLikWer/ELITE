import Foundation
import EliteAutomation

extension EliteAutomationService {
    func registerEmojiStatusComponents() {
        self.registry.register(.init(id: "telegram.emojiStatus.get", title: "Get My Emoji Status", category: "My Profile", kind: .action, output: .object, availability: [.foreground, .backgroundWhenAllowed]))
        self.registry.register(.init(id: "telegram.emojiStatus.set", title: "Set My Emoji Status", category: "My Profile", kind: .action, parameters: [
            .init(id: "emoji", title: "Emoji", types: [.emoji]),
            .init(id: "duration", title: "Duration in Seconds (0: Until Changed)", types: [.duration, .number], required: false)
        ], output: .boolean, permissions: ["telegram.write"]))
        self.registry.register(.init(id: "telegram.emojiStatus.clear", title: "Clear My Emoji Status", category: "My Profile", kind: .action, output: .boolean, permissions: ["telegram.write"]))
    }
}
