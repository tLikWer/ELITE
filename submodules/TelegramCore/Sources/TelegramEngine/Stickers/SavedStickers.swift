import Foundation
import Postbox
internal import TelegramApi
import SwiftSignalKit

public enum SavedStickerResult {
    case generic
    case limitExceeded(Int32, Int32)
}

func _internal_toggleStickerSaved(postbox: Postbox, network: Network, accountPeerId: PeerId, file: TelegramMediaFile, saved: Bool) -> Signal<SavedStickerResult, AddSavedStickerError> {
    if saved {
        // Server favorites remain synchronized; Elite keeps an unbounded local collection.
        return addSavedSticker(postbox: postbox, network: network, file: file)
        |> map { _ in SavedStickerResult.generic }
        |> filter { _ in false }
        |> then(.single(SavedStickerResult.generic))
    } else {
        return removeSavedSticker(postbox: postbox, mediaId: file.fileId)
        |> map { _ -> SavedStickerResult in
            return .generic
        }
        |> castError(AddSavedStickerError.self)
    }
}
