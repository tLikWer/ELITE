import Foundation

public enum EliteTextAnimationStyle: Int, CaseIterable {
    case typing, cursor, words, uncover, eraseAndType

    /// Grapheme boundaries keep emoji and combining marks intact. Long drafts
    /// advance in chunks so a single animation cannot generate thousands of edits.
    public func frames(text: String) -> [String] {
        let characters = Array(text)
        guard !characters.isEmpty else { return [] }
        let step = max(1, Int(ceil(Double(characters.count) / 40.0)))
        let positions = Array(stride(from: step, to: characters.count, by: step)) + [characters.count]
        var frames: [String] = []
        switch self {
        case .typing:
            frames = positions.map { String(characters.prefix($0)) }
        case .cursor:
            frames = ["▒"]
            for count in positions {
                let prefix = String(characters.prefix(count))
                frames.append(prefix)
                if count < characters.count { frames.append(prefix + "▒") }
            }
        case .words:
            let boundaries = characters.indices.filter { characters[$0].isWhitespace }.map { $0 + 1 } + [characters.count]
            let wordStep = max(1, Int(ceil(Double(boundaries.count) / 40.0)))
            frames = stride(from: 0, to: boundaries.count, by: wordStep).map { String(characters.prefix(boundaries[$0])) }
        case .uncover:
            frames = positions.map { String(characters.prefix($0)) + String(repeating: "░", count: min(20, characters.count - $0)) }
        case .eraseAndType:
            let reveal = positions.map { String(characters.prefix($0)) }
            frames = reveal + Array(reveal.reversed().dropFirst()) + reveal
        }
        frames.append(text)
        var previous: String?
        frames = frames.filter { frame in
            guard !frame.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, frame != previous else { return false }
            previous = frame
            return true
        }
        // Even a one-letter draft starts hidden; never reveal the entire draft
        // in the initial send or its notification before the animation starts.
        if frames.first == text {
            if let first = characters.firstIndex(where: { !$0.isWhitespace }), first + 1 < characters.count {
                frames.insert(String(characters.prefix(first + 1)), at: 0)
            } else {
                frames.insert(text == "▒" ? "░" : "▒", at: 0)
            }
        }
        return frames
    }
}

/// Requests stay ordered. If a request is slow, skip stale intermediate frames
/// instead of adding a complete network round trip to every configured interval.
public enum EliteTextSequenceTimeline {
    public static func next(completedIndex: Int, frameCount: Int, elapsed: Double, intervalMilliseconds: Int) -> (index: Int, delay: Double)? {
        guard completedIndex + 1 < frameCount else { return nil }
        let interval = Double(max(0, intervalMilliseconds)) / 1000.0
        guard interval > 0 else { return (completedIndex + 1, 0) }
        let elapsed = elapsed.isFinite ? max(0, elapsed) : 0
        let due = Int(min(Double(frameCount - 1), floor(elapsed / interval)))
        let index = min(frameCount - 1, max(completedIndex + 1, due))
        return (index, max(0, Double(index) * interval - elapsed))
    }
}

public struct EliteTextSequenceConfiguration {
    static func messageTextError(for text: String) -> String? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Add message text" }
        if text.utf16.count > 4096 { return "This message is too long. Shorten the text before sending." }
        return nil
    }

    public let count: Int
    public let intervalMilliseconds: Int
    public let animation: EliteTextAnimationStyle?
    public init(count: Int, intervalMilliseconds: Int, animation: EliteTextAnimationStyle?) {
        self.count = min(animation == nil ? 100 : 5, max(1, count))
        self.intervalMilliseconds = min(5000, max(0, intervalMilliseconds))
        self.animation = animation
    }
}
