import Foundation
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import UndoUI

fileprivate struct EliteTextSequenceKey: Hashable {
    let accountId: AccountRecordId
    let peerId: EnginePeer.Id
    let threadId: Int64?
    init(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?) {
        self.accountId = context.account.id; self.peerId = peerId; self.threadId = threadId
    }
}

public func eliteTextSequenceIsRunning(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?) -> Bool {
    assert(Thread.isMainThread)
    return EliteTextSequenceSession.sessions[EliteTextSequenceKey(context: context, peerId: peerId, threadId: threadId)] != nil
}

public func eliteStopTextSequence(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?) {
    assert(Thread.isMainThread)
    EliteTextSequenceSession.sessions[EliteTextSequenceKey(context: context, peerId: peerId, threadId: threadId)]?.finish(error: nil)
}

/// Main-queue sessions survive closing the editor. No controller owns/disposes
/// their subscriptions. Registry keys include account, peer and topic.
final class EliteTextSequenceSession {
    fileprivate static var sessions: [EliteTextSequenceKey: EliteTextSequenceSession] = [:]
    private let key: EliteTextSequenceKey
    private let context: AccountContext
    private let animation: Bool
    private let present: (ViewController) -> Void
    private let request = MetaDisposable()
    private let foreground = MetaDisposable()
    private var overlay: UndoOverlayController?
    private var finished = false

    private init(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?, animation: Bool, present: @escaping (ViewController) -> Void) {
        self.key = EliteTextSequenceKey(context: context, peerId: peerId, threadId: threadId)
        self.context = context; self.animation = animation; self.present = present
    }
    deinit { self.request.dispose(); self.foreground.dispose() }

    static func start(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?, replyToMessageId: EngineMessageReplySubject?, text: String, entities: [MessageTextEntity], configuration: EliteTextSequenceConfiguration, present: @escaping (ViewController) -> Void) {
        assert(Thread.isMainThread)
        let session = EliteTextSequenceSession(context: context, peerId: peerId, threadId: threadId, animation: configuration.animation != nil, present: present)
        self.sessions[session.key]?.finish(error: nil)
        self.sessions[session.key] = session
        session.showProgress(nil)
        session.foreground.set((context.sharedContext.applicationBindings.applicationInForeground |> filter { !$0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak session] _ in session?.finish(error: nil) }))
        guard !session.finished else { return }
        session.request.set((context.engine.messages.runEliteTextSequence(peerId: peerId, threadId: threadId, replyToMessageId: replyToMessageId, text: text, entities: entities, configuration: configuration) |> deliverOnMainQueue).start(next: { [weak session] progress in
            session?.showProgress(progress)
        }, error: { [weak session] error in
            session?.finish(error: error)
        }, completed: { [weak session] in
            session?.finish(error: nil)
        }))
    }

    private func l(_ ru: String, _ en: String) -> String {
        return self.context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru") ? ru : en
    }

    private func showProgress(_ progress: EliteTextSequenceProgress?) {
        guard !self.finished else { return }
        let title = self.animation ? self.l("Анимация", "Animation") : "Spam"
        let text: String
        if let progress {
            text = (self.animation ? "" : self.l("В очереди: ", "Queued: ")) + "\(progress.completed) / \(progress.total)"
        } else {
            text = self.l("Запущено", "Started")
        }
        let content = UndoOverlayContent.info(title: title, text: text, timeout: 3600, customUndoText: self.l("Остановить", "Stop"))
        if let overlay = self.overlay {
            overlay.content = content
        } else {
            let overlay = UndoOverlayController(presentationData: self.context.sharedContext.currentPresentationData.with { $0 }, content: content, elevatedLayout: false, position: .top, action: { [weak self] action in
                if case .undo = action { self?.finish(error: nil); return true }
                return false
            })
            self.overlay = overlay
            self.present(overlay)
        }
    }

    fileprivate func finish(error: EliteTextSequenceError?) {
        guard !self.finished else { return }
        self.finished = true
        self.request.dispose(); self.foreground.dispose()
        self.overlay?.dismiss(); self.overlay = nil
        if Self.sessions[self.key] === self { Self.sessions.removeValue(forKey: self.key) }
        guard let error else { return }
        let text: String
        switch error {
        case .deliveryMode: text = self.l("Выберите обычную отправку вместо «После ответа» или «Когда онлайн».", "Select normal delivery instead of After reply or When online.")
        case .unavailable: text = self.l("Нужен текст до 4096 символов и чат без оплаты за сообщения.", "Use text up to 4096 characters in a chat without paid messages.")
        case .timeout: text = self.l("Нет подтверждения доставки. Серия остановлена.", "Delivery was not confirmed. The series stopped.")
        case .sendFailed, .editFailed: text = self.l("Telegram отклонил отправку или правку. Серия остановлена.", "Telegram rejected a send or edit. The series stopped.")
        }
        self.present(UndoOverlayController(presentationData: self.context.sharedContext.currentPresentationData.with { $0 }, content: .info(title: nil, text: text, timeout: 5, customUndoText: nil), elevatedLayout: false, position: .top, action: { _ in false }))
    }
}
