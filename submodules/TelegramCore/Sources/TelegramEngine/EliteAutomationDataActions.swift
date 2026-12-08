import Foundation
import EliteAutomation
import Postbox
import SwiftSignalKit

func eliteOrdinaryLocalMessage(_ message: Message) -> Bool {
    return message.id.namespace == Namespaces.Message.Cloud
        && message.id.peerId.namespace != Namespaces.Peer.SecretChat
        && message.flags.intersection([.Unsent, .Sending, .Failed]).isEmpty
        && !message.media.contains(where: { $0 is TelegramMediaAction || $0 is TelegramMediaExpiredContent })
        && !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute || $0 is EliteDeletedMessageAttribute })
}

public extension TelegramEngine.Messages {
    /// Reads the newest eligible message already on this device. Never fills history holes, performs
    /// a search request or marks anything read. The scan is bounded to 4,096 stored cloud messages.
    func latestEliteLocalMessage(peerId: PeerId, incoming: Bool? = nil, threadId: Int64? = nil) -> Signal<EngineMessage?, NoError> {
        guard peerId.namespace != Namespaces.Peer.SecretChat else { return .single(nil) }
        return self.account.postbox.transaction { transaction -> EngineMessage? in
            var from = MessageIndex.upperBound(peerId: peerId, namespace: Namespaces.Message.Cloud)
            let to = MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.Cloud)
            for _ in 0 ..< 64 {
                let messages: [Message]
                if let threadId = threadId {
                    messages = transaction.getMessagesWithThreadId(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: threadId, from: from, includeFrom: false, to: to, limit: 64)
                } else {
                    messages = transaction.getMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, from: from, includeFrom: false, to: to, limit: 64)
                }
                for message in messages {
                    if eliteOrdinaryLocalMessage(message), incoming == nil || message.flags.contains(.Incoming) == incoming {
                        return EngineMessage(message)
                    }
                }
                guard messages.count == 64, let last = messages.last, last.index < from else { break }
                from = last.index
            }
            return nil
        }
    }
}

extension EliteAutomationService {
    func automationMediaValues(_ message: Message) -> [String: EAValue] {
        return ["messageMedia": self.automationMessageMedia(message) ?? .null]
    }

    private func automationMessageMedia(_ message: Message) -> EAValue? {
        guard eliteOrdinaryLocalMessage(message), !message.isCopyProtected() else { return nil }
        for (index, media) in message.media.enumerated() {
            guard media is TelegramMediaImage || media is TelegramMediaFile, let id = media.id else { continue }
            return try? EAMediaToken(accountId: String(self.engine.account.id.int64), peerId: message.id.peerId.toInt64(), messageNamespace: message.id.namespace, messageId: message.id.id, mediaIndex: index, mediaNamespace: id.namespace, mediaId: id.id).value()
        }
        return nil
    }

    func automationProfilePhoto(_ user: TelegramUser) -> EAValue {
        guard user.id == self.engine.account.peerId, let representation = largestImageRepresentation(user.photo) else { return .null }
        return (try? EAMediaToken(accountId: String(self.engine.account.id.int64), peerId: user.id.toInt64(), profilePhotoResourceId: representation.resource.id.stringRepresentation).value()) ?? .null
    }

    func performDataAction(_ request: EAActionRequest, disposable: MetaDisposable, completion: @escaping (Result<EAValue, Error>) -> Void) throws -> Bool {
        switch request.action {
        case "telegram.latestMessage":
            let peerId = try self.resolvePeer(request.parameters["chat"], context: request.context)
            disposable.set((self.engine.messages.latestEliteLocalMessage(peerId: peerId, incoming: request.parameters["incoming"]?.bool)
            |> deliverOnMainQueue).start(next: { message in
                guard let id = message?.id else { completion(.success(.null)); return }
                completion(.success(.reference(type: .message, id: "\(id.peerId.toInt64()):\(id.namespace):\(id.id)")))
            }))
        case "telegram.getMedia":
            let id = try self.resolveMessage(request.parameters["message"] ?? request.context.event.values["message"])
            disposable.set((self.engine.account.postbox.transaction { $0.getMessage(id) }
            |> deliverOnMainQueue).start(next: { [weak self] message in
                guard let self = self, let message = message else { completion(.success(.null)); return }
                completion(.success(self.automationMessageMedia(message) ?? .null))
            }))
        case "telegram.sendMedia":
            let target = try self.resolvePeer(request.parameters["chat"], context: request.context)
            let token = try EAMediaToken.decode(request.parameters["media"] ?? .null, accountId: String(self.engine.account.id.int64))
            guard target.namespace != Namespaces.Peer.SecretChat else { throw EliteAutomationAdapterError("Sending automation media to Secret Chats is unavailable") }
            if token.source == .profilePhoto {
                self.sendAutomationProfilePhoto(token, target: target, request: request, disposable: disposable, completion: completion)
            } else {
                disposable.set((self.engine.account.postbox.transaction { transaction -> Result<EAValue, Error> in
                    do {
                        let media = try self.resolveAutomationMessageMedia(token, transaction: transaction)
                        return .success(try self.enqueueAutomationMedia(media.reference, originalCaption: media.message.text, originalAttributes: media.message.attributes, target: target, request: request, transaction: transaction))
                    } catch { return .failure(error) }
                } |> deliverOnMainQueue).start(next: completion))
            }
        default: return false
        }
        return true
    }

