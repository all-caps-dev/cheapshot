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

    // MARK: late hits

    /// How a card number is grouped in print: 4-4-4-4 (16 digits), 4-6-5 (American Express),
    /// 4-6-4 (Diners Club) and 4-4-4-4-3 (19 digits).
    static let groupings: [[Int]] = [[4, 4, 4, 4, 3], [4, 4, 4, 4], [4, 6, 5], [4, 6, 4]]

    /// A grouped card with dots between its groups, or with two or three spaces in at least one
    /// gap (OCR widens gaps). Not next to another number: no digit, and no digit and separator,
    /// on either side, so a dotted version or a row of figures is never read from its middle.
    private static let wideRegex: NSRegularExpression = {
        func shape(_ g: [Int], _ sep: String) -> String {
            g.map { #"\d{\#($0)}"# }.joined(separator: sep)
        }
        let dotted = groupings.map { shape($0, #"\."#) }.joined(separator: "|")
        let spaced = groupings.map { shape($0, "[ ]{1,3}") }.joined(separator: "|")
        return try! NSRegularExpression(
            pattern: #"(?<![\d.])(?:"# + dotted + #")(?!\d|\.\d)|(?<!\d)(?<!\d[ ]{1,3})(?:"# + spaced + #")(?![ ]{0,3}\d)"#)
    }()

    /// CARD's late hits (``Rule/lateMatcher``): card numbers the rule's own reading
    /// (``ranges(in:)``) does not take. Every rule reads the text it read before, and these go
    /// in at the end, so they only turn more of the text into a token.
    /// 1. A grouped card with a short number beside it (`4111 1111 1111 1111 12/27`, an expiry;
    ///    `... 123`, a security code; `12 4111 ...`). The candidate takes the extra digits, the
    ///    checksum fails, and the number stayed. Read here only from inside a candidate the
    ///    checksum refused. A card that starts inside one and ends past it is read too
    ///    (`2026-12-22 4111 1111 1111 1111`, `Order 5521 4111 1111 1111 1111`: the candidate is
    ///    cut at 19 digits), but only when the card's last group is the last of the whole run
    ///    of digits, so a long row of four-digit figures gets one more try at its end and no
    ///    more.
    /// 2. Dots or wide gaps between the groups (`4111.1111.1111.1111`, `4111  1111  1111  1111`).
    /// Both ask for more than the checksum, since they read where the plain rule found nothing:
    /// the groups must be one of ``groupings`` (or one unspaced run), and the first digit 2 to 6,
    /// where every card network's numbers start.
    public static func lateRanges(in text: String) -> [NSRange] {
        let units = Array(text.utf16)
        guard units.count >= 13 else { return [] }
        let all = NSRange(location: 0, length: units.count)
        var out: [NSRange] = []
        for m in candidateRegex.matches(in: text, range: all) {
            let r = m.range
            let candidate = String(decoding: units[r.location..<NSMaxRange(r)], as: UTF16.self)
            guard !Validators.paymentCard(candidate), candidate.contains(" ") || candidate.contains("-") else { continue }
            // A card that runs past one refused candidate can reach into the next one's digits.
            if let inner = cardInside(units, r), inner.location >= (out.last.map { NSMaxRange($0) } ?? 0) { out.append(inner) }
        }
        let fromCandidates = out
        var next = 0   // the first candidate hit that ends after the wide match being read
        for m in wideRegex.matches(in: text, range: all) {
            let r = m.range
            let run = units[r.location..<NSMaxRange(r)]
            // All single spaces is the plain rule's own shape: it took it or refused it.
            if !run.contains(0x2E), !hasWideGap(run) { continue }
            guard isCard(run.filter { $0 >= 0x30 && $0 <= 0x39 }) else { continue }
            // Both lists run left to right, so one pass finds a wide match that overlaps a hit above.
            while next < fromCandidates.count, NSMaxRange(fromCandidates[next]) <= r.location { next += 1 }
            if next < fromCandidates.count, fromCandidates[next].location < NSMaxRange(r) { continue }
            out.append(r)
        }
        return out.sorted { $0.location < $1.location }
    }

    /// How far past a refused candidate ``cardInside(_:_:)`` reads: the longest grouping
    /// (19 digits and four separators) less the one group it must start with.
    static let reachPastCandidate = 24

    /// Swift: the first card that starts inside the refused candidate `r`: consecutive groups
    /// in one of ``groupings`` with one kind of separator between them, or one unspaced group
    /// of 13 to 19 digits, that passes ``isCard(_:)``. The groups may run past the candidate's
    /// end (it is cut at 19 digits), by at most ``reachPastCandidate`` units, and then only when
    /// no further group of digits follows the card.
    private static func cardInside(_ u: [UInt16], _ r: NSRange) -> NSRange? {
        func isDigit(_ k: Int) -> Bool { k < u.count && u[k] >= 0x30 && u[k] <= 0x39 }
        func isSep(_ k: Int) -> Bool { k < u.count && (u[k] == 0x20 || u[k] == 0x2D) }
        // The groups of digits that follow the candidate, each after one separator.
        let inside = NSMaxRange(r)
        var end = inside
        while end - inside < reachPastCandidate, isSep(end), isDigit(end + 1) {
            end += 1
            while isDigit(end), end - inside < reachPastCandidate + 19 { end += 1 }
        }
        // The groups: (start, end) of each digit run, and the separator before it.
        var groups: [(start: Int, end: Int, sep: UInt16)] = []
        var i = r.location
        while i < end {
            var sep: UInt16 = 0
            if u[i] == 0x20 || u[i] == 0x2D { sep = u[i]; i += 1 }
            var j = i
            while j < end, u[j] != 0x20, u[j] != 0x2D { j += 1 }
            if j > i { groups.append((i, j, sep)) }
            i = j
        }
        for a in groups.indices where groups[a].start < inside {
            for shape in groupings where a + shape.count <= groups.count {
                let part = groups[a..<(a + shape.count)]
                guard zip(part, shape).allSatisfy({ $0.end - $0.start == $1 }),
                      Set(part.dropFirst().map(\.sep)).count == 1 else { continue }
                // Past the candidate: the card must end the run of digits.
                let last = part.last!.end
                if last > inside, isDigit(last) || (isSep(last) && isDigit(last + 1)) { continue }
                let digits = part.flatMap { u[$0.start..<$0.end] }
                if isCard(digits) { return NSRange(location: part.first!.start, length: last - part.first!.start) }
            }
            let g = groups[a]
            if (13...19).contains(g.end - g.start), isCard(Array(u[g.start..<g.end])),
               !isURLPathResourceID(u, range: NSRange(location: g.start, length: g.end - g.start)) {
                return NSRange(location: g.start, length: g.end - g.start)
            }
        }
        return nil
    }

    /// The late hits' test for a run of digits: the first is 2 to 6, and the number passes
    /// ``Validators/paymentCard(_:)`` (the checksum, and for an unspaced run its length rules).
    private static func isCard(_ digits: [UInt16]) -> Bool {
        guard let first = digits.first, first >= 0x32, first <= 0x36 else { return false }
        return Validators.paymentCard(String(decoding: digits, as: UTF16.self))
    }

    private static func hasWideGap(_ run: ArraySlice<UInt16>) -> Bool {
        var k = run.startIndex
        while k + 1 < run.endIndex {
            if run[k] == 0x20, run[k + 1] == 0x20 { return true }
            k += 1
        }
        return false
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
