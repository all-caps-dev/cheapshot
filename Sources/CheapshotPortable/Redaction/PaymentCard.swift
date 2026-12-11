import Foundation

/// Payment card detection for the `CARD` rule (CHE-809).
///
/// Luhn alone accepts roughly 1 in 10 random 13-to-19-digit numbers, so numeric product IDs in
/// URLs (such as AliExpress `/item/1005006824910352.html` or `/item/3256806123456789.html`) and
/// millisecond/microsecond timestamps were falsely masked as `[CARD]`.
///
/// Two checks tighten the rule without weakening real card detection:
/// 1. ``Validators/paymentCard(_:)`` requires both the Luhn checksum and a known payment-card
///    IIN/BIN prefix and length (Visa, Mastercard, Amex, Discover, Diners Club, JCB, UnionPay,
///    Maestro, Mir, RuPay, Troy, Verve, InterPayment, InstaPayment, Uzcard, Humocard).
/// 2. For an **unspaced** contiguous digit run (`\d{13,19}`), a candidate sitting directly as a
///    resource ID inside a URL path or web page filename (`/item/<digits>.html`,
///    `https://.../products/<digits>`, `<digits>.html`) is skipped unless the preceding path
///    segment names a card (`card`, `cards`, `cc`, `pan`, `credit`, `debit`, etc.). Grouped card
///    numbers (`4111 1111 1111 1111`, `4111-1111-1111-1111`), query parameters
///    (`?card=4111111111111111`), and bare numbers outside URL paths are never skipped.
public enum PaymentCard {
    /// Kept as the `CARD` rule's `pattern` (including `\b`, so ``Redactor``'s format-spaced view
    /// for CHE-625 still runs on it).
    public static let referencePattern = #"\b\d(?:[ \-]?\d){12,18}\b"#

    private static let candidateRegex = try! NSRegularExpression(pattern: referencePattern, options: [])

    /// Web document extensions that follow a numeric resource ID in a URL or DevTools Name column.
    private static let webExtensions: Set<String> = [
        "html", "htm", "shtml", "php", "aspx", "asp", "jsp", "cfm",
    ]

    /// Path segments that explicitly name a payment card resource: never skip a card after these.
    private static let cardPathCues: Set<String> = [
        "card", "cards", "cc", "pan", "credit", "creditcard", "credit-card", "credit_card",
        "debit", "debitcard", "debit-card", "debit_card", "visa", "mastercard", "amex",
        "discover", "billing", "payment", "payments",
    ]

    /// Non-card resource path segments that commonly hold 13-to-19-digit numeric IDs even without
    /// a scheme on the line (for example `/item/4000123456789012` in a log or DevTools).
    private static let resourcePathSegments: Set<String> = [
        "item", "items", "product", "products", "dp", "gp", "p", "pd", "sku", "listing",
        "listings", "goods", "offer", "offers", "article", "articles", "post", "posts",
        "status", "statuses", "video", "videos", "watch", "order", "orders", "ticket",
        "tickets", "issue", "issues", "channel", "channels", "guild", "guilds", "message",
        "messages", "attachment", "attachments", "photo", "photos", "image", "images",
        "file", "files", "doc", "docs", "page", "pages", "id", "i",
    ]

    /// UTF-16 ranges of payment card numbers in `text`, left to right, non-overlapping.
    public static func ranges(in text: String) -> [NSRange] {
        let units = Array(text.utf16)
        guard units.count >= 13 else { return [] }
        let all = NSRange(location: 0, length: units.count)
        let matches = candidateRegex.matches(in: text, range: all)
        guard !matches.isEmpty else { return [] }
        var out: [NSRange] = []
        for m in matches {
            let r = m.range
            let candidate = String(decoding: units[r.location..<NSMaxRange(r)], as: UTF16.self)
            guard Validators.paymentCard(candidate) else { continue }
            if !candidate.contains(" "), !candidate.contains("-"),
               isURLPathResourceID(units, range: r) {
                continue
            }
            out.append(r)
        }
        return out
    }

