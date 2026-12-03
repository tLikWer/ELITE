import Foundation
import Display
import TelegramCore
import AccountContext
import SwiftSignalKit
import PresentationDataUtils

/// The existing Telegram composer and history renderer, backed exclusively by local template files.
private final class EliteAutomationTemplateChatContents: ChatLocalTemplateContentsProtocol {
    let kind: ChatCustomContentsKind = .automationTemplate
    let messageLimit: Int? = nil
    let title: String
    private let id: String
    private let store: EliteAutomationMessageTemplateStore
    private let history = Promise<(EngineRawMessageHistoryView, EngineViewUpdateType)>()
    private let disposables = DisposableSet()
    private let historyDisposable = MetaDisposable()
    private let saveDisposable = MetaDisposable()
    private var pending: [(messages: [EnqueueMessage], replacing: Int32?)] = []
    fileprivate var afterSaving: (() -> Void)?
    private var saving = false
    var hasPendingMessages: Bool { !self.pending.isEmpty }
    var error: ((Error) -> Void)?
    var historyView: Signal<(EngineRawMessageHistoryView, EngineViewUpdateType), NoError> { self.history.get() }
    var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in }

    init(store: EliteAutomationMessageTemplateStore, template: EliteAutomationMessageTemplate) {
        self.store = store; self.id = template.id; self.title = template.name
        self.disposables.add((store.changes |> deliverOnMainQueue).start(next: { [weak self] id in
            guard let self, id == self.id else { return }; self.reload()
        }))
        self.reload(initial: true)
    }
    deinit { self.disposables.dispose(); self.historyDisposable.dispose(); self.saveDisposable.dispose() }
    private func reload(initial: Bool = false) {
        self.historyDisposable.set((self.store.history(id: self.id) |> deliverOnMainQueue).start(next: { [weak self] view in
            self?.history.set(.single((view, initial ? .Initial : .Generic)))
        }, error: { [weak self] error in self?.error?(error) }))
    }
    func enqueueMessages(messages: [EnqueueMessage]) {
        self.pending.append((messages, nil))
        if self.pending.count == 1 { self.saveNext() }
    }
    func replaceMessage(id: EngineMessage.Id, message: EnqueueMessage) {
        self.pending.append(([message], id.id))
        if self.pending.count == 1 { self.saveNext() }
    }
    private func saveNext() {
        guard !self.saving, let next = self.pending.first else { return }
        self.saving = true
        self.saveDisposable.set((self.store.append(id: self.id, messages: next.messages, replacingMessageId: next.replacing) |> deliverOnMainQueue).start(error: { [weak self] error in
            guard let self else { return }; self.afterSaving = nil; self.error?(error); self.savedNext()
        }, completed: { [weak self] in self?.savedNext() }))
    }
    private func savedNext() {
        if !self.pending.isEmpty { self.pending.removeFirst() }
        self.saving = false
        if self.pending.isEmpty {
            let completion = self.afterSaving
            self.afterSaving = nil
            completion?()
        }
        Queue.mainQueue().async { [weak self] in self?.saveNext() }
    }
    func deleteMessages(ids: [EngineMessage.Id]) {
        do { try self.store.removeMessages(id: self.id, messageIds: ids.map(\.id)) } catch { self.error?(error) }
    }
    func reorderMessages(ids: [EngineMessage.Id]) {
        do { try self.store.reorder(id: self.id, messageIds: ids.map(\.id)) } catch { self.error?(error) }
    }
    // Generic composer editing is intercepted with the complete EnqueueMessage, including rich text.
    func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool) { self.error?(EliteAutomationTemplateError.unsupported) }
    func quickReplyUpdateShortcut(value: String) {}
    func businessLinkUpdate(message: String, entities: [MessageTextEntity], title: String?) {}
    func loadMore() {}
    func hashtagSearchUpdate(query: String) {}
}

func eliteAutomationMessageComposer(context: AccountContext, templateId: String) throws -> ViewController {
    let store = context.engine.automations.messageTemplates
    let contents = EliteAutomationTemplateChatContents(store: store, template: try store.load(id: templateId))
    let controller = context.sharedContext.makeChatController(context: context, chatLocation: .customChatContents, subject: .customChatContents(contents: contents), botStart: nil, mode: .standard(.default), params: nil)
    controller.navigationPresentation = .modal
    contents.error = { [weak controller, weak context] error in
        guard let context, let controller else { return }
        let data = context.sharedContext.currentPresentationData.with { $0 }
        controller.present(textAlertController(context: context, title: nil, text: error.localizedDescription, actions: [TextAlertAction(type: .defaultAction, title: data.strings.Common_OK, action: {})]), in: .window(.root))
    }
    return controller
}

func eliteAutomationFinishMessageComposer(_ controller: ViewController, completion: @escaping () -> Void) {
    guard let chat = controller as? ChatControllerImpl,
          case let .customChatContents(contents) = chat.subject,
          let local = contents as? EliteAutomationTemplateChatContents else { return }
    let state = chat.presentationInterfaceState.interfaceState
    if state.editMessage != nil || state.mediaDraftState != nil || chat.presentationInterfaceState.inputTextPanelState.mediaRecordingState != nil {
        let data = chat.context.sharedContext.currentPresentationData.with { $0 }
        let hint = data.strings.baseLanguageCode.hasPrefix("ru") ? "Завершите редактирование или запись в поле сообщения." : "Finish editing or recording the message in the composer."
        chat.present(textAlertController(context: chat.context, title: nil, text: hint, actions: [TextAlertAction(type: .defaultAction, title: data.strings.Common_OK, action: {})]), in: .window(.root))
    } else if !state.effectiveInputState.isEmpty {
        // The native composer calls this immediately before enqueuing its formatted messages.
        chat.chatDisplayNode.sendCurrentMessage { local.afterSaving = completion }
    } else if local.hasPendingMessages {
        local.afterSaving = completion
    } else {
        completion()
    }
}
