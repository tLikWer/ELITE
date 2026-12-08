import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import Photos
import ImageIO
import AVFoundation
import Display
import UniformTypeIdentifiers
import DeviceAccess
import AccountContext
import LegacyComponents

public enum FetchMediaDataState {
    case progress(Float)
    case data(EngineMediaResource.ResourceData)
}

public func fetchMediaData(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType? = nil, mediaReference: AnyMediaReference, forceVideo: Bool = false) -> Signal<(FetchMediaDataState, Bool), NoError> {
    return fetchMediaDataChecked(context: context, userLocation: userLocation, customUserContentType: customUserContentType, mediaReference: mediaReference, forceVideo: forceVideo)
    |> `catch` { _ in .complete() }
}

public enum SaveToCameraRollError: Error {
    case permissionDenied
    case unavailable
    case saveFailed
}

private func fetchMediaDataChecked(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType?, mediaReference: AnyMediaReference, forceVideo: Bool = false) -> Signal<(FetchMediaDataState, Bool), SaveToCameraRollError> {
    var resource: TelegramMediaResource?
    var isImage = true
    var fileExtension: String?
    var userContentType: MediaResourceUserContentType = .other
    if let image = mediaReference.media as? TelegramMediaImage {
        userContentType = .image
        if let video = image.videoRepresentations.last, forceVideo {
            resource = video.resource
            isImage = false
        } else if let representation = largestImageRepresentation(image.representations) {
            resource = representation.resource
        }
    } else if let file = mediaReference.media as? TelegramMediaFile {
        userContentType = MediaResourceUserContentType(file: file)
        resource = file.resource
        if file.isVideo || file.mimeType.hasPrefix("video/") {
            isImage = false
        }
        let maybeExtension = ((file.fileName ?? "") as NSString).pathExtension
        if !maybeExtension.isEmpty {
            fileExtension = maybeExtension
        }
    } else if let webpage = mediaReference.media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
        if let file = content.file {
            resource = file.resource
            if file.isVideo {
                isImage = false
            }
        } else if let image = content.image {
            if let representation = largestImageRepresentation(image.representations) {
                resource = representation.resource
            }
        }
    }
    if let customUserContentType {
        userContentType = customUserContentType
    }

    if let resource = resource {
        let engineResource = EngineMediaResource(resource)
        let fetchedData: Signal<FetchMediaDataState, SaveToCameraRollError> = Signal { subscriber in
            let fetched = context.engine.resources.fetch(
                reference: mediaReference.resourceReference(resource),
                userLocation: userLocation,
                userContentType: userContentType
            ).start(error: { _ in subscriber.putError(.unavailable) })
            let status = context.engine.resources.status(resource: engineResource).start(next: { status in
                switch status {
                    case .Local:
                        subscriber.putNext(.progress(1.0))
                    case .Remote:
                        subscriber.putNext(.progress(0.0))
                    case let .Fetching(_, progress):
                        subscriber.putNext(.progress(progress))
                    case let .Paused(progress):
                        subscriber.putNext(.progress(progress))
                }
            })
            let data = context.engine.resources.data(
                resource: engineResource,
                pathExtension: fileExtension,
                waitUntilFetchStatus: true
            ).start(next: { next in
                subscriber.putNext(.data(next))
                if next.isComplete {
                    subscriber.putCompletion()
                }
            }, completed: {
                // A normal completion before a complete resource cannot create a Photos asset.
                subscriber.putError(.unavailable)
            })
            return ActionDisposable {
                fetched.dispose()
                status.dispose()
                data.dispose()
            }
        }
        return fetchedData
        |> map { data in
            return (data, isImage)
        }
    } else {
        return .fail(.unavailable)
    }
}

public func saveToCameraRoll(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType? = nil, mediaReference: AnyMediaReference, video: AnyMediaReference? = nil) -> Signal<Float, NoError> {
    return saveToCameraRollChecked(context: context, userLocation: userLocation, customUserContentType: customUserContentType, mediaReference: mediaReference, video: video)
    |> `catch` { _ in .complete() }
}

