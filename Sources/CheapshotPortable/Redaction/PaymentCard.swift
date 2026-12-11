import Foundation

/// Payment card detection for the `CARD` rule (CHE-809).
///
/// Luhn alone accepts roughly 1 in 10 random 13-to-19-digit numbers, so numeric product IDs in
/// URLs (such as AliExpress `/item/1005006824910352.html` or `/item/3256806123456789.html`) and
/// millisecond/microsecond timestamps were falsely masked as `[CARD]`.
///
/// Two checks tighten the rule while keeping every real card the Luhn rule masked before:
/// 1. ``Validators/paymentCard(_:)`` drops unspaced runs that start with `0`, or with `1` at any
///    length but 15 (UATP). Epoch timestamps, snowflakes and AliExpress `100500...` item IDs all
///    start with `1`; no 13, 14, 16, 17, 18 or 19 digit card network uses a leading `0` or `1`.
///    Grouped numbers (`4111 1111 1111 1111`) keep the plain Luhn check.
/// 2. An **unspaced** digit run (`\d{13,19}`) is skipped as a resource ID only inside an
///    `http(s)` URL, a scheme-less web URL or a request path, before any `?` or `#`, when the
///    segment right before it names a shop product (`/item/<digits>`, `/products/<digits>`,
///    with or without a web document extension: `/item/<digits>.html`,
///    `/product/wireless-mouse-<digits>.html`), and nothing in the host, the path or the 32
///    characters before the URL names a card or a payment (`card`, `pay`, `checkout`, `charge`,
///    `billing`, `wallet`, ...). Anywhere else the number is masked. Grouped card numbers,
///    query and fragment values, and bare numbers are never skipped.
///
/// The URL check looks at most ``maxLookBehind`` UTF-16 units back from each digit run, so a
/// line holding thousands of numbers costs linear time; a URL prefix longer than that is not
/// read and the number is masked (fails closed).
public enum PaymentCard {
    /// Kept as the `CARD` rule's `pattern` (including `\b`, so ``Redactor``'s format-spaced view
    /// for CHE-625 still runs on it).
    public static let referencePattern = #"\b\d(?:[ \-]?\d){12,18}\b"#

    private static let candidateRegex = try! NSRegularExpression(pattern: referencePattern, options: [])

    /// How far back from a digit run the URL check reads. A product URL's scheme, host and path
    /// before the ID fit well inside this; a longer prefix is not read and the run is masked.
    static let maxLookBehind = 256

    /// Web document extensions that follow a numeric resource ID in a URL or DevTools Name column.
    private static let webExtensions: Set<String> = [
        "html", "htm", "shtml", "php", "aspx", "asp", "jsp", "cfm",
    ]

    /// Lowercased substrings that mark a host or path as card or payment related: a digit run
    /// in such a URL is always masked. Matching by substring (`paypal`, `credit-cards`,
    /// `checkout.stripe.com`) leans towards masking.
    private static let cardCueSubstrings: [String] = [
        "card", "pay", "checkout", "charge", "billing", "bill", "wallet", "credit", "debit",
        "visa", "mastercard", "amex", "discover", "stripe", "braintree", "adyen", "square",
        "token", "vault", "pan", "cvv", "cvc",
    ]

    /// Product path segments that hold 13-to-19-digit numeric item IDs (AliExpress
    /// `/item/4000123456789017.html`, `/products/<id>`, Amazon-style `/dp/`, `/gp/`). Only the
    /// segment right before the digits counts. Kept to shop product paths on purpose: chat,
    /// media and post IDs (`/messages/`, `/photos/`, `/status/`) are masked like any number.
    private static let resourcePathSegments: Set<String> = [
        "item", "items", "product", "products", "dp", "gp", "sku",
    ]

    /// How far before the URL token the card-cue check reads (`card number /item/<digits>`).
    static let cueWindow = 32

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

