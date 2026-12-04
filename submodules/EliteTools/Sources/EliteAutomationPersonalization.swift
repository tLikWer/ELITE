import Foundation
import UIKit
import PhotosUI
import ImageIO
import LegacyMediaPickerUI
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import AvatarNode
import MapResourceToAvatarSizes
import AvatarEditorScreen

private func originalAvatarPreview(context: AccountContext, peer: EnginePeer) -> Signal<UIImage?, NoError> {
    let side = EliteAvatarPreviewItem.headerDiameter
    return peerAvatarCompleteImage(account: context.account, peer: peer, forceProvidedRepresentation: true, representation: peer.smallProfileImage, size: CGSize(width: side, height: side), font: avatarPlaceholderFont(size: floor(side * 16 / 37)))
}

private func originalPeerAppearance(context: AccountContext, peer: EnginePeer) -> Signal<(EnginePeer, UIImage?), NoError> {
    context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id))
    |> mapToSignal { current in
        let current = current ?? peer
        return originalAvatarPreview(context: context, peer: current) |> map { (current, $0) }
    }
}

public func eliteLocalCustomizationController(context: AccountContext) -> ViewController {
    EliteAvatarController(context: context)
}

final class EliteAvatarController: EliteListController {
    private var peers: [EnginePeer] = []
    private let request = MetaDisposable()
    init(context: AccountContext) {
        super.init(context: context, title: eliteText(context, "Аватары", "Avatars"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose() }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let ids = self.context.account.network.eliteSettings.localPresentationPeerIds.map(EnginePeer.Id.init)
        guard !ids.isEmpty else {
            self.request.set(nil)
            self.peers = []
            self.reloadEntries()
            return
        }
        self.request.set((combineLatest(ids.map { self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) }) |> deliverOnMainQueue).start(next: { [weak self] peers in
            self?.peers = peers.compactMap { $0 }
            self?.reloadEntries()
        }))
    }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Выбрать чат", "Choose Chat")), style: .bold, enabled: true, action: { [weak self] in
            guard let self else { return }
            eliteAutomationSelectPeer(self, context: self.context) { [weak self] peer in
                guard let self else { return }
                self.push(EliteLocalPeerCustomizationController(context: self.context, peer: peer))
            }
        })
    }
    override func sections() -> [[EliteRow]] {
        var result: [[EliteRow]] = [[
            .action(self.l("Общий стиль", "Default Style"), "", { [weak self] in
                guard let self else { return }
                self.push(EliteAvatarStyleController(context: self.context))
            }),
            .info(self.l("Изменения видны только вам.", "Changes are visible only to you."))
        ]]
        result[0].insert(.action(self.l("Мой аватар", "My Avatar"), "", { [weak self] in
            guard let self else { return }
            self.request.set((self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self else { return }
                guard let peer else {
                    eliteAlert(self, context: self.context, title: self.l("Не удалось открыть ваш профиль", "Could Not Open Your Profile"), text: "")
                    return
                }
                self.push(EliteLocalPeerCustomizationController(context: self.context, peer: peer))
            }))
        }), at: 0)
        result.append([.action(self.l("Призрак и метки для всех чатов", "Ghost Avatar and Labels for All Chats"), "", { [weak self] in
            guard let self else { return }
            self.push(EliteProfileMaskController(context: self.context, peer: nil))
        })])
        let peers = self.peers.filter { $0.id != self.context.account.peerId }.sorted { self.peerTitle($0).localizedCaseInsensitiveCompare(self.peerTitle($1)) == .orderedAscending }
        if !peers.isEmpty {
            result.append([.header(self.l("Настроенные чаты", "Customized Chats"))] + peers.map { peer in
                .action(self.peerTitle(peer), "", { [weak self] in
                    guard let self else { return }
                    self.push(EliteLocalPeerCustomizationController(context: self.context, peer: peer))
                })
            })
        }
        if !self.peers.isEmpty {
            result.append([.action(self.l("Сбросить индивидуальное оформление", "Reset Individual Appearance"), "", { [weak self] in
                guard let self else { return }
                eliteActions(self, context: self.context, title: self.l("Удалить свои фото, имена и настройки для всех чатов, включая ваш профиль?", "Remove custom photos, names and settings for every chat, including your own profile?"), actions: [(self.l("Сбросить", "Reset"), true, { [weak self] in
                    self?.context.account.network.eliteSettings.resetLocalPresentation()
                    self?.peers = []
                    self?.reloadEntries()
                })])
            })])
        }
        return result
    }
    private func peerTitle(_ peer: EnginePeer) -> String {
        var first = peer.debugDisplayTitle
        var last = ""
        if case let .user(user) = peer { first = user.firstName ?? ""; last = user.lastName ?? "" }
        return self.context.account.network.eliteSettings.localDisplayTitle(peerId: peer.id.toInt64(), original: peer.debugDisplayTitle, first: first, last: last)
    }
}

