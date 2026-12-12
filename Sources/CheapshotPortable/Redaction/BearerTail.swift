import Foundation

/// Swift: the CHE-475 BEARER matcher. A Bearer token part of which an earlier rule already
/// replaced (`ghp_<36>-tail` reads `[GITHUB_PAT]-tail` by the time BEARER runs) is still one
/// RFC 6750 b64token, so the placeholders in it and the runs glued to them go together.
///
/// A linear scanner, not a regex: a regex for this shape needs a group loop that turns once
/// per placeholder, and ICU pushes a stack frame for each turn even when the loop is
/// possessive. About 100,000 glued placeholders (400 KB) overflowed it, the match failed in
/// silence, and every later CHE-475 token in the document leaked (PR #203 second review).
///
/// Rules, on UTF-16 units:
/// 1. `Bearer` (any case), not glued to an ASCII letter, digit or `_` before it, then one or
///    more spaces or tabs.
/// 2. Then a run of b64token units (letters, digits, `-._~+/`) and placeholders
///    (`[`, an upper-case letter, up to 63 of upper-case letters, digits or `_`, then `]`),
///    then up to 64 `=`. Anything else ends the run.
/// 3. The run holds a placeholder, and either a b64token unit comes before the first
///    placeholder (`Bearer xy-[GITHUB_PAT]`), or a letter or digit comes after it
///    (`Bearer [GITHUB_PAT]-tail`). So a bare placeholder, or one ending a sentence
///    (`Bearer [GITHUB_PAT].`), keeps its specific label, and a lower-case bracketed word
///    (`the bearer [token]x`) is never a placeholder.
///
/// Prose with a placeholder glued to the word after `bearer` (`the bearer of[NOTE] said`) is
/// masked too. That redacts more than needed and leaks nothing.
public enum BearerTail {
    /// The same rules as a regex, documentation only: the rule runs ``ranges(in:)``.
    public static let referencePattern =
        #"\bBearer[ \t]+(?:[A-Za-z0-9._~+/\-]++(?-i:\[[A-Z][A-Z0-9_]{0,63}\])|(?-i:\[[A-Z][A-Z0-9_]{0,63}\])(?:(?-i:\[[A-Z][A-Z0-9_]{0,63}\])|[._~+/\-])*+[A-Za-z0-9])[A-Za-z0-9._~+/\-]*+(?:(?-i:\[[A-Z][A-Z0-9_]{0,63}\])[A-Za-z0-9._~+/\-]*+)*+={0,64}"#

    /// Swift (CHE-605): the plain BEARER rule's match with token characters glued on after its
    /// `=` padding (`Bearer <token>==<tail>`, `Bearer <token>=/<tail>`), whole, from `Bearer`
    /// to the tail's end; only matches that have such a tail. They are the plain BEARER rule's
    /// late hits (``Rule/lateMatcher``). The tail starts right after an `=`, may open with
    /// more `.` or `=`, and must then hold a token character other than `.`, so a sentence's
    /// full stop after the padding (`...Ng==.`) stays text. Its loops are plain greedy
    /// single-class loops: possessive ones kept backtrack frames in ICU and overflowed its
    /// stack on a tail of ~350,000 characters, which turned the whole rule off (Fable review).
    public static func paddedTailRanges(in text: String) -> [NSRange] {
        let ns = text as NSString
        return paddedTail.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .filter { $0.range(at: 1).location != NSNotFound }.map(\.range)
    }

    private static let paddedTail = try! NSRegularExpression(
        pattern: #"\bBearer[ \t]+[A-Za-z0-9._~+/\-]{15}[A-Za-z0-9._~+/\-]+={0,64}(?<==)([.=]*[A-Za-z0-9_~+/\-][A-Za-z0-9._~+/=\-]*)"#,
        options: [.caseInsensitive])

