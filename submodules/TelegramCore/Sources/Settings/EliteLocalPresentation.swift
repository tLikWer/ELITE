import Foundation

public enum EliteAvatarPresentationSurface: Equatable {
    case standard
    case chatHeader
}

public struct EliteProfileSnapshot: Codable, Equatable {
    public struct PersonalChannel: Codable, Equatable {
        public let peerId: Int64
        public let title: String
        public let username: String?
        public let subscribers: Int?
        public let postPreview: String?
        public var avatarThumbnail: Data?
        public var avatarInitials: String?
        public var postTimestamp: Int32?

        public init(peerId: Int64, title: String, username: String?, subscribers: Int?, postPreview: String?) {
            self.peerId = peerId
            self.title = title
            self.username = username
            self.subscribers = subscribers
            self.postPreview = postPreview
        }
    }

    public struct Birthday: Codable, Equatable {
        public let day: Int32
        public let month: Int32
        public let year: Int32?

        public init(day: Int32, month: Int32, year: Int32?) {
            self.day = day
            self.month = month
            self.year = year
        }
    }

    public struct BusinessHours: Codable, Equatable {
        public let timezone: String
        public let intervals: [Range<Int>]

        public init(timezone: String, intervals: [Range<Int>]) {
            self.timezone = timezone
            self.intervals = intervals
        }
    }

    public struct HeaderAppearance: Codable, Equatable {
        public let profileColor: Int32?
        public let backgroundEmojiId: Int64?
        public let encodedStatus: Data?

        public init(profileColor: Int32?, backgroundEmojiId: Int64?, encodedStatus: Data?) {
            self.profileColor = profileColor
            self.backgroundEmojiId = backgroundEmojiId
            self.encodedStatus = encodedStatus
        }
    }

    public var headerAppearance: HeaderAppearance?
    public let title: String
    public var username: String?
    public var about: String?
    public var phone: String?
    public let initials: String?
    public let avatarStyle: EliteAvatarStyle?
    public let gradientAnimation: EliteAvatarGradientAnimation?
    public let gifts: [String]
    public var personalChannel: PersonalChannel?
    public var birthday: Birthday?
    public var businessAddress: String?
    public var businessLatitude: Double?
    public var businessLongitude: Double?
    public var businessHours: BusinessHours?
    public var additionalUsernames: [String]?
    public var sourceTestingEnvironment: Bool?
    public let sourceAccountId: Int64?
    public let sourceAccountPeerId: Int64?
    public let sourcePeerId: Int64?
    var imageId: String?

    public init(title: String, username: String? = nil, about: String? = nil, initials: String? = nil, avatarStyle: EliteAvatarStyle? = nil, gradientAnimation: EliteAvatarGradientAnimation? = nil, gifts: [String] = [], sourceAccountId: Int64? = nil, sourceAccountPeerId: Int64? = nil, sourcePeerId: Int64? = nil) {
        self.title = title
        self.username = username
        self.about = about
        self.initials = initials
        self.avatarStyle = avatarStyle
        self.gradientAnimation = gradientAnimation
        self.gifts = gifts
        self.sourceAccountId = sourceAccountId
        self.sourceAccountPeerId = sourceAccountPeerId
        self.sourcePeerId = sourcePeerId
    }
}

/// Device-only presentation. This value is never applied to a Peer or serialized to Telegram.
/// A missing field inherits Telegram's original value (or the existing global Elite avatar style).
public struct EliteLocalPresentationOverride: Codable, Equatable {
    public var version: Int = 1
    public var ghost: Bool?
    public var deletedName: Bool?
    public var warningLabel: String?
    public var preventSending: Bool?
    public var alias: String?
    public var firstName: String?
    public var lastName: String?
    public var initials: String?
    public var avatarTextColor: UInt32?
    public var avatarStyle: EliteAvatarStyle?
    public var gradientAnimation: EliteAvatarGradientAnimation?
    /// Opaque local asset identity; never a URL, Telegram file id or external path.
    public var avatarImageId: String?
    public var pastedProfile: EliteProfileSnapshot?

    var visibleAppearance: Self {
        guard let snapshot = self.pastedProfile else { return self }
        var result = self
        result.alias = snapshot.title
        result.deletedName = false
        result.ghost = false
        result.firstName = snapshot.title
        result.lastName = ""
        result.initials = snapshot.initials ?? snapshot.title.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined()
        var style = snapshot.avatarStyle ?? EliteAvatarStyle()
        style.enabled = true
        style.onlyMissingPhotos = false
        result.avatarStyle = style
        result.avatarTextColor = nil
        result.gradientAnimation = snapshot.gradientAnimation
        result.avatarImageId = snapshot.imageId
        return result
    }

    var imageIds: Set<String> {
        return Set([self.avatarImageId, self.pastedProfile?.imageId].compactMap { $0 })
    }

    public init() {}

    public func inheritingMask(_ defaults: Self) -> Self {
        var result = self
        result.ghost = self.ghost ?? defaults.ghost
        result.deletedName = self.deletedName ?? defaults.deletedName
        result.warningLabel = self.warningLabel ?? defaults.warningLabel
        return result
    }

    public var hasName: Bool { self.deletedName == true || self.alias != nil || self.firstName != nil || self.lastName != nil }

