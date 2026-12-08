import Foundation
import Postbox
import SwiftSignalKit

public enum EliteMediaKind: String, CaseIterable { case round, video, silentVideo, animation, audio }
public enum EliteMediaSendError { case unavailable }

public extension TelegramEngine.Messages {
    func enqueueEliteMedia(peerId: EnginePeer.Id, threadId: Int64?, path: String, kind: EliteMediaKind, duration: Double, width: Int32, height: Int32) -> Signal<[EngineMessage.Id?], EliteMediaSendError> {
        return Signal { subscriber in
            guard duration.isFinite, duration > 0,
                let fileAttributes = try? FileManager.default.attributesOfItem(atPath: path),
                let size = fileAttributes[.size] as? NSNumber,
                size.int64Value > 0, size.int64Value <= 256 * 1024 * 1024,
                let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
                subscriber.putError(.unavailable)
                return EmptyDisposable
            }
            let id = Int64.random(in: Int64.min ... Int64.max)
            let resource = LocalFileMediaResource(fileId: id)
            self.account.postbox.mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
            guard self.account.postbox.mediaBox.completedResourceStoragePath(resource) != nil else {
                subscriber.putError(.unavailable)
                return EmptyDisposable
            }
            var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: kind == .audio ? "Elite-audio.m4a" : "Elite-video.mp4")]
            if kind == .audio {
                attributes.append(.Audio(isVoice: false, duration: Int(duration.rounded()), title: nil, performer: nil, waveform: nil))
            } else {
                var flags: TelegramMediaVideoFlags = [.supportsStreaming]
                if kind == .round { flags.insert(.instantRoundVideo) }
                if kind == .silentVideo || kind == .animation { flags.insert(.isSilent) }
                attributes.append(.Video(duration: duration, size: PixelDimensions(width: width, height: height), flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil))
                if kind == .animation { attributes.append(.Animated) }
            }
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: kind == .audio ? "audio/mp4" : "video/mp4", size: size.int64Value, attributes: attributes, alternativeRepresentations: [])
            return enqueueMessages(account: self.account, peerId: peerId, messages: [.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: threadId, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start(next: { subscriber.putNext($0) }, completed: { subscriber.putCompletion() })
        } |> runOn(Queue.concurrentDefaultQueue())
    }
}
