import UIKit
import AccountContext
import AvatarNode
import ContextUI
import Display
import LocalizedPeerData
import OverlayStatusController
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import UndoUI

public enum EliteProfileAppearanceMenu {
    public static func items(context: AccountContext, peer: EnginePeer, cachedData: EngineCachedPeerData?, gifts: ProfileGiftsContext?, controller: ViewController) -> [ContextMenuItem] {
        let settings = context.account.network.eliteSettings
        let presentation = context.sharedContext.currentPresentationData.with { $0 }
        let ru = presentation.strings.baseLanguageCode.lowercased().hasPrefix("ru")
        let peerId = peer.id.toInt64()
        func notice(_ text: String) {
            let overlay = UndoOverlayController(presentationData: presentation, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in false })
            if let window = context.sharedContext.mainWindow {
                window.present(overlay, on: .root)
            } else {
                controller.present(overlay, in: .current)
            }
        }
        func item(_ title: String, icon: String, run: @escaping () -> Void) -> ContextMenuItem {
            return .action(ContextMenuActionItem(text: title, icon: { theme in
                generateTintedImage(image: UIImage(systemName: icon), color: theme.contextMenu.primaryColor)
            }, action: { _, complete in
                complete(.default)
                run()
            }))
        }
        var items: [ContextMenuItem] = [item(ru ? "Скопировать профиль" : "Copy Profile", icon: "doc.on.doc") {
            let prior = settings.pastedProfile(peerId: peerId)
            let hasPhoto = peer.smallProfileImage != nil
            let mask = settings.avatarPresentationOverride(peerId: peerId, hasPhoto: hasPhoto)
            var style = settings.resolvedAvatarStyle(peerId: peerId, hasPhoto: hasPhoto)
            style?.onlyMissingPhotos = false
            let usesAnimatedStyle = style != nil && mask?.gradientAnimation != nil && settings.localAvatarImageId(peerId: peerId) == nil
            let title = peer.displayTitle(strings: presentation.strings, displayOrder: presentation.nameDisplayOrder, localSettings: settings)
            let about = (cachedData as? CachedUserData)?.about ?? (cachedData as? CachedChannelData)?.about ?? (cachedData as? CachedGroupData)?.about
            let imageBytes: Signal<Data?, NoError>
            if usesAnimatedStyle {
                imageBytes = .single(nil)
            } else if settings.localAvatarImageId(peerId: peerId) == nil, style == nil, settings.presentationMask(peerId: peerId).ghost != true,
                      let photo = fullPeerAvatarPhotoData(account: context.account, peer: peer) {
                imageBytes = photo
            } else {
                imageBytes = peerAvatarCompleteImage(account: context.account, peer: peer, size: CGSize(width: 320.0, height: 320.0), round: false, font: avatarPlaceholderFont(size: 120))
                |> map { $0?.pngData() }
            }
            let resolvedImage: Signal<Data?, NoError>
            if usesAnimatedStyle {
                resolvedImage = imageBytes
            } else {
                resolvedImage = imageBytes |> filter { $0 != nil } |> take(1) |> then(.single(nil)) |> timeout(12.0, queue: .mainQueue(), alternate: .single(nil)) |> take(1)
            }
            let giftNames: Signal<[String], NoError>
            if let gifts {
                giftNames = gifts.state
                |> filter { state in
                    if case .ready = state.dataState { return true }
                    return !state.gifts.isEmpty
                }
                |> map { state in
                    state.gifts.filter(\.savedToProfile).map { item in
                        switch item.gift {
                        case let .unique(gift): return "\(gift.title) #\(gift.number)"
                        case let .generic(gift): return gift.title ?? "⭐ \(gift.price)"
                        }
                    }
                }
                |> timeout(8.0, queue: .mainQueue(), alternate: .single([]))
            } else {
                giftNames = .single([])
            }
            let copyTask = MetaDisposable()
            let progress = Signal<Never, NoError> { _ in
                let spinner = OverlayStatusController(theme: presentation.theme, type: .loading(cancelled: { copyTask.dispose() }))
                controller.present(spinner, in: .current)
                return ActionDisposable { Queue.mainQueue().async { spinner.dismiss() } }
            }
            |> delay(0.35, queue: .mainQueue())
            let progressDisposable = progress.start()
            copyTask.set((combineLatest(resolvedImage, giftNames)
            |> take(1)
            |> deliverOnMainQueue
            |> afterDisposed { progressDisposable.dispose() }).start(next: { bytes, giftNames in
                if !usesAnimatedStyle && hasPhoto && bytes == nil {
                    notice(ru ? "Не удалось загрузить фото профиля." : "The profile photo could not be loaded.")
                    return
                }
                let snapshot = prior ?? EliteProfileSnapshot(title: title, username: peer.addressName, about: about, initials: mask?.initials ?? peer.displayLetters.joined(), avatarStyle: style, gradientAnimation: mask?.gradientAnimation, gifts: giftNames, sourceAccountId: context.account.id.int64, sourceAccountPeerId: context.account.peerId.toInt64(), sourcePeerId: peerId)
                do {
                    try settings.copyProfile(snapshot, avatarData: bytes)
                    notice(ru ? "Профиль скопирован" : "Profile copied")
                } catch {
                    notice(ru ? "Не удалось сохранить профиль." : "The profile could not be saved.")
                }
            }))
        }]
        if settings.copiedProfile != nil {
            items.append(item(ru ? "Вставить профиль" : "Paste Profile", icon: "doc.on.clipboard") {
                do {
                    try settings.pasteProfile(peerId: peerId)
                    notice(ru ? "Оформление профиля применено" : "Profile appearance applied")
                } catch {
                    notice(ru ? "Не удалось применить профиль." : "The profile could not be applied.")
                }
            })
        }
        if let snapshot = settings.pastedProfile(peerId: peerId) {
            if let recordId = snapshot.sourceAccountId, let sourceAccount = snapshot.sourceAccountPeerId, let sourcePeer = snapshot.sourcePeerId {
                let title = recordId == context.account.id.int64 ? (ru ? "Открыть исходный профиль" : "Open Source Profile") : (ru ? "Открыть в исходном аккаунте" : "Open in Source Account")
                items.append(item(title, icon: "person.crop.circle") {
                    context.sharedContext.openProfileFromSnapshot(accountRecordId: recordId, accountPeerId: sourceAccount, peerId: EnginePeer.Id(sourcePeer), unavailable: {
                        notice(ru ? "Исходный профиль или аккаунт недоступен." : "The source profile or account is unavailable.")
                    })
                })
            }
            items.append(item(ru ? "Вернуть оригинальный профиль" : "Restore Original Profile", icon: "arrow.uturn.backward") {
                settings.removePastedProfile(peerId: peerId)
            })
        }
        return items
    }

    public static func details(_ snapshot: EliteProfileSnapshot, strings: PresentationStrings) -> [(id: String, label: String, text: String)] {
        let ru = strings.baseLanguageCode.lowercased().hasPrefix("ru")
        var rows: [(String, String, String)] = []
        if let username = snapshot.username, !username.isEmpty { rows.append(("username", strings.Profile_Username, "@" + username)) }
        if let about = snapshot.about, !about.isEmpty { rows.append(("about", strings.Profile_About, about)) }
        if !snapshot.gifts.isEmpty { rows.append(("gifts", ru ? "Подарки" : "Gifts", snapshot.gifts.joined(separator: "\n"))) }
        return rows
    }
}
