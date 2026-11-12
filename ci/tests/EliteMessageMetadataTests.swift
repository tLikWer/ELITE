import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

private struct ExampleMessage {
    let text = "Имя 👨‍👩‍👧‍👦\n\"quote\"\\path"
    let id = Int64.max
    let unsigned = UInt64.max
    let nativeId: Int = 9007199254740993
    let count: Int32 = 42
    let enabled = true
    let absent: String? = nil
    let bytes = Data([0, 255, 42])
    let attributes: [Attribute] = [.reply(peer: 9007199254740993, message: 7), .empty]
    let lookup = [Int32(1): "one", Int32(2): "two"]
    let invalidNumber = Double.infinity
    enum Attribute { case reply(peer: Int64, message: Int32); case empty }
}

private class Base { let inherited = "base" }
private final class Node: Base {
    var next: Node?
    let key = Data([1, 2, 3])
}

@main
struct EliteMessageMetadataTests {
    static func main() throws {
        let fixture = ExampleMessage()
        let value = EliteJSONSnapshot().value(fixture)
        expect(JSONSerialization.isValidJSONObject(value), "Every snapshot must be valid JSON")
        let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        let decoded = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        expect(decoded["text"] as? String == fixture.text, "Unicode, quotes and newlines must round-trip")
        expect(decoded["id"] as? String == "9223372036854775807", "Signed IDs must not round")
        expect(decoded["unsigned"] as? String == "18446744073709551615", "Unsigned IDs must not round")
        expect(decoded["nativeId"] as? String == "9007199254740993", "Large native integers must not round")
        expect(decoded["count"] as? Int == 42, "32-bit counts stay numeric")
        expect(decoded["enabled"] as? Bool == true, "Booleans stay booleans")
        expect(decoded["absent"] is NSNull, "Missing values must be null")
        expect((decoded["bytes"] as? [String: Any])?["base64"] as? String == "AP8q", "Binary encoding must be exact")
        expect(decoded["invalidNumber"] as? String == "inf", "Non-finite floats must not invalidate the JSON")
        let attributes = decoded["attributes"] as! [[String: Any]]
        expect(attributes.count == 2 && attributes[1]["case"] as? String == "empty", "Enum cases must survive")
        let reply = attributes[0]["reply"] as! [String: Any]
        expect(reply["peer"] as? String == "9007199254740993", "Associated enum payload must survive")
        let entries = (decoded["lookup"] as! [String: Any])["entries"] as! [[String: Any]]
        expect(entries.count == 2, "Non-string dictionary keys must not be lost")

        let node = Node()
        node.next = node
        let cycle = EliteJSONSnapshot().value(node) as! [String: Any]
        expect((cycle["next"] as? [String: Any])?["_omitted"] as? String == "cyclic_reference", "Cycles must terminate")
        expect((cycle["key"] as? [String: Any])?["_omitted"] as? String == "cryptographic_material", "Encryption keys must stay out of clipboard JSON")
        expect(cycle["inherited"] as? String == "base", "Superclass metadata must survive")
        node.next = nil

        let limited = EliteJSONSnapshot(maxDepth: 1, maxValues: 4).value(fixture)
        let limitedData = try JSONSerialization.data(withJSONObject: limited, options: [.sortedKeys])
        expect(String(decoding: limitedData, as: UTF8.self).contains("snapshot_limit"), "Truncation must be explicit")
        let large = EliteJSONSnapshot().value(Data(repeating: 0, count: 65537)) as! [String: Any]
        expect(large["byteCount"] as? Int == 65537 && large["base64"] == nil, "Large preview data must remain bounded")
        expect(!EliteContentAccess.restrictsCopying(true) && !EliteContentAccess.restrictsCopying(false), "Local access must work with either server flag")
        print("PASS message metadata JSON: types, IDs, Unicode, enums, dictionaries, cycles, limits, keys and local copy policy")
    }
}
