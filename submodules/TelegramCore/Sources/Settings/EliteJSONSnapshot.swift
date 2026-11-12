import Foundation

/// A bounded, type-labelled snapshot of locally held values, not a Telegram API response.
/// Unknown attributes/media keep their fields instead of disappearing from a fixed allowlist.
final class EliteJSONSnapshot {
    private let maxDepth: Int
    private var remainingValues: Int
    private var ancestors = Set<ObjectIdentifier>()

    init(maxDepth: Int = 32, maxValues: Int = 50000) {
        self.maxDepth = maxDepth
        self.remainingValues = maxValues
    }

    func value(_ value: Any, depth: Int = 0) -> Any {
        guard self.remainingValues > 0, depth <= self.maxDepth else {
            return ["_omitted": "snapshot_limit", "_type": String(reflecting: type(of: value))]
        }
        self.remainingValues -= 1

        // Int64 identifiers are strings so copying JSON through JavaScript cannot round them.
        switch value {
        case let value as String: return value
        case let value as Bool: return value
        case let value as Int64: return String(value)
        case let value as UInt64: return String(value)
        case let value as Int:
            return value > 9007199254740991 || value < -9007199254740991 ? String(value) as Any : value
        case let value as UInt: return String(value)
        case let value as Int32: return value
        case let value as UInt32: return value
        case let value as Int16: return Int(value)
        case let value as UInt16: return Int(value)
        case let value as Int8: return Int(value)
        case let value as UInt8: return Int(value)
        case let value as Double: return value.isFinite ? value as Any : String(value)
        case let value as Float: return value.isFinite ? Double(value) as Any : String(value)
        case let value as Data:
            // Preview bytes can be large; report any omission explicitly and never fetch media.
            if value.count > 65536 {
                return ["_type": "Data", "byteCount": value.count, "_omitted": "binary_over_64KiB"] as [String: Any]
            }
            return ["_type": "Data", "byteCount": value.count, "base64": value.base64EncodedString()] as [String: Any]
        case let value as Date: return ISO8601DateFormatter().string(from: value)
        case let value as URL: return value.absoluteString
        case is NSNull: return NSNull()
        default: break
        }

        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional {
            guard let child = mirror.children.first else { return NSNull() }
            return self.value(child.value, depth: depth + 1)
        }

        var identity: ObjectIdentifier?
        if mirror.displayStyle == .class {
            let id = ObjectIdentifier(value as AnyObject)
            guard self.ancestors.insert(id).inserted else {
                return ["_omitted": "cyclic_reference", "_type": String(reflecting: type(of: value))]
            }
            identity = id
        }
        defer { if let identity { self.ancestors.remove(identity) } }

        switch mirror.displayStyle {
        case .collection, .set:
            var values: [Any] = []
            for child in mirror.children {
                if self.remainingValues == 0 {
                    values.append(["_omitted": "snapshot_limit"])
                    break
                }
                values.append(self.value(child.value, depth: depth + 1))
            }
            return values
        case .dictionary:
            // An entry list preserves structured/non-string keys and avoids key collisions.
            var entries: [[String: Any]] = []
            for child in mirror.children {
                if self.remainingValues == 0 {
                    entries.append(["_omitted": "snapshot_limit"])
                    break
                }
                let pair = Array(Mirror(reflecting: child.value).children)
                if pair.count == 2 {
                    entries.append(["key": self.value(pair[0].value, depth: depth + 1), "value": self.value(pair[1].value, depth: depth + 1)])
                }
            }
            return ["_type": "Dictionary", "entries": entries] as [String: Any]
        default:
            var fields: [String: Any] = ["_type": String(reflecting: type(of: value))]
            if mirror.displayStyle == .enum && mirror.children.isEmpty {
                fields["case"] = String(describing: value)
            }
            var current: Mirror? = mirror
            while let part = current {
                for (index, child) in part.children.enumerated() {
                    guard self.remainingValues > 0 else {
                        fields["_omitted"] = "snapshot_limit"
                        return fields
                    }
                    let label = child.label ?? String(index)
                    if ["key", "iv", "aesKey", "aesIv", "encryptionKey", "authKey"].contains(label) {
                        fields[label] = ["_omitted": "cryptographic_material"]
                    } else {
                        fields[label] = self.value(child.value, depth: depth + 1)
                    }
                }
                current = part.superclassMirror
            }
            return fields
        }
    }
}
