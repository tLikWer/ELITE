import Foundation
import Postbox
import SwiftSignalKit

public struct EliteExportMessage {
    public let author: String
    public let text: String
    public let timestamp: Int32
    public let outgoing: Bool
    public let hasAttachment: Bool
}

public extension TelegramEngine.Messages {
    /// Re-read storage at export time; local copy flags are policy-controlled, lifetime checks remain.
    func eliteExportMessages(ids: [EngineMessage.Id]) -> Signal<[EliteExportMessage]?, NoError> {
        return self.account.postbox.transaction { transaction -> [EliteExportMessage]? in
            guard !ids.isEmpty, ids.count <= 100 else { return nil }
            var messages: [Message] = []
            for id in Set(ids) {
                guard let message = transaction.getMessage(id),
                    message.id.peerId.namespace != Namespaces.Peer.SecretChat,
                    !message.isCopyProtectedLocally(), !message.containsSecretMedia,
                    message.adAttribute == nil,
                    !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }),
                    !message.media.contains(where: { $0 is TelegramMediaAction || $0 is TelegramMediaExpiredContent }) else { return nil }
                if let peer = transaction.getPeer(id.peerId), EliteContentAccess.restrictsCopying(peer.isCopyProtectionEnabled) { return nil }
                if let cached = transaction.getPeerCachedData(peerId: id.peerId) as? CachedUserData,
                    EliteContentAccess.restrictsCopying(cached.flags.contains(.copyProtectionEnabled) || cached.flags.contains(.myCopyProtectionEnabled)) { return nil }
                messages.append(message)
            }
            return messages.sorted { $0.index < $1.index }.map { message in
                EliteExportMessage(author: message.author.map { EnginePeer($0).debugDisplayTitle } ?? "", text: message.text, timestamp: message.timestamp, outgoing: !message.flags.contains(.Incoming), hasAttachment: !message.media.isEmpty)
            }
        }
    }
}
