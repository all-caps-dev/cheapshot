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
    /// 3. Wide gaps between the groups and the expiry date right after the card, or the
    ///    security code and then the expiry date (`4111  1111  1111  1111  12/27`), as a card
    ///    form reads in a screenshot when it is read as one line (``besideWide(_:)``). Reading 2 stops at any number beside the card and reading 1
    ///    starts from candidates, which take single separators only, so neither read this.
    /// All three ask for more than the checksum, since they read where the plain rule found
    /// nothing: the groups must be one of ``groupings`` (or one unspaced run), and the first
    /// digit 2 to 6, where every card network's numbers start.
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
        out.sort { $0.location < $1.location }
        let beside = besideWide(units)
        guard !beside.isEmpty else { return out }
        // Both lists run left to right. A card found twice is one hit.
        var merged: [NSRange] = []
        for r in (out + beside).sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, r.location < NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, r)
            } else {
                merged.append(r)
            }
        }
        return merged
    }

    /// Swift: reading 3 of ``lateRanges(in:)``. A card whose groups are one of ``groupings``
    /// with one to three spaces between them and at least one gap of two or more, that starts
    /// a run of numbers (no digit right before it, none one to three spaces before it, and
    /// not the tail of a date, a decimal or a hyphenated number) and has, one to three spaces
    /// after it, what a card form sets beside a card number
    /// (``shortNumberAfter(_:_:lastGroup:)``): the expiry date, or the security code and then
    /// the expiry date. The start is fixed, so a row of figures gets one try per grouping at
    /// its first figure and none from its middle, and without a month and a year after its
    /// first four figures it gets none. What is left: a row of exactly such figures that pass
    /// the checksum, start with 2 to 6 and are followed by a month and a year
    /// (`2023  2024  2025  2026  12/27`) is read as a card.
    private static func besideWide(_ u: [UInt16]) -> [NSRange] {
        func isDigit(_ k: Int) -> Bool { k >= 0 && k < u.count && u[k] >= 0x30 && u[k] <= 0x39 }
        func isSpace(_ k: Int) -> Bool { k >= 0 && k < u.count && u[k] == 0x20 }
        var out: [NSRange] = []
        var i = 0
        while i < u.count {
            guard isDigit(i) else { i += 1; continue }
            // `i` starts a run of digits. Before it: no digit, and none within three spaces.
            var b = i - 1, spaces = 0
            while spaces < 3, isSpace(b) { b -= 1; spaces += 1 }
            var numberBefore = spaces > 0 && isDigit(b)
            // `12/2026`, `3.4111`, `1-4111`, `2025–2026`: the first group is the end of another figure.
            if spaces == 0, b >= 1, [0x2E, 0x2C, 0x3A, 0x2F, 0x2D, 0x2013].contains(u[b]), isDigit(b - 1) { numberBefore = true }
            // The groups from here: runs of digits with one to three spaces between them, as
            // many as the longest grouping has.
            var groups: [(start: Int, end: Int)] = []
            var k = i
            var wide: [Bool] = []   // wide[n]: two or more spaces before group n
            while groups.count < 5 {
                var e = k
                while isDigit(e), e - k <= 6 { e += 1 }
                groups.append((k, e))
                var g = e
                while g - e < 3, isSpace(g) { g += 1 }
                guard g > e, isDigit(g) else { break }
                wide.append(g - e >= 2)
                k = g
            }
            var hit: NSRange?
            if !numberBefore {
                for shape in groupings where shape.count <= groups.count {
                    let part = groups[..<shape.count]
                    guard zip(part, shape).allSatisfy({ $0.end - $0.start == $1 }),
                          wide[..<(shape.count - 1)].contains(true),
                          shortNumberAfter(u, part.last!.end, lastGroup: shape.last!),
                          isCard(part.flatMap { u[$0.start..<$0.end] }) else { continue }
                    hit = NSRange(location: i, length: part.last!.end - i)
                    break
                }
            }
            if let hit { out.append(hit); i = NSMaxRange(hit) } else { i = groups[0].end }
            // Past the rest of this run of digits, so a run longer than a group is read once.
            while isDigit(i) { i += 1 }
        }
        return out
    }

    /// True when, one to three spaces after `end`, a card form's expiry date follows, or its
    /// security code and then the expiry date:
    /// - the expiry date (``expiryDate(_:at:)``): a month, `/`, and a year of two or four digits
    ///   (`12/27`, `12 / 2027`);
    /// - the security code: three digits, or four after a group of five (only the 4-6-5 cards
    ///   carry a four-digit code), and it counts only with the expiry date one to three spaces
    ///   after it.
    /// A bare three-digit number after four figures is not enough: a row of a table ends that
    /// way too often.
    private static func shortNumberAfter(_ u: [UInt16], _ end: Int, lastGroup: Int) -> Bool {
        func isDigit(_ k: Int) -> Bool { k < u.count && u[k] >= 0x30 && u[k] <= 0x39 }
        func spaces(from k: Int) -> Int { var e = k; while e - k < 3, e < u.count, u[e] == 0x20 { e += 1 }; return e }
        let start = spaces(from: end)
        guard start > end, isDigit(start) else { return false }
        if expiryDate(u, at: start) { return true }
        var e = start
        while isDigit(e), e - start <= 4 { e += 1 }
        guard e - start == 3 || (e - start == 4 && lastGroup == 5) else { return false }
        let next = spaces(from: e)
        return next > e && expiryDate(u, at: next)
    }

    /// True when an expiry date starts at `start`: a month (`1` to `12`, `01` to `09`), `/` with
    /// up to three spaces on either side, and a year of two digits or of four from 2000 to 2099,
    /// that is not the start of a longer figure or of an amount with a unit (no digit after it,
    /// none after one of `.,:-`, and no letter or `%`: `1/1000`, `8/16GB` and `3/10%` are not
    /// expiry dates). A day and a year (`12/27/2026`) read the same way: a date beside a card.
    private static func expiryDate(_ u: [UInt16], at start: Int) -> Bool {
        func isDigit(_ k: Int) -> Bool { k < u.count && u[k] >= 0x30 && u[k] <= 0x39 }
        func spaces(from k: Int) -> Int { var e = k; while e - k < 3, e < u.count, u[e] == 0x20 { e += 1 }; return e }
        var e = start
        while isDigit(e), e - start <= 2 { e += 1 }
        guard e - start == 1 || e - start == 2 else { return false }
        let month = u[start..<e].reduce(0) { $0 * 10 + Int($1) - 0x30 }
        let slash = spaces(from: e)
        guard (1...12).contains(month), slash < u.count, u[slash] == 0x2F else { return false }
        let year = spaces(from: slash + 1)
        var y = year
        while isDigit(y), y - year <= 4 { y += 1 }
        guard y - year == 2 || y - year == 4 else { return false }
        if y - year == 4, u[year] != 0x32 || u[year + 1] != 0x30 { return false }
        if y + 1 < u.count, [0x2E, 0x2C, 0x3A, 0x2D].contains(u[y]), isDigit(y + 1) { return false }
        if y < u.count, isASCIILetter(u[y]) || u[y] == 0x25 { return false }
        return true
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
