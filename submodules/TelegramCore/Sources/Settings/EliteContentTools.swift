import Foundation

public enum EliteContentTools {
    public static func links(in text: String) -> [String] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map { (text as NSString).substring(with: $0.range) }
    }
    public static func filterPhrases(_ source: String) -> [String] {
        return Array(source.components(separatedBy: .newlines).map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256)) }.filter { !$0.isEmpty }.prefix(100))
    }

    public static func matches(_ text: String, phrases: [String]) -> Bool {
        guard !text.isEmpty else { return false }
        return phrases.contains { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    public static func cleanURL(_ original: String) -> String {
        guard var url = URLComponents(string: original), let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https", let host = url.host?.lowercased(),
            url.user == nil, url.password == nil, let query = url.percentEncodedQuery else { return original }
        // Never rewrite Telegram login/deep links or signed/authenticated URLs.
        if ["t.me", "telegram.me", "telegram.dog"].contains(host) { return original }
        let parts = query.components(separatedBy: "&")
        let names = parts.map { ($0.components(separatedBy: "=").first?.removingPercentEncoding ?? "").lowercased() }
        let sensitive: Set<String> = ["sig", "signature", "token", "access_token", "auth", "authorization", "code", "key", "hash", "hmac", "policy", "expires"]
        if names.contains(where: { sensitive.contains($0) || $0.hasPrefix("x-amz-") || $0.hasPrefix("x-goog-") || $0.hasPrefix("oauth") }) { return original }
        let trackers: Set<String> = ["fbclid", "gclid", "dclid", "msclkid", "yclid", "igshid", "mc_cid", "mc_eid", "_openstat"]
        let filtered = zip(parts, names).filter { _, name in
            if name.hasPrefix("utm_") || trackers.contains(name) { return false }
            if name == "si" && (host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com")) { return false }
            return true
        }.map { $0.0 }
        guard filtered.count != parts.count else { return original }
        url.percentEncodedQuery = filtered.isEmpty ? nil : filtered.joined(separator: "&")
        return url.string ?? original
    }

    public static func cleanLinks(in text: String) -> String {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return text }
        let result = NSMutableString(string: text)
        for match in detector.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).reversed() {
            let original = (text as NSString).substring(with: match.range)
            result.replaceCharacters(in: match.range, with: cleanURL(original))
        }
        return result as String
    }
}
