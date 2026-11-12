import Foundation
import Postbox

public extension EngineMessage {
    /// The literal post signature, including forwarded signatures; never guesses an anonymous peer.
    var eliteAuthorSignature: String? {
        let message = self._asMessage()
        let candidates = [message.authorSignatureAttribute?.signature, message.forwardInfo?.authorSignature]
        return candidates.compactMap { $0 }.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// All fields present in the local message snapshot (including attributes and associated values).
    /// This does not request hidden author identities, deleted messages or unavailable media.
    func eliteMetadataJSON(peerCopyProtectionEnabled: Bool) throws -> String {
        let message = self._asMessage()
        let snapshot = EliteJSONSnapshot()
        let identifier: [String: Any] = ["peerId": String(message.id.peerId.toInt64()), "namespace": message.id.namespace, "messageId": message.id.id]
        let json: [String: Any] = [
            "schemaVersion": 1,
            "source": "local_message_snapshot",
            "id": identifier,
            "authorSignature": self.eliteAuthorSignature as Any? ?? NSNull(),
            "copyProtection": [
                "messageOrChatRequested": message.isCopyProtected(),
                "peerRequested": peerCopyProtectionEnabled,
                "enforcedLocally": message.isCopyProtectedLocally() || EliteContentAccess.restrictsCopying(peerCopyProtectionEnabled)
            ],
            "format": [
                "int64": "decimal_string",
                "dictionary": "key_value_entries",
                "binary": "base64_up_to_64KiB",
                "limits": "Omissions are marked with _omitted; cryptographic material is excluded."
            ],
            "message": snapshot.value(message)
        ]
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
