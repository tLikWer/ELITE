import Foundation
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import EntityKeyboard
import EliteAutomation

/// Uses Telegram's callback-only picker: choosing an emoji edits the workflow, not the profile.
func eliteAutomationSelectEmojiStatus(_ presenter: ViewController, context: AccountContext, currentFileId: Int64?, selected: @escaping (EAValue, Double?) -> Void) {
    presenter.view.endEditing(true)
    let selectedItems = Set(currentFileId.map { [AnyHashable(EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: $0))] } ?? [])
    let controller = context.sharedContext.makeEmojiStatusSelectionController(
        context: context,
        mode: .customStatusSelection(completion: { file, timestamp in
            guard let file, file.isCustomEmoji else { return }
            let duration = timestamp.map { max(1, Double($0) - Date().timeIntervalSince1970) }
            selected(.reference(type: .emoji, id: String(file.fileId.id)), duration)
        }),
        sourceView: presenter.navigationBar?.view ?? presenter.view,
        emojiContent: EmojiPagerContentComponent.emojiInputData(
            context: context,
            animationCache: context.animationCache,
            animationRenderer: context.animationRenderer,
            isStandalone: false,
            subject: .channelStatus,
            hasTrending: false,
            topReactionItems: [],
            areUnicodeEmojiEnabled: false,
            areCustomEmojiEnabled: true,
            chatPeerId: context.account.peerId,
            selectedItems: selectedItems,
            topStatusTitle: nil,
            backgroundIconColor: nil
        ) |> map { $0 },
        currentSelection: currentFileId,
        color: nil,
        destinationItemView: { [weak presenter] in presenter?.navigationBar?.view }
    )
    presenter.present(controller, in: .window(.root))
}
