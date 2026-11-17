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
        return _internal_saveStickerWithResult(postbox: postbox, network: network, accountPeerId: accountPeerId, file: file)
        |> map { $0.result }
    } else {
        return removeSavedSticker(postbox: postbox, mediaId: file.fileId)
        |> map { _ -> SavedStickerResult in
            return .generic
        }
        |> castError(AddSavedStickerError.self)
    }
}

public struct SavedStickerUpdateResult {
    public let result: SavedStickerResult
    public let locallyApplied: Bool
}

func _internal_saveStickerWithResult(postbox: Postbox, network: Network, accountPeerId: PeerId, file: TelegramMediaFile) -> Signal<SavedStickerUpdateResult, AddSavedStickerError> {
    // Telegram 13.2 needs the local-apply result for its undo UI; Elite retains
    // its unbounded local favorites while the server collection still synchronizes.
    return addSavedStickerWithResult(postbox: postbox, network: network, file: file, limit: Int.max)
    |> map { locallyApplied in
        return SavedStickerUpdateResult(result: .generic, locallyApplied: locallyApplied)
    }
}
