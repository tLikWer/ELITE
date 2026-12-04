import Foundation
import EliteAutomation

extension EliteAutomationService {
    func registerDataComponents() {
        self.registry.register(.init(id: "telegram.latestMessage", title: "Get Latest Local Message", category: "Telegram", kind: .action, parameters: [
            .init(id: "chat", title: "From Chat", types: [.chat, .user]),
            .init(id: "incoming", title: "Incoming Only (Off: My Messages; Unset: All)", types: [.boolean], required: false)
        ], output: .message))
        self.registry.registerPreview(for: "telegram.latestMessage") { parameters, _ in
            guard let sample = EAValue.previewMessage(in: parameters["chat"]) else { throw EAError.invalid("Choose a chat for the test message") }
            return sample
        }
        self.registry.register(.init(id: "telegram.getMedia", title: "Get Message Media", category: "Telegram", kind: .action, parameters: [
            .init(id: "message", title: "Message", types: [.message], required: false)
        ], output: .media))
        self.registry.register(.init(id: "telegram.sendMedia", title: "Send Media with Caption", category: "Telegram", kind: .action, parameters: [
            .init(id: "chat", title: "Send To", types: [.chat, .user], required: false),
            .init(id: "media", title: "Photo, Video or File", types: [.media]),
            .init(id: "caption", title: "New Caption (Unset: Original)", types: [.text], required: false)
        ], output: .message, permissions: ["telegram.write"]))
        let accountId = String(self.engine.account.id.int64)
        self.registry.registerImportValidator(actionId: "telegram.sendMedia", validator: { block in
            guard case let .literal(value)? = block.parameters["media"] else { return nil }
            do { _ = try EAMediaToken.decode(value, accountId: accountId); return nil }
            catch { return "Choose media from an event or a previous action in this account: \(error.localizedDescription)" }
        })
        for (id, title, type) in [("savedMessages", "Saved Messages", EAValueType.chat), ("messageMedia", "Message Media", .media), ("profilePhoto", "My New Profile Photo", .media)] {
            self.registry.register(.init(id: id, title: title, category: "Event", kind: .variable, output: type))
        }
    }
}
