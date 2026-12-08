import TelegramCore
import AccountContext
import SwiftSignalKit
import UIKit
import AvatarNode
import TelegramStringFormatting

public func elitePersonalChannelForCopy(context: AccountContext, peer: EnginePeer, displayed: PeerInfoPersonalChannelData?) -> Signal<EliteProfileSnapshot.PersonalChannel?, NoError> {
    guard case .user = peer else { return .single(nil) }
    if let displayed, !displayed.isLoading { return deferred { displayed.capturingCard(context: context) } }
    var latest = displayed?.eliteSnapshot(context: context)
    return context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: peer.id))
    |> mapToSignal { value -> Signal<EliteProfileSnapshot.PersonalChannel?, NoError> in
        guard case let .known(channel) = value else { return .complete() }
        guard channel != nil else { return .single(nil) }
        return peerInfoPersonalChannelData(context: context, personalChannel: .single(value))
        |> deliverOnMainQueue
        |> filter { data in
            guard let data else { return false }
            latest = data.eliteSnapshot(context: context)
            return !data.isLoading
        }
        |> mapToSignal { $0?.capturingCard(context: context) ?? .single(nil) }
    }
    |> take(1)
    |> deliverOnMainQueue
    |> timeout(4.0, queue: .mainQueue(), alternate: deferred { .single(latest) })
}

extension PeerInfoPersonalChannelData {
    fileprivate func capturingCard(context: AccountContext) -> Signal<EliteProfileSnapshot.PersonalChannel?, NoError> {
        guard let peer = self.peer.peer, let snapshot = self.eliteSnapshot(context: context) else { return .single(nil) }
        return peerAvatarCompleteImage(account: context.account, peer: peer, size: CGSize(width: 96.0, height: 96.0), round: false, font: avatarPlaceholderFont(size: 42.0))
        |> filter { $0 != nil }
        |> take(1)
        |> map { image in
            var card = snapshot
            if let imageData = image?.jpegData(compressionQuality: 0.8) { card.avatarThumbnail = imageData }
            return Optional(card)
        }
        |> then(.single(snapshot))
        |> take(1)
        |> timeout(3.0, queue: .mainQueue(), alternate: .single(snapshot))
    }

    fileprivate func eliteSnapshot(context: AccountContext) -> EliteProfileSnapshot.PersonalChannel? {
        guard case let .channel(channel)? = self.peer.peer else { return nil }
        let message = self.topMessages.first
        let preview: String?
        if let message, !channel.flags.contains(.copyProtectionEnabled), !message.flags.contains(.CopyProtected) {
            let presentation = context.sharedContext.currentPresentationData.with { $0 }
            preview = descriptionStringForMessage(contentSettings: context.currentContentSettings.with { $0 }, message: message, strings: presentation.strings, nameDisplayOrder: presentation.nameDisplayOrder, dateTimeFormat: presentation.dateTimeFormat, accountPeerId: context.account.peerId).0.string
        } else {
            preview = nil
        }
        var result = EliteProfileSnapshot.PersonalChannel(
            peerId: channel.id.toInt64(),
            title: channel.title,
            username: channel.addressName,
            subscribers: self.subscriberCount,
            postPreview: preview?.isEmpty == true ? nil : preview
        )
        result.avatarThumbnail = channel.photo.lazy.compactMap(\.immediateThumbnailData).first
        result.avatarInitials = self.peer.peer?.displayLetters.joined()
        result.postTimestamp = message?.timestamp
        return result
    }
}
