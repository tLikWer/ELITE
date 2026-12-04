import Foundation
import Display
import AccountContext
import TelegramPresentationData
import SwiftSignalKit
import ItemListUI
import EliteAutomation

/// Select a value at its producer in the same order in which this branch executes.
final class EAWorkflowSourcesController: EliteAutomationVariablePicker {
    init(context: AccountContext, session: EliteAutomationEditorSession, before: String?, selected: @escaping (EAExpression) -> Void) {
        super.init(context: context, session: session, types: [.text, .number, .boolean, .date, .time, .duration], beforeBlockId: before, selected: selected)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func suggestedSections() -> [[EliteRow]] {
        let document = self.session.document
        let language = self.context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }
        var sections: [[EliteRow]] = []
        func token(_ title: String, _ expression: EAExpression) -> EASentencePart {
            return .chip(title, { [weak self] in self?.choose(expression) })
        }
        if let trigger = self.session.registry.descriptor(id: document.trigger) {
            let event = EATriggerCatalog.entry(for: trigger, languageCode: language)
            var values: [EASentencePart] = []
            if document.trigger.hasPrefix("message.") && !["message.read", "message.deleted"].contains(document.trigger) {
                values.append(token(self.l("Текст сообщения", "Message Text"), .event("text")))
                values.append(token(self.l("Имя отправителя", "Sender Name"), .event("senderFirstName")))
            }
            let eventFields: [String]
            switch document.trigger {
            case "reaction.received": eventFields = ["text", "senderFirstName"]
            case "button.pressed", "button.anyPressed": eventFields = ["buttonTitle", "buttonState"]
            case "variable.changed": eventFields = ["variable.name", "variable.value"]
            case "theme.changed": eventFields = ["darkMode"]
            case "chat.unreadChanged": eventFields = ["unreadCount"]
            case "chat.presenceChanged": eventFields = ["presence"]
            case "connection.changed": eventFields = ["connection"]
            default: eventFields = []
            }
            for id in eventFields {
                guard let field = self.session.registry.descriptor(id: id), eaEditorAccepts(field.output, types: self.types) else { continue }
                values.append(token(eaEditorComponentTitle(field, context: self.context), .event(id)))
            }
            if eaEditorEventHasChat(document.trigger) {
                values.append(token(self.l("Название чата", "Chat Name"), .event("chatTitle")))
            }
            if !values.isEmpty {
                let lines: [[EASentencePart]] = [[.words(event.title, nil)], values]
                sections.append([.custom { data in EASentenceItem(data: data, lines: lines, icon: event.icon) }])
            }
        }
        // Offer outputs where they are produced, only if this branch can actually read them.
        for block in eaEditorResultSources(blocks: document.blocks, before: self.beforeBlockId) {
            let type = eaExpressionType(.result(block.id), session: self.session)
            guard eaEditorAccepts(type, types: self.types) else { continue }
            let title = eaBlockTitle(block, context: self.context, registry: self.session.registry)
            let lines: [[EASentencePart]] = [[.words(title, nil), token(self.l("Результат", "Result"), .result(block.id))]]
            sections.append([.custom { data in EASentenceItem(data: data, lines: lines, icon: "arrow.down.circle") }])
        }
        let clock = [token(self.l("Текущее время", "Current Time"), .variable("currentTime")),
                     token(self.l("Сегодняшняя дата", "Current Date"), .variable("currentDate"))]
        sections.append([.custom { data in EASentenceItem(data: data, lines: [clock], icon: "clock") }])
        return sections
    }
}
