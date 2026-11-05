import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import SwiftSignalKit
import ItemListUI

public func eliteMessageExportController(context: AccountContext, ids: [EngineMessage.Id]) -> ViewController {
    return EliteMessageExportController(context: context, ids: ids)
}

/// Text/caption cards, not screenshots of the original chat. Attachments are labelled, never fetched.
final class EliteMessageExportController: EliteListController {
    private let ids: [EngineMessage.Id]
    private var format = 0
    private var dark = false
    private var hideAuthors = false
    private var showTime = true
    private var request: Disposable?
    private var directory: URL?
    private var working = false
    init(context: AccountContext, ids: [EngineMessage.Id]) {
        self.ids = ids
        super.init(context: context, title: eliteText(context, "Экспорт сообщений", "Export messages"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request?.dispose(); self.cleanup() }
    private func cleanup() { if let directory = self.directory { try? FileManager.default.removeItem(at: directory) }; self.directory = nil }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Создать", "Create")), style: .bold, enabled: !self.working, action: { [weak self] in self?.createExport() })
    }
    override func sections() -> [[EliteRow]] {
        [[.action(self.l("Формат", "Format"), ["PNG", "JPEG", "PDF", "TXT"][self.format], { [weak self] in
            guard let self else { return }
            self.choices(self.l("Формат", "Format"), labels: ["PNG", "JPEG", "PDF", "TXT"]) { [weak self] index in self?.format = index; self?.reloadEntries() }
        })], [
            .toggle(self.l("Тёмный фон", "Dark background"), self.dark, { [weak self] in self?.dark = $0 }),
            .toggle(self.l("Скрыть имена авторов", "Hide author names"), self.hideAuthors, { [weak self] in self?.hideAuthors = $0 }),
            .toggle(self.l("Показывать дату и время", "Show date and time"), self.showTime, { [weak self] in self?.showTime = $0 }),
            .info(self.l("Тексты и подписи, до 100 сообщений. Вложения обозначаются подписью. Длинная переписка разбивается на страницы.", "Text and captions, up to 100 messages. Attachments are labelled. Long conversations are paginated."))]]
    }
    @objc private func createExport() {
        guard !self.working else { return }
        self.working = true; self.reloadEntries()
        self.request = (self.context.engine.messages.eliteExportMessages(ids: self.ids) |> deliverOnMainQueue).start(next: { [weak self] messages in
            guard let self else { return }
            defer { self.working = false; self.reloadEntries() }
            guard let messages else {
                eliteAlert(self, context: self.context, title: self.l("Экспорт недоступен", "Export unavailable"), text: self.l("Выберите до 100 обычных сообщений без защиты копирования и таймера удаления.", "Select up to 100 ordinary messages without copy protection or a deletion timer.")); return
            }
            do { try self.render(messages) } catch {
                self.cleanup(); eliteAlert(self, context: self.context, title: self.l("Не удалось создать файл", "Could not create file"), text: error.localizedDescription)
            }
        })
    }
    private func render(_ messages: [EliteExportMessage]) throws {
        self.cleanup()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Elite-export-" + UUID().uuidString, isDirectory: true)
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter(); formatter.dateStyle = .short; formatter.timeStyle = .short
        let texts: [(String, Bool)] = messages.map { message in
            var parts: [String] = []
            if !self.hideAuthors && !message.author.isEmpty { parts.append(message.author) }
            if self.showTime { parts.append(formatter.string(from: Date(timeIntervalSince1970: Double(message.timestamp)))) }
            if !message.text.isEmpty { parts.append(message.text) }
            if message.hasAttachment { parts.append(self.l("[Вложение]", "[Attachment]")) }
            return (parts.joined(separator: "\n"), message.outgoing)
        }
        var files: [URL] = []
        if self.format == 3 {
            let file = directory.appendingPathComponent("Elite-messages.txt")
            try texts.map { $0.0 }.joined(separator: "\n\n").write(to: file, atomically: true, encoding: .utf8); files.append(file)
        } else {
            let pageSize = CGSize(width: 600, height: 900)
            let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 18), .foregroundColor: self.dark ? UIColor.white : UIColor.black, .paragraphStyle: paragraph]
            // TextKit supplies glyph ranges so pagination never splits a surrogate pair or drops a long line.
            var pages: [[(NSAttributedString, CGRect, Bool)]] = [[]]
            var y: CGFloat = 24
            for (text, outgoing) in texts {
                let storage = NSTextStorage(string: text, attributes: attributes)
                let manager = NSLayoutManager(); storage.addLayoutManager(manager)
                var consumed = 0
                repeat {
                    if y > 780 { pages.append([]); y = 24 }
                    let container = NSTextContainer(size: CGSize(width: 504, height: 900 - y - 48)); container.lineFragmentPadding = 0
                    manager.addTextContainer(container); manager.ensureLayout(for: container)
                    let glyphs = manager.glyphRange(for: container)
                    guard glyphs.length > 0 else { throw ExportError.tooLong }
                    let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                    let part = storage.attributedSubstring(from: characters)
                    let height = ceil(manager.usedRect(for: container).height)
                    pages[pages.count - 1].append((part, CGRect(x: outgoing ? 48 : 24, y: y, width: 528, height: height + 24), outgoing))
                    consumed = NSMaxRange(glyphs); y += height + 38
                    if consumed < manager.numberOfGlyphs { pages.append([]); y = 24 }
                    guard pages.count <= 100 else { throw ExportError.tooLong }
                } while consumed < manager.numberOfGlyphs
            }
            let draw: ([(NSAttributedString, CGRect, Bool)]) -> Void = { page in
                (self.dark ? UIColor(white: 0.08, alpha: 1) : UIColor(white: 0.94, alpha: 1)).setFill()
                UIRectFill(CGRect(origin: .zero, size: pageSize))
                for (text, rect, outgoing) in page {
                    let bubble: UIColor = self.dark ? (outgoing ? UIColor(red: 0.12, green: 0.29, blue: 0.24, alpha: 1) : UIColor(white: 0.18, alpha: 1)) : (outgoing ? UIColor(red: 0.84, green: 0.95, blue: 0.86, alpha: 1) : .white)
                    bubble.setFill(); UIBezierPath(roundedRect: rect, cornerRadius: 14).fill()
                    text.draw(with: rect.insetBy(dx: 12, dy: 12), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                }
            }
            if self.format == 2 {
                let file = directory.appendingPathComponent("Elite-messages.pdf")
                try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize)).writePDF(to: file) { context in
                    for page in pages { context.beginPage(); draw(page) }
                }; files.append(file)
            } else {
                let settings = UIGraphicsImageRendererFormat(); settings.scale = 2; settings.opaque = true
                for (index, page) in pages.enumerated() {
                    try autoreleasepool {
                        let image = UIGraphicsImageRenderer(size: pageSize, format: settings).image { _ in draw(page) }
                        guard let data = self.format == 0 ? image.pngData() : image.jpegData(compressionQuality: 0.9) else { throw ExportError.tooLong }
                        let file = directory.appendingPathComponent(String(format: "Elite-%03d.%@", index + 1, self.format == 0 ? "png" : "jpg"))
                        try data.write(to: file, options: .atomic); files.append(file)
                    }
                }
            }
        }
        let sheet = UIActivityViewController(activityItems: files, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = self.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
        sheet.completionWithItemsHandler = { [weak self] _, _, _, _ in self?.cleanup() }
        self.present(sheet, animated: true)
    }
    private enum ExportError: LocalizedError {
        case tooLong
        var errorDescription: String? { return "Export exceeds 100 pages. Select fewer messages or use TXT." }
    }
}
