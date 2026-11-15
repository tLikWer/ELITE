import Foundation

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

private func roundTrip<T: Codable & Equatable>(_ value: T) -> T {
    let encoder = PostboxEncoder()
    encoder.encode(value, forKey: "value")
    let decoder = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    guard let decoded = decoder.decode(T.self, forKey: "value") else { fatalError("Postbox decode failed") }
    expect(decoded == value, "Real Postbox persistence must preserve every field")
    return decoded
}

@main
struct EliteExpiringMessageTests {
    static func main() throws {
        var queue = EliteExpiringMessageQueue()
        queue.add(peer: 100, namespace: 0, id: 42)
        queue.add(peer: 100, namespace: 0, id: 42) // reopening/duplicate push
        queue.add(peer: 200, namespace: 0, id: 42)
        queue.add(peer: 100, namespace: 1, id: 42)
        expect(queue.entries.count == 3, "Only identical account-local message keys deduplicate")
        queue.entries[0].retryAt = 1_800_000_060
        queue = roundTrip(queue)
        expect(queue.entries[1].retryAt == 0, "A failed download must not postpone another message")
        let snapshot = Data((0 ..< 4096).map { UInt8(truncatingIfNeeded: $0) })
        var state = roundTrip(ElitePreservedMessageState(token: Int64.max, text: "Фото 🙂\nПодпись", snapshot: snapshot,
            mediaTags: Int32.min, pendingSave: true, consumeOnSave: true))
        state.pendingSave = false
        state.consumeOnSave = false
        state = roundTrip(state)
        expect(!state.pendingSave && state.snapshot == snapshot, "Completed saves remain completed after restart")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ElitePreservedMediaTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = root.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let source = cache.appendingPathComponent("received-photo")
        let bytes = Data(repeating: 0xa5, count: 256 * 1024)
        try bytes.write(to: source)
        let directory = root.appendingPathComponent("preserved").path
        let first = try ElitePersistentMediaStore.copy(source: source.path, directory: directory)
        let second = try ElitePersistentMediaStore.copy(source: source.path, directory: directory)
        expect(first.path != second.path && first.size == Int64(bytes.count), "Copies own distinct files and actual sizes")
        try FileManager.default.removeItem(at: cache)
        let firstBytes = try Data(contentsOf: URL(fileURLWithPath: first.path))
        let secondBytes = try Data(contentsOf: URL(fileURLWithPath: second.path))
        expect(firstBytes == bytes, "Clearing the source cache must not erase the retained file")
        expect(secondBytes == bytes, "Independent copies survive cache removal")
        let empty = root.appendingPathComponent("empty")
        try Data().write(to: empty)
        do {
            _ = try ElitePersistentMediaStore.copy(source: empty.path, directory: directory)
            fatalError("Empty media must not be marked saved")
        } catch { }
        do {
            _ = try ElitePersistentMediaStore.copy(source: source.path, directory: directory)
            fatalError("Missing media must remain retryable")
        } catch { }
        let files = try FileManager.default.contentsOfDirectory(atPath: directory)
        expect(files.count == 2, "Failed saves must not leave empty files")
        print("PASS: expiring-message queue/state persistence and cache-independent media copies")
    }
}