private extension FetchMediaDataState {
    var completedResource: EngineMediaResource.ResourceData? {
        if case let .data(data) = self, data.isComplete { return data }
        return nil
    }

    var downloadProgress: Float {
        switch self {
        case let .progress(progress): return progress
        case let .data(data): return data.isComplete ? 1.0 : 0.0
        }
    }
}

/// Completes after Photos commits the asset. A paired video and its still are one asset.
public func saveToCameraRollChecked(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType? = nil, mediaReference: AnyMediaReference, video: AnyMediaReference? = nil) -> Signal<Float, SaveToCameraRollError> {
    func fetch(_ reference: AnyMediaReference) -> Signal<(FetchMediaDataState, Bool), SaveToCameraRollError> {
        return fetchMediaDataChecked(context: context, userLocation: userLocation, customUserContentType: customUserContentType, mediaReference: reference)
        |> deliverOnMainQueue
        |> take(until: { state, _ in SignalTakeAction(passthrough: true, complete: state.completedResource != nil) })
    }
    let paired: Signal<FetchMediaDataState?, SaveToCameraRollError>
    if let video {
        paired = fetch(video) |> map { state, _ in Optional(state) }
    } else {
        paired = .single(nil)
    }

    return combineLatest(queue: Queue.mainQueue(), fetch(mediaReference), paired)
    |> take(until: { primary, secondary in
        let ready = primary.0.completedResource != nil && (secondary == nil || secondary?.completedResource != nil)
        return SignalTakeAction(passthrough: true, complete: ready)
    })
    |> mapToSignal { primary, secondary -> Signal<Float, SaveToCameraRollError> in
        guard let resource = primary.0.completedResource, secondary == nil || secondary?.completedResource != nil else {
            let progress = secondary.map { $0.downloadProgress * 0.95 + primary.0.downloadProgress * 0.05 } ?? primary.0.downloadProgress
            return .single(max(0, min(0.99, progress)))
        }
        let mimeType = (mediaReference.media as? TelegramMediaFile)?.mimeType
        let videoExtension = mimeType.flatMap { UTType(mimeType: $0)?.preferredFilenameExtension } ?? "mp4"
        return saveDownloadedMedia(context: context, resource: resource, isImage: primary.1, videoExtension: videoExtension, pairedVideo: secondary?.completedResource)
    }
}

private func saveDownloadedMedia(context: AccountContext, resource: EngineMediaResource.ResourceData, isImage: Bool, videoExtension: String, pairedVideo: EngineMediaResource.ResourceData?) -> Signal<Float, SaveToCameraRollError> {
    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        func commit(cleanup: @escaping () -> Void = {}, changes: @escaping (PHAssetCreationRequest) -> Void) {
            guard !cancelled.with({ $0 }) else { cleanup(); return }
            PHPhotoLibrary.shared().performChanges({
                changes(PHAssetCreationRequest.forAsset())
            }, completionHandler: { success, _ in
                cleanup()
                if success {
                    subscriber.putNext(1.0)
                    subscriber.putCompletion()
                } else {
                    subscriber.putError(.saveFailed)
                }
            })
        }

        DeviceAccess.authorizeAccess(to: .mediaLibrary(.save), presentationData: context.sharedContext.currentPresentationData.with { $0 }, present: { controller, arguments in
            context.sharedContext.presentGlobalController(controller, arguments)
        }, openSettings: context.sharedContext.applicationBindings.openSettings, { authorized in
            guard authorized else { subscriber.putError(.permissionDenied); return }
            Queue.concurrentDefaultQueue().async {
                guard !cancelled.with({ $0 }) else { return }
                if isImage {
                    guard let bytes = resource.read(), !bytes.isEmpty else { subscriber.putError(.unavailable); return }
                    guard let pairedVideo else {
                        commit { $0.addResource(with: .photo, data: bytes, options: nil) }
                        return
                    }
                    let id = UUID().uuidString
                    guard let still = addAssetIdentifierToJPEG(bytes, assetIdentifier: id),
                          let lease = pairedVideo.lease(fileName: "original.mp4") else {
                        subscriber.putError(.unavailable)
                        return
                    }
                    let output = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(id + ".mov")
                    let cleanup: () -> Void = { try? FileManager.default.removeItem(at: output) }
                    addAssetIdentifierToVideo(inputURL: lease.url, outputURL: output, assetIdentifier: id) { success in
                        lease.release()
                        guard success else {
                            cleanup()
                            subscriber.putError(.saveFailed)
                            return
                        }
                        commit(cleanup: cleanup) { request in
                            request.addResource(with: .photo, data: still, options: nil)
                            request.addResource(with: .pairedVideo, fileURL: output, options: nil)
                        }
                    }
                } else {
                    guard pairedVideo == nil, let lease = resource.lease(fileName: "video." + videoExtension) else {
                        subscriber.putError(.unavailable)
                        return
                    }
                    commit(cleanup: { lease.release() }) { request in
                        request.addResource(with: .video, fileURL: lease.url, options: nil)
                    }
                }
            }
        })
        return ActionDisposable { _ = cancelled.swap(true) }
    }
}

