import AccountContext
import Postbox
import TelegramCore
import XCTest
@testable import GalleryUI

final class PurchasedMediaTests: XCTestCase {
    func testMixedAlbumKeepsOriginalIndicesAndNeverResolvesAPreview() {
        let first = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 10), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let second = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 20), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let paid = TelegramMediaPaidContent(amount: 5, extendedMedia: [
            .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil), .full(media: first), .full(media: second)
        ])
        XCTAssertNil(unlockedGalleryMedia(paid, subject: nil))
        XCTAssertNil(unlockedGalleryMedia(paid, subject: .paidMediaIndex(0)))
        XCTAssertNil(unlockedGalleryMedia(paid, subject: .paidMediaIndex(-1)))
        XCTAssertNil(unlockedGalleryMedia(paid, subject: .paidMediaIndex(3)))
        XCTAssertEqual(unlockedGalleryMedia(paid, subject: .paidMediaIndex(1))?.id, first.id)
        XCTAssertEqual(unlockedGalleryMedia(paid, subject: .paidMediaIndex(2))?.id, second.id)
    }
}