    /// Swift (CHE-626 item 3): the BASIC_AUTH match with token characters glued on after its
    /// `=` padding (`Basic <b64>===<tail>`, `Basic <b64>=/<tail>`, or the tail right after the
    /// value's own padding), whole, from `Basic` to the tail's end; only matches that have such
    /// a tail and whose value the BASIC_AUTH validator accepts (``Validators/basicAuth(_:)``
    /// on the value before the padding), so `Basic training==fun` stays prose. They are
    /// BASIC_AUTH's late hits (``Rule/lateMatcher``): the plain rule ends at `={0,2}` and the
    /// tail showed. The tail is read as ``paddedTailRanges(in:)`` reads Bearer's: right after an
    /// `=`, more `.` or `=`, then a token character other than `.`, then token characters and
    /// `=`, so a full stop after the padding stays text. Plain greedy single-class loops only,
    /// for the same ICU stack reason.
    public static func basicPaddedTailRanges(in text: String) -> [NSRange] {
        let ns = text as NSString
        return basicPaddedTail.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .filter { m in
                let v = m.range(at: 1)
                return v.location != NSNotFound && Validators.basicAuth(ns.substring(with: v))
            }.map(\.range)
    }

    private static let basicPaddedTail = try! NSRegularExpression(
        pattern: #"\bBasic[ \t]+([A-Za-z0-9+/]{6}[A-Za-z0-9+/]*)={0,64}(?<==)([.=]*[A-Za-z0-9_~+/\-][A-Za-z0-9._~+/=\-]*)"#,
        options: [.caseInsensitive])

