import Foundation
import EliteTools
import UIKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ChatCompanion
import AsyncDisplayKit
import Display
import TelegramNotices
import ContextUI
import AccountContext
import ChatMessageItemView
import ChatMessageItemCommon
import ReactionSelectionNode
import EntityKeyboard
import TextNodeWithEntities
import PremiumUI
import TooltipUI
import TopMessageReactions
import TelegramNotices
import PresentationDataUtils
import ChatPresentationInterfaceState
import ChatRichTextEditorComposer
import RichTextAttachmentScreen
import BrowserUI
import TextFormat

extension ChatControllerImpl {
    private func showLocalEditUnavailable() {
        self.present(textAlertController(context: self.context, title: nil, text: eliteText(self.context, "Сообщение больше недоступно для изменения.", "This message can no longer be edited."), actions: [
            TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})
        ]), in: .window(.root))
    }

    private func replaceEliteLocalAttachment(_ message: EngineMessage) {
        self.presentRichTextAttachmentMenu(request: .init(imageOrVideo: .init(limit: 1), music: true, file: true, location: false), completion: { [weak self] attachments in
            guard let self, let attachment = attachments.first else { return }
            let replacement: EngineMedia
            switch attachment {
            case let .image(image): replacement = EngineMedia(image.media)
            case let .file(file): replacement = EngineMedia(file.media)
            case .location: return
            }
            let _ = (self.context.engine.messages.eliteReplaceLocalAttachment(id: message.id, with: replacement)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] applied in
                if !applied { self?.showLocalEditUnavailable() }
            })
        })
    }

    private func openEliteLocalMessageEditor(_ message: EngineMessage) {
        let rich = message.attributes.compactMap { $0 as? RichTextMessageAttribute }.first
        let entities = message.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities ?? []
        let input = rich.map { chatInputContent(fromInstantPage: $0.fullInstantPage ?? $0.instantPage) }
            ?? chatInputContent(from: chatInputStateStringWithAppliedEntities(message.text, entities: entities))
        let seed = documentMediaAndEmoji(fromChatInputContent: input)
        let isCaption = message.media.contains { !($0 is TelegramMediaWebpage) }
        let editor = RichTextAttachmentScreen(context: self.context,
            mode: .localRevision(initialDocument: seed.document, media: seed.media, emojiFiles: seed.emojiFiles, isCaption: isCaption),
            sendMessage: { [weak self] document, media, emojiFiles, withoutFormatting in
                guard let self else { return }
                let content = chatInputContent(fromDocument: document, media: media, emojiFiles: emojiFiles)
                let richText: RichTextMessageAttribute?
                let text: NSAttributedString
                if !withoutFormatting && chatComposerEditRoute(content: content, isMediaCaption: isCaption) == .rich {
                    richText = RichTextMessageAttribute(instantPage: instantPage(from: content), fullInstantPage: nil)
                    text = NSAttributedString(string: "")
                } else {
                    richText = nil
                    text = attributedString(from: withoutFormatting ? chatInputContentForMediaCaption(content) : content)
                }
                let entities = generateTextEntities(text.string, enabledTypes: .all, currentEntities: generateChatInputTextEntities(text))
                let _ = (self.context.engine.messages.eliteEditLocally(id: message.id, text: text.string, entities: entities, richText: richText, inlineStickers: emojiFiles)
                |> deliverOnMainQueue).startStandalone(next: { [weak self] applied in
                    guard !applied, let self else { return }
                    self.showLocalEditUnavailable()
                })
            }, presentAttachmentMenu: isCaption ? nil : { [weak self] request, completion in
                self?.presentRichTextAttachmentMenu(request: request, completion: completion)
            }, presentFormulaEditor: { [weak self] initialValue, completion in
                self?.presentFormulaEditor(initialValue: initialValue, completion: completion)
            }, pastedMarkdownParser: { context, text in
                chatInputContentFromPastedMarkdown(context: context, plainText: text, entityExpressibleOptions: [])
            })
        editor.navigationPresentation = .modal
        self.push(editor)
    }

    private func eliteMessageMetadataMenuItems(message: EngineMessage, existingItems: [ContextMenuItem]) -> [ContextMenuItem] {
        var items: [ContextMenuItem] = []
        if message.flags.contains(.Incoming), message.eliteCanEditLocally, !self.presentationInterfaceState.copyProtectionEnabled, !self.presentationInterfaceState.myCopyProtectionEnabled {
            let title = self.presentationData.strings.Conversation_MessageDialogEdit
            let alsoHasServerEdit = existingItems.contains { item in
                guard case let .action(action) = item else { return false }
                return action.text == title
            }
            let layout: ContextMenuActionItemTextLayout = alsoHasServerEdit ? .secondLineWithValue(self.presentationData.strings.Story_ContextPrivacy_LabelOnlyMe) : .singleLine
            items.append(.action(ContextMenuActionItem(text: title, textLayout: layout, icon: { theme in
                generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] menu, finish in
                let open = { [weak self] in
                    guard let self else { return }
                    self.openEliteLocalMessageEditor(message)
                }
                if let menu { menu.dismiss(completion: open) } else { finish(.default); open() }
            })))
            if message.media.count == 1, message.media[0] is TelegramMediaFile || message.media[0] is TelegramMediaImage {
                items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.CreatePoll_Media_Replace, icon: { theme in
                    generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Text/Replace"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] menu, finish in
                    let open = { [weak self] in
                        guard let self else { return }
                        self.replaceEliteLocalAttachment(message)
                    }
                    if let menu { menu.dismiss(completion: open) } else { finish(.default); open() }
                })))
            }
        }
        if let signature = message.eliteAuthorSignature {
            items.append(.action(ContextMenuActionItem(text: eliteText(self.context, "Скопировать имя автора", "Copy author name"), textLayout: .secondLineWithValue(signature), icon: { theme in
                generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, finish in
                UIPasteboard.general.string = signature
                finish(.default)
                if let self {
                    self.controllerInteraction?.displayUndo(.copy(text: eliteText(self.context, "Имя автора скопировано", "Author name copied")))
                }
            })))
        }
        items.append(.action(ContextMenuActionItem(text: "Metadata", icon: { theme in
            generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Info"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] menu, finish in
            guard let self else { finish(.default); return }
            let peerCopyProtectionEnabled = self.presentationInterfaceState.copyProtectionEnabled || self.presentationInterfaceState.myCopyProtectionEnabled
            let open = { [weak self] in
                guard let self else { return }
                self.push(eliteMessageMetadataController(context: self.context, message: message, peerCopyProtectionEnabled: peerCopyProtectionEnabled))
            }
            if let menu {
                menu.dismiss(completion: open)
            } else {
                finish(.default)
                open()
            }
        })))
        return items
    }

    func openMessageContextMenu(message: EngineMessage, selectAll: Bool, node: ASDisplayNode, frame: CGRect, anyRecognizer: UIGestureRecognizer?, location: CGPoint?) -> Void {
        if self.presentationInterfaceState.interfaceState.selectionState != nil {
            return
        }
        if message.attributes.contains(where: { $0 is EliteDeletedMessageAttribute }) {
            let sheet = ActionSheetController(presentationData: self.presentationData)
            var items: [ActionSheetItem] = [
                ActionSheetButtonItem(title: eliteText(self.context, "История изменений", "Edit History"), color: .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    guard let self else { return }
                    self.push(eliteMessageHistoryController(context: self.context, peerId: message.id.peerId, messageId: message.id))
                })
            ]
            if !message.text.isEmpty {
                items.append(ActionSheetButtonItem(title: self.presentationData.strings.Conversation_ContextMenuCopy, color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                    UIPasteboard.general.string = message.text
                }))
            }
            items.append(ActionSheetButtonItem(title: eliteText(self.context, "Удалить локальную копию", "Remove local copy"), color: .destructive, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                guard let self else { return }
                self.messageContextDisposable.set(self.context.engine.messages.eliteRemoveDeletedMessage(id: message.id).start())
            }))
            sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: self.presentationData.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })
            ])])
            self.present(sheet, in: .window(.root))
            return
        }
        let presentationData = self.presentationData
        
        self.dismissAllTooltips()
        
        let recognizer: TapLongTapOrDoubleTapGestureRecognizer? = anyRecognizer as? TapLongTapOrDoubleTapGestureRecognizer
        let gesture: ContextGesture? = anyRecognizer as? ContextGesture
        if let messages = self.chatDisplayNode.historyNode.messageGroupInCurrentHistoryView(message.id) {
            (self.view.window as? WindowHost)?.cancelInteractiveKeyboardGestures()
            self.chatDisplayNode.cancelInteractiveKeyboardGestures()
            var updatedMessages = messages
            for i in 0 ..< updatedMessages.count {
                if updatedMessages[i].id == message.id {
                    let message = updatedMessages.remove(at: i)
                    updatedMessages.insert(message, at: 0)
                    break
                }
            }
            
            guard let topMessage = updatedMessages.first else {
                return
            }

            let canBypassReactionRestrictions = canBypassRestrictions(chatPresentationInterfaceState: self.presentationInterfaceState)

            let _ = combineLatest(queue: .mainQueue(),
                self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId)),
                contextMenuForChatPresentationInterfaceState(chatPresentationInterfaceState: self.presentationInterfaceState, context: self.context, messages: updatedMessages, controllerInteraction: self.controllerInteraction, selectAll: selectAll, interfaceInteraction: self.interfaceInteraction, messageNode: node as? ChatMessageItemView),
                peerMessageAllowedReactions(context: self.context, message: topMessage, ignoreDefault: canBypassReactionRestrictions),
                peerMessageSelectedReactions(context: self.context, message: EngineMessage(topMessage)),
                topMessageReactions(context: self.context, message: topMessage, subPeerId: self.chatLocation.threadId.flatMap(EnginePeer.Id.init), ignoreDefault: canBypassReactionRestrictions),
                ApplicationSpecificNotice.getChatTextSelectionTips(accountManager: self.context.sharedContext.accountManager),
                self.context.engine.messages.eliteMessageHistory(peerId: topMessage.id.peerId, messageId: topMessage.id) |> take(1)
            ).startStandalone(next: { [weak self] peer, actions, allowedReactionsAndStars, selectedReactions, topReactions, chatTextSelectionTips, eliteHistory in
                guard let self else {
                    return
                }
                
                var (allowedReactions, _) = allowedReactionsAndStars
                
                var actions = actions
                switch actions.content {
                case let .list(itemList):
                    var eliteItems = itemList
                    eliteItems.append(contentsOf: self.eliteMessageMetadataMenuItems(message: EngineMessage(topMessage), existingItems: itemList))
                    if self.context.account.network.eliteSettings.isEnabled,
                       topMessage.flags.contains(.Incoming), topMessage.id.peerId != self.context.account.peerId,
                       topMessage.id.namespace == Namespaces.Message.Cloud || topMessage.id.namespace == Namespaces.Message.SecretIncoming {
                        eliteItems.insert(.action(ContextMenuActionItem(text: eliteText(self.context, "Прочитать", "Mark as Read"), textLayout: .secondLineWithValue(eliteText(self.context, "До этого сообщения включительно", "Up to this message")), icon: { theme in
                            generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Read"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] _, finish in
                            finish(.default)
                            guard let self else { return }
                            // Only this request is authorized; suppression remains on.
                            let _ = (self.context.engine.messages.eliteMarkMessageRead(id: topMessage.id, threadId: self.chatLocation.threadId)
                            |> deliverOnMainQueue).startStandalone(error: { [weak self] error in
                                guard let self else { return }
                                let text: String
                                switch error {
                                case .unavailable: text = eliteText(self.context, "Для этого сообщения отметка прочтения недоступна.", "A read receipt is unavailable for this message.")
                                case .failed: text = eliteText(self.context, "Telegram не подтвердил прочтение. Попробуйте ещё раз.", "Telegram did not confirm the read receipt. Please try again.")
                                }
                                self.present(textAlertController(context: self.context, title: eliteText(self.context, "Не удалось отметить прочитанным", "Could not mark as read"), text: text, actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                            })
                        })), at: 0)
                    }
                    if !eliteHistory.isEmpty {
                        eliteItems.append(.action(ContextMenuActionItem(text: eliteText(self.context, "История изменений", "Edit History"), icon: { theme in
                            generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor)
                        }, action: { [weak self] _, finish in
                            finish(.default)
                            Queue.mainQueue().after(0.3) {
                                guard let self else { return }
                                self.push(eliteMessageHistoryController(context: self.context, peerId: topMessage.id.peerId, messageId: topMessage.id))
                            }
                        })))
                    }
                    actions.content = .list(eliteItems)
                case let .twoLists(first, second):
                    actions.content = .twoLists(first, second + self.eliteMessageMetadataMenuItems(message: EngineMessage(topMessage), existingItems: first + second))
                case .custom:
                    break
                }
                
                if allowedReactions != nil, case let .customChatContents(customChatContents) = self.presentationInterfaceState.subject {
                    if case let .hashTagSearch(publicPosts) = customChatContents.kind, publicPosts {
                        allowedReactions = nil
                    }
                }

                var tip: ContextController.Tip?
                
                if tip == nil {
                    let isAd = message.adAttribute != nil
                        
                    var isAction = false
                    for media in message.media {
                        if media is TelegramMediaAction {
                            isAction = true
                            break
                        }
                    }
                    if EliteContentAccess.restrictsCopying(self.presentationInterfaceState.myCopyProtectionEnabled) && !isAction && !isAd {
                        tip = .messageCopyProtection(text: self.presentationData.strings.Conversation_CopyProtectionInfoPrivateYou)
                    } else if EliteContentAccess.restrictsCopying(self.presentationInterfaceState.copyProtectionEnabled) && !isAction && !isAd {
                        if case .scheduledMessages = self.subject {
                        } else {
                            if let peer = self.presentationInterfaceState.renderedPeer?.peer {
                                if peer is TelegramUser {
                                    tip = .messageCopyProtection(text: self.presentationData.strings.Conversation_CopyProtectionInfoPrivate(EnginePeer(peer).compactDisplayTitle).string)
                                } else {
                                    var isChannel = false
                                    if let channel = self.presentationInterfaceState.renderedPeer?.peer as? TelegramChannel, case .broadcast = channel.info {
                                        isChannel = true
                                    }
                                    tip = .messageCopyProtection(text: isChannel ? self.presentationData.strings.Conversation_CopyProtectionInfoChannel : self.presentationData.strings.Conversation_CopyProtectionInfoGroup)
                                }
                            }
                        }
                    } else {
                        let numberOfComponents = message.text.components(separatedBy: CharacterSet.whitespacesAndNewlines).count
                        let displayTextSelectionTip = numberOfComponents >= 3 && !message.text.isEmpty && chatTextSelectionTips < 3 && !isAd
                        if displayTextSelectionTip {
                            let _ = ApplicationSpecificNotice.incrementChatTextSelectionTips(accountManager: self.context.sharedContext.accountManager).startStandalone()
                            tip = .textSelection
                        }
                    }
                }
                
                if messages.contains(where: { $0.pendingProcessingAttribute != nil }) {
                    tip = .videoProcessing
                }

                if actions.tip == nil {
                    actions.tip = tip
                }
                
                actions.context = self.context
                actions.animationCache = self.controllerInteraction?.presentationContext.animationCache
                                                         
                if canAddMessageReactions(message: EngineMessage(topMessage)), let allowedReactions = allowedReactions, !topReactions.isEmpty {
                    actions.reactionItems = topReactions.map { ReactionContextItem.reaction(item: $0, icon: .none) }
                    actions.selectedReactionItems = selectedReactions.reactions
                    if message.areReactionsTags(accountPeerId: self.context.account.peerId) {
                        if self.presentationInterfaceState.isPremium {
                            actions.reactionsTitle = presentationData.strings.Chat_ContextMenuTagsTitle
                        } else {
                            actions.reactionsTitle = presentationData.strings.Chat_MessageContextMenu_NonPremiumTagsTitle
                            actions.reactionsLocked = true
                            actions.selectedReactionItems = Set()
                        }
                        actions.allPresetReactionsAreAvailable = true
                    }
                    
                    if let channel = self.presentationInterfaceState.renderedPeer?.peer as? TelegramChannel, case .broadcast = channel.info {
                        actions.alwaysAllowPremiumReactions = true
                    }
                    
                    if !actions.reactionItems.isEmpty {
                        let reactionItems: [EmojiComponentReactionItem] = actions.reactionItems.compactMap { item -> EmojiComponentReactionItem? in
                            switch item {
                            case let .reaction(reaction, _):
                                return EmojiComponentReactionItem(reaction: reaction.reaction.rawValue, file: reaction.stillAnimation)
                            default:
                                return nil
                            }
                        }
                        
                        var allReactionsAreAvailable = false
                        switch allowedReactions {
                        case .set:
                            allReactionsAreAvailable = false
                        case .all:
                            allReactionsAreAvailable = true
                        }
                        
                        if let channel = self.presentationInterfaceState.renderedPeer?.chatMainPeer as? TelegramChannel, case .broadcast = channel.info {
                            allReactionsAreAvailable = false
                        }
                        
                        if allReactionsAreAvailable {
                            let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
                            actions.getEmojiContent = { [weak self] animationCache, animationRenderer in
                                guard let self else {
                                    preconditionFailure()
                                }
                                
                                return EmojiPagerContentComponent.emojiInputData(
                                    context: self.context,
                                    animationCache: animationCache,
                                    animationRenderer: animationRenderer,
                                    isStandalone: false,
                                    subject: message.areReactionsTags(accountPeerId: self.context.account.peerId) ? .messageTag : .reaction(onlyTop: false),
                                    hasTrending: false,
                                    topReactionItems: reactionItems,
                                    areUnicodeEmojiEnabled: false,
                                    areCustomEmojiEnabled: !premiumConfiguration.isPremiumDisabled,
                                    chatPeerId: self.chatLocation.peerId,
                                    selectedItems: selectedReactions.files
                                )
                            }
                        } else if reactionItems.count > 16 {
                            actions.getEmojiContent = { [weak self] animationCache, animationRenderer in
                                guard let self else {
                                    preconditionFailure()
                                }
                                
                                return EmojiPagerContentComponent.emojiInputData(
                                    context: self.context,
                                    animationCache: animationCache,
                                    animationRenderer: animationRenderer,
                                    isStandalone: false,
                                    subject: .reaction(onlyTop: true),
                                    hasTrending: false,
                                    topReactionItems: reactionItems,
                                    areUnicodeEmojiEnabled: false,
                                    areCustomEmojiEnabled: false,
                                    chatPeerId: self.chatLocation.peerId,
                                    selectedItems: selectedReactions.files
                                )
                            }
                        }
                    }
                }
                
                self.chatDisplayNode.messageTransitionNode.dismissMessageReactionContexts()
                
                let presentationContext = self.controllerInteraction?.presentationContext
                
                var emojiFileIds: [Int64] = []
                if let entitiesAttribute = message.textEntitiesAttribute {
                    for entity in entitiesAttribute.entities {
                        if case let .CustomEmoji(_, fileId) = entity.type {
                            emojiFileIds.append(fileId)
                        }
                    }
                }
                // A rich message carries its custom emoji inside the page rather than as entities.
                // The full page when one is cached, so emoji behind "Show More" count too.
                if let richText = message.richText {
                    emojiFileIds.append(contentsOf: (richText.fullInstantPage ?? richText.instantPage).customEmojiFileIds)
                }
                let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
                
                if !emojiFileIds.isEmpty && !premiumConfiguration.isPremiumDisabled {
                    tip = .animatedEmoji(text: nil, arguments: nil, file: nil, action: nil)
                    actions.tip = tip
                    
                    // The pack's title replaces the placeholder in place (`tipSignal`), so the menu grows to it with an
                    // animation rather than being rebuilt.
                    let context = self.context
                    actions.tipSignal = context.engine.stickers.resolveInlineStickers(fileIds: emojiFileIds)
                    |> mapToSignal { [weak self] files -> Signal<ContextController.Tip?, NoError> in
                        var packReferences: [StickerPackReference] = []
                        var existingIds = Set<Int64>()
                        for (_, file) in files {
                            loop: for attribute in file.attributes {
                                if case let .CustomEmoji(_, _, _, packReference) = attribute, let packReference = packReference {
                                    if case let .id(id, _) = packReference, !existingIds.contains(id) {
                                        packReferences.append(packReference)
                                        existingIds.insert(id)
                                    }
                                    break loop
                                }
                            }
                        }
                        
                        let action = { [weak self] in
                            guard let self else {
                                return
                            }
                            self.presentEmojiList(references: packReferences)
                        }
                        
                        if packReferences.count > 1 {
                            return .single(.animatedEmoji(text: presentationData.strings.ChatContextMenu_EmojiSet(Int32(packReferences.count)), arguments: nil, file: nil, action: action))
                        } else if let reference = packReferences.first {
                            return context.engine.stickers.loadedStickerPack(reference: reference, forceActualized: false)
                            |> filter { result in
                                if case .result = result {
                                    return true
                                } else {
                                    return false
                                }
                            }
                            |> mapToSignal { result -> Signal<ContextController.Tip?, NoError> in
                                if case let .result(info, items, _) = result, let presentationContext = presentationContext {
                                    return .single(.animatedEmoji(
                                        text: presentationData.strings.ChatContextMenu_EmojiSetSingle(info.title).string,
                                        arguments: TextNodeWithEntities.Arguments(
                                            context: context,
                                            cache: presentationContext.animationCache,
                                            renderer: presentationContext.animationRenderer,
                                            placeholderColor: .clear,
                                            attemptSynchronous: true
                                        ),
                                        file: items.first?.file._parse(),
                                        action: action
                                    ))
                                } else {
                                    return .complete()
                                }
                            }
                        } else {
                            return .single(nil)
                        }
                    }
                }
                
                var keepDefaultContentTouches = false
                for media in message.media {
                    if media is TelegramMediaImage {
                        keepDefaultContentTouches = true
                    } else if let file = media as? TelegramMediaFile, file.isVideo {
                        keepDefaultContentTouches = true
                    }
                }
                
                let source: ContextContentSource
                if let location = location {
                    source = .location(ChatMessageContextLocationContentSource(controller: self, location: node.view.convert(node.bounds, to: nil).origin.offsetBy(dx: location.x, dy: location.y)))
                } else {
                    source = .extracted(ChatMessageContextExtractedContentSource(chatController: self, chatNode: self.chatDisplayNode, engine: self.context.engine, message: message, selectAll: selectAll, keepDefaultContentTouches: keepDefaultContentTouches))
                }
                
                self.canReadHistory.set(false)
                
                var hideReactionPanelTail = false
                for media in message.media {
                    if let action = media as? TelegramMediaAction {
                        switch action.action {
                        case .phoneCall:
                            break
                        case .conferenceCall:
                            break
                        default:
                            hideReactionPanelTail = true
                        }
                    }
                }
                
                let isSecret = EliteContentAccess.restrictsCopying(self.presentationInterfaceState.isCopyProtectionEnforced || self.chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat)
                let controller = makeContextController(presentationData: self.presentationData, source: source, items: .single(actions), recognizer: recognizer, gesture: gesture, disableScreenshots: isSecret, hideReactionPanelTail: hideReactionPanelTail)
                controller.dismissed = { [weak self] in
                    self?.canReadHistory.set(true)
                }
                self.currentContextController = controller
                
                controller.premiumReactionsSelected = { [weak self, weak controller] in
                    guard let self else {
                        return
                    }
                    
                    controller?.dismissWithoutContent()
                    guard !self.presentAccountFrozenInfoIfNeeded(delay: true) else {
                        return
                    }
                    self.presentTagPremiumPaywall()
                }
                
                controller.reactionSelected = { [weak self, weak controller] chosenUpdatedReaction, isLarge in
                    guard let self else {
                        return
                    }
                    
                    guard !self.presentAccountFrozenInfoIfNeeded(delay: true) else {
                        controller?.dismiss(completion: {})
                        return
                    }
                    
                    guard let message = messages.first else {
                        return
                    }
                    
                    controller?.view.endEditing(true)
                    
                    if case .stars = chosenUpdatedReaction.reaction {
                        if !canSendReactionsToChat(self.presentationInterfaceState) {
                            if let controller {
                                controller.dismiss(completion: { [weak self] in
                                    self?.displaySendReactionRestrictedToast()
                                })
                            } else {
                                self.displaySendReactionRestrictedToast()
                            }
                            return
                        }

                        if isLarge {
                            if let controller {
                                controller.dismiss(completion: { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.openMessageSendStarsScreen(message: EngineMessage(message))
                                })
                            }
                            return
                        }
                        
                        let isFirst = !"".isEmpty
                        
                        self.chatDisplayNode.historyNode.forEachItemNode { itemNode in
                            if let itemNode = itemNode as? ChatMessageItemView, let item = itemNode.item {
                                if item.message.id == message.id {
                                    let chosenReaction: MessageReaction.Reaction = .stars
                                    itemNode.awaitingAppliedReaction = (chosenReaction, { [weak self, weak itemNode] in
                                        guard let self, let controller = controller else {
                                            return
                                        }
                                        if let itemNode = itemNode, let targetView = itemNode.targetReactionView(value: chosenReaction) {
                                            self.chatDisplayNode.messageTransitionNode.addMessageContextController(messageId: item.message.id, contextController: controller)
                                            
                                            var hideTargetButton: UIView?
                                            if isFirst {
                                                hideTargetButton = targetView.superview
                                            }
                                            
                                            controller.dismissWithReaction(value: chosenReaction, targetView: targetView, hideNode: true, animateTargetContainer: hideTargetButton, addStandaloneReactionAnimation: { [weak self] standaloneReactionAnimation in
                                                guard let self else {
                                                    return
                                                }
                                                self.chatDisplayNode.messageTransitionNode.addMessageStandaloneReactionAnimation(messageId: item.message.id, standaloneReactionAnimation: standaloneReactionAnimation)
                                                standaloneReactionAnimation.frame = self.chatDisplayNode.bounds
                                                self.chatDisplayNode.addSubnode(standaloneReactionAnimation)
                                            }, onHit: { [weak self, weak itemNode] in
                                                guard let self else {
                                                    return
                                                }
                                                if let itemNode = itemNode, let targetView = itemNode.targetReactionView(value: chosenReaction) {
                                                    if !"".isEmpty {
                                                        if self.context.sharedContext.energyUsageSettings.fullTranslucency {
                                                            self.chatDisplayNode.wrappingNode.triggerRipple(at: targetView.convert(targetView.bounds.center, to: self.chatDisplayNode.view))
                                                        }
                                                    }
                                                }
                                            }, completion: {})
                                        } else {
                                            controller.dismiss()
                                        }
                                    })
                                }
                            }
                        }
                        
                        guard let starsContext = self.context.starsContext else {
                            return
                        }
                        let _ = (combineLatest(
                            starsContext.state,
                            self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.ReactionSettings(id: message.id.peerId))
                        )
                        |> take(1)
                        |> deliverOnMainQueue).start(next: { [weak self] state, reactionSettings in
                            guard let strongSelf = self, let balance = state?.balance else {
                                return
                            }
                            
                            if case let .known(reactionSettings) = reactionSettings, let starsAllowed = reactionSettings.starsAllowed, !starsAllowed {
                                if let peer = strongSelf.presentationInterfaceState.renderedPeer?.chatMainPeer {
                                    let alertController = textAlertController(
                                        context: strongSelf.context,
                                        title: nil,
                                        text: strongSelf.presentationData.strings.Chat_ToastStarsReactionsDisabled(peer.debugDisplayTitle).string,
                                        actions: [
                                            TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_OK, action: {})
                                        ]
                                    )
                                    strongSelf.present(alertController, in: .window(.root))
                                }
                                return
                            }
                            
                            if balance < StarsAmount(value: 1, nanos: 0) {
                                controller?.dismiss(completion: {
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    
                                    let _ = (strongSelf.context.engine.payments.starsTopUpOptions()
                                    |> take(1)
                                    |> deliverOnMainQueue).startStandalone(next: { [weak strongSelf] options in
                                        guard let strongSelf else {
                                            return
                                        }
                                        guard let starsContext = strongSelf.context.starsContext else {
                                            return
                                        }
                                        
                                        let purchaseScreen = strongSelf.context.sharedContext.makeStarsPurchaseScreen(context: strongSelf.context, starsContext: starsContext, options: options, purpose: .reactions(peerId: message.id.peerId, requiredStars: 1), targetPeerId: nil, customTheme: nil, completion: { result in
                                            let _ = result
                                        })
                                        strongSelf.push(purchaseScreen)
                                    })
                                })
                                
                                return
                            }
                            
                            let _ = (strongSelf.context.engine.messages.sendStarsReaction(id: message.id, count: 1, privacy: nil)
                            |> deliverOnMainQueue).startStandalone(next: { privacy in
                                guard let strongSelf = self else {
                                    return
                                }
                                strongSelf.displayOrUpdateSendStarsUndo(messageId: message.id, count: 1, privacy: privacy)
                            })
                        })
                    } else {
                        let chosenReaction: MessageReaction.Reaction = chosenUpdatedReaction.reaction
                        
                        let currentReactions = mergedMessageReactions(attributes: message.attributes, isTags: message.areReactionsTags(accountPeerId: self.context.account.peerId))?.reactions ?? []
                        var updatedReactions: [MessageReaction.Reaction] = currentReactions.filter(\.isSelected).map(\.value)
                        var removedReaction: MessageReaction.Reaction?
                        var isFirst = false
                        
                        if let index = updatedReactions.firstIndex(where: { $0 == chosenReaction }) {
                            removedReaction = chosenReaction
                            updatedReactions.remove(at: index)
                        } else {
                            updatedReactions.append(chosenReaction)
                            isFirst = !currentReactions.contains(where: { $0.value == chosenReaction })
                        }
                        
                        if removedReaction == nil && !canSendReactionsToChat(self.presentationInterfaceState) {
                            if let controller {
                                controller.dismiss(completion: { [weak self] in
                                    self?.displaySendReactionRestrictedToast()
                                })
                            } else {
                                self.displaySendReactionRestrictedToast()
                            }
                            return
                        }

                        if message.areReactionsTags(accountPeerId: self.context.account.peerId) {
                            if removedReaction == nil, !topReactions.contains(where: { $0.reaction.rawValue == chosenReaction }) {
                                if !self.presentationInterfaceState.isPremium {
                                    controller?.premiumReactionsSelected?()
                                    return
                                }
                            }
                        } else {
                            if removedReaction == nil, case .custom = chosenReaction {
                                if let peer = self.presentationInterfaceState.renderedPeer?.peer as? TelegramChannel, case .broadcast = peer.info {
                                } else {
                                    if !self.presentationInterfaceState.isPremium {
                                        controller?.premiumReactionsSelected?()
                                        return
                                    }
                                }
                            }
                        }
                        
                        self.chatDisplayNode.historyNode.forEachItemNode { itemNode in
                            if let itemNode = itemNode as? ChatMessageItemView, let item = itemNode.item {
                                if item.message.id == message.id {
                                    if removedReaction == nil && !updatedReactions.isEmpty {
                                        itemNode.awaitingAppliedReaction = (chosenReaction, { [weak self, weak itemNode] in
                                            guard let self, let controller = controller else {
                                                return
                                            }
                                            if let itemNode = itemNode, let targetView = itemNode.targetReactionView(value: chosenReaction) {
                                                self.chatDisplayNode.messageTransitionNode.addMessageContextController(messageId: item.message.id, contextController: controller)
                                                
                                                var hideTargetButton: UIView?
                                                if isFirst {
                                                    hideTargetButton = targetView.superview
                                                }
                                                
                                                controller.dismissWithReaction(value: chosenReaction, targetView: targetView, hideNode: true, animateTargetContainer: hideTargetButton, addStandaloneReactionAnimation: { [weak self] standaloneReactionAnimation in
                                                    guard let self else {
                                                        return
                                                    }
                                                    self.chatDisplayNode.messageTransitionNode.addMessageStandaloneReactionAnimation(messageId: item.message.id, standaloneReactionAnimation: standaloneReactionAnimation)
                                                    standaloneReactionAnimation.frame = self.chatDisplayNode.bounds
                                                    self.chatDisplayNode.addSubnode(standaloneReactionAnimation)
                                                }, onHit: nil, completion: { [weak self, weak itemNode, weak targetView] in
                                                    guard let self, let itemNode, let targetView else {
                                                        return
                                                    }
                                                    
                                                    if self.chatLocation.peerId == self.context.account.peerId {
                                                        let _ = (ApplicationSpecificNotice.getSavedMessageTagLabelSuggestion(accountManager: self.context.sharedContext.accountManager)
                                                                 |> take(1)
                                                                 |> deliverOnMainQueue).startStandalone(next: { [weak self, weak targetView, weak itemNode] value in
                                                            guard let self, let targetView, let itemNode else {
                                                                return
                                                            }
                                                            if value >= 3 {
                                                                return
                                                            }
                                                            
                                                            let _ = itemNode
                                                            
                                                            let rect = self.chatDisplayNode.view.convert(targetView.bounds, from: targetView).insetBy(dx: -8.0, dy: -8.0)
                                                            let tooltipScreen = TooltipScreen(account: self.context.account, sharedContext: self.context.sharedContext, text: .plain(text: self.presentationData.strings.Chat_TooltipAddTagLabel), location: .point(rect, .bottom), displayDuration: .manual, shouldDismissOnTouch: { _, _ in
                                                                return .dismiss(consume: false)
                                                            })
                                                            self.present(tooltipScreen, in: .current)
                                                            
                                                            let _ = ApplicationSpecificNotice.incrementSavedMessageTagLabelSuggestion(accountManager: self.context.sharedContext.accountManager).startStandalone()
                                                        })
                                                    }
                                                })
                                            } else {
                                                controller.dismiss()
                                            }
                                        })
                                    } else {
                                        itemNode.awaitingAppliedReaction = (nil, {
                                            controller?.dismiss()
                                        })
                                    }
                                }
                            }
                        }
                        
                        let mappedUpdatedReactions = updatedReactions.map { reaction -> UpdateMessageReaction in
                            switch reaction {
                            case let .builtin(value):
                                return .builtin(value)
                            case let .custom(fileId):
                                var customFile: TelegramMediaFile?
                                if case let .custom(customFileId, file) = chosenUpdatedReaction, fileId == customFileId {
                                    customFile = file
                                }
                                return .custom(fileId: fileId, file: customFile)
                            case .stars:
                                return .stars
                            }
                        }
                        
                        if case let .builtin(value) = chosenUpdatedReaction, mappedUpdatedReactions.contains(where: { if case .builtin(value) = $0 { return true } else { return false } }) {
                            self.chatDisplayNode.companionHandle(.reaction(value))
                        }
                        let _ = updateMessageReactionsInteractively(account: self.context.account, messageIds: [message.id], reactions: mappedUpdatedReactions, isLarge: isLarge, storeAsRecentlyUsed: true).startStandalone()
                    }
                }

                self.forEachController({ controller in
                    if let controller = controller as? TooltipScreen {
                        controller.dismiss()
                    }
                    return true
                })
                self.window?.presentInGlobalOverlay(controller)
            })
        }
    }
}

