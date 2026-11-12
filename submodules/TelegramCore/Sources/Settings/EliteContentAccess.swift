import Foundation

/// Local presentation/export policy. Telegram's stored flags and server permissions stay intact.
public enum EliteContentAccess {
    public static func restrictsCopying(_ requested: Bool) -> Bool {
        return false
    }
}