    public func displayTitle(original: String, first: String, last: String, lastNameFirst: Bool = false) -> String {
        if self.deletedName == true { return "Deleted Account" }
        if let alias = self.alias, !alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return alias }
        guard self.firstName != nil || self.lastName != nil else { return original }
        let first = self.firstName ?? first
        let last = self.lastName ?? last
        let parts = lastNameFirst ? [last, first] : [first, last]
        let title = parts.filter { !$0.isEmpty }.joined(separator: " ")
        return title.isEmpty ? original : title
    }

    public func resolvedAvatarStyle(fallback: EliteAvatarStyle, peerId: Int64, hasPhoto: Bool) -> EliteAvatarStyle? {
        var style: EliteAvatarStyle
        if let local = self.avatarStyle {
            style = local
            guard style.enabled, !style.onlyMissingPhotos || !hasPhoto else { return nil }
        } else if self.initials != nil || self.avatarTextColor != nil || self.gradientAnimation != nil || self.avatarImageId != nil {
            style = fallback
            style.enabled = true
        } else {
            guard fallback.applies(to: peerId, hasPhoto: hasPhoto) else { return nil }
            style = fallback
        }
        if let initials = self.initials { style.text = "custom"; style.customText = initials }
        if let color = self.avatarTextColor { style.foreground = color }
        if let gradient = self.gradientAnimation {
            let colors = gradient.resolvedColors
            style.background = colors[0]
            style.secondary = colors[colors.count - 1]
            style.gradient = true
        }
        return style
    }

    /// Builds a rendering value without changing the stored profile. Existing photographs always win.
    public func applyingChatHeaderGradient(_ gradient: EliteAvatarGradientAnimation, fallback: EliteAvatarStyle, hasPhoto: Bool) -> EliteLocalPresentationOverride {
        guard !hasPhoto, self.avatarImageId == nil else { return self }
        var result = self
        var style = result.avatarStyle ?? fallback
        style.enabled = true
        style.onlyMissingPhotos = true
        result.avatarStyle = style
        result.gradientAnimation = gradient
        return result
    }
}

public enum EliteLocalAvatarError: Error {
    case storageUnavailable
    case invalidImage
}

/// Core Animation consumes this descriptor; there is no timer or display-link in TelegramCore.
public struct EliteAvatarGradientAnimation: Codable, Equatable {
    public enum Mode: String, Codable, CaseIterable { case still, shift, rotate, aurora, pulse, rainbow }
    public var mode: Mode
    public var colors: [UInt32]
    public var duration: Double
    public var clockwise: Bool
    public var intensity: Double

    public init(mode: Mode = .still, colors: [UInt32] = [0x2481cc, 0x6a5acd], duration: Double = 8, clockwise: Bool = true, intensity: Double = 0.65) {
        self.mode = mode; self.colors = colors; self.duration = duration
        self.clockwise = clockwise; self.intensity = intensity
    }

    public var resolvedColors: [UInt32] {
        let values = self.colors.prefix(12).map { $0 & 0xffffff }
        if values.isEmpty { return [0x2481cc, 0x6a5acd] }
        return values.count == 1 ? [values[0], values[0]] : values
    }
    public var resolvedDuration: Double { self.duration.isFinite ? min(120, max(1, self.duration)) : 8 }
    public var resolvedIntensity: Double { self.intensity.isFinite ? min(1, max(0, self.intensity)) : 0.65 }

    /// Endpoints in unit coordinates. The first and last sample describe the same frame
    /// at every avatar size. Colors keep their order as light moves across the avatar.
    public func axis(at phase: Double) -> (start: SIMD2<Double>, end: SIMD2<Double>) {
        let progress = phase.isFinite ? phase - floor(phase) : 0
        let angle = progress * 2 * Double.pi * (self.clockwise ? 1 : -1)
        let center = SIMD2<Double>(0.5, 0.5)
        switch self.mode {
        case .still, .pulse:
            return (.zero, SIMD2(repeating: 1))
        case .shift:
            let travel = SIMD2(0.20 * cos(angle), 0.16 * sin(angle)) * self.resolvedIntensity
            let tilt = 0.24 * sin(angle) * self.resolvedIntensity
            let extent = SIMD2(0.42 + tilt, 0.52 - tilt)
            return (center + travel - extent, center + travel + extent)
        case .rotate, .rainbow:
            let extent = SIMD2(cos(angle + .pi / 4), sin(angle + .pi / 4)) * 0.62
            return (self.mode == .rainbow ? center : center - extent, center + extent)
        case .aurora:
            let origin = center + SIMD2(0.39 * cos(angle), 0.31 * sin(angle))
            return (origin, origin + SIMD2(0.68, 0.84))
        }
    }

    public static func preset(_ name: String) -> EliteAvatarGradientAnimation {
        switch name {
        case "aurora": return .init(mode: .aurora, colors: [0x142751, 0x1ae0b7, 0x8958e8], duration: 10)
        case "sunrise": return .init(colors: [0xffbe76, 0xff7979, 0xbe2edd])
        case "midnight": return .init(colors: [0x101c3c, 0x4834d4, 0x130f40])
        case "rainbow": return .init(mode: .rainbow, colors: [0xf65b66, 0xffc857, 0x59cf96, 0x56a8ee, 0x9c72df])
        default: return .init()
        }
    }
}