    /// True when the unspaced digit run `[r.location, NSMaxRange(r))` sits as a numeric resource
    /// ID in the path of a URL or request path (`https://aliexpress.us/item/<digits>.html`,
    /// `/item/<digits>`) with no card or payment cue in front of it. Reads at
    /// most ``maxLookBehind`` units back and a few units forward, so each call is O(1) in the
    /// line length.
    static func isURLPathResourceID(_ u: [UInt16], range r: NSRange) -> Bool {
        let start = r.location
        let end = NSMaxRange(r)

        // Cheap shape test first: the run must follow `/`, start a token, or follow a slug `-`,
        // and either a web extension follows or a `/` comes right before it.
        let precededBySlash = start > 0 && u[start - 1] == 0x2F // /
        let extEnd = webExtensionEnd(u, after: end)
        guard precededBySlash || extEnd != nil else { return false }

        // Find the enclosing token start within the look-behind window. A token that runs past
        // the window is not read: mask (fail closed).
        let floor = max(0, start - maxLookBehind)
        var tokStart = start
        while tokStart > floor, !isTokenBreak(u[tokStart - 1]) { tokStart -= 1 }
        if tokStart == floor, floor > 0, !isTokenBreak(u[floor - 1]) { return false }

        // Never inside a query string or fragment (`?card=<digits>`, `#<digits>`).
        var lastSlash = -1
        for i in tokStart..<start {
            let c = u[i]
            if c == 0x3F || c == 0x23 { return false } // ? #
            if c == 0x2F { lastSlash = i }
        }

        // No card or payment cue anywhere in the scheme, host or path before the digits, or in
        // the few characters before the URL (`card number /item/<digits>`, `my card: https://...`).
        let prefix = String(decoding: u[tokStart..<start], as: UTF16.self).lowercased()
        let before = String(decoding: u[max(0, tokStart - cueWindow)..<tokStart], as: UTF16.self).lowercased()
        for cue in cardCueSubstrings where prefix.contains(cue) || before.contains(cue) { return false }
        // A path in front of the digits must belong to a web URL (`http(s)://` or a scheme-less
        // host) or a request path (leading `/`): `photos/<digits>` in prose, `file://` and
        // `s3://` paths are not one, so they mask.
        let isURLOrRequestPath = prefix.hasPrefix("http://") || prefix.hasPrefix("https://")
            || prefix.hasPrefix("/") || startsWithDomainPath(prefix)

        guard isURLOrRequestPath, lastSlash >= tokStart else { return false }
        if let extEnd {
            // `<digits>.html`: right after `/` or a slugged segment
            // (`/product/wireless-mouse-<digits>.html`) inside a URL path. A bare
            // `<digits>.html` with no URL in front masks.
            guard endsSegment(u, at: extEnd) else { return false }
            guard precededBySlash || u[start - 1] == 0x2D || u[start - 1] == 0x5F else { return false } // - _
        } else {
            // `/<resource>/<digits>`: the segment must end cleanly (end of token, `/`, `?`, `#`,
            // or a sentence period).
            guard precededBySlash, endsSegment(u, at: end) else { return false }
        }
        // Either way the path segment right before the one holding the digits must name a shop
        // product (`/item/<digits>.html`, `/product/wireless-mouse-<digits>.html`):
        // `/messages/<digits>.html` and `example.com/<digits>.php` mask.
        var segStart = lastSlash
        while segStart > tokStart, u[segStart - 1] != 0x2F { segStart -= 1 }
        guard segStart > tokStart else { return false } // a host, not a path segment
        let segment = String(decoding: u[segStart..<lastSlash], as: UTF16.self).lowercased()
        return resourcePathSegments.contains(segment)
    }

    /// End offset of a web document extension (`.html`, `.php`, ...) starting at `end`, or nil.
    /// Reads at most 8 units.
    private static func webExtensionEnd(_ u: [UInt16], after end: Int) -> Int? {
        let n = u.count
        guard end < n, u[end] == 0x2E else { return nil } // .
        var e = end + 1
        while e < n, e - end <= 6, isASCIILetter(u[e]) { e += 1 }
        guard e > end + 1, e < n ? !isASCIILetter(u[e]) : true else { return nil }
        let ext = String(decoding: u[(end + 1)..<e], as: UTF16.self).lowercased()
        return webExtensions.contains(ext) ? e : nil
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

    /// True when a path segment ends at `i`: end of text, a token break, `/`, `?`, `#`, or a
    /// sentence period that ends the token.
    private static func endsSegment(_ u: [UInt16], at i: Int) -> Bool {
        let n = u.count
        if i == n || isTokenBreak(u[i]) || isPathEndDelimiter(u[i]) { return true }
        return u[i] == 0x2E && (i + 1 == n || isTokenBreak(u[i + 1]))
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
             0x2C, 0x3B, 0x7C:                                    // , ; |
            return true
        default:
            if c < 0x80 { return false }
            guard let s = Unicode.Scalar(c) else { return false }
            return s.properties.isWhitespace
        }
    }
}
