import Foundation

/// An account-bound reference to existing Telegram data, never a path, URL or serialized media.
/// The Telegram adapter must revalidate the source and its current restrictions when resolving it.
public struct EAMediaToken: Codable, Equatable {
    public enum Source: String, Codable { case message, profilePhoto }
    public let version: Int
    public let accountId: String
    public let source: Source
    public let peerId: Int64
    public let messageNamespace: Int32?
    public let messageId: Int32?
    public let mediaIndex: Int?
    public let mediaNamespace: Int32?
    public let mediaId: Int64?
    public let resourceId: String?

    public init(accountId: String, peerId: Int64, messageNamespace: Int32, messageId: Int32, mediaIndex: Int, mediaNamespace: Int32, mediaId: Int64) {
        self.version = 1; self.accountId = accountId; self.source = .message; self.peerId = peerId
        self.messageNamespace = messageNamespace; self.messageId = messageId; self.mediaIndex = mediaIndex
        self.mediaNamespace = mediaNamespace; self.mediaId = mediaId; self.resourceId = nil
    }
    public init(accountId: String, peerId: Int64, profilePhotoResourceId: String) {
        self.version = 1; self.accountId = accountId; self.source = .profilePhoto; self.peerId = peerId
        self.messageNamespace = nil; self.messageId = nil; self.mediaIndex = nil
        self.mediaNamespace = nil; self.mediaId = nil; self.resourceId = profilePhotoResourceId
    }
    public func value() throws -> EAValue {
        try self.validate(accountId: self.accountId)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return .reference(type: .media, id: "elite-media-v1:" + (try encoder.encode(self)).base64EncodedString())
    }
    public static func decode(_ value: EAValue, accountId: String) throws -> EAMediaToken {
        guard case let .reference(type, id) = value, type == .media, id.hasPrefix("elite-media-v1:"), id.utf8.count <= 8192,
              let data = Data(base64Encoded: String(id.dropFirst("elite-media-v1:".count))) else { throw EAError.invalid("Choose message media or a profile photo") }
        let token: EAMediaToken
        do { token = try JSONDecoder().decode(EAMediaToken.self, from: data) }
        catch { throw EAError.invalid("This media reference is invalid") }
        try token.validate(accountId: accountId)
        return token
    }
    private func validate(accountId: String) throws {
        guard self.version == 1, !accountId.isEmpty, self.accountId == accountId else { throw EAError.invalid("This media belongs to another account or an unsupported version") }
        switch self.source {
        case .message:
            guard let namespace = self.messageNamespace, namespace >= 0, let id = self.messageId, id > 0,
                  let index = self.mediaIndex, index >= 0, index < 1000, self.mediaNamespace != nil,
                  self.mediaId != nil, self.resourceId == nil else { throw EAError.invalid("This message media reference is invalid") }
        case .profilePhoto:
            guard let resource = self.resourceId, !resource.isEmpty, resource.utf8.count <= 2048,
                  self.messageNamespace == nil, self.messageId == nil, self.mediaIndex == nil,
                  self.mediaNamespace == nil, self.mediaId == nil else { throw EAError.invalid("This profile photo reference is invalid") }
        }
    }
}
