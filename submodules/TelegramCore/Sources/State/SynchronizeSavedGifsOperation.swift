import Foundation
import Postbox
import SwiftSignalKit


func addSynchronizeSavedGifsOperation(transaction: Transaction, operation: SynchronizeSavedGifsOperationContent) {
    let tag: PeerOperationLogTag = OperationLogTags.SynchronizeSavedGifs
    let peerId = PeerId(0)
    
    var topOperation: (SynchronizeSavedGifsOperation, Int32)?
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
        if let operation = entry.contents as? SynchronizeSavedGifsOperation {
            topOperation = (operation, entry.tagLocalIndex)
        }
        return false
    })
    
    if let (topOperation, topLocalIndex) = topOperation, case .sync = topOperation.content {
        let _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: topLocalIndex)
    }
    
    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeSavedGifsOperation(content: operation))
    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeSavedGifsOperation(content: .sync))
}

public func getIsGifSaved(transaction: Transaction, mediaId: MediaId) -> Bool {
    if transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, itemId: RecentMediaItemId(mediaId).rawValue) != nil {
        return true
    }
    return false
}

public func addSavedGif(postbox: Postbox, fileReference: FileMediaReference, limit: Int = 200) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        if let resource = fileReference.media.resource as? CloudDocumentMediaResource {
            var partialReference = fileReference.partial ?? fileReference.media.partialReference
            if case .savedGif? = partialReference, let originalReference = fileReference.media.partialReference {
                // Preserve the source needed to renew references outside the capped server GIF list.
                partialReference = originalReference
            }
            if let entry = CodableEntry(RecentMediaItem(fileReference.media.withUpdatedPartialReference(partialReference))) {
                let item = OrderedItemListEntry(id: RecentMediaItemId(fileReference.media.fileId).rawValue, contents: entry)
                transaction.removeOrderedItemListItem(collectionId: Namespaces.OrderedItemList.EliteRemovedGifs, itemId: item.id)
                transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.EliteSavedGifs, item: item, removeTailIfCountExceeds: Int.max)
                transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, item: item, removeTailIfCountExceeds: Int.max)
            }
            addSynchronizeSavedGifsOperation(transaction: transaction, operation: .add(id: resource.fileId, accessHash: resource.accessHash, fileReference: fileReference))
        }
    }
}

public func removeSavedGif(postbox: Postbox, mediaId: MediaId) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        if let entry = transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, itemId: RecentMediaItemId(mediaId).rawValue), let item = entry.contents.get(RecentMediaItem.self) {
            let file = item.media
            if let resource = file._parse().resource as? CloudDocumentMediaResource {
                transaction.removeOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, itemId: entry.id)
                transaction.removeOrderedItemListItem(collectionId: Namespaces.OrderedItemList.EliteSavedGifs, itemId: entry.id)
                transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.EliteRemovedGifs, item: entry, removeTailIfCountExceeds: Int.max)
                addSynchronizeSavedGifsOperation(transaction: transaction, operation: .remove(id: resource.fileId, accessHash: resource.accessHash))
            }
        }
    }
}


public enum SavedGifResult {
    case generic
    case limitExceeded(Int32, Int32)
}

public func toggleGifSaved(account: Account, fileReference: FileMediaReference, saved: Bool) -> Signal<SavedGifResult, NoError> {
    if saved {
        return addSavedGif(postbox: account.postbox, fileReference: fileReference)
        |> map { _ in SavedGifResult.generic }
    } else {
        return removeSavedGif(postbox: account.postbox, mediaId: fileReference.media.fileId)
        |> map { _ -> SavedGifResult in
            return .generic
        }
    }
}
