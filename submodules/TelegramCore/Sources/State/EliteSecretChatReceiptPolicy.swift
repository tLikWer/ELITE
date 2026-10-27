import Foundation

/// A legacy layer-8 receipt has no encrypted sequence slot and no protocol noop.
/// It must be removed locally. Modern receipts keep their slot using a noop at
/// the same layer, never by inventing a newer protocol version or force-casting.
func eliteSecretChatNoopLayer(_ layer: SecretChatLayer) -> SecretChatSequenceBasedLayer? {
    switch layer {
    case .layer8:
        return nil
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
