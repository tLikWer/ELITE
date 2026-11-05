import Foundation
import Postbox
internal import TelegramApi
import SwiftSignalKit

public enum EliteReadMessageError {
    case unavailable
    case failed
}

private func eliteHistoryResult(_ result: Api.Bool) -> Bool {
    if case .boolTrue = result { return true }
    return false
}

/// Send the selected/visible boundary, never the higher, locally consumed cursor.
/// The server's history cursor is cumulative; media consumption is a separate API.
private func eliteReadMessage(account: Account, id: MessageId, threadId: Int64?, explicit: Bool) -> Signal<Void, EliteReadMessageError> {
    return (account.postbox.transaction { transaction -> Signal<Void, EliteReadMessageError> in
        guard let message = transaction.getMessage(id), message.flags.contains(.Incoming),
              let peer = transaction.getPeer(id.peerId), peerKeepsReadState(peer) else {
            return .fail(.unavailable)
        }
        if !explicit && account.network.eliteSettings.isEnabled { return .complete() }
        let network = account.network
        let request: Signal<Bool, EliteReadMessageError>
        if id.peerId.namespace == Namespaces.Peer.SecretChat {
            guard threadId == nil, message.timestamp > 0, let input = apiInputSecretChat(peer) else { return .fail(.unavailable) }
            request = network.request(Api.functions.messages.readEncryptedHistory(peer: input, maxDate: message.timestamp), automaticFloodWait: !explicit, eliteExplicitHistoryRead: explicit)
            |> map(eliteHistoryResult)
            |> mapError { _ -> EliteReadMessageError in .failed }
        } else {
            guard id.namespace == Namespaces.Message.Cloud, id.id > 0, let input = apiInputPeer(peer) else { return .fail(.unavailable) }
            let resolvedThreadId = threadId ?? (peer.isForumOrMonoForum ? message.threadId : nil)
            if let resolvedThreadId {
                if let actualThreadId = message.threadId, actualThreadId != resolvedThreadId { return .fail(.unavailable) }
                if peer.isMonoForum || peer.id == account.peerId {
                    guard let subPeer = transaction.getPeer(PeerId(resolvedThreadId)).flatMap(apiInputPeer) else { return .fail(.unavailable) }
                    request = network.request(Api.functions.messages.readSavedHistory(parentPeer: input, peer: subPeer, maxId: id.id), automaticFloodWait: !explicit, eliteExplicitHistoryRead: explicit)
                    |> map(eliteHistoryResult)
                    |> mapError { _ -> EliteReadMessageError in .failed }
                } else {
                    guard let topicId = Int32(exactly: resolvedThreadId), topicId > 0 else { return .fail(.unavailable) }
                    request = network.request(Api.functions.messages.readDiscussion(peer: input, msgId: topicId, readMaxId: id.id), automaticFloodWait: !explicit, eliteExplicitHistoryRead: explicit)
                    |> map(eliteHistoryResult)
                    |> mapError { _ -> EliteReadMessageError in .failed }
                }
            } else if peer.isForumOrMonoForum {
                // Never turn a missing topic into a read of the entire forum.
                return .fail(.unavailable)
            } else if let channel = apiInputChannel(peer) {
                request = network.request(Api.functions.channels.readHistory(channel: channel, maxId: id.id), automaticFloodWait: !explicit, eliteExplicitHistoryRead: explicit)
                |> map(eliteHistoryResult)
                |> mapError { _ -> EliteReadMessageError in .failed }
            } else {
                request = network.request(Api.functions.messages.readHistory(peer: input, maxId: id.id), automaticFloodWait: !explicit, eliteExplicitHistoryRead: explicit)
                |> map { result -> Bool in
                    switch result {
                    case let .affectedMessages(data):
                        account.stateManager.addUpdateGroups([.updatePts(pts: data.pts, ptsCount: data.ptsCount)])
                    }
                    return true
                }
                |> mapError { _ -> EliteReadMessageError in .failed }
            }
        }
        return request |> mapToSignal { success -> Signal<Void, EliteReadMessageError> in
            return success ? .single(()) : .fail(.failed)
        }
    } |> castError(EliteReadMessageError.self)) |> mapToSignal { $0 }
}

public extension TelegramEngine.Messages {
    /// Explicit user action: does not toggle account settings or release other reads.
    func eliteMarkMessageRead(id: EngineMessage.Id, threadId: Int64?) -> Signal<Void, EliteReadMessageError> {
        return eliteReadMessage(account: self.account, id: id, threadId: threadId, explicit: true)
    }

    /// Repairs the local/server gap on a subsequent visible read with suppression off.
    func eliteSynchronizeVisibleRead(id: EngineMessage.Id, threadId: Int64?) -> Signal<Never, NoError> {
        return eliteReadMessage(account: self.account, id: id, threadId: threadId, explicit: false)
        |> `catch` { _ -> Signal<Void, NoError> in .complete() }
        |> ignoreValues
    }
}
