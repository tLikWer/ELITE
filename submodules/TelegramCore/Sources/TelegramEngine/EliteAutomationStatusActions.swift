import Foundation
import EliteAutomation
import SwiftSignalKit

extension EliteAutomationService {
    func performEmojiStatusAction(_ request: EAActionRequest, disposable: MetaDisposable, completion: @escaping (Result<EAValue, Error>) -> Void) throws -> Bool {
        guard ["telegram.emojiStatus.get", "telegram.emojiStatus.set", "telegram.emojiStatus.clear"].contains(request.action) else { return false }
        let configuration = request.action == "telegram.emojiStatus.set" ? try EAEmojiStatusConfiguration(emoji: request.parameters["emoji"] ?? .null, duration: request.parameters["duration"]) : nil
        let signal: Signal<EAValue, EliteAutomationAdapterError> = self.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.engine.account.peerId))
        |> castError(EliteAutomationAdapterError.self)
        |> mapToSignal { [weak self] peer -> Signal<EAValue, EliteAutomationAdapterError> in
            guard let self, case let .user(user)? = peer else { return .fail(EliteAutomationAdapterError("Your Telegram profile is unavailable")) }
            let status = user.emojiStatus
            if request.action == "telegram.emojiStatus.get" {
                var values: [String: EAValue] = ["emoji": .null, "expiresAt": .null, "kind": .text("none"), "isPremium": .bool(user.isPremium)]
                if let status, status.expirationDate.map({ Double($0) > Date().timeIntervalSince1970 }) ?? true {
                    values["expiresAt"] = status.expirationDate.map { .date(Double($0)) } ?? .null
                    switch status.content {
                    case let .emoji(fileId): values["emoji"] = .reference(type: .emoji, id: String(fileId)); values["kind"] = .text("emoji")
                    case .starGift: values["kind"] = .text("collectible")
                    }
                }
                return .single(.object(values))
            }
            guard let configuration else {
                if status == nil { return .single(.bool(true)) }
                return self.applyAutomationEmojiStatus(file: nil, expirationDate: nil)
            }
            guard user.isPremium else { return .fail(EliteAutomationAdapterError("Telegram Premium is required to set an emoji status. This action does not purchase or change your subscription.")) }
            return self.engine.stickers.resolveInlineStickers(fileIds: [configuration.fileId])
            |> castError(EliteAutomationAdapterError.self)
            |> mapToSignal { [weak self] files -> Signal<EAValue, EliteAutomationAdapterError> in
                guard let self else { return .fail(EliteAutomationAdapterError("Account is no longer available")) }
                guard let file = files[configuration.fileId], file.isCustomEmoji else { return .fail(EliteAutomationAdapterError("The selected custom emoji is unavailable. Choose it again.")) }
                let expirationDate: Int32?
                do { expirationDate = try configuration.expirationDate(now: Date().timeIntervalSince1970) }
                catch { return .fail(EliteAutomationAdapterError(error.localizedDescription)) }
                if let status, case let .emoji(fileId) = status.content, fileId == configuration.fileId, status.expirationDate == expirationDate { return .single(.bool(true)) }
                return self.applyAutomationEmojiStatus(file: file, expirationDate: expirationDate)
            }
        }
        disposable.set(signal.start(next: { completion(.success($0)) }, error: { completion(.failure($0)) }))
        return true
    }

    private func applyAutomationEmojiStatus(file: TelegramMediaFile?, expirationDate: Int32?) -> Signal<EAValue, EliteAutomationAdapterError> {
        return Signal { subscriber in
            self.engine.accountData.setEmojiStatusWithResult(file: file, expirationDate: expirationDate).start(error: { _ in
                subscriber.putError(EliteAutomationAdapterError("Telegram did not confirm the emoji status change. Check Premium eligibility and Telegram limits; this action will not retry automatically."))
            }, completed: {
                subscriber.putNext(.bool(true))
                subscriber.putCompletion()
            })
        }
    }
}