private final class EliteLocalPeerCustomizationController: EliteListController {
    private var peer: EnginePeer
    private let upload = MetaDisposable()
    private let originalPhoto = MetaDisposable()
    private var originalImage: UIImage?
    private var uploading = false
    deinit { self.upload.dispose(); self.originalPhoto.dispose() }
    private var photoPicker: EliteLocalAvatarPhotoPicker?
    private var value: EliteLocalPresentationOverride {
        self.context.account.network.eliteSettings.localPresentationOverride(peerId: self.peer.id.toInt64()) ?? EliteLocalPresentationOverride()
    }
    init(context: AccountContext, peer: EnginePeer) {
        self.peer = peer
        super.init(context: context, title: peer.debugDisplayTitle)
        self.originalPhoto.set((originalPeerAppearance(context: context, peer: peer) |> deliverOnMainQueue).start(next: { [weak self] peer, image in
            self?.peer = peer
            self?.originalImage = image
            self?.reloadEntries()
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func update(_ change: (inout EliteLocalPresentationOverride) -> Void) {
        var value = self.value
        change(&value)
        self.context.account.network.eliteSettings.setLocalPresentationOverride(peerId: self.peer.id.toInt64(), value: value)
        self.reloadEntries()
    }
    private func edit(_ title: String, _ keyPath: WritableKeyPath<EliteLocalPresentationOverride, String?>) {
        eliteAutomationEditText(self, context: self.context, title: title, value: self.value[keyPath: keyPath] ?? "") { [weak self] text in
            guard let self else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.update { value in
                value[keyPath: keyPath] = trimmed.isEmpty ? nil : trimmed
                if keyPath == \EliteLocalPresentationOverride.initials, !trimmed.isEmpty { self.activateAvatarStyleIfNeeded(&value) }
            }
        }
    }
    override func listTitle() -> String {
        self.context.account.network.eliteSettings.localDisplayTitle(peerId: self.peer.id.toInt64(), original: self.peer.debugDisplayTitle, first: self.peerFirst, last: self.peerLast)
    }
    override func sections() -> [[EliteRow]] {
        let value = self.value
        let original = self.peer.debugDisplayTitle
        let settings = self.context.account.network.eliteSettings
        let mask = settings.presentationMask(peerId: self.peer.id.toInt64())
        let title = mask.displayTitle(original: original, first: self.peerFirst, last: self.peerLast)
        let size = CGSize(width: EliteAvatarPreviewItem.headerDiameter, height: EliteAvatarPreviewItem.headerDiameter)
        let id = self.peer.id.toInt64()
        let resolved = settings.resolvedAvatarStyle(peerId: id, hasPhoto: self.peer.smallProfileImage != nil)
        let style = resolved ?? value.avatarStyle ?? settings.avatarStyle
        let motion = settings.avatarPresentationOverride(peerId: id, hasPhoto: self.peer.smallProfileImage != nil)?.gradientAnimation
        let previewRow: EliteRow
        if let resolved, let motion, mask.ghost != true, value.avatarImageId == nil {
            let letters = eliteAvatarImage(style: resolved, first: value.firstName ?? self.peerFirst, last: value.lastName ?? self.peerLast, title: title, size: size, drawBackground: false)
            previewRow = .custom { data in EliteAvatarPreviewItem(data: data, title: title, image: letters, gradient: motion, peerId: id) }
        } else if mask.ghost == true || resolved != nil {
            previewRow = .preview(title, self.avatarImage(size: size, round: true, style: resolved ?? style, title: title))
        } else {
            previewRow = .preview(title, self.originalImage)
        }
        let editingGradient = motion ?? .init(colors: style.gradient ? [style.background, style.secondary] : [style.background])
        var avatarRows: [EliteRow] = [.header(self.l("Аватар", "Avatar"))]
        if mask.ghost != true {
            avatarRows.append(.action(value.avatarImageId == nil ? self.l("Выбрать фото", "Choose Photo") : self.l("Заменить фото", "Replace Photo"), "", { [weak self] in self?.choosePhoto() }))
            if value.avatarImageId != nil {
                avatarRows.append(.action(self.l("Убрать своё фото", "Remove Custom Photo"), "", { [weak self] in
                    guard let self else { return }
                    self.context.account.network.eliteSettings.removeLocalAvatarImage(peerId: self.peer.id.toInt64())
                    self.reloadEntries()
                }))
            } else {
                avatarRows.append(self.avatarBackgroundRow(editingGradient) { [weak self] in self?.chooseGradient(editingGradient) })
                avatarRows.append(.action(self.l("Анимация", "Animation"), self.avatarMotionTitle(editingGradient.mode), { [weak self] in
                    guard let self else { return }
                    self.chooseAvatarMotion(editingGradient) { [weak self] mode in
                        self?.update { value in
                            var gradient = value.gradientAnimation ?? editingGradient
                            gradient.mode = mode
                            self?.activateAvatarStyleIfNeeded(&value)
                            value.gradientAnimation = gradient
                        }
                    }
                }))
                avatarRows.append(.action(self.l("Инициалы", "Initials"), value.initials ?? self.l("Автоматически", "Automatic"), { [weak self] in guard let self else { return }; self.edit(self.l("Инициалы", "Initials"), \.initials) }))
                avatarRows.append(.colorSwatch(self.l("Цвет надписи", "Text Color"), style.foreground, { [weak self] in
                    guard let self else { return }
                    self.push(EliteAutomationColorController(context: self.context, color: style.foreground) { [weak self] color in
                        self?.update { value in
                            self?.activateAvatarStyleIfNeeded(&value)
                            value.avatarTextColor = color
                        }
                    })
                }))
                if value.avatarTextColor != nil {
                    avatarRows.append(.action(self.l("Вернуть исходный цвет надписи", "Reset Text Color"), "", { [weak self] in self?.update { $0.avatarTextColor = nil } }))
                }
            }
        } else {
            avatarRows.append(.toggle(self.l("Аватар-призрак", "Ghost Avatar"), true, { [weak self] enabled in self?.update { $0.ghost = enabled } }))
        }
        var result: [[EliteRow]] = [[previewRow], avatarRows]
        if mask.ghost != true, value.avatarImageId == nil, let gradient = value.gradientAnimation {
            var rows: [EliteRow] = []
            if gradient.mode != .still {
                rows.append(.action(self.l("Длительность цикла", "Cycle Duration"), "\(Int(gradient.resolvedDuration)) s", { [weak self] in
                    guard let self else { return }
                    self.choices(self.l("Длительность цикла", "Cycle Duration"), labels: ["2 s", "4 s", "8 s", "16 s", "30 s", "60 s"]) { [weak self] index in self?.update { $0.gradientAnimation?.duration = [2, 4, 8, 16, 30, 60][index] } }
                }))
                if gradient.mode != .pulse {
                    rows.append(.toggle(self.l("Обратное направление", "Reverse Direction"), !gradient.clockwise, { [weak self] value in self?.update { $0.gradientAnimation?.clockwise = !value } }))
                }
                rows.append(.action(self.l("Интенсивность", "Intensity"), "\(Int(gradient.resolvedIntensity * 100))%", { [weak self] in
                    guard let self else { return }
                    self.choices(self.l("Интенсивность", "Intensity"), labels: ["25%", "50%", "75%", "100%"]) { [weak self] index in self?.update { $0.gradientAnimation?.intensity = [0.25, 0.5, 0.75, 1][index] } }
                }))
            }
            rows.append(.action(self.l("Сбросить фон и анимацию", "Reset Background and Animation"), "", { [weak self] in self?.update { $0.gradientAnimation = nil } }))
            result.append(rows)
        }
        var nameRows: [EliteRow] = [.header(self.l("Имя", "Name")),
            .action(self.l("Псевдоним", "Nickname"), value.alias ?? self.l("Нет", "None"), { [weak self] in guard let self else { return }; self.edit(self.l("Псевдоним", "Nickname"), \.alias) })]
        let hasNameFields: Bool
        if case .user = self.peer {
            hasNameFields = true
        } else {
            // Keep any names previously configured for a group or channel editable.
            hasNameFields = value.firstName != nil || value.lastName != nil
        }
        if hasNameFields {
            nameRows.append(.action(self.l("Имя", "First Name"), value.firstName ?? self.peerFirst, { [weak self] in guard let self else { return }; self.edit(self.l("Имя", "First Name"), \.firstName) }))
            nameRows.append(.action(self.l("Фамилия", "Last Name"), value.lastName ?? self.peerLast, { [weak self] in guard let self else { return }; self.edit(self.l("Фамилия", "Last Name"), \.lastName) }))
        }
        result.append(nameRows)
        let maskTitle: String
        if case .user = self.peer, self.peer.id != self.context.account.peerId {
            maskTitle = self.l("Метки профиля и блокировка отправки", "Profile Labels and Sending Controls")
        } else {
            maskTitle = self.l("Призрак и метки профиля", "Ghost Avatar and Profile Labels")
        }
        result.append([
            .action(maskTitle, "", { [weak self] in
                guard let self else { return }
                self.push(EliteProfileMaskController(context: self.context, peer: self.peer))
            }),
            .action(self.l("Посмотреть оригинал", "View Original Profile"), "", { [weak self] in
                guard let self else { return }
                self.push(EliteOriginalPeerPresentationController(context: self.context, peer: self.peer))
            })
        ])
        if self.uploading {
            result.append([.info(self.l("Загрузка фото в Telegram…", "Uploading photo to Telegram…"))])
        } else if resolved != nil || mask.ghost == true {
            result.append([.action(self.l("Установить как моё фото Telegram", "Set as My Telegram Photo"), "", { [weak self] in
                guard let self, !self.uploading else { return }
                eliteActions(self, context: self.context, title: self.l("Опубликовать это фото в вашем профиле Telegram?", "Publish this photo to your Telegram profile?"), actions: [(self.l("Установить фото", "Set Photo"), false, { [weak self] in self?.publish(style: resolved ?? style, title: title) })])
            })])
        }
        if value != EliteLocalPresentationOverride() {
            result.append([.action(self.l("Сбросить изменения этого чата", "Reset Changes for This Chat"), "", { [weak self] in
                guard let self else { return }
                eliteActions(self, context: self.context, title: self.l("Сбросить имя, аватар и настройки этого чата?", "Reset the name, avatar and settings for this chat?"), actions: [(self.l("Сбросить", "Reset"), true, { [weak self] in
                    guard let self else { return }
                    self.context.account.network.eliteSettings.setLocalPresentationOverride(peerId: self.peer.id.toInt64(), value: nil)
                    self.reloadEntries()
                })])
            })])
        }
        return result
    }
    private func activateAvatarStyleIfNeeded(_ value: inout EliteLocalPresentationOverride) {
        if var style = value.avatarStyle, !style.enabled || (style.onlyMissingPhotos && self.peer.smallProfileImage != nil) {
            style.enabled = true
            style.onlyMissingPhotos = false
            value.avatarStyle = style
        }
    }
    private func choosePhoto() {
        let picker = EliteLocalAvatarPhotoPicker(presenter: self) { [weak self] image in
            guard let self else { return }
            self.photoPicker = nil
            guard let image else { return }
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            let photo = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { _ in
                let scale = max(512 / max(1, image.size.width), 512 / max(1, image.size.height))
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: (512 - size.width) / 2, y: (512 - size.height) / 2, width: size.width, height: size.height))
            }
            guard let data = photo.jpegData(compressionQuality: 0.9) else { return }
            do {
                try self.context.account.network.eliteSettings.setLocalAvatarImage(peerId: self.peer.id.toInt64(), data: data)
                var value = self.value
                let saved = value
                self.activateAvatarStyleIfNeeded(&value)
                if value != saved { self.context.account.network.eliteSettings.setLocalPresentationOverride(peerId: self.peer.id.toInt64(), value: value) }
                self.reloadEntries()
            } catch {
                eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить фото", "Could not save photo"), text: self.l("Проверьте свободное место на устройстве и попробуйте ещё раз.", "Check available device storage and try again."))
            }
        }
        self.photoPicker = picker
        self.present(picker.controller, animated: true)
    }
    private func chooseGradient(_ editingGradient: EliteAvatarGradientAnimation) {
        let picker = AvatarBackgroundPickerController(context: self.context, title: self.l("Цвета фона", "Background Colors"), colors: editingGradient.colors) { [weak self] colors in
            self?.update {
                var gradient = $0.gradientAnimation ?? editingGradient
                gradient.colors = colors
                self?.activateAvatarStyleIfNeeded(&$0)
                $0.gradientAnimation = gradient
            }
        }
        self.present(UINavigationController(rootViewController: picker), animated: true)
    }
    private var peerFirst: String {
        if case let .user(user) = self.peer { return user.firstName ?? "" }
        return self.peer.debugDisplayTitle
    }
    private var peerLast: String {
        if case let .user(user) = self.peer { return user.lastName ?? "" }
        return ""
    }
    private func avatarImage(size: CGSize, round: Bool, style: EliteAvatarStyle, title: String) -> UIImage {
        let settings = self.context.account.network.eliteSettings
        let id = self.peer.id.toInt64()
        if settings.presentationMask(peerId: id).ghost == true, let ghost = generateDeletedAccountAvatarImage(size: size) { return ghost }
        if let photo = eliteLocalAvatarImage(settings: settings, peerId: id, size: size, round: round) { return photo }
        let value = self.value
        let colors = settings.avatarPresentationOverride(peerId: id, hasPhoto: self.peer.smallProfileImage != nil)?.gradientAnimation?.resolvedColors
        return eliteAvatarImage(style: style, first: value.firstName ?? self.peerFirst, last: value.lastName ?? self.peerLast, title: title, size: size, round: round, colors: colors)
    }
    private func publish(style: EliteAvatarStyle, title: String) {
        guard !self.uploading else { return }
        let size = CGSize(width: 512, height: 512)
        let image = self.avatarImage(size: size, round: false, style: style, title: title)
        guard let data = image.jpegData(compressionQuality: 0.94) else { return }
        let context = self.context
        let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
        context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)
        self.uploading = true
        self.reloadEntries()
        let signal = context.engine.peers.updatePeerPhoto(peerId: context.account.peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(resource)), mapResourceToAvatarSizes: { resource, representations in
            mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
        })
        self.upload.set((signal |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self, case .complete = status else { return }
            self.uploading = false
            self.reloadEntries()
            eliteAlert(self, context: context, title: self.l("Фото профиля обновлено", "Profile Photo Updated"), text: "")
        }, error: { [weak self] _ in
            guard let self else { return }
            self.uploading = false
            self.reloadEntries()
            eliteAlert(self, context: context, title: self.l("Не удалось установить фото", "Could Not Set Photo"), text: "")
        }))
    }
}

