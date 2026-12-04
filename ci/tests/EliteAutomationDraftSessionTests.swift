import Foundation

func testInlineMessageDraftSession() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try EAStore(directory: directory, accountId: "editor-test")
    let registry = EARegistry()
    registry.register(.init(id: "test.send", title: "Send", category: "Test", kind: .action,
                            parameters: [.init(id: "text", title: "Message", types: [.text])]))
    let initial = EAExpression.literal(.text("initial"))
    let send = EABlock(id: "send", kind: .action, component: "test.send", parameters: ["text": initial])
    let document = EAAutomation(id: "shortcut", name: "Reply", blocks: [send])
    let session = EliteAutomationDraftSession(store: store, registry: registry, document: document)
    var writes = 0
    let observer = store.observe { writes += 1 }
    defer { observer.cancel() }

    func type(_ text: String) {
        session.typeMessage(.literal(.text(text)), in: send.id) { preconditionFailure("Could not write draft") }
    }
    func persistedText() throws -> EAExpression? {
        try EAStore(directory: directory, accountId: store.accountId)
            .snapshot().drafts[document.id]?.blocks.first?.parameters["text"]
    }
    func waitForQueuedSave() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
    }

    type("n")
    type("ne")
    type("new")
    precondition(writes == 0 && session.canUndo)
    precondition(session.block(send.id)?.parameters["text"] == .literal(.text("new")))
    waitForQueuedSave()
    precondition(writes == 1)
    let idleDraft = try persistedText()
    precondition(idleDraft == .literal(.text("new")))

    type("new text")
    session.finishInlineEditing(blockId: "different field")
    precondition(writes == 1)
    session.finishInlineEditing(blockId: send.id)
    precondition(writes == 2)
    let backgroundDraft = try persistedText()
    precondition(backgroundDraft == .literal(.text("new text")))
    session.undo()
    precondition(session.block(send.id)?.parameters["text"] == initial && !session.canUndo)
    session.redo()
    precondition(session.block(send.id)?.parameters["text"] == .literal(.text("new text")))

    type("after undo")
    session.change { $0.name = "Renamed" }
    session.undo()
    precondition(session.document.name == document.name)
    precondition(session.block(send.id)?.parameters["text"] == .literal(.text("after undo")))
    session.undo()
    precondition(session.block(send.id)?.parameters["text"] == .literal(.text("new text")))

    type("publish")
    try session.save()
    let savedWrites = writes
    waitForQueuedSave()
    precondition(writes == savedWrites && store.snapshot().drafts[document.id] == nil)
    precondition(store.snapshot().automations.first?.blocks.first?.parameters["text"] == .literal(.text("publish")))
    precondition(!session.canUndo && !session.canRedo)
    print("PASS inline typing, grouped undo/redo, persisted draft, and publication")

    let quickReplies = EAEditorQuickAction.suggestions(for: "message.received", incomingMessage: true)
    precondition(quickReplies == [.reply, .send])
    let reply = EAEditorQuickAction.reply.makeBlock()
    precondition(reply.parameters["message"] == .event("message") && reply.parameters["chat"] == nil)
    var imported = reply
    let pinnedChat = EAExpression.literal(.reference(type: .chat, id: "42"))
    imported.parameters["chat"] = pinnedChat
    imported.eaSetReplySource(.result("other-message"), followSource: false)
    precondition(imported.eaReplyChatRestriction == pinnedChat)
    imported.eaSetReplySource(.result("other-message"), followSource: true)
    precondition(imported.eaReplyChatRestriction == nil)
    precondition(imported.parameters["chat"] == .transform(.result("other-message"), "message.chat", []))
    let sampleChat = EAValue.reference(type: .chat, id: "2147483646")
    guard let sampleMessage = EAValue.previewMessage(in: sampleChat) else { preconditionFailure("Missing preview source") }
    let routedChat = try registry.transform("message.chat", value: sampleMessage, arguments: [])
    precondition(routedChat == sampleChat && sampleMessage.messageCoordinates?.id == 1)
    precondition(EAValue.reference(type: .message, id: "123::0:1").messageCoordinates == nil)
    precondition(EAValue.previewMessage(in: .text("test")) == nil)
    precondition(EAEditorQuickAction.suggestions(for: "button.pressed", incomingMessage: false) == [.send, .haptic])
    precondition(EAEditorQuickAction.suggestions(for: "chat.opened", incomingMessage: false) == [.send, .hideReadReceiptsInChat])
    precondition(EAEditorQuickAction.suggestions(for: "schedule.due", incomingMessage: false) == [.saveToSavedMessages, .showText])
    precondition(EAEditorQuickAction.saveToSavedMessages.makeBlock().parameters["chat"] == .event("savedMessages"))
    precondition(EAEditorQuickAction.suggestions(for: "", incomingMessage: false).isEmpty)
    let condition = EABlock(kind: .condition)
    session.appendBlock(condition)
    precondition(session.appendBlock(reply, parentId: condition.id, otherwise: true))
    precondition(session.block(condition.id)?.children.isEmpty == true && session.block(condition.id)?.otherwise == [reply])
    session.undo()
    precondition(session.block(condition.id)?.otherwise.isEmpty == true)
    let before = session.document
    precondition(!session.appendBlock(reply, parentId: "removed branch", otherwise: true))
    precondition(!session.appendBlock(reply, parentId: send.id))
    precondition(session.document == before)
    print("PASS contextual canvas actions, reply and Saved Messages targets, branch insertion and undo")
}
