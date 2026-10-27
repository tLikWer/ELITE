import Foundation
import UIKit
import AVFoundation
import AVKit
import AccountContext
import TelegramCore
import SwiftSignalKit

func eliteMediaTitle(_ kind: EliteMediaKind, context: AccountContext) -> String {
    switch kind {
    case .round: return eliteText(context, "Видео → кружок (до 60 с)", "Video → round message (up to 60 s)")
    case .video: return eliteText(context, "Сжать видео до 720p", "Compress video to 720p")
    case .silentVideo: return eliteText(context, "Видео без звука", "Video without sound")
    case .animation: return eliteText(context, "Видео → анимация без звука", "Video → silent animation")
    case .audio: return eliteText(context, "Извлечь аудио (M4A)", "Extract audio (M4A)")
    }
}

/// Owns only its UUID-named temporary directory. Nothing is uploaded until a Send action.
final class EliteMediaTool: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let context: AccountContext
    private weak var presenter: UIViewController?
    private let peerId: EnginePeer.Id?
    private let threadId: Int64?
    private var kind: EliteMediaKind = .video
    private var directory: URL?
    private var exporter: AVAssetExportSession?
    private var task: Task<Void, Never>?
    private var request: Disposable?
    init(context: AccountContext, presenter: UIViewController, peerId: EnginePeer.Id?, threadId: Int64?) {
        self.context = context; self.presenter = presenter; self.peerId = peerId; self.threadId = threadId
    }
    deinit { self.request?.dispose(); self.cleanup() }
    func cancel() {
        self.task?.cancel()
        if #unavailable(iOS 18.0) { self.exporter?.cancelExport() }
    }
    private func cleanup() {
        if let directory = self.directory { try? FileManager.default.removeItem(at: directory) }
        self.directory = nil
    }
    private func l(_ ru: String, _ en: String) -> String { return eliteText(self.context, ru, en) }
    func pick(kind: EliteMediaKind) {
        guard let presenter = self.presenter, UIImagePickerController.isSourceTypeAvailable(.photoLibrary) else { return }
        self.kind = kind
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary; picker.mediaTypes = ["public.movie"]; picker.delegate = self
        picker.videoQuality = .typeHigh
        presenter.present(picker, animated: true)
    }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.dismiss(animated: true) }
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        guard let source = info[.mediaURL] as? URL else { picker.dismiss(animated: true); return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Elite-media-" + UUID().uuidString, isDirectory: true)
        self.directory = directory
        let input = directory.appendingPathComponent("input." + source.pathExtension)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
            guard let size = attributes[.size] as? NSNumber, size.int64Value <= 1024 * 1024 * 1024 else { throw ConversionError.tooLarge }
            try FileManager.default.copyItem(at: source, to: input)
        } catch {
            picker.dismiss(animated: true) { [weak self] in self?.fail(error) }; return
        }
        picker.dismiss(animated: true) { [weak self] in self?.convert(input: input, directory: directory) }
    }
    private enum ConversionError: Error { case unreadable, tooLarge, cancelled }
    private func fail(_ error: Error) {
        self.cleanup()
        guard let presenter = self.presenter else { return }
        eliteAlert(presenter, title: self.l("Не удалось обработать медиа", "Could not process media"), text: self.l("Нужен доступный локально ролик до 1 ГБ. Результат — до 256 МБ. Для M4A нужна звуковая дорожка.", "Select a locally available video up to 1 GB. Output must be under 256 MB. M4A requires an audio track.") + "\n" + error.localizedDescription)
    }
    private func convert(input: URL, directory: URL) {
        guard let presenter = self.presenter else { return }
        let progress = UIAlertController(title: self.l("Обработка…", "Processing…"), message: self.kind == .round ? self.l("Квадрат по центру, первые 60 секунд.", "Center square crop, first 60 seconds.") : nil, preferredStyle: .alert)
        progress.addAction(UIAlertAction(title: self.l("Отмена", "Cancel"), style: .cancel, handler: { [weak self] _ in self?.cancel() }))
        presenter.present(progress, animated: true)
        self.task = Task { @MainActor [weak self, weak progress] in
            guard let self else { return }
            do {
                let asset = AVURLAsset(url: input)
                let fullDuration = try await asset.load(.duration)
                guard fullDuration.seconds.isFinite, fullDuration.seconds > 0 else { throw ConversionError.unreadable }
                let seconds = self.kind == .round ? min(60, fullDuration.seconds) : fullDuration.seconds
                let range = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))
                let composition = AVMutableComposition()
                var outputSize = CGSize.zero
                var videoComposition: AVMutableVideoComposition?
                if self.kind != .audio {
                    guard let video = try await asset.loadTracks(withMediaType: .video).first,
                        let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw ConversionError.unreadable }
                    try track.insertTimeRange(range, of: video, at: .zero)
                    let natural = try await video.load(.naturalSize)
                    let transform = try await video.load(.preferredTransform)
                    let rect = CGRect(origin: .zero, size: natural).applying(transform)
                    let width = abs(rect.width), height = abs(rect.height)
                    guard width > 0, height > 0 else { throw ConversionError.unreadable }
                    let scale: CGFloat
                    if self.kind == .round {
                        outputSize = CGSize(width: 384, height: 384); scale = 384 / min(width, height)
                    } else {
                        scale = min(1, 720 / max(width, height))
                        outputSize = CGSize(width: max(2, floor(width * scale / 2) * 2), height: max(2, floor(height * scale / 2) * 2))
                    }
                    let placement = transform.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
                        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                        .concatenating(CGAffineTransform(translationX: (outputSize.width - width * scale) / 2, y: (outputSize.height - height * scale) / 2))
                    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track); layer.setTransform(placement, at: .zero)
                    let instruction = AVMutableVideoCompositionInstruction(); instruction.timeRange = range; instruction.layerInstructions = [layer]
                    let settings = AVMutableVideoComposition(); settings.renderSize = outputSize; settings.frameDuration = CMTime(value: 1, timescale: 30); settings.instructions = [instruction]
                    videoComposition = settings
                }
                if self.kind != .silentVideo && self.kind != .animation {
                    if let audio = try await asset.loadTracks(withMediaType: .audio).first,
                        let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                        let audioRange = try await audio.load(.timeRange)
                        let overlap = CMTimeRangeGetIntersection(range, otherRange: audioRange)
                        if overlap.duration.seconds > 0 { try track.insertTimeRange(overlap, of: audio, at: overlap.start) }
                    } else if self.kind == .audio { throw ConversionError.unreadable }
                }
                try Task.checkCancellation()
                let output = directory.appendingPathComponent(self.kind == .audio ? "Elite-audio.m4a" : "Elite-video.mp4")
                guard let exporter = AVAssetExportSession(asset: composition, presetName: self.kind == .audio ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality) else { throw ConversionError.unreadable }
                self.exporter = exporter
                exporter.videoComposition = videoComposition
                exporter.shouldOptimizeForNetworkUse = true
                if #available(iOS 18.0, *) {
                    try await exporter.export(to: output, as: self.kind == .audio ? .m4a : .mp4)
                } else {
                    exporter.outputURL = output; exporter.outputFileType = self.kind == .audio ? .m4a : .mp4
                    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                        exporter.exportAsynchronously { continuation.resume() }
                    }
                    guard exporter.status == .completed else { throw exporter.error ?? ConversionError.unreadable }
                }
                try Task.checkCancellation()
                let attributes = try FileManager.default.attributesOfItem(atPath: output.path)
                guard let size = attributes[.size] as? NSNumber, size.int64Value > 0, size.int64Value <= 256 * 1024 * 1024 else { throw ConversionError.tooLarge }
                let exportedDuration = try await AVURLAsset(url: output).load(.duration)
                guard exportedDuration.seconds.isFinite, exportedDuration.seconds > 0 else { throw ConversionError.unreadable }
                try Task.checkCancellation()
                await MainActor.run {
                    progress?.dismiss(animated: true) { [weak self] in self?.ready(output, duration: exportedDuration.seconds, size: outputSize) }
                }
            } catch {
                await MainActor.run {
                    if Task.isCancelled || error is CancellationError { self.cleanup() }
                    else { progress?.dismiss(animated: true) { [weak self] in self?.fail(error) } }
                }
            }
            self.exporter = nil
        }
    }
    private func ready(_ output: URL, duration: Double, size: CGSize) {
        guard let presenter = self.presenter else { self.cleanup(); return }
        let sheet = UIAlertController(title: self.l("Медиа готово", "Media ready"), message: eliteMediaTitle(self.kind, context: self.context), preferredStyle: .alert)
        sheet.addAction(UIAlertAction(title: self.l("Предпросмотр", "Preview"), style: .default, handler: { [weak self] _ in
            self?.showResultAgain = { [weak self] in self?.ready(output, duration: duration, size: size) }
            let preview = EliteMediaPreview(url: output, doneTitle: self?.l("Готово", "Done") ?? "Done", closed: { [weak self] in self?.previewClosed() })
            let navigation = UINavigationController(rootViewController: preview)
            presenter.present(navigation, animated: true)
            navigation.presentationController?.delegate = self
        }))
        if let peerId = self.peerId {
            sheet.addAction(UIAlertAction(title: self.l("Отправить в этот чат", "Send to this chat"), style: .default, handler: { [weak self] _ in self?.send(output, to: peerId, threadId: self?.threadId, duration: duration, size: size) }))
        }
        sheet.addAction(UIAlertAction(title: self.l("Отправить в Избранное", "Send to Saved Messages"), style: .default, handler: { [weak self] _ in
            guard let self else { return }; self.send(output, to: self.context.account.peerId, threadId: nil, duration: duration, size: size)
        }))
        sheet.addAction(UIAlertAction(title: self.l("Сохранить / поделиться файлом", "Save / share file"), style: .default, handler: { [weak self] _ in
            let activity = UIActivityViewController(activityItems: [output], applicationActivities: nil)
            activity.popoverPresentationController?.sourceView = presenter.view
            activity.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            activity.completionWithItemsHandler = { [weak self] _, _, _, _ in self?.cleanup() }
            presenter.present(activity, animated: true)
        }))
        sheet.addAction(UIAlertAction(title: self.l("Закрыть", "Close"), style: .cancel, handler: { [weak self] _ in self?.cleanup() }))
        presenter.present(sheet, animated: true)
    }
    private var showResultAgain: (() -> Void)?
    private func previewClosed() {
        let again = self.showResultAgain; self.showResultAgain = nil; again?()
    }
    private func send(_ output: URL, to peerId: EnginePeer.Id, threadId: Int64?, duration: Double, size: CGSize) {
        self.request = (self.context.engine.messages.enqueueEliteMedia(peerId: peerId, threadId: threadId, path: output.path, kind: self.kind, duration: duration, width: Int32(size.width), height: Int32(size.height)) |> deliverOnMainQueue).start(next: { [weak self] ids in
            guard let self else { return }; self.cleanup()
            if let presenter = self.presenter { eliteAlert(presenter, title: ids.contains(where: { $0 != nil }) ? self.l("Добавлено в отправку", "Added to outgoing messages") : self.l("Не удалось отправить", "Could not send"), text: "") }
        }, error: { [weak self] _ in self?.fail(ConversionError.unreadable) })
    }
}

extension EliteMediaTool: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        self.previewClosed()
    }
}

private final class EliteMediaPreview: UIViewController {
    private let video = AVPlayerViewController()
    private let closed: () -> Void
    init(url: URL, doneTitle: String, closed: @escaping () -> Void) {
        self.closed = closed
        super.init(nibName: nil, bundle: nil)
        self.video.player = AVPlayer(url: url); self.video.allowsPictureInPicturePlayback = false
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: doneTitle, style: .done, target: self, action: #selector(done))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad(); self.view.backgroundColor = .black
        self.addChild(self.video); self.view.addSubview(self.video.view); self.video.didMove(toParent: self)
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); self.video.view.frame = self.view.bounds.inset(by: self.view.safeAreaInsets) }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); self.video.player?.play() }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); self.video.player?.pause() }
    @objc private func done() { self.dismiss(animated: true, completion: self.closed) }
}