final class EliteProfileMaskController: EliteListController {
    private let peer: EnginePeer?
    init(context: AccountContext, peer: EnginePeer?) {
        self.peer = peer
        super.init(context: context, title: peer?.debugDisplayTitle ?? eliteText(context, "Все чаты", "All Chats"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func update(_ change: (inout EliteLocalPresentationOverride) -> Void) {
        let settings = self.context.account.network.eliteSettings
        if let id = self.peer?.id.toInt64() {
            var value = settings.localPresentationOverride(peerId: id) ?? .init()
            change(&value)
            settings.setLocalPresentationOverride(peerId: id, value: value)
        } else {
            var value = settings.defaultPresentationMask
            change(&value)
            settings.defaultPresentationMask = value
        }
        self.reloadEntries()
    }
    override func sections() -> [[EliteRow]] {
        let settings = self.context.account.network.eliteSettings
        let mask = self.peer.map { settings.presentationMask(peerId: $0.id.toInt64()) } ?? settings.defaultPresentationMask
        var rows: [EliteRow] = [
            .toggle(self.l("Аватар-призрак", "Ghost Avatar"), mask.ghost == true, { [weak self] enabled in self?.update { $0.ghost = enabled } }),
            .toggle(self.l("Имя Deleted Account", "Deleted Account Name"), mask.deletedName == true, { [weak self] enabled in self?.update { $0.deletedName = enabled } }),
            .action(self.l("Метка", "Label"), mask.warningLabel?.uppercased() ?? "", { [weak self] in
                guard let self else { return }
                self.choices(self.l("Метка", "Label"), labels: [self.l("Без метки", "None"), "FAKE", "SCAM"]) { index in self.update { $0.warningLabel = ["", "fake", "scam"][index] } }
            })]
        if let peer = self.peer, case .user = peer, peer.id != self.context.account.peerId {
            rows.append(.toggle(self.l("Блокировать мои сообщения", "Block My Outgoing Messages"), mask.preventSending == true, { [weak self] enabled in self?.update { $0.preventSending = enabled } }))
        }
        rows.append(.action(self.l("Сбросить", "Reset"), "", { [weak self] in self?.update {
            $0.ghost = nil; $0.deletedName = nil; $0.warningLabel = nil; $0.preventSending = nil
        } }))
        return [rows]
    }
}

final class EliteLocalAvatarPhotoPicker: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let controller: UIViewController
    private weak var presenter: EliteListController?
    private let completion: (UIImage?) -> Void
    init(presenter: EliteListController, completion: @escaping (UIImage?) -> Void) {
        self.presenter = presenter
        self.completion = completion
        if #available(iOS 14.0, *) {
            var configuration = PHPickerConfiguration()
            configuration.filter = .images
            configuration.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: configuration)
            self.controller = picker
            super.init()
            picker.delegate = self
        } else {
            let picker = UIImagePickerController()
            self.controller = picker
            super.init()
            picker.sourceType = .photoLibrary
            picker.allowsEditing = true
            picker.delegate = self
        }
    }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        let completion = self.completion
        picker.dismiss(animated: true) { completion(nil) }
    }
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage
        let completion = self.completion
        picker.dismiss(animated: true) { completion(image) }
    }
}

