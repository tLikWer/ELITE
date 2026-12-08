import Foundation
import UIKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData

private struct SettingsTabAvatarSource: Equatable {
    let account: Account
    let peer: EnginePeer
    let theme: PresentationTheme
    let reduceMotion: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.account === rhs.account && lhs.peer == rhs.peer && lhs.theme === rhs.theme && lhs.reduceMotion == rhs.reduceMotion
    }

    private struct Appearance: Equatable {
        let mask: EliteLocalPresentationOverride
        let style: EliteAvatarStyle
        let gradient: EliteAvatarGradientAnimation?
    }

    func imageSignal() -> Signal<UIImage?, NoError> {
        let settings = self.account.network.eliteSettings
        let id = self.peer.id.toInt64()
        let hasPhoto = self.peer.smallProfileImage != nil
        let changes = Signal<Appearance, NoError> { subscriber in
            let emit = {
                let gradient = settings.avatarPresentationOverride(peerId: id, hasPhoto: hasPhoto)?.gradientAnimation
                let value = Appearance(mask: settings.presentationMask(peerId: id), style: settings.avatarStyle, gradient: gradient)
                subscriber.putNext(value)
            }
            let observer = EliteReadReceiptSettings.observeChanges(emit)
            emit()
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        }
        return changes
        |> distinctUntilChanged
        |> mapToSignal { value -> Signal<UIImage?, NoError> in
            return self.render(gradient: self.reduceMotion ? nil : value.gradient)
        }
    }

    private func render(gradient: EliteAvatarGradientAnimation?) -> Signal<UIImage?, NoError> {
        let size = CGSize(width: 31.0, height: 31.0)
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: 3.0, dy: 3.0)
        let live: (() -> UIView)? = gradient.flatMap { eliteTabAvatarArtwork(account: self.account, peer: self.peer, size: rect.size, gradient: $0) }
        return peerAvatarCompleteImage(account: self.account, peer: self.peer, size: rect.size)
        |> map { avatar -> UIImage? in
            guard let avatar else { return nil }
            let bitmap = generateImage(size, rotatedContext: { size, cg in
                cg.clear(CGRect(origin: .zero, size: size))
                UIGraphicsPushContext(cg)
                avatar.draw(in: rect)
                UIGraphicsPopContext()
            })
            guard let image = bitmap?.withRenderingMode(.alwaysOriginal) else { return nil }
            if let live { TabBarLiveIcon.attach(to: image, rect: rect, makeView: live) }
            return image
        }
    }
}

public func settingsTabAvatarImage(accountPeer: Signal<(Account, EnginePeer)?, NoError>, presentationData: Signal<PresentationData, NoError>) -> Signal<UIImage?, NoError> {
    return combineLatest(accountPeer, presentationData)
    |> map { accountPeer, data -> SettingsTabAvatarSource? in
        guard let (account, peer) = accountPeer else { return nil }
        return SettingsTabAvatarSource(account: account, peer: peer, theme: data.theme, reduceMotion: data.reduceMotion)
    }
    |> distinctUntilChanged
    |> mapToSignal { source -> Signal<UIImage?, NoError> in
        guard let source else { return .single(nil) }
        return source.imageSignal()
    }
    |> distinctUntilChanged(isEqual: { lhs, rhs in lhs === rhs })
}