    /// Read encoded padding before the source pass replaces the credential and loses its cue.
    /// Each spelling occupies the same UTF-16 range in both readings, so a late hit can
    /// absorb the entire original reference, even if a later header rule stops at its semicolon.
    /// A reference may be escaped up to twice more (`&amp;#61;`, `&#38;#61;`, `&amp;amp;#61;`), as
    /// ``MarkupDecode/decodedSource(_:unjoined:keepSoftHyphens:)`` decodes up to three rounds of
    /// any reference, `&` spelled by number included.
    private static let entityPadding = #"&(?:amp;|#0*38(?![0-9]);?|#[xX]0*26(?![a-fA-F0-9]);?){0,2}(?:equals;|#0*61(?![0-9]);?|#[xX]0*3[dD](?![a-fA-F0-9]);?)"#
    private static let markupPadding = try! NSRegularExpression(pattern: entityPadding)
    /// RTF control word the reader keeps no text for: not one ``MarkupDecode`` turns into text or
    /// a break (`\par`, `\tab`, `\emdash` and the like), not `\u` (a real character) and not `\bin`.
    /// A parameter needs a digit: `\plain- ` is `\plain` and a real hyphen and space.
    private static let rtfWord = #"\\(?!(?:par|line|sect|page|row|tab|cell|emspace|enspace|qmspace|lquote|rquote|ldblquote|rdblquote|emdash|endash|bullet|u|bin)(?![a-zA-Z]))[a-zA-Z]+(?:-?[0-9]+)? ?"#
    /// RTF control symbol other than `\'`, `\\`, a brace and `\~` (a no-break space): real text.
    private static let rtfSymbol = #"\\[^a-zA-Z0-9'\s\\{}~]"#
    /// RTF `\'hh` other than a space, tab, line break or no-break space (`\'20`, `\'09`, `\'0a`,
    /// `\'0d`, `\'a0`).
    private static let rtfHex = #"\\'(?!(?:20|09|0[aAdD]|[aA]0))[0-9a-fA-F]{2}"#
    /// RTF group of formatting only, one level nested: control words, control symbols, and `?`
    /// or `=` (a fallback). Prose, a space, a break or an escaped brace ends it unmatched.
    private static let rtfGroup: String = {
        let item = rtfWord + "|" + rtfSymbol + #"|\?|="#
        return #"\{(?:"# + item + #"|\{(?:"# + item + #")*+\})*+\}"#
    }()
    /// RTF: `\'3d`, then the formatting after it (a Word run reset such as `\plain\f0\fs24`), and
    /// `\u61` with its delimiting space, then the fallbacks the reader skips under `\ucN` (any N:
    /// `?`, `=`, `\'hh`, a first `\~`) mixed with that formatting (control words, control symbols,
    /// formatting groups). An item the reader keeps only widens the mask; a letter, digit, space
    /// or break is never taken, so the tail still starts where it did. The items start on
    /// different characters, so no run needs to give anything back: the runs are possessive. The
    /// two runs are two patterns: in one alternation, ICU found no match at all on a long run
    /// (20,000 control words), while each alone stays linear.
    private static let rtfPaddings: [NSRegularExpression] = {
        let format = rtfWord + "|" + rtfSymbol + "|" + rtfGroup
        return [
            try! NSRegularExpression(
                pattern: entityPadding + #"|\\u0*61(?![0-9]) ?(?:\\~)?(?:\?|=|"# + rtfHex + "|" + format + ")*+"),
            try! NSRegularExpression(pattern: #"\\'3[dD](?:"# + format + #")*+"#)
        ]
    }()

    static func encodedPaddingView(_ text: String, format: MarkupDecode.Format) -> String? {
        guard text.contains("&") || (format == .rtf && text.contains("\\")) else { return nil }
        let patterns = format == .rtf ? rtfPaddings : [markupPadding]
        let range = NSRange(text.startIndex..., in: text)
        // The two RTF patterns can overlap (`\u61\'3d\b0 `); every hit is masked, so that is fine.
        let hits = patterns.flatMap { $0.matches(in: text, range: range) }
        guard !hits.isEmpty else { return nil }
        var units = Array(text.utf16)
        for hit in hits {
            for i in hit.range.location..<NSMaxRange(hit.range) { units[i] = equals }
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// Swift: the NSRanges (UTF-16) of every match, left to right, not overlapping.
    public static func ranges(in text: String) -> [NSRange] { scan(text, tails: false) }

    /// Swift (CHE-624, Neon N1-3 on #228): a match of ``ranges(in:)`` with token units glued on
    /// after its `=` padding (`Bearer xy-[GITHUB_PAT]==<tail>`, `Bearer [GITHUB_PAT]-zz=/<tail>`),
    /// whole, from `Bearer` to the tail's end; only matches that have such a tail. They are the
    /// placeholder rule's late hits (``Rule/lateMatcher``), as ``paddedTailRanges(in:)`` are the
    /// plain rule's: neither the plain rule nor its padded tail can cross the `[`, so the tail
    /// showed. The tail is read as ``paddedTailRanges(in:)`` reads it: right after an `=`, more
    /// `.` or `=`, then a token unit other than `.`, then token units and `=`. It holds no
    /// placeholder, so the count stays one. Part of the same forward walk, so linear.
    /// A run that fails rule 3 only because the placeholder stands alone before the padding
    /// (`Bearer [GITHUB_PAT]==<tail>`) gives the padding and its tail, when the tail holds a
    /// letter or digit: the placeholder was placed before any late hit could take its count
    /// back, so it stays a token of its own.
    public static func placeholderTailRanges(in text: String) -> [NSRange] { scan(text, tails: true) }

    /// Swift: rules 1 to 3 over `text`; with `tails`, only the matches with a padded tail, each
    /// through that tail. The walk resumes where ``ranges(in:)`` resumes either way.
    private static func scan(_ text: String, tails: Bool) -> [NSRange] {
        let u = Array(text.utf16)
        let n = u.count
        var out: [NSRange] = []
        var i = 0
        while i + 6 < n {
            guard isBearerWord(u, at: i) else { i += 1; continue }
            var j = i + 6
            guard j < n, u[j] == space || u[j] == tab else { i += 1; continue }
            while j < n, u[j] == space || u[j] == tab { j += 1 }
            var sawPlaceholder = false, prefix = false, alnumAfter = false
            while j < n {
                if isB64(u[j]) {
                    if !sawPlaceholder { prefix = true } else if isAlnum(u[j]) { alnumAfter = true }
                    j += 1
                } else if let e = placeholderEnd(u, at: j) {
                    sawPlaceholder = true
                    j = e
                } else {
                    break
                }
            }
            if sawPlaceholder && (prefix || alnumAfter) {
                var pad = 0
                while j < n, u[j] == equals, pad < 64 { j += 1; pad += 1 }
                if !tails {
                    out.append(NSRange(location: i, length: j - i))
                } else if pad > 0, let e = tailEnd(u, at: j) {
                    out.append(NSRange(location: i, length: e - i))
                }
                i = j
            } else {
                // The key alone before the padding (`Bearer [GITHUB_PAT]==<tail>`, CHE-624): the
                // padding and a tail with a letter or digit in it are a hit of their own. The
                // placeholder keeps its label and its count, so nothing is taken back. Such a hit
                // starts right after a run of placeholders and glue; ``Redactor`` keeps it only
                // when one of them was placed, not typed in the input, so typed text
                // (`Bearer [TOKEN]=abc`, `Bearer [TODO]-=abc`) stays (Fable review of the CHE-624
                // branch, F-3; pre-push review of cada361c).
                if tails && sawPlaceholder {
                    let p0 = j
                    var pad = 0
                    while j < n, u[j] == equals, pad < 64 { j += 1; pad += 1 }
                    if pad > 0, let e = tailEnd(u, at: j), u[j..<e].contains(where: isAlnum) {
                        out.append(NSRange(location: p0, length: e - p0))
                    }
                }
                // A later `Bearer` can only start at or after the run's last word, and its own
                // run starts after `j`, so the text is still read a bounded number of times.
                i += 1
            }
        }
        return out
    }

    /// Swift: the end of a padded tail that starts at `k`, right after an `=`: `[.=]*`, one
    /// token unit other than `.`, then token units and `=`. Nil when there is none, so a
    /// sentence's full stop after the padding (`...==.`) stays text.
    ///
    /// Then (Neon review of the CHE-624 branch, N1-7) it reads on across placeholders glued in
    /// the tail (`==[GITHUB_PAT]==<rest>`, `==abc-[GITHUB_PAT]-<rest>`), with the token units
    /// and `=` after them, and ends there only once a letter or digit outside a placeholder has
    /// followed one, so a key placeholder that only ends the token (`==[GITHUB_PAT].`) keeps its
    /// label. Each unit is read once, so still linear.
    ///
    /// `limit` (bot review of #229) ends the read there: ``Redactor`` cuts a tail at a bracketed
    /// word the input already held, and reads what is left before it.
    static func tailEnd(_ u: [UInt16], at start: Int, limit: Int? = nil) -> Int? {
        let n = min(limit ?? u.count, u.count)
        var k = start
        while k < n, u[k] == dot || u[k] == equals { k += 1 }
        var end: Int? = nil
        if k < n, isB64(u[k]), u[k] != dot {
            k += 1
            while k < n, isB64(u[k]) || u[k] == equals { k += 1 }
            end = k
        }
        var crossed = false, alnum = false
        while k < n {
            if let e = placeholderEnd(u, at: k), e <= n {
                k = e; crossed = true
            } else if crossed, isB64(u[k]) || u[k] == equals {
                if isAlnum(u[k]) { alnum = true }
                k += 1
            } else {
                break
            }
            if alnum { end = k }
        }
        return end
    }

    /// Swift: the placeholder (rule 2's shape) that ends right before `end` in the UTF-16 units
    /// `u`, or nil. A placeholder holds no `[`, so the first `[` back from `end` is the only
    /// start it can have: at most 65 units are read.
    static func placeholderEnding(at end: Int, in u: [UInt16]) -> NSRange? {
        guard end > 2, end <= u.count, u[end - 1] == rbracket else { return nil }
        var i = end - 2
        while i >= 0, end - i <= 66 {
            if u[i] == lbracket { return placeholderEnd(u, at: i) == end ? NSRange(location: i, length: end - i) : nil }
            i -= 1
        }
        return nil
    }

    /// Swift (pre-push review of cada361c, item 2): the placeholders of the run of placeholders
    /// and glue (`-` `.` `_` `~` `+` `/`, a token unit that is not a letter or digit) that ends
    /// right before `end`, nearest first; the run the key-alone branch of ``scan(_:tails:)``
    /// reads before the padding (`Bearer [TODO]-=abc`). Reads no further back than `floor`, so
    /// callers that pass the end of the previous hit read each unit once.
    static func placeholderRun(endingAt end: Int, in u: [UInt16], floor: Int) -> [NSRange] {
        var out: [NSRange] = []
        var e = min(end, u.count)
        while e > floor {
            if let p = placeholderEnding(at: e, in: u), p.location >= floor {
                out.append(p)
                e = p.location
            } else if isB64(u[e - 1]), !isAlnum(u[e - 1]) {
                e -= 1
            } else {
                break
            }
        }
        return out
    }

    /// Swift: the ranges of the placeholders (rule 2's shape) inside `range` of the UTF-16
    /// units `u`.
    static func placeholderRanges(in u: [UInt16], within range: NSRange) -> [NSRange] {
        var out: [NSRange] = []
        var i = range.location
        let end = min(NSMaxRange(range), u.count)
        while i < end {
            if let e = placeholderEnd(u, at: i), e <= end {
                out.append(NSRange(location: i, length: e - i))
                i = e
            } else {
                i += 1
            }
        }
        return out
    }

    /// Swift: how many times each `[NAME]` placeholder appears in `s`, read with the same shape
    /// as rule 2, so a stray `[` (`see [x [GITHUB_PAT]`) never hides the placeholder after it.
    static func placeholderCounts(in s: Substring) -> [String: Int] {
        let u = Array(s.utf16)
        var out: [String: Int] = [:]
        var i = 0
        while i < u.count {
            if let e = placeholderEnd(u, at: i) {
                out[String(decoding: u[(i + 1)..<(e - 1)], as: UTF16.self), default: 0] += 1
                i = e
            } else {
                i += 1
            }
        }
        return out
    }

    /// Swift: the index just past the `]` of a placeholder that starts at `i`, or nil.
    private static func placeholderEnd(_ u: [UInt16], at i: Int) -> Int? {
        guard i + 2 < u.count, u[i] == lbracket, isUpper(u[i + 1]) else { return nil }
        var k = i + 2
        while k < u.count, k - (i + 2) < 63, isUpper(u[k]) || isDigit(u[k]) || u[k] == underscore { k += 1 }
        return k < u.count && u[k] == rbracket ? k + 1 : nil
    }

    /// Swift: `bearer` in any case at `i`, not glued to an ASCII letter, digit or `_` before it.
    /// Looser than ICU's `\b` on purpose: ICU skips a combining mark back to the character
    /// before it and does not count `²` or `①` as word characters, and a check stricter than
    /// ICU's let those tokens leak (PR #203 local review). Any non-ASCII character before
    /// `Bearer` counts as a boundary, which can only mask more. The unit after `bearer` must
    /// be a space or tab, checked by the caller.
    private static func isBearerWord(_ u: [UInt16], at i: Int) -> Bool {
        let word: [UInt16] = Array("bearer".utf16)
        for k in 0..<6 where (u[i + k] | 0x20) != word[k] { return false }
        return i == 0 || !(isASCIIAlnum(u[i - 1]) || u[i - 1] == underscore)
    }

    private static func isB64(_ c: UInt16) -> Bool {
        isAlnum(c) || c == 0x2E || c == 0x5F || c == 0x7E || c == 0x2B || c == 0x2F || c == 0x2D
    }
    /// `[A-Za-z0-9]` as ICU reads it case-insensitively, which also takes `ſ` (U+017F, folds to
    /// `s`) and the Kelvin sign (U+212A, folds to `k`), so the scan stops where the reference
    /// pattern stops.
    private static func isAlnum(_ c: UInt16) -> Bool { isASCIIAlnum(c) || c == 0x017F || c == 0x212A }
    private static func isASCIIAlnum(_ c: UInt16) -> Bool { isDigit(c) || isUpper(c) || (c >= 0x61 && c <= 0x7A) }
    private static func isUpper(_ c: UInt16) -> Bool { c >= 0x41 && c <= 0x5A }
    private static func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }

    private static let space: UInt16 = 0x20, tab: UInt16 = 0x09, equals: UInt16 = 0x3D, dot: UInt16 = 0x2E
    private static let lbracket: UInt16 = 0x5B, rbracket: UInt16 = 0x5D, underscore: UInt16 = 0x5F
}
