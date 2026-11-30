// Swift. Frozen test oracle: a verbatim copy of `CookieChain` from
// Sources/CheapshotPortable/Redaction/CookieChain.swift at origin/main 85b3121 (after #79 and
// #80), with the type renamed to `CookieChainMain85B3121`, `public` dropped and
// `@testable import CheapshotPortable` added. CookieChainDifferentialTests checks the live
// scanner never redacts less than this copy (CHE-176, CHE-177, CHE-178).
// Never edit.
import Foundation
@testable import CheapshotPortable

/// Swift. The Cookie header rule (SECRET): every `name=value` pair on a `Cookie:` line whose
/// value `Validators.secretValue` accepts. Only the value goes; names, separators and the rest
/// of the line stay.
///
/// The Cookie rule has two parts (CHE-132):
/// - Its own pass is ``referencePattern``, a regex that chains each pair to the end of the
///   previous match with `\G` and a `;`. That chain needs a well-formed pair right after every
///   `;`, so a segment with no `=` (`HttpOnly`), an empty segment (`;;`), a JSON value or a value
///   with a space ends it, and the regex alone leaves every later value on the line in the clear.
/// - This hand-written scanner (rules 1 to 11 below with rule 10b, ``chainRanges(in:)``, plus
///   rule 13's loose pairs, together ``scannerRanges(in:)``) reads past those
///   segments. Its ranges are the rule's late hits (`Rule.lateMatcher`): the redactor replaces
///   them only after every other rule has run. So every later rule reads exactly the text it
///   reads with the regex alone, and a value or tail the scanner takes never hides another
///   rule's cue word (`sid=<v> account; <number>`: BANK_ACCT still finds the number). Through the
///   whole redactor the result hides at least what the regex pass and the rules after it hide,
///   by construction.
///
/// The scanner judges the same head the regex judged and widens a hit from there. That alone is
/// not always a superset of the regex (rule 12 names the case); in the redactor the regex pass
/// covers that case. `CookieChainTests.testScannerCoversTheChainedRegex` checks rules 1 to 11
/// against the regex on seeded input. Rule 10b's second reading and rule 13 are passes whose
/// ranges are unioned with rules 1 to 11, so they can only add hits;
/// `CookieChainDifferentialTests` checks the result against a frozen copy of the scanner before
/// either (ce8487d).
///
/// Terms, all on UTF-16 units:
/// - WS: Unicode White_Space (U+0009 to U+000D, U+0020, U+0085, U+00A0, U+1680, U+2000 to
///   U+200A, U+2028, U+2029, U+202F, U+205F, U+3000), which is what ICU's `\s` matches
///   (measured on macOS; wider than ICU's documentation says). SP: space or tab. Line end: LF,
///   CR or the end of the text.
/// - Name unit: not WS and not `=` `;` `,` `"`. Value unit: not WS and not `;` `"`.
/// - Closer: `,` `)` `]` `}`. A `"` closes when the next unit is the end, WS, `;` or a closer.
///
/// Rules:
/// 1. Start (cue): `cookie` in ASCII any case, where the `k` may also be the Kelvin sign
///    U+212A (case-insensitive ICU matches it); the unit before it is not an ASCII letter,
///    digit or `_`; the four units before it are not `Set-` in ASCII any case. Then an optional
///    `"` or `'`, SP*, `:`, SP*, an optional `"` or `'`. All cues are found in one pass first.
/// 2. The header's own quote Q: the quote taken after the colon; otherwise, when no quote was
///    taken right after the word, the unit right before `cookie` if it is `"`, `'` or a
///    backtick (`-H 'Cookie: ...'`); otherwise none.
/// 3. Pair: at a position p, the longest run of name units (it may be empty) directly followed
///    by `=`. This wins even when a cue lies inside the name (`Cookie: x-Cookie:=v`). No `=`
///    there: rule 8 from p.
/// 4. Head: after the `=`, if the next unit is `"` and another `"` comes before the line end,
///    the text between them (quoted). Otherwise the longest run of value units, maybe empty,
///    after a `"` that never closes on the line, if one is there (`sid="<v>`: the quote stays),
///    unless that `"` is the header's own closing quote (rule 6d). Inline WS (White_Space,
///    not a line end) right after that `"` is skipped first (`sid=" <v>`, CHE-146 item 5). A head moved this way, or by rule 7's doubled
///    quote, stops at the next cue start; reaching one, it is a hit if accepted and that cue
///    starts its own chain (rule 8 stopped there before the fix).
/// 5. Verdict: `Validators.secretValue` on the head's first 4096 code points (the regex's own
///    cap, so the verdict is the regex's). An accepted head is redacted whole, however long.
/// 6. After an unquoted head, the first that applies:
///    a. rule 9;
///    b. SP* then `;`: an accepted head is one hit, exactly the head; read the next pair after
///       the `;` and SP*;
///    c. SP* then a line end: an accepted head is one hit; the chain ends;
///    d. the head stopped at a `"` that closes: an accepted head is one hit; if Q is `"` the
///       chain ends (the header closed), otherwise rule 8 from after that `"`;
///    e. Q is `'` or a backtick, the head ends with Q followed only by closers, and WS follows
///       the head: an accepted head is one hit, quote included (as the regex did); the chain ends;
///    f. otherwise the segment is malformed. A refused head: no hit, rule 8 from its end. An
///       accepted head takes its tail too: one hit up to the first `;`, line end, next cue
///       start, `"` that closes, or (Q is `'` or a backtick) Q followed by the end, WS or a
///       closer, with trailing WS dropped. So `card=4111 1111...` goes whole, and so do the
///       words after a value on a bare header (`retry=<v> after the timeout`). If the tail
///       stopped at the header's own closing quote the chain ends, otherwise rule 8 from there.
/// 7. After a quoted head: an accepted head is one hit, the inside only (the quotes stay). Then
///    rule 9; else SP* then `;` reads the next pair; else rule 8 from after the closing quote.
///    An empty pair, or one holding only inline WS, followed (after any inline WS and further
///    `"`) by a value unit (`sid=""<v>`, `sid="" <v>`, `sid="""<v>`, `sid=" "<v>`, CHE-146
///    item 6) instead reads that value as rule 4's unquoted head.
/// 8. Resync: from s, look for a `;` before the next cue start and the line end. Found: read a
///    pair after it and SP*. Not found: the chain ends, and a cue at or after s starts its own.
///    A pair is read only right after a cue or a `;`, so prose after a refused value stays.
/// 9. Straddling start: a cue that begins inside a head and ends after it (the head stopped at
///    the cue's own space or quote) is never swallowed. After the head (a hit if accepted),
///    scanning resumes at that cue. Quoted heads the same, for a cue that begins inside the
///    quotes and ends after the closing quote.
/// 10. Cut mode: a head, quoted or not, refused whole and holding a cue start (a URL value
///    `next=https://x/?Cookie:sid=<v>`): everything up to its end is cut. Its piece up to the
///    first cue start is judged alone (a hit if accepted, trailing WS dropped), and scanning
///    resumes at that cue. Inside a cut stretch a head stops at the next cue start too, and no
///    head is judged whole again, so each unit is judged at most twice. A cue inside an
///    accepted head is ignored, as the regex did; rule 10b reads it.
/// 10b. Second reading (CHE-175): when an accepted head, quoted or not, kept a cue start
///    inside it, the text is read again under rules 1 to 11 with rule 10's cut applied to every
///    head that holds a cue start, accepted or refused, and those hits are added to the first
///    reading's (overlaps merged). The nested cue then reads its own value: in
///    `Cookie: sid=" <v> Cookie:=" <v2>"` the quoted head ` <v> Cookie:=` is accepted and its
///    closing quote is the nested pair's opening one, so `<v2>` lay after the head and the
///    first reading never judged it. The first reading is unchanged and a union only adds, so
///    the scanner never redacts less than rules 1 to 11 alone.
/// 11. Output: ranges sorted, disjoint, non-empty, none holding LF or CR, so the rule never
///    joins two lines.
/// 12. Floor, for ``ranges(in:)`` only: every value the regex (``referencePattern``) accepts is
///    added, and ranges that overlap are merged. The redactor does not need it (the regex is the
///    rule's own pass there), so its late hits are ``scannerRanges(in:)``. Rules 1 to 11 alone
///    are not a superset of the regex: when a cut
///    stretch (rule 10) comes from a pair the regex never read (one reached through rule 8),
///    the regex had its own match at a nested cue and judged that head whole, while rule 10
///    cuts it at the next cue: a URL value after `flag;` that holds `?Cookie:sid=` and then a
///    value with `-Cookie:` inside was kept whole, where the regex took that last value. The
///    regex was the rule before and is linear on its own; it runs only when a cue was found.
///    Its values hold no LF or CR, so rule 11 still holds.
/// 13. Loose pairs (CHE-146 items 1 to 4a, CHE-151), a second pass whose ranges are unioned
///    with rules 1 to 11 (and, in ``ranges(in:)``, rule 12), so it never removes a hit. Rules 1
///    to 11 read a pair only right after a cue or a `;` with nothing around `=`; OCR and hand
///    typing also give `a=b, sid=<v>`, `sid = <v>`, `sid= <v>`, `s id=<v>` (a name split by
///    one space) and `a=b sid=<v>` or `a="b" sid=<v>` (a dropped `;`).
///    a. Cues: rule 1's, plus assignment cues (CHE-146 item 4c, `headers['Cookie'] = '...'`,
///       `document.cookie = "..."`): `cookie` under rule 1's word test (the unit before is not
///       an ASCII word unit, the four before are not `Set-`), an optional `"` or `'`, an
///       optional `]`, SP*, one `=` not followed by `=`, SP*, then a required `"`, `'` or
///       backtick, which is Q. Assignment cues are rule 13's only: they are never added to the
///       list rules 1 to 11 read, where a new cue start would shorten main's tails and cut
///       stretches. An assignment cue inside a rule 1 cue's region (13b, worked out with rule 1
///       cues only) is dropped: it is a pair whose name ends in `cookie` (`Cookie: a=b,
///       x-cookie="<v>"`), and cutting the region there would split that pair's name from its
///       value. So every rule 1 region is exactly what it is with no assignment cues.
///    b. Region: from a cue's end to the first of a line end, the next cue's start, or, when
///       the cue has a Q (rule 2), the first Q not right after a backslash whose next unit is
///       the end, WS, `;` or a closer. Regions are disjoint (cues of both kinds never overlap:
///       each is `cookie` followed only by quotes, `]`, SP, `:` or `=`).
///    c. Pair: a run of 1 to 256 name units, then `=` whose next unit is not `=`, then an
///       optional single `"`, then the value: the longest run of value units, also stopping
///       at `,` and at the region's end.
///    d. Hard boundary: a name at the region start or after `;` or `,`, each plus inline WS.
///       Inline WS may also stand between the name and `=` and between `=` and the value.
///    e. Soft boundary: a name after inline WS that follows the previous pair's value (or, when
///       13c took an opening `"`, the `"` right after that value: `sid="abc" tok=<v>`), or
///       after exactly one bare word (1 to 256 name units, then inline WS, with no `=` next)
///       that itself starts at a hard boundary or right after a value. The pair must be tight
///       here: nothing between the name, `=` and the value. Anywhere else the pass skips to
///       the next `;` or `,` in the region.
///    f. Verdict: rule 5 on the value. An accepted value is one hit, the value only: no tail,
///       no quote. Ranges hold only value units, so rule 11's shape holds after the union.
///    g. Commas in an assignment cue's region: no chain reads that region, so where rules 1 to 11
///       would judge a head with its commas (`Cookie: sid=abc,<v>`), rule 13 stopped at the `,`
///       and judged only `abc` when the same pair sat in `document.cookie = "..."`. So when a
///       value there stopped at a `,`, the whole run of value units from the value's start
///       (commas included, up to the region end) is judged too, and an accepted run is one hit,
///       merged with the hits inside it. A later pair inside a judged run shares that run's end,
///       so its run is not measured again; while no accepted run reaches that end (the outer run
///       was refused: `next=https://x,sid=abc,<v>`), the later pair's value is judged up to that
///       end too, and once one is accepted the pairs after it are inside its hit. At most K = 4
///       inner pairs per run are judged that way (``innerPairCap``): each verdict reads up to
///       4096 code points, and judging every pair of a long refused run (`a=/x/y,` repeated)
///       cost about 300 times 9f00428's time. The cap's own worst case is many short refused
///       runs of more than K pairs each, measured at 400k units: K = 4 about 3 to 3.6 times
///       9f00428 (K = 16: about 8.6). Past the cap an inner pair is judged only at its own
///       comma, as before this rule, so a run whose secret pair comes after 4 refused inner
///       pairs (`next=https://x,` then 4 `a=https://y,` then `sid=abc,<v>`) still keeps
///       `abc,<v>`. Main leaves the same shape on a `Cookie:` header (`Cookie:
///       next=https://x,sid=abc,<v>`).
///
/// Linear: one forward pass over the precomputed cue list. Rule 3 reads a name's end from a
/// table built in one backward pass, so a run of cues with no space between them
/// (`Cookie:Cookie:...`) is not read again from every later cue. The `;` search in rule 8 never
/// looks past the next cue start (`Cookie: ` repeated would be quadratic without that bound). A
/// failed closing-quote search in rule 4 runs to the line end, and the next one on that line
/// would have to start at a `"` it already passed, so it fails at most once per line. Verdict
/// input is capped at 4096 code points. Rule 10b's second reading is one more such pass, run
/// only when the first kept a cue inside an accepted head. Rule 13 reads each region once,
/// forward (finding the region's end is a second forward read of the same units, a third for
/// rule 1 regions when assignment cues are filtered, and 13g's whole runs a fourth, since each
/// run is measured once), and regions are disjoint, so it adds a constant number of reads per
/// unit. 13g's verdicts for the pairs inside a refused run are at most K per run, each reading
/// at most 4096 code points and no more than the run, so they add at most K reads per unit.
///
/// With the floor (rule 12), ``ranges(in:)`` is a superset of the regex by construction, also for
/// values longer than 4096 code points, where the regex resumed mid-value.
enum CookieChainMain85B3121 {
    /// A cookie value: quoted, or up to the next ";" or whitespace. Either may be empty
    /// (`foo=;`, `foo="";`). Set-Cookie still uses it in its regex; here it is half of
    /// ``referencePattern``.
    static let valuePattern = #"(?:"([^"\r\n]{0,4096})"|([^;\s"]{0,4096}))"#