    private func resolveAutomationMessageMedia(_ token: EAMediaToken, transaction: Transaction) throws -> (reference: AnyMediaReference, message: Message) {
        guard let namespace = token.messageNamespace, let messageId = token.messageId, let index = token.mediaIndex else { throw EliteAutomationAdapterError("Choose message media") }
        let id = MessageId(peerId: PeerId(token.peerId), namespace: namespace, id: messageId)
        guard let message = transaction.getMessage(id), eliteOrdinaryLocalMessage(message), !message.isCopyProtected(), message.media.indices.contains(index) else {
            throw EliteAutomationAdapterError("The original message is unavailable, expired or protected from copying")
        }
        let media = message.media[index]
        guard media is TelegramMediaImage || media is TelegramMediaFile, let mediaId = media.id,
              mediaId.namespace == token.mediaNamespace, mediaId.id == token.mediaId else {
            throw EliteAutomationAdapterError("The original message's media has changed. Get its media again.")
        }
        return (.message(message: MessageReference(message), media: media), message)
    }

    private func enqueueAutomationMedia(_ reference: AnyMediaReference, originalCaption: String, originalAttributes: [MessageAttribute], target: PeerId, request: EAActionRequest, transaction: Transaction) throws -> EAValue {
        let account = self.engine.account
        guard let peer = transaction.getPeer(target), canSendMessagesToPeer(EnginePeer(peer)),
              account.network.eliteSettings.nextDelivery(peerId: target.toInt64()) == "normal" else {
            throw EliteAutomationAdapterError("This chat is unavailable for ordinary message delivery")
        }
        let cached = transaction.getPeerCachedData(peerId: target)
        guard (cached as? CachedUserData)?.sendPaidMessageStars == nil, (cached as? CachedChannelData)?.sendPaidMessageStars == nil,
              (peer as? TelegramUser)?.flags.contains(.requireStars) != true, (peer as? TelegramChannel)?.sendPaidMessageStars == nil else {
            throw EliteAutomationAdapterError("Paid messages require manual sending")
        }
        let mediaPermission: TelegramChatBannedRightsFlags
        if reference.media is TelegramMediaImage { mediaPermission = .banSendPhotos }
        else if let file = reference.media as? TelegramMediaFile {
            if file.isSticker { mediaPermission = .banSendStickers }
            else if file.isInstantVideo { mediaPermission = .banSendInstantVideos }
            else if file.isVoice { mediaPermission = .banSendVoice }
            else if file.isAnimated { mediaPermission = .banSendGifs }
            else if file.isVideo { mediaPermission = .banSendVideos }
            else if file.isMusic { mediaPermission = .banSendMusic }
            else { mediaPermission = .banSendFiles }
        } else { throw EliteAutomationAdapterError("This media type cannot be sent by this action") }
        if let channel = peer as? TelegramChannel, channel.hasBannedPermission(mediaPermission) != nil {
            throw EliteAutomationAdapterError("Sending this media type is restricted in this chat")
        }
        if let group = peer as? TelegramGroup, group.hasBannedPermission(mediaPermission) {
            throw EliteAutomationAdapterError("Sending this media type is restricted in this group")
        }
        let caption = request.parameters["caption"]?.string ?? originalCaption
        let config = transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self) ?? .defaultValue
        let isPremium = (transaction.getPeer(account.peerId) as? TelegramUser)?.flags.contains(.isPremium) ?? false
        guard caption.utf16.count <= Int(UserLimitsConfiguration(appConfiguration: config, isPremium: isPremium).maxCaptionLength) else {
            throw EliteAutomationAdapterError("This caption exceeds Telegram's limit for your account")
        }
        // Preserve caption entities only when keeping the original text. Never carry reply, payment,
        // self-destruct, forwarding, bot or outgoing-state attributes into a new media message.
        let hasCaptionOverride = request.parameters["caption"] != nil && request.parameters["caption"] != .null
        let attributes = originalAttributes.filter { attribute in
            return attribute is MediaSpoilerMessageAttribute || attribute is InvertMediaMessageAttribute || (!hasCaptionOverride && attribute is TextEntitiesMessageAttribute)
        }
        let message = EnqueueMessage.message(text: caption, attributes: attributes, inlineStickers: [:], mediaReference: reference, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        let ids = enqueueMessages(transaction: transaction, account: account, peerId: target, messages: [(false, message)]).compactMap { $0 }
        guard ids.count == 1, self.registerAutomationMessageOrigins(ids, causation: request.context.event.causation) else {
            transaction.deleteMessages(ids, forEachMedia: nil)
            throw EliteAutomationAdapterError("The message could not be queued safely")
        }
        let id = ids[0]
        return .reference(type: .message, id: "\(id.peerId.toInt64()):\(id.namespace):\(id.id)")
    }

