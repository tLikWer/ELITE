import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI
import AvatarNode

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
        ItemListNavigationButton(content: .text(self.l("Добавить пользователя", "Add User")), style: .bold, enabled: true, action: { [weak self] in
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
        let peers = self.peers.sorted { self.peerTitle($0).localizedCaseInsensitiveCompare(self.peerTitle($1)) == .orderedAscending }
        result.append([.header(self.l("Для отдельных пользователей", "For Individual Users"))] + peers.map { peer in
            .action(self.peerTitle(peer), "", { [weak self] in
                guard let self else { return }
                self.push(EliteLocalPeerCustomizationController(context: self.context, peer: peer))
            })
        })
        if !self.peers.isEmpty {
            result.append([.action(self.l("Сбросить индивидуальное оформление", "Reset Individual Appearance"), "", { [weak self] in
                guard let self else { return }
                eliteActions(self, context: self.context, title: self.l("Сбросить индивидуальное оформление всех пользователей?", "Reset Individual Styles for All Users?"), actions: [(self.l("Сбросить", "Reset"), true, { [weak self] in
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
    private let peer: EnginePeer
    private var photoPicker: EliteLocalAvatarPhotoPicker?
    private var value: EliteLocalPresentationOverride {
        self.context.account.network.eliteSettings.localPresentationOverride(peerId: self.peer.id.toInt64()) ?? EliteLocalPresentationOverride()
    }
    init(context: AccountContext, peer: EnginePeer) {
        self.peer = peer
        super.init(context: context, title: peer.debugDisplayTitle)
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
            self?.update { $0[keyPath: keyPath] = text.isEmpty ? nil : text }
        }
    }
    override func sections() -> [[EliteRow]] {
        let value = self.value
        let gradient = value.gradientAnimation
        let original = self.peer.debugDisplayTitle
        let style = value.resolvedAvatarStyle(fallback: self.context.account.network.eliteSettings.avatarStyle, peerId: self.peer.id.toInt64(), hasPhoto: false) ?? EliteAvatarStyle()
        let title = value.alias ?? value.firstName ?? original
        let preview = eliteLocalAvatarImage(settings: self.context.account.network.eliteSettings, peerId: self.peer.id.toInt64(), size: CGSize(width: 52, height: 52), round: true) ?? eliteAvatarImage(style: style, first: title, last: value.lastName ?? "", title: title, size: CGSize(width: 52, height: 52), round: true)
        var result: [[EliteRow]] = [
            [.preview(title, preview), .info(self.l("Изменения видны только вам.", "Changes are visible only to you.")),
             .info(self.l("Оригинальное имя: ", "Original name: ") + original),
             .action(self.l("Оригинальные данные Telegram", "Original Telegram profile"), "", { [weak self] in
                 guard let self else { return }
                 self.push(EliteOriginalPeerPresentationController(context: self.context, peer: self.peer))
             })],
            [.header(self.l("Имя", "Name")),
             .action(self.l("Псевдоним", "Alias"), value.alias ?? self.l("Оригинал", "Original"), { [weak self] in guard let self else { return }; self.edit(self.l("Псевдоним", "Alias"), \.alias) }),
             .action(self.l("Имя", "First name"), value.firstName ?? self.l("Оригинал", "Original"), { [weak self] in guard let self else { return }; self.edit(self.l("Имя", "First name"), \.firstName) }),
             .action(self.l("Фамилия", "Last name"), value.lastName ?? self.l("Оригинал", "Original"), { [weak self] in guard let self else { return }; self.edit(self.l("Фамилия", "Last name"), \.lastName) }),
             .action(self.l("Инициалы", "Initials"), value.initials ?? self.l("Автоматически", "Automatic"), { [weak self] in guard let self else { return }; self.edit(self.l("Инициалы", "Initials"), \.initials) })],
            [.header(self.l("Аватар", "Avatar")),
             .action(self.l("Фото", "Photo"), value.avatarImageId == nil ? self.l("Выбрать", "Choose") : self.l("Изменить", "Change"), { [weak self] in self?.choosePhoto() }),
             .action(self.l("Градиент", "Gradient"), gradient.map { self.gradientModeTitle($0.mode) } ?? self.l("По умолчанию", "Default"), { [weak self] in self?.chooseGradient() }),
             .action(self.l("Цвет текста", "Text color"), "", { [weak self] in
                 guard let self else { return }
                 self.push(EliteAutomationColorController(context: self.context, color: style.foreground) { [weak self] color in
                     self?.update { value in var style = value.avatarStyle ?? EliteAvatarStyle(); style.enabled = true; style.foreground = color; value.avatarStyle = style }
                 })
             })]
        ]
        if value.avatarImageId != nil {
            result.append([.action(self.l("Убрать фото", "Remove Photo"), "", { [weak self] in
                guard let self else { return }
                self.context.account.network.eliteSettings.removeLocalAvatarImage(peerId: self.peer.id.toInt64())
                self.reloadEntries()
            })])
        }
        if let gradient {
            var rows: [EliteRow] = [.header(self.l("Анимация градиента", "Gradient animation")),
                .action(self.l("Движение", "Motion"), self.gradientModeTitle(gradient.mode), { [weak self] in
                    guard let self else { return }
                    let modes = EliteAvatarGradientAnimation.Mode.allCases
                    self.choices(self.l("Движение", "Motion"), labels: modes.map(self.gradientModeTitle)) { [weak self] index in self?.update { $0.gradientAnimation?.mode = modes[index] } }
                }),
                .action(self.l("Продолжительность цикла", "Cycle duration"), "\(Int(gradient.resolvedDuration)) s", { [weak self] in
                    guard let self else { return }
                    self.choices(self.l("Продолжительность цикла", "Cycle duration"), labels: ["2 s", "4 s", "8 s", "16 s", "30 s", "60 s"]) { [weak self] index in self?.update { $0.gradientAnimation?.duration = [2, 4, 8, 16, 30, 60][index] } }
                }),
                .toggle(self.l("По часовой стрелке", "Clockwise"), gradient.clockwise, { [weak self] value in self?.update { $0.gradientAnimation?.clockwise = value } }),
                .action(self.l("Интенсивность", "Intensity"), "\(Int(gradient.resolvedIntensity * 100))%", { [weak self] in
                    guard let self else { return }
                    self.choices(self.l("Интенсивность", "Intensity"), labels: ["25%", "50%", "75%", "100%"]) { [weak self] index in self?.update { $0.gradientAnimation?.intensity = [0.25, 0.5, 0.75, 1][index] } }
                })]
            rows += gradient.colors.enumerated().map { index, color in
                .action(self.l("Цвет ", "Color ") + "\(index + 1)", "", { [weak self] in
                    guard let self else { return }
                    self.push(EliteAutomationColorController(context: self.context, color: color) { [weak self] color in
                        self?.update { value in
                            guard let count = value.gradientAnimation?.colors.count, index < count else { return }
                            value.gradientAnimation?.colors[index] = color
                        }
                    })
                })
            }
            result.append(rows)
        }
        result.append([.action(self.l("Сбросить оформление", "Reset Appearance"), "", { [weak self] in
            guard let self else { return }
            self.context.account.network.eliteSettings.setLocalPresentationOverride(peerId: self.peer.id.toInt64(), value: nil)
            self.reloadEntries()
        })])
        return result
    }
    private func gradientModeTitle(_ mode: EliteAvatarGradientAnimation.Mode) -> String {
        switch mode {
        case .still: return self.l("Без анимации", "No Animation")
        case .shift: return self.l("Плавная смена цветов", "Color Flow")
        case .rotate: return self.l("Вращение", "Rotation")
        case .aurora: return self.l("Северное сияние", "Aurora")
        case .pulse: return self.l("Пульсация", "Pulse")
        case .rainbow: return self.l("Радуга", "Rainbow")
        }
    }
    private func choosePhoto() {
        let picker = EliteLocalAvatarPhotoPicker { [weak self] image in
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
                self.reloadEntries()
            } catch {
                eliteAlert(self, context: self.context, title: self.l("Не удалось сохранить фото", "Could not save photo"), text: self.l("Проверьте свободное место на устройстве и попробуйте ещё раз.", "Check available device storage and try again."))
            }
        }
        self.photoPicker = picker
        self.present(picker.controller, animated: true)
    }
    private func chooseGradient() {
        self.choices(self.l("Градиент", "Gradient"), labels: [self.l("По умолчанию", "Default"), self.l("Северное сияние", "Aurora"), self.l("Рассвет", "Sunrise"), self.l("Полночь", "Midnight"), self.l("Радуга", "Rainbow")]) { [weak self] index in
            self?.update { value in
                value.gradientAnimation = index == 0 ? nil : .preset(["", "aurora", "sunrise", "midnight", "rainbow"][index])
            }
        }
    }
}

private final class EliteLocalAvatarPhotoPicker: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let controller = UIImagePickerController()
    private let completion: (UIImage?) -> Void
    init(completion: @escaping (UIImage?) -> Void) {
        self.completion = completion
        super.init()
        self.controller.sourceType = .photoLibrary
        self.controller.allowsEditing = true
        self.controller.delegate = self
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

/// Reads the original peer and explicitly bypasses avatar substitution, without temporarily changing
/// global settings (which would leak a reset into other screens or another automation).
private final class EliteOriginalPeerPresentationController: EliteListController {
    private let peer: EnginePeer
    private let request = MetaDisposable()
    private var image: UIImage?
    init(context: AccountContext, peer: EnginePeer) {
        self.peer = peer
        super.init(context: context, title: eliteText(context, "Оригинал Telegram", "Telegram original"))
        self.request.set((peerAvatarCompleteImage(account: context.account, peer: peer, forceProvidedRepresentation: true, representation: peer.smallProfileImage, size: CGSize(width: 100, height: 100)) |> deliverOnMainQueue).start(next: { [weak self] image in
            self?.image = image
            self?.reloadEntries()
        }))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose() }
    override func sections() -> [[EliteRow]] {
        var rows: [EliteRow] = []
        if let image = self.image { rows.append(.preview(self.peer.debugDisplayTitle, image)) } else { rows.append(.info(self.peer.debugDisplayTitle)) }
        if let username = self.peer.addressName { rows.append(.info("@" + username)) }
        if self.peer.isVerified { rows.append(.info(self.l("Проверен Telegram", "Verified by Telegram"))) }
        if self.peer.isScam { rows.append(.info(self.l("Telegram пометил этот аккаунт как мошеннический", "Telegram marked this account as a scam"))) }
        if self.peer.isFake { rows.append(.info(self.l("Telegram пометил этот аккаунт как поддельный", "Telegram marked this account as fake"))) }
        return [rows]
    }
}
