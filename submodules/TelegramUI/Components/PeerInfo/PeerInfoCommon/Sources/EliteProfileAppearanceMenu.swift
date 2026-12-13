import UIKit
import AccountContext
import AvatarNode
import ContextUI
import Display
import LocalizedPeerData
import OverlayStatusController
import PhoneNumberFormat
import PresentationDataUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import UndoUI

public enum EliteProfileAppearanceMenu {
    public static func items(context: AccountContext, peer: EnginePeer, cachedData: EngineCachedPeerData?, personalChannel: Signal<EliteProfileSnapshot.PersonalChannel?, NoError>, gifts: ProfileGiftsContext?, controller: ViewController) -> [ContextMenuItem] {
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
            if let prior = settings.pastedProfile(peerId: peerId) {
                do {
                    let bytes = try settings.localAvatarImageId(peerId: peerId).map { id -> Data in
                        guard let url = settings.localAvatarURL(imageId: id) else { throw EliteLocalAvatarError.invalidImage }
                        return try Data(contentsOf: url, options: .mappedIfSafe)
                    }
                    try settings.copyProfile(prior, avatarData: bytes)
                    notice(ru ? "Профиль скопирован" : "Profile copied")
                } catch {
                    notice(ru ? "Не удалось сохранить профиль." : "The profile could not be saved.")
                }
                return
            }
            let hasPhoto = peer.smallProfileImage != nil
            let mask = settings.avatarPresentationOverride(peerId: peerId, hasPhoto: hasPhoto)
            var style = settings.resolvedAvatarStyle(peerId: peerId, hasPhoto: hasPhoto)
            style?.onlyMissingPhotos = false
            let usesAnimatedStyle = style != nil && mask?.gradientAnimation != nil && settings.localAvatarImageId(peerId: peerId) == nil
            let title = peer.displayTitle(strings: presentation.strings, displayOrder: presentation.nameDisplayOrder, localSettings: settings)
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
            let giftNames = gifts.map { Self.copyGiftNames(context: context, gifts: $0) } ?? .single([])
            let copyTask = MetaDisposable()
            let progress = Signal<Never, NoError> { _ in
                let spinner = OverlayStatusController(theme: presentation.theme, type: .loading(cancelled: { copyTask.dispose() }))
                controller.present(spinner, in: .current)
                return ActionDisposable { Queue.mainQueue().async { spinner.dismiss() } }
            }
            |> delay(0.35, queue: .mainQueue())
            let progressDisposable = progress.start()
            copyTask.set((combineLatest(resolvedImage, giftNames, personalChannel)
            |> take(1)
            |> deliverOnMainQueue
            |> afterDisposed { progressDisposable.dispose() }).start(next: { bytes, giftNames, personalChannel in
                if !usesAnimatedStyle && hasPhoto && bytes == nil {
                    notice(ru ? "Не удалось загрузить фото профиля." : "The profile photo could not be loaded.")
                    return
                }
                var snapshot = Self.resolvingDetails(EliteProfileSnapshot(title: title, initials: mask?.initials ?? peer.displayLetters.joined(), avatarStyle: style, gradientAnimation: mask?.gradientAnimation, gifts: giftNames, sourceAccountId: context.account.id.int64, sourceAccountPeerId: context.account.peerId.toInt64(), sourcePeerId: peerId), source: peer, cachedData: cachedData)
                do {
                    snapshot.headerAppearance = EliteProfileSnapshot.HeaderAppearance(peer: peer, cachedData: cachedData)
                    snapshot.sourceTestingEnvironment = context.account.testingEnvironment
                    if case .user = peer { snapshot.personalChannel = personalChannel }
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
        if settings.pastedProfile(peerId: peerId) != nil {
            items.append(item(ru ? "Вернуть оригинальный профиль" : "Restore Original Profile", icon: "arrow.uturn.backward") {
                settings.removePastedProfile(peerId: peerId)
            })
        }
        return items
    }

    private static func copyGiftNames(context: AccountContext, gifts: ProfileGiftsContext) -> Signal<[String], NoError> {
        return gifts.state |> take(1) |> mapToSignal { initial in
            let source = initial.filter == .All && initial.sorting == .date && gifts.collectionId == nil
                ? gifts : ProfileGiftsContext(account: context.account, peerId: gifts.peerId)
            var requestedOffsets = Set<String?>()
            var latest: [ProfileGiftsContext.State.StarGift] = initial.gifts
            return source.state
            |> filter { state in
                if !state.gifts.isEmpty { latest = state.gifts }
                guard case let .ready(hasMore, offset) = state.dataState else { return false }
                if hasMore, requestedOffsets.insert(offset).inserted {
                    source.loadMore()
                    return false
                }
                return true
            }
            |> take(1)
            |> map { $0.gifts }
            |> timeout(12.0, queue: .mainQueue(), alternate: deferred { .single(latest) })
            |> map { items in
                items.filter(\.savedToProfile).map { item in
                    switch item.gift {
                    case let .unique(gift): return "\(gift.title) #\(gift.number)"
                    case let .generic(gift): return gift.title ?? "⭐ \(gift.price)"
                    }
                }
            }
        }
    }

    public static func resolvingDetails(_ snapshot: EliteProfileSnapshot, source: EnginePeer?, cachedData: EngineCachedPeerData?) -> EliteProfileSnapshot {
        guard let source else { return snapshot }
        var result = snapshot
        result.username = source.addressName
        result.additionalUsernames = source.usernames.filter { $0.isActive && $0.username != source.addressName }.map(\.username)
        if case let .user(user) = source {
            result.phone = user.phone
        }
        if let user = cachedData as? CachedUserData {
            result.about = user.about
            result.birthday = user.birthday.map { .init(day: $0.day, month: $0.month, year: $0.year) }
            result.businessAddress = user.businessLocation?.address
            result.businessLatitude = user.businessLocation?.coordinates?.latitude
            result.businessLongitude = user.businessLocation?.coordinates?.longitude
            result.businessHours = user.businessHours.map { hours in
                .init(timezone: hours.timezoneId, intervals: hours.weeklyTimeIntervals.compactMap { interval in
                    guard interval.startMinute <= interval.endMinute else { return nil }
                    return interval.startMinute ..< interval.endMinute
                })
            }
        } else if let channel = cachedData as? CachedChannelData {
            result.about = channel.about
        } else if let group = cachedData as? CachedGroupData {
            result.about = group.about
        }
        return result
    }

    public static func businessHours(_ snapshot: EliteProfileSnapshot) -> TelegramBusinessHours? {
        snapshot.businessHours.map { hours in
            TelegramBusinessHours(timezoneId: hours.timezone, weeklyTimeIntervals: hours.intervals.map { .init(startMinute: $0.lowerBound, endMinute: $0.upperBound) })
        }
    }

    public static func details(_ snapshot: EliteProfileSnapshot, context: AccountContext, strings: PresentationStrings, showArchivedGifts: Bool) -> [(id: String, label: String, text: String)] {
        var rows: [(String, String, String)] = []
        if let phone = snapshot.phone, !phone.isEmpty {
            let formatted = formatPhoneNumber(context: context, number: phone)
            rows.append(("phone", formatted.hasPrefix("+888 ") ? strings.UserInfo_AnonymousNumberLabel : strings.ContactInfo_PhoneLabelMobile, formatted))
        }
        if let username = snapshot.username, !username.isEmpty {
            rows.append(("username", strings.Profile_Username, ([username] + (snapshot.additionalUsernames ?? [])).map { "@" + $0 }.joined(separator: ", ")))
        }
        if let date = snapshot.birthday {
            let birthday = TelegramBirthday(day: date.day, month: date.month, year: date.year)
            rows.append(("birthday", hasBirthdayToday(birthday: birthday) ? strings.UserInfo_BirthdayToday : strings.UserInfo_Birthday, stringForCompactBirthday(birthday, strings: strings, showAge: true)))
        }
        if let about = snapshot.about, !about.isEmpty { rows.append(("about", strings.Profile_About, about)) }
        if showArchivedGifts, !snapshot.gifts.isEmpty { rows.append(("gifts", strings.PeerInfo_PaneGifts, snapshot.gifts.joined(separator: "\n"))) }
        return rows
    }
}