final class ChatContextControllerContentSourceImpl: ContextControllerContentSource {
    let controller: ViewController
    weak var sourceNode: ASDisplayNode?
    weak var sourceView: UIView?
    let sourceRect: CGRect?
    
    let navigationController: NavigationController? = nil

    let passthroughTouches: Bool
    
    init(controller: ViewController, sourceNode: ASDisplayNode?, sourceRect: CGRect? = nil, passthroughTouches: Bool) {
        self.controller = controller
        self.sourceNode = sourceNode
        self.sourceRect = sourceRect
        self.passthroughTouches = passthroughTouches
    }
    
    init(controller: ViewController, sourceView: UIView?, sourceRect: CGRect? = nil, passthroughTouches: Bool) {
        self.controller = controller
        self.sourceView = sourceView
        self.sourceRect = sourceRect
        self.passthroughTouches = passthroughTouches
    }
    
    func transitionInfo() -> ContextControllerTakeControllerInfo? {
        let sourceView = self.sourceView
        let sourceNode = self.sourceNode
        let sourceRect = self.sourceRect
        return ContextControllerTakeControllerInfo(contentAreaInScreenSpace: CGRect(origin: CGPoint(), size: CGSize(width: 10.0, height: 10.0)), sourceNode: { [weak sourceNode] in
            if let sourceView = sourceView {
                return (sourceView, sourceRect ?? sourceView.bounds)
            } else if let sourceNode = sourceNode {
                return (sourceNode.view, sourceRect ?? sourceNode.bounds)
            } else {
                return nil
            }
        })
    }
    
    func animatedIn() {
    }
}

final class ChatControllerContextReferenceContentSource: ContextReferenceContentSource {
    let controller: ViewController
    let sourceView: UIView
    let insets: UIEdgeInsets
    let contentInsets: UIEdgeInsets
    let actionsOnTop: Bool
    
    init(controller: ViewController, sourceView: UIView, insets: UIEdgeInsets, contentInsets: UIEdgeInsets = UIEdgeInsets(), actionsOnTop: Bool = false) {
        self.controller = controller
        self.sourceView = sourceView
        self.insets = insets
        self.contentInsets = contentInsets
        self.actionsOnTop = actionsOnTop
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds.inset(by: self.insets), insets: self.contentInsets, actionsPosition: self.actionsOnTop ? .top : .bottom)
    }
}
