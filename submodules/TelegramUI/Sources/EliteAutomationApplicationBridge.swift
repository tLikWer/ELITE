import Foundation
import UIKit
import AudioToolbox
import AccountContext
import TelegramCore
import TelegramPresentationData
import Display
import SwiftSignalKit
import EliteAutomation
import EliteTools
import PresentationDataUtils

private final class EliteAutomationDoneButton: UIBarButtonItem {
    private var handler: ((@escaping () -> Void) -> Void)?
    private var completion: ((Bool) -> Void)?

    convenience init(title: String, completion: ((Bool) -> Void)?, handler: @escaping (@escaping () -> Void) -> Void) {
        self.init(title: title, style: .done, target: nil, action: nil)
        self.handler = handler
        self.completion = completion
        self.target = self
        self.action = #selector(performAction)
    }

    @objc private func performAction() {
        self.handler? { [weak self] in
            guard let self else { return }
            let completion = self.completion
            self.completion = nil
            completion?(true)
        }
    }
    deinit {
        if let completion = self.completion { DispatchQueue.main.async { completion(false) } }
    }
}

private final class EliteAutomationTextPrompt {
    let alert: UIAlertController
    private var completion: ((Result<EAValue, Error>) -> Void)?

    init(question: String, context: AccountContext, completion: @escaping (Result<EAValue, Error>) -> Void) {
        let data = context.sharedContext.currentPresentationData.with { $0 }
        let title = question.trimmingCharacters(in: .whitespacesAndNewlines)
        self.alert = UIAlertController(title: title.isEmpty ? eliteText(context, "Введите текст", "Enter Text") : title, message: nil, preferredStyle: .alert)
        self.completion = completion
        self.alert.addTextField { field in field.returnKeyType = .done }
        self.alert.addAction(UIAlertAction(title: data.strings.Common_Cancel, style: .cancel, handler: { [weak self] _ in
            self?.finish(.failure(EAError.cancelled))
        }))
        let done = UIAlertAction(title: data.strings.Common_Done, style: .default, handler: { [weak self] _ in
            guard let self else { return }
            self.finish(.success(.text(self.alert.textFields?.first?.text ?? "")))
        })
        self.alert.addAction(done)
        self.alert.preferredAction = done
        self.alert.overrideUserInterfaceStyle = data.theme.overallDarkAppearance ? .dark : .light
    }

    func cancel() {
        guard self.completion != nil else { return }
        self.alert.dismiss(animated: false)
        self.finish(.failure(EAError.cancelled))
    }

    private func finish(_ result: Result<EAValue, Error>) {
        let complete = self.completion
        self.completion = nil
        complete?(result)
    }
}

/// Retained by AccountContextImpl. It owns UI capabilities; the engine remains UIKit-free.
final class EliteAutomationApplicationBridge {
    private weak var context: AccountContext?
    private let subscriptions = DisposableSet()
    private var lastTheme: PresentationTheme?
    private let callStateSubscription = MetaDisposable()
    private var observedCall: ObjectIdentifier?
    private var connectedCall = false
    private var endedCall = false
    private var primaryAccount: Int64?
    private weak var textPrompt: EliteAutomationTextPrompt?

