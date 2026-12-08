import Foundation
import Postbox
import XCTest
@testable import TelegramCore

final class ElitePreservedMediaCompatibilityTests: XCTestCase {
    func testTemplateUsesLogicalSizeAndRetainsProtectionAfterCacheEviction() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let mediaBox = MediaBox(basePath: root.appendingPathComponent("media").path, isMainProcess: false)
        let key = try XCTUnwrap(MediaBoxEncryptionKey(id: 1, key: Data(repeating: 7, count: 32)))
        mediaBox.encryptionKeyProvider = { key }
        let directory = eliteMessageTemplatesDirectory(accountBasePath: root.path).path
        mediaBox.protect(directory: directory)
        let bytes = Data(repeating: 0xa5, count: 4096)

        // Newly written encrypted media and pre-upgrade plaintext can coexist in one cache.
        for (index, encryptedSource) in [false, true].enumerated() {
            let resource = LocalFileMediaResource(fileId: Int64(index + 1))
            mediaBox.encryptWrites = encryptedSource
            mediaBox.storeResourceData(resource.id, data: bytes, synchronous: true)
            mediaBox.encryptWrites = true
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64(index + 1)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: Int64(bytes.count), attributes: [], alternativeRepresentations: [])
            let saved = try eliteCopyPreservedMedia(media: [file], mediaBox: mediaBox, destinationDirectory: directory)
            let savedFile = try XCTUnwrap(saved.media.first as? TelegramMediaFile)
            let retained = try XCTUnwrap(savedFile.resource as? LocalFileReferenceMediaResource)
            XCTAssertEqual(retained.size, Int64(bytes.count))
            XCTAssertTrue(MediaBoxContent.isProtected(path: retained.localFilePath))
            try FileManager.default.removeItem(atPath: XCTUnwrap(mediaBox.completedResourceStoragePath(resource)))
            try FileManager.default.removeItem(atPath: XCTUnwrap(mediaBox.completedResourceStoragePath(retained)))
            let restored = root.appendingPathComponent(UUID().uuidString)
            try MediaBoxContent.copyItem(atPath: retained.localFilePath, toPath: restored.path)
            XCTAssertEqual(try Data(contentsOf: restored), bytes)
        }
    }

    func testOrdinaryDeletedMessageKeepsItsHiddenStateAcrossStaleUpdates() throws {
        let deleted = EliteDeletedMessageAttribute(deletedAt: 42, isHidden: true)
        var attributes: [MessageAttribute] = []
        eliteMergePreservedMessageAttributes(previous: [deleted], updated: &attributes)
        eliteMergePreservedMessageAttributes(previous: [deleted], updated: &attributes)
        XCTAssertEqual(attributes.count, 1)
        let retained = try XCTUnwrap(attributes.first as? EliteDeletedMessageAttribute)
        XCTAssertEqual(retained.deletedAt, 42)
        XCTAssertTrue(retained.isHidden)
    }
}