    private func sendAutomationProfilePhoto(_ token: EAMediaToken, target: PeerId, request: EAActionRequest, disposable: MetaDisposable, completion: @escaping (Result<EAValue, Error>) -> Void) {
        let account = self.engine.account
        disposable.set((account.postbox.transaction { transaction -> (PeerReference, TelegramMediaImageRepresentation)? in
            guard token.peerId == account.peerId.toInt64(), let user = transaction.getPeer(account.peerId) as? TelegramUser,
                  let reference = PeerReference(user), let photo = user.photo.first(where: { $0.resource.id.stringRepresentation == token.resourceId }) else { return nil }
            return (reference, photo)
        } |> deliverOnMainQueue).start(next: { [weak self] photo in
            guard let self = self, let (peer, photo) = photo else { completion(.failure(EliteAutomationAdapterError("Your profile photo has changed or was removed"))); return }
            let fetched: Signal<Bool, NoError>
            if account.postbox.mediaBox.completedResourceStoragePath(photo.resource) != nil { fetched = .single(true) }
            else {
                fetched = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .peer(account.peerId), userContentType: .other, reference: .avatar(peer: peer, resource: photo.resource), reportResultStatus: true)
                |> map { _ in true }
                |> `catch` { _ -> Signal<Bool, NoError> in .single(false) }
                |> take(1)
                |> timeout(30.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(false))
            }
            disposable.set((fetched |> mapToSignal { fetched -> Signal<Result<EAValue, Error>, NoError> in
                guard fetched else { return .single(.failure(EliteAutomationAdapterError("The profile photo could not be loaded"))) }
                return account.postbox.transaction { transaction -> Result<EAValue, Error> in
                    do {
                        guard let user = transaction.getPeer(account.peerId) as? TelegramUser, user.photo.contains(where: { $0.resource.id.stringRepresentation == token.resourceId }),
                              account.postbox.mediaBox.completedResourceStoragePath(photo.resource) != nil else { throw EliteAutomationAdapterError("Your profile photo changed while it was loading") }
                        let local = LocalFileMediaResource(fileId: Int64.random(in: 1 ... Int64.max))
                        account.postbox.mediaBox.copyResourceData(from: photo.resource.id, to: local.id, synchronous: true)
                        guard account.postbox.mediaBox.completedResourceStoragePath(local) != nil else { throw EliteAutomationAdapterError("The profile photo could not be prepared") }
                        let representation = TelegramMediaImageRepresentation(dimensions: photo.dimensions, resource: local, progressiveSizes: [], immediateThumbnailData: photo.immediateThumbnailData, hasVideo: false, isPersonal: false)
                        let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: 1 ... Int64.max)), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                        return .success(try self.enqueueAutomationMedia(.standalone(media: image), originalCaption: "", originalAttributes: [], target: target, request: request, transaction: transaction))
                    } catch { return .failure(error) }
                }
            } |> deliverOnMainQueue).start(next: completion))
        }))
    }
}
