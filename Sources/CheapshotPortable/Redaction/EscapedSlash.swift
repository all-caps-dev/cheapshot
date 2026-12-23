import Foundation

/// A second reading for the rules that look for a URL: the text with each JSON-escaped slash
/// (`\/`, as PHP's `json_encode` and others write `/`) read as a plain slash.
///
/// `https:\/\/hooks.slack.com\/services\/...` holds no `://`, so the webhook rules and the
/// URL_CREDS scanner never saw it and the secret in the path, or the password, stayed. This
/// builds that text once per call, only when the text holds a `\/` (one escaped slash is
/// enough: `postgres:\//...`, or a webhook whose path alone is escaped), runs a rule's own
/// reading on it and gives the hits back as ranges in the text as written. They are late hits
/// (``Rule/lateMatcher``), so every rule reads the text it read before and these only add.
public enum EscapedSlash {
    /// Swift: the ranges `read` finds in `text` with every `\/` as `/`, mapped back to `text`.
    /// Empty when `text` holds no `\/`.
    static func ranges(in text: String, _ read: (String) -> [NSRange]) -> [NSRange] {
        let ns = text as NSString
        guard ns.range(of: #"\/"#).location != NSNotFound else { return [] }
        let u = Array(text.utf16)
        var view: [UInt16] = []
        var at: [Int] = []            // at[k]: where view unit k starts in `text`
        view.reserveCapacity(u.count); at.reserveCapacity(u.count + 1)
        var i = 0
        while i < u.count {
            at.append(i)
            if u[i] == 0x5C, i + 1 < u.count, u[i + 1] == 0x2F {
                view.append(0x2F); i += 2
            } else {
                view.append(u[i]); i += 1
            }
        }
        at.append(u.count)
        return read(String(decoding: view, as: UTF16.self)).compactMap { r in
            guard r.location >= 0, r.length > 0, NSMaxRange(r) < at.count else { return nil }
            let start = at[r.location], end = at[NSMaxRange(r)]
            return NSRange(location: start, length: end - start)
        }
    }

    private static let slackWebhook = try! NSRegularExpression(
        pattern: #"https?://hooks\.slack\.com/(?:services|workflows|triggers)/[A-Za-z0-9_\-/]{20,}"#, options: [.caseInsensitive])
    private static let discordWebhook = try! NSRegularExpression(
        pattern: Rule.discordWebhook, options: [.caseInsensitive])

    private static func matches(_ re: NSRegularExpression) -> (String) -> [NSRange] {
        { s in re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).map(\.range) }
    }

    public static func slackWebhookRanges(in text: String) -> [NSRange] { ranges(in: text, matches(slackWebhook)) }
    public static func discordWebhookRanges(in text: String) -> [NSRange] { ranges(in: text, matches(discordWebhook)) }
    /// URL_CREDS over the same text, with its wider host reading too (``URLCreds/wideHostRanges(in:)``).
    public static func urlCredsRanges(in text: String) -> [NSRange] {
        ranges(in: text) { URLCreds.wideHostRanges(in: $0) }
    }
}
