import Foundation
import Postbox
import SwiftSignalKit

struct EliteMessageArchiveCaptureState {
    var value: EliteMessageArchive?
    var changed = false
}

func eliteCaptureMessage(_ message: Message?, kind: EliteArchivedMessage.Kind, transaction: Transaction, archive: inout EliteMessageArchiveCaptureState) {
    guard let message, message.id.namespace == Namespaces.Message.Cloud,
        message.id.peerId.namespace != Namespaces.Peer.SecretChat,
        message.flags.contains(.Incoming), !message.isCopyProtected(), !message.text.isEmpty,
        !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }),
        !message.media.contains(where: { $0 is TelegramMediaAction || $0 is TelegramMediaExpiredContent }) else { return }
    if let peer = transaction.getPeer(message.id.peerId), peer.isCopyProtectionEnabled { return }
    if let cached = transaction.getPeerCachedData(peerId: message.id.peerId) as? CachedUserData,
        cached.flags.contains(.copyProtectionEnabled) || cached.flags.contains(.myCopyProtectionEnabled) { return }
    // Avoid decoding megabytes of history for ordinary incoming/typing/presence updates.
    if archive.value == nil {
        archive.value = transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive()
    }
    if archive.value?.append(EliteArchivedMessage(
        peerId: message.id.peerId.toInt64(), namespace: message.id.namespace, messageId: message.id.id,
        sentAt: message.timestamp, capturedAt: Int32(Date().timeIntervalSince1970),
        chat: transaction.getPeer(message.id.peerId).map { EnginePeer($0).debugDisplayTitle } ?? "",
        author: message.author.map { EnginePeer($0).debugDisplayTitle } ?? "",
        text: message.text, kind: kind
    )) == true { archive.changed = true }
}

public extension TelegramEngine.Messages {
    func eliteMessageArchive() -> Signal<EliteMessageArchive, NoError> {
        return self.account.postbox.transaction { transaction in
            transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive()
        }
    }

    func updateEliteMessageArchive(_ f: @escaping (EliteMessageArchive) -> EliteMessageArchive) -> Signal<EliteMessageArchive, NoError> {
        return self.account.postbox.transaction { transaction in
            let updated = f(transaction.getPreferencesEntry(key: PreferencesKeys.eliteMessageArchive)?.get(EliteMessageArchive.self) ?? EliteMessageArchive())
            transaction.updatePreferencesEntry(key: PreferencesKeys.eliteMessageArchive, { _ in PreferencesEntry(updated) })
            return updated
        }
    }
}
