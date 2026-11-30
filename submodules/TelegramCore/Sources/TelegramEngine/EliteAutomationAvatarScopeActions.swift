import Foundation
import EliteAutomation
import SwiftSignalKit

extension EliteAutomationService {
    func avatarColors(_ parameter: EAValue?) throws -> [UInt32]? {
        guard let parameter, parameter != .null else { return nil }
        guard case let .list(values) = parameter, (1...4).contains(values.count) else { throw EliteAutomationAdapterError("Choose one to four colors") }
        return try values.map { value in
            guard let text = value.string, text.count == 7, text.first == "#", let color = UInt32(text.dropFirst(), radix: 16) else { throw EliteAutomationAdapterError("Choose an RGB color") }
            return color
        }
    }

    func registerAvatarScopeComponents() {
        let chat = EAParameterDescriptor(id: "chat", title: "Open Chat", types: [.chat, .user], required: false)
        self.registry.register(.init(id: "presentation.scopeGradient", title: "Animate Empty Avatar While Chat Is Open", category: "Avatars", kind: .action, parameters: [
            chat, .init(id: "gradient", title: "Gradient", types: [.text], defaultValue: .text("aurora")),
            .init(id: "colors", title: "Background Colors", types: [.list], required: false),
            .init(id: "animation", title: "Animation", types: [.text], required: false),
            .init(id: "duration", title: "Cycle Duration in Seconds", types: [.number], required: false),
            .init(id: "intensity", title: "Intensity (0–1)", types: [.number], required: false),
            .init(id: "clockwise", title: "Clockwise", types: [.boolean], required: false)
        ], output: .boolean, permissions: ["local.presentation"]))
        self.registry.register(.init(id: "presentation.releaseGradient", title: "Restore Chat Header Avatar", category: "Avatars", kind: .action, parameters: [chat], output: .boolean, permissions: ["local.presentation"]))
    }

    func performAvatarScopeAction(_ request: EAActionRequest, canApply: @escaping (EnginePeer.Id) -> Bool, disposable: MetaDisposable, completion: @escaping (Result<EAValue, Error>) -> Void) throws -> Bool {
        guard ["presentation.scopeGradient", "presentation.releaseGradient"].contains(request.action) else { return false }
        let peerId = try self.resolvePeer(request.parameters["chat"], context: request.context)
        if request.action == "presentation.releaseGradient" {
            self.avatarScopes.release(peerId: peerId.toInt64())
            completion(.success(.bool(true))); return true
        }
        guard canApply(peerId) else { throw EliteAutomationAdapterError("This action needs the currently open chat") }
        let preset = request.parameters["gradient"]?.string ?? "aurora"
        guard ["aurora", "sunrise", "midnight", "rainbow"].contains(preset) else { throw EliteAutomationAdapterError("Choose an avatar gradient") }
        var gradient = EliteAvatarGradientAnimation.preset(preset)
        if let colors = try self.avatarColors(request.parameters["colors"]) { gradient.colors = colors }
        if let animation = request.parameters["animation"]?.string {
            guard let mode = EliteAvatarGradientAnimation.Mode(rawValue: animation) else { throw EliteAutomationAdapterError("Choose a supported avatar animation") }
            gradient.mode = mode
        }
        if let duration = request.parameters["duration"]?.number {
            guard duration.isFinite, duration > 0 else { throw EliteAutomationAdapterError("Choose a positive cycle duration") }
            gradient.duration = duration
        }
        if let intensity = request.parameters["intensity"]?.number {
            guard intensity.isFinite, (0...1).contains(intensity) else { throw EliteAutomationAdapterError("Choose an intensity from zero to one") }
            gradient.intensity = intensity
        }
        if let clockwise = request.parameters["clockwise"]?.bool { gradient.clockwise = clockwise }
        disposable.set((self.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else { completion(.failure(EAError.cancelled)); return }
            guard canApply(peerId) else { completion(.failure(EAError.cancelled)); return }
            guard let peer else { completion(.failure(EliteAutomationAdapterError("This chat is unavailable"))); return }
            guard peer.smallProfileImage == nil, self.engine.account.network.eliteSettings.localPresentationOverride(peerId: peerId.toInt64())?.avatarImageId == nil else { completion(.success(.bool(false))); return }
            let priority = self.store?.snapshot().automations.first(where: { $0.id == request.context.automationId })?.priority ?? 0
            self.avatarScopes.acquire(peerId: peerId.toInt64(), owner: request.context.automationId, runId: request.context.runId, priority: priority, gradient: gradient)
            completion(.success(.bool(true)))
        }))
        return true
    }
}
