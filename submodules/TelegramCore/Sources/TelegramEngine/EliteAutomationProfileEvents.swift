import Foundation
import EliteAutomation
import Postbox
import SwiftSignalKit

extension EliteAutomationService {
    /// Observe the account's existing basic peer view. This never fetches or writes a profile,
    /// never participates in a state replay transaction and never treats initial data as an edit.
    func startProfileEventAdapters(isForeground: @escaping () -> Bool) -> Disposable {
        var observer = EAValueSnapshotObserver()
        let peerId = self.engine.account.peerId
        return (self.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self = self else { return }
            guard case let .user(user)? = peer else {
                _ = observer.update(nil, isForeground: isForeground())
                return
            }
            let photos = Set(user.photo.map { representation -> String in
                if let resource = representation.resource as? CloudPeerPhotoSizeMediaResource, let photoId = resource.photoId {
                    return "photo:\(photoId)"
                }
                return representation.resource.id.stringRepresentation
            }).sorted()
            let snapshot: [String: EAValue] = [
                "firstName": .text(user.firstName ?? ""),
                "lastName": .text(user.lastName ?? ""),
                "username": .text(user.username ?? ""),
                // Photo identities ignore refreshed file references and thumbnail resolution/order.
                "photo": .list(photos.map(EAValue.text)),
                "isPremium": .bool(user.flags.contains(.isPremium))
            ]
            guard let change = observer.update(snapshot, isForeground: isForeground()) else { return }
            func publicProfile(_ values: [String: EAValue]) -> EAValue {
                var result = values
                if case let .list(photos)? = result.removeValue(forKey: "photo") { result["hasPhoto"] = .bool(!photos.isEmpty) }
                return .object(result)
            }
            let values: [String: EAValue] = [
                "user": .reference(type: .user, id: String(peerId.toInt64())),
                "firstName": snapshot["firstName"] ?? .text(""),
                "lastName": snapshot["lastName"] ?? .text(""),
                "username": snapshot["username"] ?? .text(""),
                "profile": publicProfile(change.current),
                "previousProfile": publicProfile(change.previous),
                "profilePhoto": self.automationProfilePhoto(user),
                "changedProfileFields": .list(change.changedKeys.map(EAValue.text))
            ]
            self.dispatch(kind: "account.profileChanged", values: values)
            let fields = Set(change.changedKeys)
            if !fields.isDisjoint(with: ["firstName", "lastName"]) { self.dispatch(kind: "account.nameChanged", values: values) }
            if fields.contains("username") { self.dispatch(kind: "account.usernameChanged", values: values) }
            if fields.contains("photo") { self.dispatch(kind: "account.photoChanged", values: values) }
            if fields.contains("isPremium") { self.dispatch(kind: "account.premiumChanged", values: values) }
        })
    }
}
