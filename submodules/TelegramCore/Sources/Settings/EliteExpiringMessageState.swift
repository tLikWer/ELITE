import Foundation

struct ElitePreservedMessageState: Codable, Equatable {
    let token: Int64
    let text: String
    var snapshot: Data
    let mediaTags: Int32
    var pendingSave: Bool
    var consumeOnSave: Bool
}

struct EliteExpiringMessageQueue: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let peer: Int64
        let namespace: Int32
        let id: Int32
        var retryAt: Int32
    }
    var entries: [Entry] = []

    mutating func add(peer: Int64, namespace: Int32, id: Int32) {
        guard !entries.contains(where: { $0.peer == peer && $0.namespace == namespace && $0.id == id }) else { return }
        entries.append(Entry(peer: peer, namespace: namespace, id: id, retryAt: 0))
    }
}

/// Lives beside the media cache, so automatic cache cleanup cannot remove these originals.
enum ElitePersistentMediaStore {
    static func copy(
        source: String,
        directory: String,
        contentSize: (String) throws -> Int64 = { path in
            (try FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
        },
        copyFile: (String, String) throws -> Void = FileManager.default.copyItem(atPath:toPath:)
    ) throws -> (path: String, size: Int64) {
        let manager = FileManager.default
        let size = try contentSize(source)
        guard size > 0 else { throw CocoaError(.fileReadCorruptFile) }
        try manager.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)
        let destination = (directory as NSString).appendingPathComponent(UUID().uuidString)
        do {
            try copyFile(source, destination)
            let copiedSize = try contentSize(destination)
            guard copiedSize == size else { throw CocoaError(.fileWriteUnknown) }
            return (destination, size)
        } catch {
            try? manager.removeItem(atPath: destination)
            throw error
        }
    }
}