public func copyToPasteboard(context: AccountContext, userLocation: MediaResourceUserLocation, mediaReference: AnyMediaReference) -> Signal<Void, NoError> {
    return fetchMediaData(context: context, userLocation: userLocation, mediaReference: mediaReference)
    |> mapToSignal { state, isImage -> Signal<Void, NoError> in
        if case let .data(data) = state, data.isComplete {
            return Signal<Void, NoError> { subscriber in
                let pasteboard = UIPasteboard.general

                if mediaReference.media is TelegramMediaImage {
                    if let fileData = data.read() {
                        pasteboard.setData(fileData, forPasteboardType: UTType.jpeg.identifier)
                    }
                }
                subscriber.putNext(Void())
                subscriber.putCompletion()

                return EmptyDisposable
            }
        } else {
            return .complete()
        }
    }
    |> mapToSignal { _ -> Signal<Void, NoError> in return .complete() }
}

private func addAssetIdentifierToJPEG(_ imageData: Data, assetIdentifier: String) -> Data? {
    guard let source = CGImageSourceCreateWithData(imageData as CFData, nil), CGImageSourceGetCount(source) > 0 else {
        return nil
    }

    let mutableData = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
        return nil
    }

    var metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]

    var maker = metadata[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any] ?? [:]
    maker["17"] = assetIdentifier
    metadata[kCGImagePropertyMakerAppleDictionary as String] = maker

    CGImageDestinationAddImageFromSource(destination, source, 0, metadata as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }

    return mutableData as Data
}

private func addAssetIdentifierToVideo(inputURL: URL, outputURL: URL, assetIdentifier: String, completion: @escaping (Bool) -> Void) {
    let asset = AVAsset(url: inputURL)

    guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
        completion(false)
        return
    }

    let identifierItem = AVMutableMetadataItem()
    identifierItem.keySpace = .quickTimeMetadata
    identifierItem.key = AVMetadataKey.quickTimeMetadataKeyContentIdentifier as NSString
    identifierItem.value = assetIdentifier as NSString

    let stillImageTimeItem = AVMutableMetadataItem()
    let keyStillImageTime = "com.apple.quicktime.still-image-time"
    let keySpaceQuickTimeMetadata = "mdta"
    stillImageTimeItem.key = keyStillImageTime as (NSCopying & NSObjectProtocol)?
    stillImageTimeItem.keySpace = AVMetadataKeySpace(rawValue: keySpaceQuickTimeMetadata)
    stillImageTimeItem.value = 0 as (NSCopying & NSObjectProtocol)?
    stillImageTimeItem.dataType = "com.apple.metadata.datatype.int8"

    exportSession.outputURL = outputURL
    exportSession.outputFileType = .mov
    exportSession.metadata = [identifierItem, stillImageTimeItem]
    exportSession.shouldOptimizeForNetworkUse = true

    exportSession.exportAsynchronously {
        completion(exportSession.status == .completed)
    }
}
