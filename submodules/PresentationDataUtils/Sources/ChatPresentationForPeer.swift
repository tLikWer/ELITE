import AccountContext
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences

/// Resolves a peer’s chat appearance for screens showing its messages outside the live chat.
public func chatPresentationForPeer(context: AccountContext, peerId: EnginePeer.Id) -> Signal<(data: PresentationData, resolution: ChatLookResolution), NoError> {
    let cache = ChatLookCache()
    let themeSettings = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.presentationThemeSettings])
    |> map { sharedData -> PresentationThemeSettings in
        return sharedData.entries[ApplicationSpecificSharedDataKeys.presentationThemeSettings]?.get(PresentationThemeSettings.self) ?? PresentationThemeSettings.defaultSettings
    }
    // Every change of the peer's cached data emits here: only a new theme or wallpaper may re-theme the UI (a chat
    // theme makes a new theme object each time; the chat screen de-duplicates its inputs as well).
    let peerLook = context.engine.data.subscribe(
        TelegramEngine.EngineData.Item.Peer.ChatTheme(id: peerId),
        TelegramEngine.EngineData.Item.Peer.Wallpaper(id: peerId)
    )
    |> distinctUntilChanged(isEqual: { lhs, rhs in
        return lhs.0 == rhs.0 && lhs.1 == rhs.1
    })
    let uploadingWallpaper: Signal<TelegramWallpaper?, NoError> = context.account.pendingPeerMediaUploadManager.uploadingPeerMedia
    |> map { uploadingPeerMedia -> TelegramWallpaper? in
        if let item = uploadingPeerMedia[peerId], case let .wallpaper(wallpaper, _) = item.content {
            return wallpaper
        } else {
            return nil
        }
    }
    |> distinctUntilChanged
    let resources = ChatLookThemeResources(mediaBox: context.sharedContext.accountManager.mediaBox)
    let isAccountPeer = peerId == context.account.peerId
    let forcesBubbleFreeMode = chatForcesBubbleFreeMode(peerId: peerId)
    return combineLatest(
        queue: Queue.mainQueue(),
        context.sharedContext.presentationData,
        themeSettings,
        context.engine.themes.getChatThemes(accountManager: context.sharedContext.accountManager, onlyCached: true),
        peerLook,
        uploadingWallpaper
    )
    |> map { presentationData, themeSettings, chatThemes, peerLook, uploadingWallpaper -> (PresentationData, ChatLookResolution) in
        let (chatTheme, wallpaper) = peerLook
        let resolution = resolveChatLook(ChatLookInputs(
            base: ChatLook(theme: presentationData.theme, wallpaper: presentationData.chatWallpaper, bubbleCorners: presentationData.chatBubbleCorners),
            autoNightModeTriggered: presentationData.autoNightModeTriggered,
            themeSettings: themeSettings,
            chatThemes: chatThemes,
            chatTheme: chatTheme,
            chatWallpaper: uploadingWallpaper ?? wallpaper,
            chatThemePreview: nil,
            darkAppearancePreview: nil,
            isAccountPeer: isAccountPeer,
            forcesBubbleFreeMode: forcesBubbleFreeMode,
            forcedTheme: nil,
            forcedWallpaper: nil
        ), resources: resources, cache: cache)
        return (presentationData.withUpdated(theme: resolution.look.theme)
            .withUpdated(chatWallpaper: resolution.look.wallpaper)
            .withChatBubbleCorners(resolution.look.bubbleCorners), resolution)
    }
}
