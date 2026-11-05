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
            frames = positions.reversed().dropFirst().map { String(characters.prefix($0)) }
            frames += positions.map { String(characters.prefix($0)) }
        }
        frames.append(text)
        var previous = text // The first real send contains the complete draft.
        return frames.filter { frame in
            guard !frame.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, frame != previous else { return false }
            previous = frame
            return true
        }
    }
}

public struct EliteTextSequenceConfiguration {
    public let count: Int
    public let intervalMilliseconds: Int
    public let animation: EliteTextAnimationStyle?
    public init(count: Int, intervalMilliseconds: Int, animation: EliteTextAnimationStyle?) {
        self.count = min(animation == nil ? 100 : 5, max(1, count))
        self.intervalMilliseconds = min(5000, max(0, intervalMilliseconds))
        self.animation = animation
    }
}