@available(iOS 14.0, *)
extension EliteLocalAvatarPhotoPicker: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard let provider = results.first?.itemProvider else {
            picker.dismiss(animated: true) { self.completion(nil) }
            return
        }
        picker.dismiss(animated: true) { [weak self] in
            provider.loadFileRepresentation(forTypeIdentifier: "public.image") { [weak self] url, _ in
                let bitmap = url.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap {
                    CGImageSourceCreateThumbnailAtIndex($0, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceThumbnailMaxPixelSize: 2048
                    ] as CFDictionary)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, let presenter = self.presenter, presenter.viewIfLoaded?.window != nil,
                          (presenter.navigationController as? NavigationController)?.topViewController === presenter else { return }
                    guard let bitmap else {
                        self.completion(nil)
                        eliteAlert(presenter, context: presenter.context, title: presenter.l("Не удалось открыть фото", "Could not open photo"), text: "")
                        return
                    }
                    presentLocalAvatarEditor(context: presenter.context, image: UIImage(cgImage: bitmap), present: { [weak presenter] controller, arguments in
                        presenter?.present(controller, in: .window(.root), with: arguments)
                    }, completion: self.completion)
                }
            }
        }
    }
}

/// Reads the original peer and explicitly bypasses avatar substitution, without temporarily changing
/// global settings (which would leak a reset into other screens or another automation).
private final class EliteOriginalPeerPresentationController: EliteListController {
    private var peer: EnginePeer
    private let request = MetaDisposable()
    private var image: UIImage?
    init(context: AccountContext, peer: EnginePeer) {
        self.peer = peer
        super.init(context: context, title: eliteText(context, "Оригинал Telegram", "Telegram original"))
        self.request.set((originalPeerAppearance(context: context, peer: peer) |> deliverOnMainQueue).start(next: { [weak self] peer, image in
            self?.peer = peer
            self?.image = image
            self?.reloadEntries()
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose() }
    override func sections() -> [[EliteRow]] {
        var rows: [EliteRow] = []
        rows.append(.preview(self.peer.debugDisplayTitle, self.image))
        if let username = self.peer.addressName { rows.append(.info("@" + username)) }
        if self.peer.isVerified { rows.append(.info(self.l("Проверен Telegram", "Verified by Telegram"))) }
        if self.peer.isScam { rows.append(.info(self.l("Telegram пометил этот аккаунт как мошеннический", "Telegram marked this account as a scam"))) }
        if self.peer.isFake { rows.append(.info(self.l("Telegram пометил этот аккаунт как поддельный", "Telegram marked this account as fake"))) }
        return [rows]
    }
}