    init(context: AccountContext) {
        self.context = context
        context.engine.automations.editMessageTemplate = { [weak context] templateId, completion in
            guard let context, let window = context.sharedContext.mainWindow else { completion?(false); return }
            do {
                let controller = try eliteAutomationMessageComposer(context: context, templateId: templateId)
                let data = context.sharedContext.currentPresentationData.with { $0 }
                let navigation = NavigationController(mode: .single, theme: NavigationControllerTheme(presentationTheme: data.theme))
                navigation.setViewControllers([controller], animated: false)
                controller.navigationItem.leftBarButtonItem = EliteAutomationDoneButton(title: data.strings.Common_Done, completion: completion, handler: { [weak navigation, weak controller] finish in
                    guard let controller else { return }
                    eliteAutomationFinishMessageComposer(controller) { [weak navigation] in
                        finish()
                        navigation?.dismiss(animated: true, completion: nil)
                    }
                })
                window.present(navigation, on: .root, blockInteraction: false, completion: {})
            } catch {
                completion?(false)
                let data = context.sharedContext.currentPresentationData.with { $0 }
                context.sharedContext.presentGlobalController(textAlertController(context: context, title: nil, text: error.localizedDescription, actions: [TextAlertAction(type: .defaultAction, title: data.strings.Common_OK, action: {})]), nil)
            }
        }
        context.engine.automations.uiAction = { [weak self] request, completion in
            guard let self = self else { completion(.failure(EliteAutomationAdapterError("Account interface closed"))); return nil }
            return self.execute(request, completion: completion)
        }
        self.subscriptions.add((context.sharedContext.applicationBindings.applicationInForeground |> deliverOnMainQueue).start(next: { [weak self, weak context] value in
            if !value { self?.textPrompt?.cancel() }
            context?.engine.automations.setForeground(value)
        }))
        self.subscriptions.add((context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self = self else { return }
            let changed = self.lastTheme != nil && self.lastTheme !== data.theme
            self.lastTheme = data.theme
            if changed { self.context?.engine.automations.dispatch(kind: "theme.changed", values: ["darkMode": .bool(data.theme.overallDarkAppearance)]) }
        }))
        self.subscriptions.add((context.sharedContext.activeAccountsWithInfo |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self = self else { return }
            let previous = self.primaryAccount
            self.primaryAccount = value.primary?.int64
            if self.primaryAccount != self.context?.account.id.int64 { self.textPrompt?.cancel() }
            self.context?.engine.automations.setAccountSelected(self.primaryAccount != nil && self.primaryAccount == self.context?.account.id.int64)
            if let previous = previous, previous != self.primaryAccount, self.primaryAccount == self.context?.account.id.int64 {
                self.context?.engine.automations.dispatch(kind: "account.switched", values: ["previousAccount": .text(String(previous))])
            }
        }))
        if let callManager = context.sharedContext.callManager {
            self.subscriptions.add((callManager.currentCallSignal |> deliverOnMainQueue).start(next: { [weak self] call in
                guard let self = self else { return }
                guard let call = call, call.context.account.id == self.context?.account.id else {
                    self.callStateSubscription.set(nil); self.observedCall = nil; return
                }
                let identity = ObjectIdentifier(call)
                guard identity != self.observedCall else { return }
                self.observedCall = identity
                self.connectedCall = false
                self.endedCall = false
                let values: [String: EAValue] = ["chat": .reference(type: .chat, id: String(call.peerId.toInt64())), "isVideo": .bool(call.isVideo), "outgoing": .bool(call.isOutgoing)]
                self.context?.engine.automations.dispatch(kind: call.isOutgoing ? "call.outgoing" : "call.incoming", values: values)
                self.callStateSubscription.set((call.state |> deliverOnMainQueue).start(next: { [weak self] state in
                    guard let self = self, !self.endedCall else { return }
                    switch state.state {
                    case .active, .reconnecting:
                        if !self.connectedCall { self.connectedCall = true; self.context?.engine.automations.dispatch(kind: "call.connected", values: values) }
                    case let .terminated(_, reason, _):
                        self.endedCall = true
                        self.context?.engine.automations.dispatch(kind: "call.ended", values: values)
                        if !call.isOutgoing, case .ended(.missed)? = reason { self.context?.engine.automations.dispatch(kind: "call.missed", values: values) }
                    default: break
                    }
                }))
            }))
        }
    }

    deinit {
        self.subscriptions.dispose()
        self.callStateSubscription.dispose()
        self.context?.engine.automations.runtime?.cancelAll()
    }

    private func execute(_ request: EAActionRequest, completion: @escaping (Result<EAValue, Error>) -> Void) -> EACancellation? {
        guard let context = self.context else { completion(.failure(EliteAutomationAdapterError("Account interface closed"))); return nil }
        switch request.action {
        case "local.clipboard":
            UIPasteboard.general.string = request.parameters["text"]?.string ?? ""
            completion(.success(.bool(true)))
        case "local.haptic":
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            completion(.success(.bool(true)))
        case "local.sound":
            AudioServicesPlaySystemSound(1007)
            completion(.success(.bool(true)))
        case "local.askText":
            guard self.primaryAccount == context.account.id.int64,
                  var presenter = context.sharedContext.mainWindow?.hostView.containerView.window?.rootViewController else {
                completion(.failure(EAError.unavailable("Open this account to answer the question")))
                return nil
            }
            while let next = presenter.presentedViewController { presenter = next }
            guard presenter.viewIfLoaded?.window != nil, !presenter.isBeingDismissed, !(presenter is UIAlertController) else {
                completion(.failure(EAError.unavailable("Close the current dialog to answer the question")))
                return nil
            }
            let prompt = EliteAutomationTextPrompt(question: request.parameters["text"]?.string ?? "", context: context, completion: completion)
            self.textPrompt = prompt
            presenter.present(prompt.alert, animated: true)
            return EACancellation { Queue.mainQueue().async { prompt.cancel() } }
        case "local.alert", "local.confirm":
            let data = context.sharedContext.currentPresentationData.with { $0 }
            var actions: [TextAlertAction] = []
            if request.action == "local.confirm" {
                actions.append(TextAlertAction(type: .genericAction, title: data.strings.Common_Cancel, action: { completion(.success(.bool(false))) }))
            }
            actions.append(TextAlertAction(type: .defaultAction, title: data.strings.Common_OK, action: { completion(.success(.bool(true))) }))
            let controller = textAlertController(context: context, title: nil, text: request.parameters["text"]?.string ?? "", actions: actions, dismissOnOutsideTap: false)
            context.sharedContext.presentGlobalController(controller, nil)
            return EACancellation { Queue.mainQueue().async { controller.dismiss() } }
        case "ui.openChat", "ui.openProfile":
            guard let id = (request.parameters["chat"] ?? request.context.event.values["chat"])?.string.flatMap(Int64.init) else { completion(.failure(EliteAutomationAdapterError("Choose a chat"))); return nil }
            let peerId = EnginePeer.Id(id)
            if request.action == "ui.openChat" {
                context.sharedContext.navigateToChat(accountId: context.account.id, peerId: peerId, messageId: nil)
                completion(.success(.bool(true)))
            } else {
                let cancelled = Atomic(value: false)
                let lookup = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self, weak context] peer in
                    _ = Task<Void, Never> { @MainActor [weak self, weak context] in
                        guard !cancelled.with({ $0 }) else { return }
                        guard let context, let peer else {
                            completion(.failure(EliteAutomationAdapterError("Profile is unavailable")))
                            return
                        }
                        let controller = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil)
                        guard !cancelled.with({ $0 }) else { return }
                        guard let controller, self?.primaryAccount == context.account.id.int64 else {
                            completion(.failure(EliteAutomationAdapterError("Profile is unavailable")))
                            return
                        }
                        context.sharedContext.presentGlobalController(controller, nil)
                        completion(.success(.bool(true)))
                    }
                })
                return EACancellation {
                    _ = cancelled.swap(true)
                    lookup.dispose()
                }
            }
        default: completion(.failure(EliteAutomationAdapterError("This action is not available")))
        }
        return nil
    }
}