    /// The Cookie rule's own pass, as its `pattern`: the chained regex, unchanged from before the
    /// scanner, so it is also the key `Redactor` uses to tell a builtin, the floor in
    /// ``ranges(in:)`` and the oracle for the superset test. The first pair follows "Cookie:";
    /// each later one is chained with \G (the end of the previous match) and a ";". The scanner
    /// adds its hits as late hits, after every rule.
    static let referencePattern =
        #"(?:(?<!Set-)\bCookie["']?[ \t]*:[ \t]*["']?|\G(?<=.)[ \t]*;[ \t]*)[^\s=;,"]{1,256}="# + valuePattern

    /// Swift: one cue (rule 1). `start` is the `c` of `cookie`, `end` is just after the cue,
    /// `quote` is Q (rule 2). `assigned` marks rule 13a's assignment cues.
    private struct Cue { let start: Int; let end: Int; let quote: UInt16?; var assigned = false }

    private static let dq: UInt16 = 0x22, sq: UInt16 = 0x27, backtick: UInt16 = 0x60
    private static let semi: UInt16 = 0x3B, eq: UInt16 = 0x3D, comma: UInt16 = 0x2C, colon: UInt16 = 0x3A
    private static let backslash: UInt16 = 0x5C

    /// Unicode White_Space, which is what ICU's `\s` matches.
    private static func isWS(_ c: UInt16) -> Bool {
        switch c {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: return true
        default: return false
        }
    }
    private static func isLineBreak(_ c: UInt16) -> Bool { c == 0x0A || c == 0x0D }
    private static func isSP(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 }
    /// White_Space that is not a line end: what OCR leaves between a dangling quote and a value
    /// (space, tab, NBSP, ideographic space). A value unit stops at any of them.
    private static func isInlineWS(_ c: UInt16) -> Bool { isWS(c) && !isLineBreak(c) }
    private static func isNameUnit(_ c: UInt16) -> Bool { !isWS(c) && c != eq && c != semi && c != comma && c != dq }
    private static func isValueUnit(_ c: UInt16) -> Bool { !isWS(c) && c != semi && c != dq }
    /// ASCII word character. Never narrower than ICU's `\b` word class, so a cue the regex
    /// found is never refused here.
    private static func isASCIIWord(_ c: UInt16) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F
    }
    private static func isCloser(_ c: UInt16) -> Bool { c == comma || c == 0x29 || c == 0x5D || c == 0x7D }
    private static func asciiLower(_ c: UInt16) -> UInt16 { (c >= 0x41 && c <= 0x5A) ? c + 32 : c }

    /// Swift: every cue in the text, left to right (rules 1 and 2).
    private static func cues(in u: [UInt16]) -> [Cue] {
        var out: [Cue] = []
        let n = u.count
        let word = Array("cookie".utf16)
        var i = 0
        while i + 6 <= n {
            defer { i += 1 }
            guard asciiLower(u[i]) == word[0] else { continue }
            var isWord = true
            for k in 1..<6 {
                let c = u[i + k]
                // The fourth letter, `k`, may be the Kelvin sign.
                let ok = k == 3 ? (asciiLower(c) == word[3] || c == 0x212A) : asciiLower(c) == word[k]
                if !ok { isWord = false; break }
            }
            guard isWord else { continue }
            if i > 0, isASCIIWord(u[i - 1]) { continue }
            if i >= 4, asciiLower(u[i - 4]) == 0x73, asciiLower(u[i - 3]) == 0x65,
               asciiLower(u[i - 2]) == 0x74, u[i - 1] == 0x2D { continue }        // "Set-"
            var j = i + 6
            var quotedWord = false
            if j < n, u[j] == dq || u[j] == sq { j += 1; quotedWord = true }
            while j < n, isSP(u[j]) { j += 1 }
            guard j < n, u[j] == colon else { continue }
            j += 1
            while j < n, isSP(u[j]) { j += 1 }
            var q: UInt16?
            if j < n, u[j] == dq || u[j] == sq {
                q = u[j]; j += 1
            } else if !quotedWord, i > 0, u[i - 1] == dq || u[i - 1] == sq || u[i - 1] == backtick {
                q = u[i - 1]
            }
            out.append(Cue(start: i, end: j, quote: q))
        }
        return out
    }

    /// Swift: the verdict (rule 5) on `u[a..<b]`, cut to its first 4096 code points.
    private static func accepts(_ u: [UInt16], _ a: Int, _ b: Int) -> Bool {
        var end = a, codePoints = 0
        while end < b, codePoints < 4096 {
            end += 1
            // A surrogate pair is one code point.
            if end < b, u[end] >= 0xDC00, u[end] <= 0xDFFF { end += 1 }
            codePoints += 1
        }
        return Validators.secretValue(String(decoding: u[a..<end], as: UTF16.self))
    }

    /// Swift: ``referencePattern`` compiled once. `Redactor` compiles the same pattern for the
    /// Cookie rule and skips the rule when it does not compile, so this is never nil while the
    /// rule runs.
    private static let referenceRegex = try? NSRegularExpression(pattern: referencePattern, options: [.caseInsensitive])

    /// Swift: rule 12. What the old regex redacted: the first capture group that took part in
    /// each match, kept when `Validators.secretValue` accepts it.
    private static func referenceValues(in text: String) -> [NSRange] {
        guard let re = referenceRegex else { return [] }
        let ns = text as NSString
        var out: [NSRange] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var group: NSRange?
            for i in 1..<m.numberOfRanges where m.range(at: i).location != NSNotFound { group = m.range(at: i); break }
            guard let g = group, g.length > 0, Validators.secretValue(ns.substring(with: g)) else { continue }
            out.append(g)
        }
        return out
    }

    /// Swift: two sorted lists of ranges as one sorted list, overlapping ranges merged.
    private static func union(_ a: [NSRange], _ b: [NSRange]) -> [NSRange] {
        var out: [NSRange] = []
        for r in (a + b).sorted(by: { $0.location < $1.location }) {
            if let last = out.last, r.location < NSMaxRange(last) {
                out[out.count - 1] = NSRange(location: last.location, length: max(NSMaxRange(last), NSMaxRange(r)) - last.location)
            } else {
                out.append(r)
            }
        }
        return out
    }

    /// The Cookie values to redact, as UTF-16 ranges into `text`. See the rules above.
    static func ranges(in text: String) -> [NSRange] {
        let u = Array(text.utf16)
        let cues = cues(in: u)
        let looseCues = withAssignmentCues(u, cues)
        if looseCues.isEmpty { return [] }
        let loose = looseRanges(u, looseCues)
        // The regex's cue is never wider than rule 1's, so with no rule 1 cue it finds nothing
        // either, and neither do rules 1 to 11: only rule 13's assignment cues can be left.
        if cues.isEmpty { return loose }
        return union(union(chainRanges(u, cues), loose), referenceValues(in: text))
    }

    /// Swift: rules 1 to 11 (and 10b) and rule 13, with no floor: the Cookie rule's late hits
    /// (its own regex pass already holds the floor's values).
    static func scannerRanges(in text: String) -> [NSRange] {
        let u = Array(text.utf16)
        let cues = cues(in: u)
        let looseCues = withAssignmentCues(u, cues)
        if looseCues.isEmpty { return [] }
        let loose = looseRanges(u, looseCues)
        if cues.isEmpty { return loose }
        return union(chainRanges(u, cues), loose)
    }

    /// Swift: rules 1 to 11 with rule 10b, and no rule 13, kept reachable so
    /// `testScannerCoversTheChainedRegex` can still aim at exactly these rules.
    static func chainRanges(in text: String) -> [NSRange] {
        let u = Array(text.utf16)
        let cues = cues(in: u)
        if cues.isEmpty { return [] }
        return chainRanges(u, cues)
    }

    /// Swift: rule 13a's assignment cues, left to right: `cookie`, an optional quote and `]`,
    /// `=` (not `==`), and a required opening quote Q. Rule 1's word test is repeated here
    /// rather than shared, so ``cues(in:)`` (rule 1) stays exactly as it was.
    private static func assignmentCues(in u: [UInt16]) -> [Cue] {
        var out: [Cue] = []
        let n = u.count
        let word = Array("cookie".utf16)
        var i = 0
        while i + 6 <= n {
            defer { i += 1 }
            guard asciiLower(u[i]) == word[0] else { continue }
            var isWord = true
            for k in 1..<6 {
                let c = u[i + k]
                // The fourth letter, `k`, may be the Kelvin sign, as in rule 1.
                let ok = k == 3 ? (asciiLower(c) == word[3] || c == 0x212A) : asciiLower(c) == word[k]
                if !ok { isWord = false; break }
            }
            guard isWord else { continue }
            if i > 0, isASCIIWord(u[i - 1]) { continue }                       // `set_cookie`
            if i >= 4, asciiLower(u[i - 4]) == 0x73, asciiLower(u[i - 3]) == 0x65,
               asciiLower(u[i - 2]) == 0x74, u[i - 1] == 0x2D { continue }        // "Set-"
            var j = i + 6
            if j < n, u[j] == dq || u[j] == sq { j += 1 }                     // `['Cookie'`
            if j < n, u[j] == 0x5D { j += 1 }                                  // `]`
            while j < n, isSP(u[j]) { j += 1 }
            guard j < n, u[j] == eq, !(j + 1 < n && u[j + 1] == eq) else { continue }   // `=`, not `==`
            j += 1
            while j < n, isSP(u[j]) { j += 1 }
            guard j < n, u[j] == dq || u[j] == sq || u[j] == backtick else { continue }
            out.append(Cue(start: i, end: j + 1, quote: u[j], assigned: true))
        }
        return out
    }

    /// Swift: rule 1's cues and the assignment cues as one list sorted by start (both inputs
    /// are sorted, so this is a merge). An assignment cue that starts inside a rule 1 cue's own
    /// region is dropped (13a), so it cannot cut that region short.
    private static func withAssignmentCues(_ u: [UInt16], _ cues: [Cue]) -> [Cue] {
        var more = assignmentCues(in: u)
        if more.isEmpty { return cues }
        if !cues.isEmpty {
            // Each rule 1 cue's region as rule 13b draws it with rule 1 cues alone, then keep only
            // the assignment cues outside all of them. Both lists are sorted, so one pointer
            // walks the regions while the filter walks the assignment cues: linear.
            var regions: [(start: Int, end: Int)] = []
            regions.reserveCapacity(cues.count)
            for (k, cue) in cues.enumerated() {
                let limit = k + 1 < cues.count ? cues[k + 1].start : u.count
                regions.append((cue.end, regionEnd(u, cue, limit: limit)))
            }
            var r = 0
            more = more.filter { a in
                while r < regions.count, regions[r].end <= a.start { r += 1 }
                return !(r < regions.count && regions[r].start <= a.start)
            }
            if more.isEmpty { return cues }
        }
        var out: [Cue] = []
        out.reserveCapacity(cues.count + more.count)
        var a = 0, b = 0
        while a < cues.count || b < more.count {
            if b >= more.count || (a < cues.count && cues[a].start < more[b].start) {
                out.append(cues[a]); a += 1
            } else {
                out.append(more[b]); b += 1
            }
        }
        return out
    }

    /// Swift: rule 13, loose pairs, over the given cues (sorted by start and disjoint, as
    /// ``cues(in:)`` returns them).
    private static func looseRanges(_ u: [UInt16], _ cues: [Cue]) -> [NSRange] {
        let n = u.count
        var out: [NSRange] = []
        for (k, cue) in cues.enumerated() {
            // 13b: the region runs from the cue's end up to the next cue's start, cut short at a
            // line end or at the header's own closing quote Q (see regionEnd).
            let limit = k + 1 < cues.count ? cues[k + 1].start : n
            loosePairs(u, from: cue.end, to: regionEnd(u, cue, limit: limit), assigned: cue.assigned, into: &out)
        }
        return out
    }

    /// Swift: 13b, where a cue's region ends: the first line end before `limit` (the next cue's
    /// start), or the header's own closing quote Q (a Q with a backslash before it is an escaped
    /// quote inside the value, `"a=\"x\"; ..."`, and does not close); `limit` when neither.
    private static func regionEnd(_ u: [UInt16], _ cue: Cue, limit: Int) -> Int {
        let n = u.count
        var end = cue.end
        while end < limit, !isLineBreak(u[end]) {
            if let q = cue.quote, u[end] == q, end == 0 || u[end - 1] != backslash,
               end + 1 >= n || isWS(u[end + 1]) || u[end + 1] == semi || isCloser(u[end + 1]) { break }
            end += 1
        }
        return end
    }

    /// Swift: 13g's cap, K: how many inner pairs of one refused comma run are judged to the
    /// run's end. Each such verdict reads up to 4096 code points, so the cap bounds that work
    /// at K verdicts per run (at most K times the run's length).
    static let innerPairCap = 4

    /// Swift: 13c to 13g inside one region `u[r0..<r1]`, appending accepted values to `out`.
    /// `assigned`: the region belongs to an assignment cue (13g).
    private static func loosePairs(_ u: [UInt16], from r0: Int, to r1: Int, assigned: Bool, into out: inout [NSRange]) {
        /// Where the pass stands: which kind of pair may start at the current position.
        enum Boundary {
            case hard        // 13d: region start, or after `;` or `,` (spaces allowed around `=`)
            case afterValue  // 13e: after inline WS that follows a pair's value (a dropped `;`)
            case afterWord   // 13e: after one bare word (a name split by one space)
            case none        // anywhere else: skip to the next `;` or `,`
        }
        /// The first position at or after `i` that is not inline WS (r1 at the most).
        func skipWS(_ i: Int) -> Int {
            var j = i
            while j < r1, isInlineWS(u[j]) { j += 1 }
            return j
        }
        /// One accepted range, merged into the last one when they overlap (13g's whole run
        /// holds the pieces after its commas), so `out` stays sorted and disjoint.
        func add(_ a: Int, _ b: Int) {
            if let last = out.last, a < NSMaxRange(last) {
                out[out.count - 1] = NSRange(location: last.location, length: max(NSMaxRange(last), b) - last.location)
            } else {
                out.append(NSRange(location: a, length: b - a))
            }
        }
        var p = skipWS(r0)
        var at = Boundary.hard
        var judgedRunEnd = r0   // 13g: the end of the last run of value units judged whole
        var runRefused = false  // 13g: no accepted range reaches that end yet
        var innerLeft = 0       // 13g: inner pairs this refused run may still judge to its end
        while p < r1 {
            if at == .none {
                // Resync: only a `;` or `,` starts a new pair here, so prose stays prose.
                while p < r1, u[p] != semi, u[p] != comma { p += 1 }
                if p >= r1 { break }
            }
            if u[p] == semi || u[p] == comma { p = skipWS(p + 1); at = .hard; continue }
            // The name: a run of name units right here (it may be empty).
            var e = p
            while e < r1, isNameUnit(u[e]) { e += 1 }
            let nameOK = e > p && e - p <= 256
            // Then `=` (not `==`). After a hard boundary inline WS may come before it.
            let eqAt = at == .hard ? skipWS(e) : e
            if nameOK, eqAt < r1, u[eqAt] == eq, !(eqAt + 1 < u.count && u[eqAt + 1] == eq) {
                // The value, after optional inline WS (hard boundary only) and one optional `"`.
                var v0 = at == .hard ? skipWS(eqAt + 1) : eqAt + 1
                let opened = v0 < r1 && u[v0] == dq
                if opened { v0 += 1 }
                var v1 = v0
                while v1 < r1, isValueUnit(u[v1]), u[v1] != comma { v1 += 1 }
                if v1 > v0, accepts(u, v0, v1) { add(v0, v1) }
                // 13g: in an assignment cue's region no chain judges the run with its commas, so
                // a value that stopped at `,` is judged whole too. A pair inside a run already
                // judged shares that run's end; it is judged to that end only while no accepted
                // range reaches it (`next=https://x,sid=abc,<v>`: the outer run is refused, the
                // inner one is not), and for at most `innerPairCap` inner pairs per run. Past the
                // cap an inner pair is judged only at its own comma (above), as before.
                if assigned, v1 < r1, u[v1] == comma {
                    if v1 >= judgedRunEnd {
                        var f = v1
                        while f < r1, isValueUnit(u[f]) { f += 1 }
                        judgedRunEnd = f
                        runRefused = !accepts(u, v0, f)
                        innerLeft = innerPairCap
                        if !runRefused { add(v0, f) }
                    } else if runRefused, innerLeft > 0 {
                        innerLeft -= 1
                        if accepts(u, v0, judgedRunEnd) {
                            add(v0, judgedRunEnd)
                            runRefused = false
                        }
                    }
                }
                // The closing quote of a value whose opening quote was taken (13e).
                let after = opened && v1 < r1 && u[v1] == dq ? v1 + 1 : v1
                // Inline WS after a value: a pair may follow with its `;` dropped (13e).
                // Anything else (`;`, `,`, a `"` that is not that closing quote, the region end) resyncs.
                if after < r1, isInlineWS(u[after]) { p = skipWS(after); at = .afterValue } else { p = after; at = .none }
                continue
            }
            // No pair here. One bare word after a hard boundary or a value may stand before a
            // tight pair (13e): a name, inline WS, and no `=` after that WS.
            if nameOK, at == .hard || at == .afterValue, e < r1, isInlineWS(u[e]) {
                let next = skipWS(e)
                if next < r1, u[next] != eq { p = next; at = .afterWord; continue }
            }
            p = e; at = .none
        }
    }

    /// Swift: rules 1 to 11, over the cues of rule 1, with rule 10b's second reading unioned in
    /// when the first reading kept a cue inside an accepted head.
    private static func chainRanges(_ u: [UInt16], _ cues: [Cue]) -> [NSRange] {
        let n = u.count
        // Rule 3's name end for every position, built in one backward pass: the first unit at or
        // after i that is not a name unit (n at the end). Both readings share it.
        var nameStop = [Int](repeating: n, count: n + 1)
        var b = n - 1
        while b >= 0 { nameStop[b] = isNameUnit(u[b]) ? nameStop[b + 1] : b; b -= 1 }
        // The first reading is main's scanner, unchanged.
        var keptCue = false
        let first = scan(u, cues, nameStop, cutAccepted: false, keptCue: &keptCue)
        guard keptCue else { return first }
        // Rule 10b (CHE-175): read again, cutting accepted heads at a cue too, and add those
        // hits. A union never takes a range away, so nothing the first reading hid shows.
        var unused = false
        return union(first, scan(u, cues, nameStop, cutAccepted: true, keptCue: &unused))
    }

    /// Swift: one forward reading under rules 1 to 11. With `cutAccepted` (rule 10b's second
    /// reading) a head that holds a cue start is cut at it whatever its verdict, not only when it
    /// is refused. `keptCue` is set when an accepted head kept a cue start inside it (the case
    /// rule 10b reads again).
    private static func scan(_ u: [UInt16], _ cues: [Cue], _ nameStop: [Int], cutAccepted: Bool,
                             keptCue: inout Bool) -> [NSRange] {
        let n = u.count
        var out: [NSRange] = []
        var ci = 0              // index of the next cue to consider
        var p = 0               // scan position
        var cutUntil = 0        // end of the current cut stretch (rule 10)

        /// The start of the first cue at or after `s` (n when none). Moves `ci` forward.
        func nextCueStart(_ s: Int) -> Int {
            while ci < cues.count, cues[ci].start < s { ci += 1 }
            return ci < cues.count ? cues[ci].start : n
        }
        /// Rule 9: the index of a cue that starts in [a, b) and ends after b, if any.
        func straddler(_ a: Int, _ b: Int) -> Int? {
            var k = ci
            while k > 0, cues[k - 1].start >= a { k -= 1 }
            var found: Int?
            while k < cues.count, cues[k].start < b {
                if cues[k].start >= a, cues[k].end > b { found = k }
                k += 1
            }
            return found
        }
        /// After a `"` at i - 1: does it close (end, WS, `;` or a closer next)?
        func closes(after i: Int) -> Bool {
            i >= n || isWS(u[i]) || u[i] == semi || isCloser(u[i])
        }
        /// A hit with trailing WS dropped; nothing when that leaves it empty.
        func hit(_ a: Int, _ b: Int) {
            var e = b
            while e > a, isWS(u[e - 1]) { e -= 1 }
            if e > a { out.append(NSRange(location: a, length: e - a)) }
        }
        /// Rule 8. The position to read the next pair at, or nil when the chain ends (p then
        /// moves to where the search stopped: no cue starts before it).
        func resync(_ s: Int) -> Int? {
            let stop = nextCueStart(s)
            var j = s
            while j < stop, !isLineBreak(u[j]) {
                if u[j] == semi {
                    j += 1
                    while j < n, isSP(u[j]) { j += 1 }
                    return j
                }
                j += 1
            }
            p = j
            return nil
        }

        chains: while true {
            guard nextCueStart(p) < n else { break }
            let cue = cues[ci]
            ci += 1
            p = cue.end
            let q = cue.quote
            pairs: while true {
                // Rule 3: the name, then `=`.
                let e = nameStop[p]
                guard e < n, u[e] == eq else {
                    if let np = resync(p) { p = np; continue pairs }
                    continue chains
                }
                let h0 = e + 1
                let inCut = h0 < cutUntil
                var unquotedStart: Int? = nil   // rule 4's start from a doubled quote (CHE-146 item 6)

                // Rule 4, quoted head; then rules 7, 9 and 10.
                if h0 < n, u[h0] == dq {
                    var c = h0 + 1
                    while c < n, u[c] != dq, !isLineBreak(u[c]) { c += 1 }
                    if c < n, u[c] == dq {
                        let i0 = h0 + 1, i1 = c
                        let cueInside = nextCueStart(i0)
                        if inCut, cueInside < i1 {
                            if accepts(u, i0, cueInside) { hit(i0, cueInside) }
                            p = cueInside; continue chains
                        }
                        let quotedAccepted = accepts(u, i0, i1)
                        if quotedAccepted, cueInside < i1, !cutAccepted { keptCue = true }
                        if quotedAccepted, !(cutAccepted && cueInside < i1) {
                            out.append(NSRange(location: i0, length: i1 - i0))
                        } else if cueInside < i1 {
                            cutUntil = i1
                            if accepts(u, i0, cueInside) { hit(i0, cueInside) }
                            p = cueInside; continue chains
                        }
                        if let k = straddler(i0, i1) { ci = k; p = cues[k].start; continue chains }
                        // CHE-146 item 6: `sid=""<value>`, a doubled opening quote with no closing
                        // quote after it. The empty pair is refused above; when a value unit follows
                        // the second quote, that value is read as an unquoted head (fall through).
                        // Inline WS and further `"` before the value are skipped too (`sid="" <v>`,
                        // `sid="""<v>`: items 5 and 6 together). The skipped stretch holds no `;`,
                        // line end or cue start, so the resync paths below reach the pair main's
                        // rule 8 reached from `i1 + 1`. `sid=""; b=2` and `sid=""  ;` reach `;`
                        // (not a value unit) and keep the path below.
                        var vk = i1 + 1
                        let skipLimit = nextCueStart(vk)
                        while vk < skipLimit, isInlineWS(u[vk]) || u[vk] == dq { vk += 1 }
                        // A pair holding only inline WS (`sid=" "<v>`) is the same OCR failure as an
                        // empty one; it was refused above, so it takes this branch too.
                        if (i0..<i1).allSatisfy({ isInlineWS(u[$0]) }), vk < skipLimit, isValueUnit(u[vk]) {
                            unquotedStart = vk
                        } else {
                            var k = i1 + 1
                            while k < n, isSP(u[k]) { k += 1 }
                            if k < n, u[k] == semi {
                                k += 1
                                while k < n, isSP(u[k]) { k += 1 }
                                p = k; continue pairs
                            }
                            if let np = resync(i1 + 1) { p = np; continue pairs }
                            continue chains
                        }
                    }
                }

                // Rule 4, unquoted head. Inside a cut stretch it also stops at the next cue. A `"`
                // here opens a quote that never closes on this line (the quoted branch above took
                // every closed one): it is skipped, so the value after it is judged (OCR often
                // drops a closing quote; read whole, the head stopped at the `"` and came out empty).
                // Not the header's own closing quote (Q is `"` and the `"` closes): 6d ends the
                // chain there, as before (`-H "Cookie: sid=" ; note=...`).
                let headerCloses = q == dq && h0 < n && u[h0] == dq && closes(after: h0 + 1)
                var v0 = unquotedStart ?? (h0 < n && u[h0] == dq && !headerCloses ? h0 + 1 : h0)
                var skippedSpace = false
                // CHE-146 item 5: inline WS after that opening quote (`sid=" <value>`, also NBSP
                // or an ideographic space from OCR) is skipped, so the value after it is judged
                // instead of the empty head at the space.
                if unquotedStart == nil, v0 > h0 {
                    let before = v0
                    let skipLimit = nextCueStart(v0)
                    while v0 < skipLimit, isInlineWS(u[v0]) { v0 += 1 }
                    skippedSpace = v0 > before
                }
                // A head the item 5 or item 6 fix moved past an empty one. On main that head ended
                // at the space or between the quotes and rule 8 read on, so the chain-end paths
                // below resync for these instead of ending, and a later pair is never lost.
                let newStart = unquotedStart != nil || skippedSpace
                let cueInside = nextCueStart(v0)
                // A new head also stops at the next cue start: main's rule 8 stopped there and
                // read that cue's chain, so an accepted new head must not swallow the cue.
                let limit = inCut || newStart ? cueInside : n
                var h1 = v0
                while h1 < limit, isValueUnit(u[h1]) { h1 += 1 }
                let accepted = accepts(u, v0, h1)
                // A new head that reached a cue: a hit if accepted, then that cue's chain, as main.
                if newStart, h1 == cueInside, h1 < n {
                    if accepted { hit(v0, h1) }
                    p = h1; continue chains
                }
                // Rule 10: inside a cut stretch, a head that reached a cue ends there.
                if inCut, h1 == cueInside, h1 < n {
                    if accepted { hit(v0, h1) }
                    p = h1; continue chains
                }
                // Rule 10: a refused head that holds a cue start begins a cut stretch. In rule
                // 10b's second reading an accepted one does too.
                if accepted, !inCut, cueInside < h1, !cutAccepted { keptCue = true }
                if !accepted || cutAccepted, !inCut, cueInside < h1 {
                    cutUntil = h1
                    if accepts(u, v0, cueInside) { hit(v0, cueInside) }
                    p = cueInside; continue chains
                }
                // 6a, rule 9.
                if let k = straddler(v0, h1) {
                    if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                    ci = k; p = cues[k].start; continue chains
                }
                var k = h1
                while k < n, isSP(u[k]) { k += 1 }
                // 6b: SP* then `;`.
                if k < n, u[k] == semi {
                    if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                    k += 1
                    while k < n, isSP(u[k]) { k += 1 }
                    p = k; continue pairs
                }
                // 6c: SP* then a line end.
                if k >= n || isLineBreak(u[k]) {
                    if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                    p = k; continue chains
                }
                // 6d: the head stopped at a `"` that closes.
                if h1 < n, u[h1] == dq, closes(after: h1 + 1) {
                    if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                    if q == dq, !newStart { p = h1 + 1; continue chains }
                    if let np = resync(h1 + 1) { p = np; continue pairs }
                    continue chains
                }
                // 6e: a `'` or backtick header whose head ends with that quote, then only
                // closers, then WS.
                if let qq = q, qq != dq, h1 < n, isWS(u[h1]) {
                    var t = h1
                    while t > v0, isCloser(u[t - 1]) { t -= 1 }
                    if t > v0, u[t - 1] == qq {
                        if accepted { out.append(NSRange(location: v0, length: h1 - v0)) }
                        if newStart {
                            if let np = resync(h1) { p = np; continue pairs }
                            continue chains
                        }
                        p = h1; continue chains
                    }
                }
                // 6f: a malformed segment.
                guard accepted else {
                    if let np = resync(h1) { p = np; continue pairs }
                    continue chains
                }
                let stop = nextCueStart(h1)
                var j = h1
                var headerClosed = false
                while j < stop, !isLineBreak(u[j]), u[j] != semi {
                    if u[j] == dq, closes(after: j + 1) { headerClosed = q == dq; break }
                    if let qq = q, qq != dq, u[j] == qq, j + 1 >= n || isWS(u[j + 1]) || isCloser(u[j + 1]) {
                        headerClosed = true; break
                    }
                    j += 1
                }
                hit(v0, j)
                if headerClosed, !newStart { p = j + 1; continue chains }
                if let np = resync(j) { p = np; continue pairs }
                continue chains
            }
        }
        return out
    }
}
