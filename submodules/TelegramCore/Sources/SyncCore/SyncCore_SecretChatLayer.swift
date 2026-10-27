import Foundation

// Kept independent of Postbox so protocol-layer conversions can be typechecked
// with the actual production types in the fast pre-build tests.
public enum SecretChatLayer: Int32 {
    case layer8 = 8
    case layer46 = 46
    case layer73 = 73
    case layer101 = 101
    case layer144 = 144
}

public enum SecretChatSequenceBasedLayer: Int32 {
    case layer46 = 46
    case layer73 = 73
    case layer101 = 101
    case layer144 = 144

    public var secretChatLayer: SecretChatLayer {
        switch self {
        case .layer46:
            return .layer46
        case .layer73:
            return .layer73
        case .layer101:
            return .layer101
        case .layer144:
            return .layer144
        }
    }
}
