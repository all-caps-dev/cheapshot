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
    /// any reference, `&` spelled by number included. The names for `&` come from the decoder's
    /// own tables (Astra review of d15c713): `amp;` and `AMP;`, and with no `;` too (`&amp#61;`,
    /// `&ampequals;`), as ``MarkupDecode/legacyNoSemicolon`` decodes them.
    private static let ampNames: String = MarkupDecode.named.filter { $0.value == "&" }.keys.sorted()
        .map { MarkupDecode.legacyNoSemicolon.contains($0) ? $0 + ";?" : $0 + ";" }
        .joined(separator: "|")
    private static let entityPadding = #"&(?:"# + ampNames + #"|#0*38(?![0-9]);?|#[xX]0*26(?![a-fA-F0-9]);?){0,2}(?:equals;|#0*61(?![0-9]);?|#[xX]0*3[dD](?![a-fA-F0-9]);?)"#
    private static let markupPadding = try! NSRegularExpression(pattern: entityPadding)

    /// A copy of `text` of the same UTF-16 length in which every encoded `=` padding span reads
    /// as plain `=`, or nil when there is none. Entity spellings go through ``entityPadding`` in
    /// both formats; RTF spellings through ``rtfPadding(_:)``, read on the original text.
    static func encodedPaddingView(_ text: String, format: MarkupDecode.Format) -> String? {
        let entities = text.contains("&"), rtf = format == .rtf && text.contains("\\")
        guard entities || rtf else { return nil }
        var units = Array(text.utf16)
        var spans: [Range<Int>] = []
        var shown: [(at: Int, unit: UInt16)] = []
        if rtf { (spans, shown) = rtfPadding(units) }
        if entities {
            spans += markupPadding.matches(in: text, range: NSRange(location: 0, length: units.count))
                .map { $0.range.location..<NSMaxRange($0.range) }
        }
        guard !spans.isEmpty else { return nil }
        // Spans can overlap (`\u61&#61;`); every unit in one is masked, so that is fine. A token
        // character that an RTF span spells (`\'41`, `\_`, `\u65`) then shows on that token's
        // last unit, so the view reads it as the tail the reader shows (`\u61?\'41x` reads `=Ax`),
        // and a space shows after a group that ends a run (rule 3 of ``rtfPadding(_:)``).
        units.withUnsafeMutableBufferPointer { buf in
            for span in spans { (buf.baseAddress! + span.lowerBound).update(repeating: equals, count: span.count) }
            for s in shown { buf[s.at] = s.unit }
        }
        return String(decoding: units, as: UTF16.self)
    }

    // MARK: RTF padding (Fable review of #310)

    /// Swift (Fable reviews of #310): the UTF-16 spans of RTF `=` padding, left to right, merged,
    /// and the units to write over them (`shown`): a token character spelled inside a span, on the
    /// token's last unit, and a space on the unit after a group that ends a run (rule 3). A
    /// scanner, not a regex, for the reason ``scan(_:tails:)`` is one: a regex for a run of
    /// formatting needs a loop that turns once per item, ICU pushes a frame per turn even when
    /// the loop is possessive, and a failed match ends the enumeration, so every later hit
    /// leaked. Forward passes, linear, no recursion and no length cap.
    ///
    /// The pass reads tokens as ``MarkupDecode/rtfView(_:separated:breakMark:groupMark:)`` reads
    /// them (MarkupDecode.swift:666-783) and keeps its state: `\ucN` (line 736), stacked per group
    /// (lines 686, 694), and the fallback count left after `\uN` (`skip`, lines 645, 662, 749),
    /// which a group brace (lines 687, 703) or a break (lines 734, 776) clears. A `\'3d` or a
    /// `\uN` the reader decodes to `=` (N read and folded as at lines 714-724 and 738, so
    /// `\u061`, `\u-65475` and `教7` count) is padding; one the reader skips as a fallback
    /// is not. A token character is a letter, a digit or one of `-._~+/=`; a plain one in a span
    /// is left as it is, and one spelled `\'hh`, `\_` (the reader's `-`) or `\uN` shows. After a
    /// padding token the span takes:
    ///
    /// 1. After `\uN` (with its delimiting space): the current `\ucN` count of fallbacks, each one
    ///    `\'hh` (any byte), a control symbol (any, `\~`, `\\` and the braces included), one plain
    ///    character (`?`, `=`, a space, a letter), a control word `\u` or `\bin` (with its bytes),
    ///    or a short group the reader skips whole (line 674: it closes within 256 characters and
    ///    shows at most one, `{\'3f}`, `{x}`, `{\u61?}`). Formatting control words and raw line
    ///    breaks between them are taken and do not count. A text or break word (`\par`, `\tab`,
    ///    `\emdash`: lines 734-759), `\` and a line break, or `}` ends the span; any other `{`
    ///    ends the fallbacks. When the group or the text ends first, the fallbacks taken stay.
    ///    Under `\uc0` there are none, and the run starts at once.
    /// 2. Then, and right after `\'3d`, the run: control words the reader keeps no text for (not
    ///    those of lines 734-759; `\u` only with no number, `\bin` with its bytes; a parameter
    ///    needs a digit, so `\plain-` is a word and a real `-`), control symbols that show no text
    ///    (`\-`, `\*`; not `\~`, `\\`, `\{`, `\}` or `\` and a line break), `\'ad` (a soft
    ///    hyphen), raw line breaks, and token characters (plain, `\'hh`, `\_`, or `\uN`). A token
    ///    `\uN` takes its own `\ucN` fallbacks as in rule 1 when `\ucN` is above 0, and the run
    ///    after them is the run after `\uN`; under `\uc0` it has none. After `\uN` the run also
    ///    takes `?` and `\'3f` (more fallback) until the first token character it takes; after
    ///    `\'3d`, which has no fallback, `?` is real text. Anything else ends it: a space or other
    ///    shown character, a break, a `}` that closes the group the padding is in.
    /// 3. A `{` in the run: a closed group goes whole when it opens a destination as the reader
    ///    names one (`{\*...}`, `{\fonttbl...}`, `{\footnote...}`: MarkupDecode.swift:795-805),
    ///    when the first character it shows is a token character, or when nothing it shows ends a
    ///    run (`?` only after `\uN`); any other `{` ends the run. A group taken for its first
    ///    token character that also shows a stop (`{\b x y}`) ends the run at its `}`, and the
    ///    unit after it reads as a space in the view, so a hit ends with the group (not when that
    ///    unit is a `}` or starts `Basic` or `Bearer`, which a hit of its own needs). The groups
    ///    are read once (``RTFGroups``), counting each `\uN`'s fallbacks as rule 1 does, so a
    ///    fallback in a group (`{\u65?}`, `\u65\'3f`) is neither a stop nor a `?`.
    ///
    /// Where the scanner and the reader differ, the scanner takes more in some places and less in
    /// others. More: the reader counts every control word inside the fallbacks (line 728), so it
    /// shows the `?` in `\u61\b?`, and the scanner takes it (and a short group after such a word);
    /// a group taken for its first token character goes whole, with any prose after a stop in it
    /// (`{\b x y}` masks `y`, as the base did); a group the run takes after `\uN` goes whole even
    /// with a `?` after a token character in it; after a token `\uN`'s fallbacks the run takes
    /// `?` again, after `\'3d` too (`\'3d\u65??`); and a `{\*...}` or other destination group is
    /// taken whole, though the reader shows none of it. Less: the reader skips a text or break
    /// word inside the fallbacks (`\u61\par`, `\u61\tab`) as one fallback, and the scanner ends
    /// the span there, so the paragraph or cell after it is not read as a tail.
    static func rtfPadding(_ u: [UInt16]) -> (spans: [Range<Int>], shown: [(at: Int, unit: UInt16)]) {
        let n = u.count
        var spans: [Range<Int>] = []
        var shown: [(at: Int, unit: UInt16)] = []
        var groups: RTFGroups? = nil   // built the first time the run reaches a group
        var uc = 1, skip = 0           // the reader's \ucN and fallback count (lines 645-646)
        var ucStack: [Int] = []
        var taking = RTFTaking.none
        // Takes one token: a plain token character stays, a spelled one shows on its last unit.
        func takeItem(_ token: RTFToken, _ a: Int, _ b: Int) {
            if let c = shownUnit(token) {
                if case .char = token { return }
                take(&spans, a, b)
                shown.append((b - 1, c))
            } else {
                take(&spans, a, b)
            }
        }
        var i = 0
        while i < n {
            // A `{` where a fallback may stand: a short group goes whole as one (line 674).
            if u[i] == lbrace, skip > 0 || taking.fallbacksLeft > 0, let end = shortGroupEnd(u, at: i) {
                // The reader either skips it as a fallback or reads it through to its `}`, which
                // restores \ucN and clears the count: either way the count drops by one at most.
                skip = max(0, skip - 1)
                if taking.fallbacksLeft > 0 { take(&spans, i, end); taking = taking.afterFallback }
                i = end
                continue
            }
            let (token, end) = rtfToken(u, at: i)
            // Does the span being taken go on through this token? A fallback is read once: the
            // run after the last one starts with the next token.
            var runReads = taking == .afterU || taking == .afterHex
            if taking.fallbacksLeft > 0 {
                switch token {
                case .hidden: take(&spans, i, end)
                case .word(.text, _): taking = .none
                case .word(.u, _), .word(.bin, _): takeItem(token, i, end); taking = taking.afterFallback
                case .word: take(&spans, i, end)
                case .symbol(let d) where d == cr || d == lf: taking = .none
                case .hex, .char, .symbol: takeItem(token, i, end); taking = taking.afterFallback
                case .open: taking = .afterU; runReads = true   // not a short group: the run reads it
                case .close: taking = .none
                }
            }
            var shows = false   // the run took a token character here
            if runReads {
                switch token {
                case .open:
                    if groups == nil { groups = RTFGroups(u) }
                    if let e = groups!.runGroupEnd(at: i, fallbackChars: taking == .afterU) {
                        // Such a group leaves the reader's \ucN as it was, and its braces clear
                        // the fallback count. A destination inside it goes whole.
                        var j = i
                        while j < e {
                            if let d = groups!.destinationEnd[j] { take(&spans, j, d); j = d; continue }
                            let (t, te) = rtfToken(u, at: j)
                            takeItem(t, j, min(te, e))
                            j = te
                        }
                        if groups!.holdsStop(at: i, end: e, fallbackChars: taking == .afterU) {
                            // Taken for its first token character, the group shows a stop, so the
                            // reader's tail ends inside it: the run ends at its `}`, and the unit
                            // after it reads as a stop (a space) in the view, so the hit ends with
                            // the group (`{\b x y}Next` keeps `Next`). Not the first letter of a
                            // `Basic` or `Bearer`, which a hit of its own needs.
                            taking = .none
                            if e < n, u[e] != rbrace, !startsCue(u, at: e) { shown.append((e, space)) }
                        } else if taking == .afterU, groups!.tokenFirst.contains(i) {
                            taking = .afterHex   // a token character shown first ends the `?` fallbacks
                        }
                        skip = 0; i = e
                        continue
                    }
                    taking = .none
                case .close:
                    taking = .none
                default:
                    if isFormatting(token, fallbackChars: taking == .afterU) {
                        take(&spans, i, end)
                    } else if shownUnit(token) != nil {
                        takeItem(token, i, end); shows = true
                        if taking == .afterU { taking = .afterHex }   // `?` is real text from here
                    } else {
                        taking = .none
                    }
                }
            }
            // The reader's state, and padding (lines 669-779).
            switch token {
            case .open: ucStack.append(uc); skip = 0
            case .close: if let last = ucStack.popLast() { uc = last }; skip = 0
            case .hidden: break
            case .word(let kind, let param):
                if skip > 0 {
                    skip -= 1
                } else if kind == .uc {
                    uc = max(0, param ?? 0)
                } else if kind == .u, let p = param {
                    skip = uc
                    if foldU(p) == UInt32(equals) {
                        take(&spans, i, end)
                        taking = max(taking, uc > 0 ? .fallbacks(uc) : .afterU)
                    } else if shows, uc > 0 {
                        // A token character's own fallbacks; with none (`\uc0`) a `?` is real text.
                        taking = max(taking, .fallbacks(uc))
                    }
                }
            case .hex(let b):
                if skip > 0 {
                    skip -= 1
                } else if b == 0x3D {
                    take(&spans, i, end)
                    taking = max(taking, .afterHex)
                }
            case .symbol(let d):
                if d == cr || d == lf { skip = 0 } else if skip > 0 { skip -= 1 }
            case .char:
                if skip > 0 { skip -= 1 }
            }
            i = end
        }
        return (spans, shown)
    }

    /// Adds `a..<b` to `spans`, merged with the last span when they touch. Spans come left to right.
    private static func take(_ spans: inout [Range<Int>], _ a: Int, _ b: Int) {
        if let last = spans.last, last.upperBound >= a {
            spans[spans.count - 1] = last.lowerBound..<max(b, last.upperBound)
        } else {
            spans.append(a..<b)
        }
    }

    /// What the RTF padding scan is taking. A later state takes at least what an earlier one
    /// does, so when two padding spans overlap only the greater state needs to be kept.
    private enum RTFTaking: Comparable {
        case none
        case afterHex             // the run after `\'3d`, or after a token character
        case afterU               // the run after `\uN`'s fallbacks, `?` too
        case fallbacks(Int)       // fallbacks still to take after `\uN`

        var fallbacksLeft: Int { if case .fallbacks(let k) = self { return k } else { return 0 } }
        var afterFallback: RTFTaking { fallbacksLeft > 1 ? .fallbacks(fallbacksLeft - 1) : .afterU }
    }

    /// One RTF token as ``MarkupDecode/rtfView(_:separated:breakMark:groupMark:)`` splits them.
    private enum RTFToken {
        case open, close
        case hidden                           // a raw CR or LF, `\'` without two hex digits, a final `\`
        case word(RTFWord, param: Int?)       // a control word, its delimiting space and `\bin` bytes
        case hex(UInt8)                       // `\'hh`
        case symbol(UInt16)                   // a control symbol: the unit after the `\`
        case char(UInt16)                     // a plain character (its first unit)
    }

    /// What the reader does with an RTF control word.
    private enum RTFWord {
        case formatting   // keeps no text for it
        case text         // text or a break (MarkupDecode.swift:734-759)
        case u, bin, uc
    }

    /// The kind of the control word `u[a..<b]` (its letters). Every word the reader reads has at
    /// most nine letters and starts with one of `bcelpqrstu`, so any other is formatting with no
    /// string made (the common `\f0`, `\fs24`, `\plain`... of a run).
    private static func rtfWord(_ u: [UInt16], _ a: Int, _ b: Int) -> RTFWord {
        guard b - a <= 9 else { return .formatting }
        switch u[a] {
        case 0x62, 0x63, 0x65, 0x6C, 0x70, 0x71, 0x72, 0x73, 0x74, 0x75: break   // b c e l p q r s t u
        default: return .formatting
        }
        switch String(decoding: u[a..<b], as: UTF16.self) {
        case "par", "line", "sect", "page", "row", "tab", "cell", "emspace", "enspace", "qmspace",
             "lquote", "rquote", "ldblquote", "rdblquote", "emdash", "endash", "bullet": return .text
        case "u": return .u
        case "bin": return .bin
        case "uc": return .uc
        default: return .formatting
        }
    }

    /// `\uN`'s character as the reader folds N (MarkupDecode.swift:738).
    private static func foldU(_ p: Int) -> UInt32 { UInt32(truncatingIfNeeded: p < 0 ? p + 65536 : p) & 0xFFFF }

    /// Whether `token` is formatting in a run (rule 2 of ``rtfPadding(_:)``): the reader shows no
    /// text for it. A brace is not: the caller reads groups.
    private static func isFormatting(_ token: RTFToken, fallbackChars: Bool) -> Bool {
        switch token {
        case .hidden: return true
        case .word(let kind, let param):
            // Lines 736-751: `\u` with no number and `\bin` (its bytes skipped) show nothing.
            return kind == .formatting || kind == .uc || kind == .bin || (kind == .u && param == nil)
        case .symbol(let d):
            // Lines 773-776: these show text or a break.
            return d != backslash && d != lbrace && d != rbrace && d != tilde && d != underscore && d != cr && d != lf
        case .char(let c): return fallbackChars && (c == question || c == equals)
        // `\'3f` is a `?` too; `\'ad`, a soft hyphen, shows nothing (item 3, Fable review of 3886a92).
        case .hex(let b): return b == 0xAD || (fallbackChars && b == 0x3F)
        case .open, .close: return false
        }
    }

    /// The token character `token` shows in the reader (rule 2 of ``rtfPadding(_:)``), or nil:
    /// a plain one, `\'hh` for an ASCII byte (line 764), `\_` as `-` (line 775), or `\uN`.
    private static func shownUnit(_ token: RTFToken) -> UInt16? {
        switch token {
        case .char(let c): return isB64(c) || c == equals ? c : nil
        case .hex(let b): return b < 0x80 && (isB64(UInt16(b)) || b == 0x3D) ? UInt16(b) : nil
        case .symbol(let d): return d == underscore ? minus : nil
        case .word(.u, let p?):
            let v = foldU(p)
            return v < 0x80 && (isB64(UInt16(v)) || v == 0x3D) ? UInt16(v) : nil
        default: return nil
        }
    }

    /// The groups of one RTF text, read once when a run first reaches a `{`, so whether a group
    /// can go whole is a lookup, not a read of its body: a run that reads every group of a deep
    /// nest (`\'3d{\'3d{\'3d{...`) stays linear.
    private struct RTFGroups {
        var close: [Int: Int] = [:]            // a `{` -> just past its `}`
        var destinationEnd: [Int: Int] = [:]   // a closed destination (``opensDestination(_:at:)``) -> just past its `}`
        var stops: [Int] = []                  // shown tokens that end a run, outside destinations, fallbacks not
        var questions: [Int] = []              // `?` and `\'3f`, outside destinations, fallbacks not
        var tokenFirst: Set<Int> = []          // a `{` whose first shown character is a token character

        init(_ u: [UInt16]) {
            var open: [(at: Int, destination: Bool)] = [], destinations: [Int] = []
            var allStops: [Int] = [], allQuestions: [Int] = []
            var inDestination = 0      // open `{\*...}` groups around `j`
            var pending: [Int] = []    // open groups, outside destinations, that show nothing yet
            var uc = 1, skip = 0       // the reader's \ucN and fallback count, as the scan keeps them
            var ucStack: [Int] = []
            // The groups still pending see their first shown character: a token character or not.
            func shows(token: Bool) {
                if inDestination > 0 { return }
                if token { tokenFirst.formUnion(pending) }
                pending.removeAll()
            }
            var j = 0
            while j < u.count {
                let (t, e) = BearerTail.rtfToken(u, at: j)
                // Item 2 of the Fable review of 3886a92: a fallback of the `\uN` before it (the
                // reader skips it, lines 645, 662, 749) is not text, so neither a stop nor a `?`.
                // Counted as the scan's fallbacks are (rule 1 of ``rtfPadding(_:)``): formatting
                // words and raw line breaks do not count; a text word or a break ends them.
                var fallback = false
                if skip > 0 {
                    switch t {
                    case .open, .close, .hidden: break
                    case .word(.text, _): skip = 0
                    case .word(.u, _), .word(.bin, _): fallback = true
                    case .word: break
                    case .symbol(let d) where d == BearerTail.cr || d == BearerTail.lf: skip = 0
                    case .hex, .char, .symbol: fallback = true
                    }
                    if fallback { skip -= 1 }
                }
                switch t {
                case .open:
                    let destination = BearerTail.opensDestination(u, at: j)
                    open.append((j, destination))
                    if destination { destinations.append(j); inDestination += 1 }
                    if inDestination == 0 { pending.append(j) }
                    ucStack.append(uc); skip = 0
                case .close:
                    if let o = open.popLast() {
                        close[o.at] = e
                        if o.destination { inDestination -= 1 }
                        if pending.last == o.at { pending.removeLast() }
                    }
                    if let last = ucStack.popLast() { uc = last }
                    skip = 0
                case _ where fallback:
                    break
                case .char(BearerTail.question), .hex(0x3F):
                    allQuestions.append(j)
                    shows(token: false)
                default:
                    if case .word(.uc, let p) = t { uc = max(0, p ?? 0) }
                    if BearerTail.isFormatting(t, fallbackChars: false) {
                        // no text
                    } else if BearerTail.shownUnit(t) != nil {
                        shows(token: true)
                    } else {
                        allStops.append(j)
                        shows(token: false)
                    }
                    if case .word(.u, _?) = t { skip = uc }
                }
                j = e
            }
            // A closed destination goes whole, so nothing in it stops a run.
            var hidden: [Range<Int>] = []
            for d in destinations {
                guard let e = close[d] else { continue }
                destinationEnd[d] = e
                if let last = hidden.last, d < last.upperBound { continue }   // nested in the last
                hidden.append(d..<e)
            }
            stops = Self.outside(allStops, hidden)
            questions = Self.outside(allQuestions, hidden)
        }

        /// The positions in `ps` (ascending) that no range of `hidden` (ascending, apart) holds.
        private static func outside(_ ps: [Int], _ hidden: [Range<Int>]) -> [Int] {
            if hidden.isEmpty { return ps }
            var out: [Int] = [], h = 0
            for p in ps {
                while h < hidden.count, hidden[h].upperBound <= p { h += 1 }
                if h < hidden.count, hidden[h].contains(p) { continue }
                out.append(p)
            }
            return out
        }

        /// Just past the `}` of the group opening at `i` when a run takes it whole: it closes,
        /// and it is a destination, its first shown character is a token character, or nothing
        /// in it ends a run (`?` only after `\uN`).
        func runGroupEnd(at i: Int, fallbackChars: Bool) -> Int? {
            guard let e = close[i] else { return nil }
            if destinationEnd[i] != nil || tokenFirst.contains(i) { return e }
            if Self.first(in: stops, after: i) < e { return nil }
            if !fallbackChars && Self.first(in: questions, after: i) < e { return nil }
            return e
        }

        /// Whether the closed group `i..<e` shows a stop (a `?` too, unless after `\uN`).
        func holdsStop(at i: Int, end e: Int, fallbackChars: Bool) -> Bool {
            if destinationEnd[i] != nil { return false }
            return Self.first(in: stops, after: i) < e || (!fallbackChars && Self.first(in: questions, after: i) < e)
        }

        /// The first position in `a` (ascending) past `i`, or `Int.max`. A binary search.
        private static func first(in a: [Int], after i: Int) -> Int {
            var lo = 0, hi = a.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if a[mid] <= i { lo = mid + 1 } else { hi = mid }
            }
            return lo < a.count ? a[lo] : Int.max
        }
    }

    /// The end (UTF-16) of the group opening at `i` when the reader skips it whole as one
    /// fallback (MarkupDecode.swift:674-675): ``MarkupDecode/groupEnd(_:from:within:)`` finds its
    /// `}` within 256 characters and it shows at most one character (``shownCount(_:_:_:)``, in
    /// place of the reader's ``MarkupDecode/rtfText(_:separated:breakMark:)``, whose cost doubles
    /// with each nested group). The window grows by doubling, so the work stays in proportion to
    /// the group; 512 units always hold 256 characters.
    private static func shortGroupEnd(_ u: [UInt16], at i: Int) -> Int? {
        var width = 16
        while true {
            let stop = min(u.count, i + width)
            let scalars = Array(String(decoding: u[i..<stop], as: UTF16.self).unicodeScalars)
            if let end = MarkupDecode.groupEnd(scalars, from: 0, within: 256) {
                var e = i
                for s in scalars[0..<end] { e += s.utf16.count }
                return shownCount(u, i, e) <= 1 ? e : nil
            }
            if stop == u.count || width >= 512 { return nil }
            width *= 2
        }
    }

    /// How many characters the reader shows for the group `u[a..<b]` read on its own, in one
    /// pass: the reader's \ucN and fallback count, a stack of open groups, and a group that opens
    /// where a fallback may stand counted as line 674 counts it, skipped whole as one fallback
    /// when it shows at most one character itself. A surrogate pair of `\uN` is one character.
    private static func shownCount(_ u: [UInt16], _ a: Int, _ b: Int) -> Int {
        var uc = 1, skip = 0, count = 0, high = false
        var frames: [(uc: Int, skip: Int, count: Int)] = []
        var j = a
        while j < b {
            let (t, e) = rtfToken(u, at: j)
            j = e
            switch t {
            case .open:
                frames.append((uc, skip, count)); skip = 0; count = 0
            case .close:
                guard let f = frames.popLast() else { break }
                uc = f.uc
                if f.skip > 0 && count <= 1 { skip = f.skip - 1; count = f.count } else { skip = 0; count += f.count }
            case .hidden:
                break
            case .word(let kind, let param):
                if skip > 0 { skip -= 1; break }
                switch kind {
                case .text: count += 1
                case .uc: uc = max(0, param ?? 0)
                case .u:
                    guard let p = param else { break }
                    let v = foldU(p)
                    if (0xD800...0xDBFF).contains(v) {
                        high = true
                    } else if (0xDC00...0xDFFF).contains(v) {
                        if high { count += 1 }
                        high = false
                    } else {
                        count += 1; high = false
                    }
                    skip = uc
                case .formatting, .bin: break
                }
            case .hex, .char:
                if skip > 0 { skip -= 1 } else { count += 1 }
            case .symbol(let d):
                if d == cr || d == lf {
                    count += 1; skip = 0
                } else if d == backslash || d == lbrace || d == rbrace || d == tilde || d == underscore {
                    if skip > 0 { skip -= 1 } else { count += 1 }
                } else if skip > 0 {
                    skip -= 1
                }
            }
        }
        return count
    }

    /// The RTF token at `i` and the index just past it, read as lines 669-782 read it: a control
    /// word is letters, an optional `-` and digits (every digit, the value capped as at line 719;
    /// a `-` with no digit is not part of it), then one optional space; `\binN` takes its N bytes
    /// (line 751); `\'` takes two hex digits or nothing; a control symbol is `\` and one character.
    private static func rtfToken(_ u: [UInt16], at i: Int) -> (token: RTFToken, end: Int) {
        let n = u.count
        switch u[i] {
        case lbrace: return (.open, i + 1)
        case rbrace: return (.close, i + 1)
        case cr, lf: return (.hidden, i + 1)
        case backslash:
            guard i + 1 < n else { return (.hidden, i + 1) }
            let d = u[i + 1]
            if isUpper(d) || (d >= 0x61 && d <= 0x7A) {
                var j = i + 1
                while j < n, isUpper(u[j]) || (u[j] >= 0x61 && u[j] <= 0x7A) { j += 1 }
                let word = rtfWord(u, i + 1, j)
                var negative = false, hasParam = false, param = 0
                if j < n, u[j] == minus { negative = true; j += 1 }
                while j < n, isDigit(u[j]) {
                    if param < 10_000_000 { param = param * 10 + Int(u[j] - 0x30) }
                    hasParam = true; j += 1
                }
                if negative && !hasParam { j -= 1 }
                if negative { param = -param }
                if j < n, u[j] == space { j += 1 }
                if word == .bin && hasParam {
                    var bytes = max(0, param)
                    while bytes > 0, j < n { j += scalarLength(u, at: j); bytes -= 1 }
                }
                return (.word(word, param: hasParam ? param : nil), j)
            }
            if d == apostrophe {
                if i + 3 < n, let hi = hexValue(u[i + 2]), let lo = hexValue(u[i + 3]) {
                    return (.hex(UInt8(hi * 16 + lo)), i + 4)
                }
                return (.hidden, i + 2)
            }
            return (.symbol(d), i + 1 + scalarLength(u, at: i + 1))
        default:
            return (.char(u[i]), i + scalarLength(u, at: i))
        }
    }

    /// 2 at the high half of a surrogate pair, else 1: the reader steps by character.
    private static func scalarLength(_ u: [UInt16], at i: Int) -> Int {
        (0xD800...0xDBFF).contains(u[i]) && i + 1 < u.count && (0xDC00...0xDFFF).contains(u[i + 1]) ? 2 : 1
    }

    private static func hexValue(_ c: UInt16) -> Int? {
        switch c {
        case 0x30...0x39: return Int(c - 0x30)
        case 0x41...0x46: return Int(c - 0x41 + 10)
        case 0x61...0x66: return Int(c - 0x61 + 10)
        default: return nil
        }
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

    /// Whether the group opening at `i` (a `{`) is a destination as the reader reads one
    /// (MarkupDecode.swift:795-805): raw line breaks, then `\*` or `\` and a word of
    /// ``MarkupDecode/destinations``. Only the letters after this `{` are read, so linear.
    private static func opensDestination(_ u: [UInt16], at i: Int) -> Bool {
        var b = i + 1
        while b < u.count, u[b] == cr || u[b] == lf { b += 1 }
        guard b + 1 < u.count, u[b] == backslash else { return false }
        if u[b + 1] == star { return true }
        var j = b + 1
        while j < u.count, isUpper(u[j]) || (u[j] >= 0x61 && u[j] <= 0x7A) { j += 1 }
        return j > b + 1 && MarkupDecode.destinations.contains(String(decoding: u[(b + 1)..<j], as: UTF16.self))
    }

    /// Whether `basic` or `bearer` (any case) starts at `i`.
    private static func startsCue(_ u: [UInt16], at i: Int) -> Bool {
        for word in ["basic", "bearer"] {
            let w = Array(word.utf16)
            if i + w.count <= u.count, (0..<w.count).allSatisfy({ (u[i + $0] | 0x20) == w[$0] }) { return true }
        }
        return false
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
    private static let lbrace: UInt16 = 0x7B, rbrace: UInt16 = 0x7D, backslash: UInt16 = 0x5C, tilde: UInt16 = 0x7E
    private static let cr: UInt16 = 0x0D, lf: UInt16 = 0x0A, apostrophe: UInt16 = 0x27, minus: UInt16 = 0x2D
    private static let question: UInt16 = 0x3F, star: UInt16 = 0x2A
}
