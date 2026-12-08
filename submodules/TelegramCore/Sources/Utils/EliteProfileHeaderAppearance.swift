import Foundation

public extension EliteProfileSnapshot.HeaderAppearance {
    init(peer: EnginePeer, cachedData: EngineCachedPeerData?) {
        let isSuspicious = (cachedData as? CachedUserData)?.isSuspiciousPeer == true
        let status = isSuspicious ? nil : peer.emojiStatus
        self.init(
            profileColor: peer.profileColor?.rawValue,
            backgroundEmojiId: peer.profileBackgroundEmojiId,
            encodedStatus: status.flatMap { try? JSONEncoder().encode($0) }
        )
    }

    /// A transient value for painting the native header. Never persist this peer to Postbox.
    func applying(to peer: EnginePeer) -> EnginePeer {
        let color = self.profileColor.map(PeerNameColor.init(rawValue:))
        var status = self.encodedStatus.flatMap { try? JSONDecoder().decode(PeerEmojiStatus.self, from: $0) }
        if let expiration = status?.expirationDate, TimeInterval(expiration) <= Date().timeIntervalSince1970 {
            status = nil
        }
        switch peer {
        case let .user(user):
            return .user(user.withUpdatedProfileColor(color).withUpdatedProfileBackgroundEmojiId(self.backgroundEmojiId).withUpdatedEmojiStatus(status))
        case let .channel(channel):
            return .channel(channel.withUpdatedProfileColor(color).withUpdatedProfileBackgroundEmojiId(self.backgroundEmojiId).withUpdatedEmojiStatus(status))
        case .legacyGroup, .community, .secretChat:
            return peer
        }
    }
}