    /// True when an unspaced digit run `[r.location, NSMaxRange(r))` sits as a numeric resource ID
    /// inside a URL path or web-page filename (e.g. `https://aliexpress.us/item/<digits>.html`,
    /// `/item/<digits>.html`, `<digits>.html`), and is not preceded by a card path cue.
    static func isURLPathResourceID(_ u: [UInt16], range r: NSRange) -> Bool {
        let start = r.location
        let end = NSMaxRange(r)
        let n = u.count

        // Find the enclosing whitespace-free token [tokStart, tokEnd).
        var tokStart = start
        while tokStart > 0, !isTokenBreak(u[tokStart - 1]) { tokStart -= 1 }
        var tokEnd = end
        while tokEnd < n, !isTokenBreak(u[tokEnd]) { tokEnd += 1 }

        // If preceded by `/`, inspect the immediately preceding path segment.
        let precededBySlash = start > tokStart && u[start - 1] == 0x2F // /
        let prevSegment: String?
        if precededBySlash {
            var segStart = start - 1
            while segStart > tokStart, u[segStart - 1] != 0x2F { segStart -= 1 }
            let seg = String(decoding: u[segStart..<(start - 1)], as: UTF16.self).lowercased()
            prevSegment = seg
            if cardPathCues.contains(seg) { return false }
        } else {
            prevSegment = nil
        }

        // Case 1: immediately followed by a web document extension (`.html`, `.htm`, `.php`, ...),
        // either at a path segment (`/item/<digits>.html`) or standalone (`<digits>.html` in a
        // DevTools Network tab).
        if end < tokEnd, u[end] == 0x2E { // .
            var extEnd = end + 1
            while extEnd < tokEnd, isASCIILetter(u[extEnd]) { extEnd += 1 }
            if extEnd > end + 1 {
                let afterExtOK = extEnd == tokEnd || isPathEndDelimiter(u[extEnd])
                if afterExtOK {
                    let ext = String(decoding: u[(end + 1)..<extEnd], as: UTF16.self).lowercased()
                    if webExtensions.contains(ext) {
                        // Allow standalone `<digits>.html`, `/anything/<digits>.html`, or a
                        // slugged path segment `.../slug-<digits>.html` inside a URL path
                        // (never inside a query string `?card=<digits>.html`; card cues after `/`
                        // were already exempted above).
                        if precededBySlash || start == tokStart || isInsideURLPath(u, tokStart: tokStart, start: start) {
                            return true
                        }
                    }
                }
            }
        }

        // Case 2: preceded by `/` and ended cleanly as a path segment (`/`, `?`, `#`, end of token,
        // or a trailing sentence period).
        guard precededBySlash else { return false }
        let segmentEndsCleanly = end == tokEnd || isPathEndDelimiter(u[end])
            || (end + 1 == tokEnd && u[end] == 0x2E)
        guard segmentEndsCleanly else { return false }

        // Inside a URL with a scheme (`https://...`) or scheme-less domain (`aliexpress.us/...`).
        let prefix = String(decoding: u[tokStart..<start], as: UTF16.self)
        if prefix.contains("://") || startsWithDomainPath(prefix) { return true }

        // Or a bare path whose immediately preceding segment names a non-card resource (`/item/...`).
        if let prevSegment, resourcePathSegments.contains(prevSegment) { return true }

        return false
    }

    /// True when `[tokStart, start)` is inside the path component of a URL (contains `/` with no
    /// `?` or `#` between the last `/` and `start`, and starts with a scheme, domain, or `/`).
    private static func isInsideURLPath(_ u: [UInt16], tokStart: Int, start: Int) -> Bool {
        guard start > tokStart else { return false }
        var lastSlash = -1
        for i in tokStart..<start {
            if u[i] == 0x3F || u[i] == 0x23 { return false } // already in query or fragment
            if u[i] == 0x2F { lastSlash = i }
        }
        guard lastSlash >= tokStart else { return false }
        let prefix = String(decoding: u[tokStart..<start], as: UTF16.self)
        return prefix.contains("://") || prefix.hasPrefix("/") || startsWithDomainPath(prefix)
    }

    /// True when `prefix` starts with a scheme-less domain before its first `/` (e.g.
    /// `www.aliexpress.us/item/`, `shop.example.com/p/`).
    private static func startsWithDomainPath(_ prefix: String) -> Bool {
        guard let slash = prefix.firstIndex(of: "/"), slash > prefix.startIndex else { return false }
        let hostPort = prefix[..<slash]
        let host = hostPort.firstIndex(of: ":").map { hostPort[..<$0] } ?? hostPort
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, (2...24).contains(tld.count),
              tld.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
        return labels.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }
    }

    private static func isASCIILetter(_ c: UInt16) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)
    }

    private static func isPathEndDelimiter(_ c: UInt16) -> Bool {
        c == 0x2F || c == 0x3F || c == 0x23 // / ? #
    }

    private static func isTokenBreak(_ c: UInt16) -> Bool {
        switch c {
        case 0x09...0x0D, 0x20,                                   // whitespace
             0x22, 0x27, 0x60,                                    // " ' `
             0x3C, 0x3E,                                          // < >
             0x28, 0x29, 0x5B, 0x5D, 0x7B, 0x7D,                  // ( ) [ ] { }
             0x2C, 0x3B:                                          // , ;
            return true
        default:
            if c < 0x80 { return false }
            guard let s = Unicode.Scalar(c) else { return false }
            return s.properties.isWhitespace
        }
    }
}
