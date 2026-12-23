// Swift. CHE-254: decoded views of markup source, so a secret written with an escape (an HTML or
// XML character reference, an RTF \'hh or \uN escape) or split by markup (an empty tag, a
// comment, two CDATA sections, an RTF group or optional hyphen) still meets the rules.
//
// The text-file lane reads RTF, HTML and XML as source. The rules see `&#65;KIA...` and find
// nothing; the reader of the output (a model) decodes it straight back to the key. These views
// are what a browser or a word processor would show, built loosely: every view errs towards
// joining and decoding more, never less, because a view is only used when the rules find
// something in it that the source pass did not.
import Foundation

public enum MarkupDecode {
    /// Whether the decoded views write a decoded CR as LF (CHE-841). On by default; off only while
    /// ``Redactor/redactMarkup(_:format:)`` runs main's reading for its check, so that reading is
    /// exactly the one before CHE-841.
    @TaskLocal static var foldsLineEnds = true

    /// Set while a reading runs to learn whether a view folded a CR (CHE-841); only then can the
    /// folded reading differ from main's (Fable review: a prediction from the input misses CRs
    /// a source-pass mask or a deeper decode brings out).
    final class FoldWitness { var folded = false }
    @TaskLocal static var foldWitness: FoldWitness? = nil

    /// `text` with ``LineEnds/lf(_:)`` when ``foldsLineEnds`` is on.
    private static func folded(_ text: String) -> String {
        guard foldsLineEnds, text.unicodeScalars.contains("\r") else { return text }
        foldWitness?.folded = true
        return LineEnds.lf(text)
    }

    /// How a text file's source is decoded before a second redaction pass.
    public enum Format: Equatable {
        /// HTML and XML (and the XML family: XHTML, storyboards, RSS). One decoder for both:
        /// HTML's named references in an XML file only add places a secret can be found.
        case markup
        /// Rich Text Format source.
        case rtf
    }

    // MARK: - HTML and XML

    /// The mark a separated view puts where it sets text apart (a block tag, an RTF destination),
    /// for ``Redactor/redactMarkup(_:format:)``. U+2029 PARAGRAPH SEPARATOR: whitespace and a line
    /// end to every rule, so no rule's value runs across it, and rare enough in a source file that
    /// removing every one of them gives the joined view without parsing the source again.
    public static let viewBreak = "\u{2029}"

    /// The mark the RTF split base puts where a group the separated view joins opens or closes
    /// (``rtfView(_:separated:breakMark:groupMark:)``). U+FDD0, a noncharacter, which no text
    /// should hold; the split views take the next one up (to U+FDEF) when the source or its text
    /// holds it.
    static let groupMark = String(Unicode.Scalar(0xFDD0 as UInt32)!)

    /// The source with every character reference decoded and CDATA markers removed; tags,
    /// comments and attributes stay where they are. Decoding repeats (up to three rounds) so a
    /// doubly escaped `&amp;#65;` comes out as `A` too.
    ///
    /// The tags stay exactly the tags of the source: a reference that decodes to `<`, `>`, `"` or
    /// `'`, and those characters inside CDATA, come out as references (`&lt;` and the like), so a
    /// decoded `&lt;!--` never opens a comment that hides the rest of the file from the rendered
    /// views built after this one.
    ///
    /// `unjoined` builds the unjoined view, `keepSoftHyphens` the one the mixed twin starts
    /// from (``decodeReferences(_:keepMarkup:unjoined:keepSoftHyphens:)``).
    ///
    /// Line ends come out as LF (CHE-841): a CR a reference decodes to (`&#13;`, `&#xD;`,
    /// `&amp;#13;`) reads as `\n`, and an LF right after it folds into it, as ``LineEnds/lf(_:)``
    /// reads the source, so a custom rule written with a bare `\n` matches the view too. Only while
    /// ``foldsLineEnds`` is on; the redactor uses this reading only where it hides all that the
    /// reading with the CR kept hides (``Redactor/redactMarkup(_:format:)``).
    public static func decodedSource(_ text: String, unjoined: Bool = false, keepSoftHyphens: Bool = false) -> String {
        folded(decodeReferencesToFixedPoint(escapingCDATA(text), keepMarkup: true, unjoined: unjoined,
                                            keepSoftHyphens: keepSoftHyphens))
    }

    /// The text a reader sees: comments removed, CDATA content kept, references decoded.
    /// Attribute values go with their tags; ``decodedSource(_:)`` is the view that keeps them. One
    /// exception: a quoted value that holds markup (`data-content="<b>Key:</b> ..."`, as tooltip
    /// and popover scripts render it) is rendered the same way and comes after the body, each
    /// value starting on a line break and set off by `breakMark` when separated.
    ///
    /// Joined (the default), every tag goes with nothing in its place, so `AK<b></b>IA` and
    /// `AK<div></div>IA` are each one word. Separated, only the inline HTML tags (`<b>`, `<span>`,
    /// `<a>` and the like) go that way; every other tag, block HTML and every XML element, becomes
    /// `breakMark` (a line break unless the caller asks for another mark), as it renders, so
    /// `<td>ID</td><td>AKIA...` is not glued into `IDAKIA...`, where a rule anchored on a word
    /// boundary cannot see the key.
    ///
    /// One pass, as a browser tokenizes: a comment (`<!-- -->`, closing on `-->`, `--!>`, or at
    /// once as `<!-->` and `<!--->`), a CDATA section and a tag (a quoted attribute value may hold
    /// `>`) are each read whole, so `<!--` inside an attribute or CDATA is not a comment. The text
    /// between them is decoded on its own, so a tag ends a reference with no `;` (`&#x37<b>` is
    /// `7`). An unclosed comment hides the rest of the file in a browser; here only its `<!--`
    /// goes, so the view keeps what follows.
    ///
    /// `unjoined` builds the unjoined view, `keepSoftHyphens` the one the mixed twin starts
    /// from (``decodeReferences(_:keepMarkup:unjoined:keepSoftHyphens:)``).
    ///
    /// Line ends come out as LF, as in ``decodedSource(_:unjoined:keepSoftHyphens:)`` (CHE-841).
    /// The whole view is folded at the end, so a CR and an LF split by an inline tag or a comment
    /// (`&#13;<b></b>&#10;`) in the text it is given read as one line end; a block tag between
    /// them, a mark when separated, keeps them two. A text a folded view already masked holds an
    /// LF where the CR was, so there the pair reads as two line ends.
    public static func renderedText(_ text: String, separated: Bool = false, breakMark: String = "\n",
                                    unjoined: Bool = false, keepSoftHyphens: Bool = false) -> String {
        folded(renderedLines(text, separated: separated, breakMark: breakMark, unjoined: unjoined,
                             keepSoftHyphens: keepSoftHyphens))
    }

    /// ``renderedText(_:separated:breakMark:unjoined:keepSoftHyphens:)`` with its line ends as
    /// decoded. Attribute values recurse here, so the view is folded once, whole.
    private static func renderedLines(_ text: String, separated: Bool, breakMark: String,
                                      unjoined: Bool, keepSoftHyphens: Bool) -> String {
        let u = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var aside = String.UnicodeScalarView()   // markup inside attribute values, after the body
        var segment = String.UnicodeScalarView()
        func flush() {
            guard !segment.isEmpty else { return }
            out.append(contentsOf: decodeReferencesToFixedPoint(String(segment), unjoined: unjoined,
                                                                keepSoftHyphens: keepSoftHyphens).unicodeScalars)
            segment.removeAll()
        }
        // CHE-289: each closer is looked for once and remembered, so a file of unclosed openers
        // is read in one pass, not one scan to the end per opener.
        var commentClose = Finder("-->"), commentBang = Finder("--!>")
        var tags = TagScanner(count: u.count)
        var i = 0
        while i < u.count {
            guard u[i] == "<" else { segment.append(u[i]); i += 1; continue }
            if starts(u, at: i, with: "<!--") {
                flush()
                let j = i + 4
                if starts(u, at: j, with: ">") { i = j + 1; continue }
                if starts(u, at: j, with: "->") { i = j + 2; continue }
                // The first `-->` or `--!>` closes it; none, and only the `<!--` goes.
                let close = commentClose.next(u, from: j).map { $0 + 3 }
                let bang = commentBang.next(u, from: j).map { $0 + 4 }
                i = [close, bang].compactMap { $0 }.min() ?? j
                continue
            }
            if starts(u, at: i, with: "<![CDATA[") {
                flush()
                let j = i + 9
                let close = find(u, from: j, "]]>")
                segment.append(contentsOf: u[j..<(close ?? u.count)])
                flush()
                i = close.map { $0 + 3 } ?? u.count
                continue
            }
            if i + 1 < u.count, isTagStart(u[i + 1]), let end = tags.end(u, from: i) {
                flush()
                if separated && !inlineTags.contains(tagName(u, at: i)) {
                    out.append(contentsOf: breakMark.unicodeScalars)
                }
                // A quoted value with markup in it (tooltip and popover HTML) is rendered too, as
                // its own block after the body, so a key split by a tag inside it is one word
                // there, and nothing new is glued into the body text around the tag. Each value
                // starts on a real line break, which a caller removing `breakMark` keeps, so the
                // value is never glued onto the end of the body or onto the value before it.
                for value in markupValues(u, from: i, to: end) {
                    let rendered = renderedLines(value, separated: separated, breakMark: breakMark, unjoined: unjoined,
                                                 keepSoftHyphens: keepSoftHyphens)
                    aside.append("\n")
                    if separated { aside.append(contentsOf: breakMark.unicodeScalars) }
                    aside.append(contentsOf: rendered.unicodeScalars)
                    if separated { aside.append(contentsOf: breakMark.unicodeScalars) }
                }
                i = end
                continue
            }
            segment.append(u[i]); i += 1
        }
        flush()
        return String(out) + String(aside)
    }

    /// The quoted attribute values of the tag in `u[from..<to]` that hold a tag start (`<` and a
    /// letter, `/`, `!` or `?`), quote marks left out and references decoded, as a browser reads
    /// the value before a script renders it, so `&lt;wbr&gt;` counts as a tag. A value counts only
    /// when it is quoted right after `=` and its quote closes inside the tag, as
    /// ``TagScanner/end(_:from:)`` reads it.
    private static func markupValues(_ u: [Unicode.Scalar], from: Int, to: Int) -> [String] {
        var values: [String] = []
        var j = from + 1
        var lastNonSpace: Unicode.Scalar = "<"
        while j < to {
            let c = u[j]
            if (c == "\"" || c == "'") && lastNonSpace == "=" {
                guard let close = u[(j + 1)..<to].firstIndex(of: c) else { break }
                let value = decodeReferencesToFixedPoint(String(String.UnicodeScalarView(u[(j + 1)..<close])))
                let v = Array(value.unicodeScalars)
                if v.indices.contains(where: { k in v[k] == "<" && k + 1 < v.count && isTagStart(v[k + 1]) }) {
                    values.append(value)
                }
                lastNonSpace = c; j = close + 1; continue
            }
            if !(c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\u{0C}") { lastNonSpace = c }
            j += 1
        }
        return values
    }

    /// `<![CDATA[ ... ]]>` replaced by its content, with `<`, `>`, `"` and `'` in it written as
    /// references, so the content reads as text and leaves the tags as they were. An unclosed
    /// section runs to the end.
    static func escapingCDATA(_ s: String) -> String {
        guard s.contains("<![CDATA[") else { return s }
        var out = "", rest = s[...]
        while let open = rest.range(of: "<![CDATA[") {
            out += rest[..<open.lowerBound]
            let after = rest[open.upperBound...]
            let close = after.range(of: "]]>")
            for c in after[..<(close?.lowerBound ?? after.endIndex)].unicodeScalars {
                out += markupEscape[c] ?? String(c)
            }
            rest = close.map { after[$0.upperBound...] } ?? after[after.endIndex...]
        }
        return out + rest
    }

    /// The characters that would change the tags if a decoded reference wrote them raw.
    static let markupEscape: [Unicode.Scalar: String] = ["<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"]

    private static func starts(_ u: [Unicode.Scalar], at i: Int, with p: String) -> Bool {
        var j = i
        for c in p.unicodeScalars {
            guard j < u.count, u[j] == c else { return false }
            j += 1
        }
        return true
    }

    /// Where `p` next starts at or after `from`.
    private static func find(_ u: [Unicode.Scalar], from: Int, _ p: String) -> Int? {
        var i = from
        while i < u.count {
            if starts(u, at: i, with: p) { return i }
            i += 1
        }
        return nil
    }

    /// A tag starts with `<` and a letter, `/`, `!` or `?`. `a < b` and `<3` are text, as in a
    /// browser.
    private static func isTagStart(_ c: Unicode.Scalar) -> Bool {
        isLetter(c) || c == "/" || c == "!" || c == "?"
    }

    /// Where `pattern` next starts, remembering the last answer (CHE-289). The first match at or
    /// after `from` is also the first match from any later start up to that match, and no match
    /// stays no match, so a run of openers asking from rising positions shares one scan.
    private struct Finder {
        let pattern: String
        private var searchedFrom = Int.max
        private var found: Int? = nil
        init(_ pattern: String) { self.pattern = pattern }

        mutating func next(_ u: [Unicode.Scalar], from: Int) -> Int? {
            if from >= searchedFrom, found.map({ from <= $0 }) ?? true { return found }
            searchedFrom = from
            found = find(u, from: from, pattern)
            return found
        }
    }

    /// Where the tag opening at `i` ends (just past its `>`), or nil when no `>` follows. A value
    /// quoted right after `=` may hold `>`; when its quote never closes, the tag ends at the first
    /// `>` instead, so one stray quote cannot swallow the rest of the file.
    ///
    /// CHE-289: a scan that reaches the end of the file without a `>` is remembered. The scan
    /// carries one of four states (no quote, no quote right after `=`, inside `"`, inside `'`),
    /// and from a given position and state it always goes the same way, so a later tag that
    /// reaches a remembered position in the same state stops there with the same outcome instead
    /// of scanning to the end again. Each position and state is scanned to the end at most once.
    private struct TagScanner {
        /// Per position, two bits per state: 0 unknown, 1 reaches the end with no quote open,
        /// 2 reaches the end inside a quote. Empty until the first scan reaches the end.
        private var known: [UInt8] = []
        private var gt = Finder(">")
        private let count: Int
        init(count: Int) { self.count = count }

        /// The state after reading `c` in `state`, or nil when `c` ends the tag (`>` outside a
        /// quote).
        private static func step(_ c: Unicode.Scalar, _ state: Int) -> Int? {
            if state >= 2 { return c == (state == 2 ? "\"" : "'") ? 0 : state }
            if c == ">" { return nil }
            if (c == "\"" || c == "'") && state == 1 { return c == "\"" ? 2 : 3 }
            if c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\u{0C}" { return state }
            return c == "=" ? 1 : 0
        }

        mutating func end(_ u: [Unicode.Scalar], from i: Int) -> Int? {
            var j = i + 1
            var state = 0   // 0 no quote, 1 no quote and the last non-space was `=`, 2 in `"`, 3 in `'`
            var endsQuoted: Bool? = nil
            while j < u.count {
                if !known.isEmpty {
                    let k = (known[j] >> (state * 2)) & 3
                    if k != 0 { endsQuoted = k == 2; break }
                }
                guard let next = Self.step(u[j], state) else { return j + 1 }
                state = next
                j += 1
            }
            let quoted = endsQuoted ?? (state >= 2)
            if known.isEmpty { known = [UInt8](repeating: 0, count: count) }
            // Replay the same scan to mark every position and state it passed. The scan is
            // deterministic, so this costs a second pass over the same span and no extra memory.
            let bits: UInt8 = quoted ? 2 : 1
            var r = i + 1, rs = 0
            while r < j {
                known[r] |= bits << (rs * 2)
                rs = Self.step(u[r], rs)!   // no `>` outside a quote before `j`: the scan passed it
                r += 1
            }
            guard quoted, let g = gt.next(u, from: i + 1) else { return nil }
            return g + 1
        }
    }

    /// The tag name, lowercased: letters and digits after `<` or `</`.
    private static func tagName(_ u: [Unicode.Scalar], at i: Int) -> String {
        var j = i + 1
        if j < u.count && u[j] == "/" { j += 1 }
        guard j < u.count, isLetter(u[j]) else { return "" }
        var k = j
        while k < u.count, isAlnum(u[k]) { k += 1 }
        return String(String.UnicodeScalarView(u[j..<k])).lowercased()
    }

    /// HTML's inline (phrasing) elements: text on either side renders as one run.
    static let inlineTags: Set<String> = [
        "a", "abbr", "b", "bdi", "bdo", "cite", "code", "data", "del", "dfn", "em", "font", "i",
        "ins", "kbd", "mark", "q", "rp", "rt", "ruby", "s", "samp", "small", "span", "strike",
        "strong", "sub", "sup", "time", "tt", "u", "var", "wbr",
    ]

    /// A run of text in markup source, for the split views (CHE-403): where it sits in the
    /// source, in Unicode scalars, and what it reads as, references decoded.
    struct TextUnit: Equatable {
        var range: Range<Int>
        var text: String
    }

    /// The source cut into the runs of text between its markup, read as ``renderedText(_:separated:breakMark:)``
    /// reads it: comments, CDATA markers and tags are markup, CDATA content is text. Two places
    /// it reads more text than a browser shows, because a model reading the output sees them:
    /// a quoted attribute value with no tag in it is a run of its own (`value="AKIA..."`), and a
    /// tag still open at the end of the file (no `>` after it) is markup only up to its name and
    /// the space after it, so what follows (`<b IOSF...`) is text. A run that decodes to nothing
    /// is left out; ``viewBreak`` in a run reads as a line break.
    static func textUnits(_ text: String) -> [TextUnit] {
        let u = Array(text.unicodeScalars)
        var units: [TextUnit] = []
        var start = 0
        func cut(_ end: Int) {
            guard end > start else { return }
            let t = decodeReferencesToFixedPoint(String(String.UnicodeScalarView(u[start..<end])))
            if !t.isEmpty { units.append(TextUnit(range: start..<end, text: t.replacingOccurrences(of: viewBreak, with: "\n"))) }
        }
        // As in renderedText (CHE-289): each closer is looked for once and remembered, so a file
        // of unclosed openers is read in one pass.
        var commentClose = Finder("-->"), commentBang = Finder("--!>")
        var tags = TagScanner(count: u.count)
        var i = 0
        while i < u.count {
            guard u[i] == "<" else { i += 1; continue }
            if starts(u, at: i, with: "<!--") {
                // As in renderedText: the first `-->` or `--!>` closes it; none, and only the `<!--` goes.
                cut(i)
                let j = i + 4
                if starts(u, at: j, with: ">") { i = j + 1 } else if starts(u, at: j, with: "->") { i = j + 2 } else {
                    let close = commentClose.next(u, from: j).map { $0 + 3 }
                    let bang = commentBang.next(u, from: j).map { $0 + 4 }
                    i = [close, bang].compactMap { $0 }.min() ?? j
                }
                start = i
                continue
            }
            if starts(u, at: i, with: "<![CDATA[") {
                cut(i)
                start = i + 9
                let close = find(u, from: start, "]]>")
                cut(close ?? u.count)
                i = close.map { $0 + 3 } ?? u.count
                start = i
                continue
            }
            if i + 1 < u.count, isTagStart(u[i + 1]) {
                cut(i)
                if let end = tags.end(u, from: i) {
                    for value in plainValues(u, from: i, to: end) { start = value.lowerBound; cut(value.upperBound) }
                    i = end
                } else {
                    var j = i + 1
                    if j < u.count && u[j] == "/" { j += 1 }
                    while j < u.count, isAlnum(u[j]) { j += 1 }
                    while j < u.count, isMarkupSpace(u[j]) { j += 1 }
                    i = j
                }
                start = i
                continue
            }
            i += 1
        }
        cut(u.count)
        return units
    }

    /// Where the quoted attribute values of the tag in `u[from..<to]` sit, quote marks left out,
    /// when no tag starts inside them (those are ``markupValues(_:from:to:)``). Quoted right after
    /// `=`, with the quote closing inside the tag, as ``TagScanner/end(_:from:)`` reads it.
    private static func plainValues(_ u: [Unicode.Scalar], from: Int, to: Int) -> [Range<Int>] {
        var values: [Range<Int>] = []
        var j = from + 1
        var lastNonSpace: Unicode.Scalar = "<"
        while j < to {
            let c = u[j]
            if (c == "\"" || c == "'") && lastNonSpace == "=" {
                guard let close = u[(j + 1)..<to].firstIndex(of: c) else { break }
                if !((j + 1)..<close).contains(where: { k in u[k] == "<" && k + 1 < close && isTagStart(u[k + 1]) }) {
                    values.append((j + 1)..<close)
                }
                lastNonSpace = c; j = close + 1; continue
            }
            if !isMarkupSpace(c) { lastNonSpace = c }
            j += 1
        }
        return values
    }

    static func isMarkupSpace(_ c: Unicode.Scalar) -> Bool {
        c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\u{0C}"
    }

    static func decodeReferencesToFixedPoint(_ s: String, keepMarkup: Bool = false, unjoined: Bool = false,
                                             keepSoftHyphens: Bool = false) -> String {
        var cur = s
        for _ in 0..<3 {
            let next = decodeReferences(cur, keepMarkup: keepMarkup, unjoined: unjoined, keepSoftHyphens: keepSoftHyphens)
            if next == cur { break }
            cur = next
        }
        return cur
    }

    /// Named references that decode to an ASCII character (the ones a secret can be written
    /// with, `fjlig` to two), plus the space-like `nbsp` and the soft hyphen `shy`, which renders
    /// as nothing. Names are case-sensitive, as in HTML.
    static let named: [String: String] = [
        "Tab": "\t", "NewLine": "\n", "excl": "!", "quot": "\"", "QUOT": "\"", "num": "#",
        "dollar": "$", "percnt": "%", "amp": "&", "AMP": "&", "apos": "'", "lpar": "(", "rpar": ")",
        "ast": "*", "midast": "*", "plus": "+", "comma": ",", "period": ".", "sol": "/",
        "colon": ":", "semi": ";", "lt": "<", "LT": "<", "equals": "=", "gt": ">", "GT": ">",
        "quest": "?", "commat": "@", "lsqb": "[", "lbrack": "[", "bsol": "\\", "rsqb": "]",
        "rbrack": "]", "Hat": "^", "lowbar": "_", "UnderBar": "_", "grave": "`",
        "DiacriticalGrave": "`", "lcub": "{", "lbrace": "{", "verbar": "|", "vert": "|",
        "VerticalLine": "|", "rcub": "}", "rbrace": "}", "nbsp": "\u{00A0}",
        "NonBreakingSpace": "\u{00A0}", "fjlig": "fj", "shy": "",
    ]
    /// ``named`` for the unjoined views: `fjlig` stays as written and `shy` is a soft hyphen,
    /// which those views write as a space.
    static let namedUnjoined: [String: String] = named.filter { $0.key != "fjlig" }.merging(["shy": "\u{00AD}"]) { $1 }
    /// ``named`` for the view the mixed twin starts from (CHE-625): `shy` is a soft hyphen,
    /// which that view keeps, and `fjlig` is `fj` as in the joined views.
    static let namedKeep: [String: String] = named.merging(["shy": "\u{00AD}"]) { $1 }
    /// The names a browser still decodes with no `;` after them.
    static let legacyNoSemicolon: Set<String> = ["amp", "AMP", "lt", "LT", "gt", "GT", "quot", "QUOT", "nbsp", "shy"]

    /// One pass of reference decoding: `&#65;`, `&#x41;` (either with no `;` and with leading
    /// zeros, as browsers accept), and the named references above. A legacy name with no `;`
    /// decodes even with letters after it (`&quotAKIA` is `"AKIA`), as in browser text.
    ///
    /// `keepMarkup` writes a decoded `<`, `>`, `"` or `'` back as a reference
    /// (``decodedSource(_:)``), so decoding never adds a tag or ends an attribute value.
    ///
    /// A soft hyphen (U+00AD), raw or as a reference, goes: a browser shows it only where it
    /// breaks a line, so `AKIA&shy;IOSF...` reads as one word.
    ///
    /// `unjoined` (review of #212, correctness risk 6): every soft hyphen is a space instead and
    /// `&fjlig;` stays as written, so each still ends a word, as `&shy;` and `&fjlig;` did before
    /// #212 decoded them. Joining glues a key to the letter after it (`...EXAMPLE&shy;X` reads
    /// `...EXAMPLEX`), where a rule that must end at a word edge finds nothing, so
    /// ``Redactor/redactMarkup(_:format:)`` reads both. A space, not the U+00AD main kept: ICU's
    /// `\b` looks through a format character, so a raw or numeric soft hyphen never ended a word.
    ///
    /// `keepSoftHyphens` (CHE-625): every soft hyphen, raw or as a reference, stays as U+00AD and
    /// `&fjlig;` decodes, so ``mixedReadings(_:mark:maxBreaks:maxRun:context:)`` can tell where each one was.
    /// `unjoined` wins when both are set.
    static func decodeReferences(_ s: String, keepMarkup: Bool = false, unjoined: Bool = false,
                                 keepSoftHyphens: Bool = false) -> String {
        guard s.contains("&") || s.unicodeScalars.contains(softHyphen) else { return s }
        let keep = keepSoftHyphens && !unjoined
        let table = unjoined ? namedUnjoined : keep ? namedKeep : named
        let u = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
        func put(_ c: Unicode.Scalar) {
            if c == softHyphen { if unjoined { out.append(" ") } else if keep { out.append(softHyphen) }; return }
            if keepMarkup, let e = markupEscape[c] { out.append(contentsOf: e.unicodeScalars) } else { out.append(c) }
        }
        var i = 0
        while i < u.count {
            guard u[i] == "&", i + 1 < u.count else {
                if u[i] != softHyphen { out.append(u[i]) } else if unjoined { out.append(" ") } else if keep { out.append(softHyphen) }
                i += 1; continue
            }
            if u[i + 1] == "#" {
                // Numeric: decimal, or hex after x/X. Greedy over the digits, like a browser.
                var j = i + 2
                let hex = j < u.count && (u[j] == "x" || u[j] == "X")
                if hex { j += 1 }
                let start = j
                var value: UInt32 = 0
                while j < u.count, let d = digit(u[j], hex: hex) {
                    value = value > 0x10FFFF ? value : value * (hex ? 16 : 10) + d
                    j += 1
                }
                if j > start {
                    if j < u.count && u[j] == ";" { j += 1 }
                    // Out of range, a surrogate or NUL renders as U+FFFD in a browser.
                    put(Unicode.Scalar(value).flatMap { value == 0 ? nil : $0 } ?? "\u{FFFD}")
                    i = j
                    continue
                }
            } else {
                // Named: the longest run of letters and digits, then the table.
                var j = i + 1
                while j < u.count, j - i <= 32, isAlnum(u[j]) { j += 1 }
                let name = String(String.UnicodeScalarView(u[(i + 1)..<j]))
                if let v = table[name] {
                    if j < u.count && u[j] == ";" {
                        v.unicodeScalars.forEach(put); i = j + 1; continue
                    }
                    if legacyNoSemicolon.contains(name) {
                        v.unicodeScalars.forEach(put); i = j; continue
                    }
                }
                // A legacy name with letters glued after it (Neon N1-5): the longest such prefix.
                if let legacy = legacyNoSemicolon.filter({ name.count > $0.count && name.hasPrefix($0) })
                    .max(by: { $0.count < $1.count }), let v = table[legacy] {
                    v.unicodeScalars.forEach(put); i += 1 + legacy.unicodeScalars.count; continue
                }
            }
            out.append(u[i]); i += 1
        }
        return String(out)
    }

    private static let softHyphen: Unicode.Scalar = "\u{00AD}"

    /// Swift (CHE-625 item 3): the mixed twin's view. `kept` is a rendered view with its soft
    /// hyphens kept (``renderedText(_:separated:breakMark:unjoined:keepSoftHyphens:)``). Each
    /// run of it with no whitespace or `mark` that holds 2 to `maxBreaks` soft hyphens is written
    /// once per choice of one or two of them as a space, the others dropped, each reading on a
    /// line of its own; nothing else is written. So `<key start><shy><key end><shy>X` has a
    /// line `<key start><key end> X`, which neither the joined view (`<key end>X` glued) nor
    /// the unjoined one (`<key start> <key end> X`) has. Nil when there is no such run.
    ///
    /// Each reading carries its line's text before the run, back to the `mark` or whitespace
    /// unit at or after `context` scalars before it (or the view's start), and the gap unit
    /// after the run, all with their soft hyphens dropped as the separated view drops them
    /// (Neon review of the CHE-624 branch): so a cue word before the run is read with it
    /// (`Basic <b64><shy><b64><shy>X`, `account: <digits><shy><digits><shy>X`, N1-3), and
    /// every stretch the reading masks has the neighbours it has in the separated view, where
    /// ``Redactor/redactMarkup(_:format:)`` lays it only where those neighbours match (N1-1).
    ///
    /// At most 10 readings per run, and only runs of up to `maxRun` scalars, far longer than any
    /// key with its neighbours: so the view is at most 10 times `kept` plus the context, linear.
    /// A cap per run, not a budget for the whole view: a budget let 5,000 hyphenated words before
    /// a key use it up, and the key was never read.
    static func mixedReadings(_ kept: String, mark: String, maxBreaks: Int = 4, maxRun: Int = 256,
                              context: Int = 32) -> String? {
        let u = Array(kept.unicodeScalars)
        let markScalars = Set(mark.unicodeScalars)
        func isGap(_ c: Unicode.Scalar) -> Bool { markScalars.contains(c) || c.properties.isWhitespace }
        var out = String.UnicodeScalarView()
        var i = 0
        while i < u.count {
            if isGap(u[i]) { i += 1; continue }
            var j = i
            var cuts: [Int] = []
            while j < u.count, !isGap(u[j]) {
                if u[j] == softHyphen { cuts.append(j) }
                j += 1
            }
            if cuts.count >= 2, cuts.count <= maxBreaks, j - i <= maxRun {
                // The context: back to the earliest gap within `context` scalars, stopping at a
                // mark (the line's start); the view's start when that is within reach.
                var s = i, k = i - 1
                while k >= 0, i - k <= context {
                    if isGap(u[k]) { s = k; if markScalars.contains(u[k]) { break } }
                    k -= 1
                }
                if k < 0 { s = 0 }
                let after = j < u.count ? j + 1 : j
                // Every choice of one break (a == b) or two (a < b); the other soft hyphens go.
                for a in cuts.indices {
                    for b in a..<cuts.count {
                        for x in s..<after {
                            if u[x] != softHyphen { out.append(u[x]) } else if x == cuts[a] || x == cuts[b] { out.append(" ") }
                        }
                        out.append("\n")
                    }
                }
            }
            i = j
        }
        return out.isEmpty ? nil : String(out)
    }

    private static func digit(_ c: Unicode.Scalar, hex: Bool) -> UInt32? {
        switch c.value {
        case 0x30...0x39: return c.value - 0x30
        case 0x41...0x46 where hex: return c.value - 0x41 + 10
        case 0x61...0x66 where hex: return c.value - 0x61 + 10
        default: return nil
        }
    }

    private static func isAlnum(_ c: Unicode.Scalar) -> Bool {
        (0x30...0x39).contains(c.value) || (0x41...0x5A).contains(c.value) || (0x61...0x7A).contains(c.value)
    }

    private static func isLetter(_ c: Unicode.Scalar) -> Bool {
        (0x41...0x5A).contains(c.value) || (0x61...0x7A).contains(c.value)
    }

    // MARK: - RTF

    /// The text an RTF reader shows. Control words go (`\par`, `\line` and `\sect` become a
    /// newline, `\tab` and `\cell` a tab); `\'hh` decodes through Windows-1252; `\uN` decodes
    /// (negative N is the old signed form, surrogate pairs join) and its fallback characters are
    /// skipped per `\ucN`; `\\`, `\{` and `\}` are literal; `\-` (optional hyphen) goes; `\~` is a
    /// no-break space; braces go; a raw newline in the source is not text. Text inside
    /// destinations (font tables, `{\*\...}` groups) is kept: a view may hold more than a reader
    /// shows, never less.
    ///
    /// Separated, a destination group (`{\*...}`, the font and colour tables, `\info` and the
    /// like, and every group inside one) is set off by line breaks, so text kept from it (a font
    /// name) is not glued onto the body text after it; formatting groups such as `{\b ...}` still
    /// join, as they render. Joined (the default), every brace goes with nothing in its place.
    ///
    /// With `variants` false, Word's variant words (``wordVariantDestinations``) read as plain
    /// groups, as they did before CHE-498: ``Redactor/redactMarkup(_:format:)`` reads a file with
    /// them the old way first and uses the new reading only when the old one masked nothing.
    public static func rtfText(_ text: String, separated: Bool = false, breakMark: String = "\n",
                               variants: Bool = true) -> String {
        rtfView(text, separated: separated, breakMark: breakMark, variants: variants).text
    }

    /// ``rtfText(_:separated:breakMark:)``, plus where its anchors are (CHE-288): for each
    /// outermost `{\*\bkmkstart ...}`, `{\*\bkmkend ...}`, `{\*\atrfstart ...}` or
    /// `{\*\atrfend ...}` group, the ordinals (counting from 0) of the two `breakMark`s that open
    /// and close it, and how many marks the view emitted in all. Only a separated view has them;
    /// joined, they are empty. `bookmarks` is the same for every outermost group in
    /// ``asideDestinations``: the anchors and Word's comment groups (CHE-489).
    ///
    /// `joins` (CHE-488) are the ordinals of the two marks around each formatting group inside
    /// footnote, header, footer or comment text (``flowDestinations``): that text renders as one
    /// run, so the reader view leaves those marks out. The separated view still emits them, so
    /// its text is unchanged.
    ///
    /// With a `groupMark` (separated only), every group a separated view joins, such as `{\b ...}`,
    /// is set off by that mark too, for the split views (``Redactor/rtfSplitViewEdits(_:shown:)``);
    /// removing every `groupMark` gives the separated view exactly, marks and bookmarks unchanged.
    ///
    /// `skipped` (CHE-838, separated only) lists the two mark ordinals around each outermost
    /// destination group that opens mid-line (after text on its line, not after a break) and is
    /// not in ``asideDestinations``: a footer, header, font table or the like between a key and
    /// its value, which a reader does not show in the body there.
    ///
    /// `fallbacks` and `base` are for the view's own use (the fallback-group check below): the
    /// answers one outermost call has worked out, and where this text starts in that call's text.
    static func rtfView(_ text: String, separated: Bool = false, breakMark: String = "\n",
                        groupMark: String? = nil, variants: Bool = true, foldLineEnds: Bool = MarkupDecode.foldsLineEnds,
                        fallbacks: FallbackGroups? = nil, base: Int = 0)
        -> (text: String, anchors: [(open: Int, close: Int)], bookmarks: [(open: Int, close: Int)],
            joins: [(open: Int, close: Int)], marks: Int, skipped: [(open: Int, close: Int)]) {
        let u = Array(text.unicodeScalars)
        let fallbacks = fallbacks ?? FallbackGroups()
        var out = String.UnicodeScalarView()
        var ucStack: [Int] = []
        var sepStack: [Bool] = []   // per group: set off by line breaks (separated view only)
        var groupStack: [Bool] = []   // per group: set off by `groupMark` (split base only)
        let groupMark = separated ? groupMark : nil
        var bookmarkStack: [Bool] = []   // per group: opens an outermost bookmark (separated only)
        var bookmarks: [(open: Int, close: Int)] = []
        var flowStack: [Bool] = []       // per group: inside footnote, header, footer or comment text
        var joinStack: [Int?] = []       // per group: the mark that opened a formatting group there
        var joins: [(open: Int, close: Int)] = []
        var anchorStack: [Bool] = []     // per group: opens an outermost anchor (separated only)
        var anchors: [(open: Int, close: Int)] = []
        var openAnchor = -1        // ordinal of the mark that opened the anchor being read
        var skipStack: [Bool] = []       // per group: an outermost destination opening mid-line
        var skipped: [(open: Int, close: Int)] = []
        var openSkipped = -1
        var lastInline = false
        var openBookmark = -1      // ordinal of the mark that opened the bookmark being read
        var marks = 0              // marks emitted so far
        var uc = 1            // fallback characters to skip after each \uN
        var skip = 0          // fallback characters still to skip
        var highSurrogate: UInt32? = nil
        var i = 0

        // Separated, a decoded character that is also the mark (a paragraph separator, U+2029,
        // when the caller marks breaks with it) stays a mark, so the joined view still joins
        // across it as before, and it is counted as one, so every mark in the view is counted
        // and the reader view still runs (Claude review of #198: one `\u8233?` turned the reader
        // view off for the file).
        let markScalar: Unicode.Scalar? = separated && breakMark.unicodeScalars.count == 1
            ? breakMark.unicodeScalars.first : nil
        // CHE-841: a CR a character writes (`\'0d`, `\u13`) is written as LF, and an LF a
        // character writes right after it is dropped, as ``LineEnds/lf(_:)`` reads text, so a
        // custom rule with a bare `\n` matches the views. Marks and group marks do not end that
        // pair, so the joined view (the marks removed) still reads it as one line end; any other
        // text does (`lit`). Off for the fallback-group check below, which counts characters.
        var afterCR = false
        func put(_ c: Unicode.Scalar) {
            if foldLineEnds {
                if c == "\r" { out.append("\n"); afterCR = true; MarkupDecode.foldWitness?.folded = true; return }
                if c == "\n" && afterCR { afterCR = false; return }
                afterCR = false
            }
            out.append(c)
            if c == markScalar { marks += 1 }
        }
        /// Text a control word or symbol writes (a break, a tab, a quote): it ends a CR's pair.
        func lit(_ c: Unicode.Scalar) {
            afterCR = false
            out.append(c)
        }
        func emit(_ c: Unicode.Scalar) {
            if skip > 0 { skip -= 1; return }
            put(c)
        }

        while i < u.count {
            let c = u[i]
            switch c {
            case "{":
                // A group as a \uN fallback (`\u65{\f0 ?}`) counts as one fallback character and
                // goes whole, as an RTF reader skips it (Neon N1-7). Only a short closed group
                // that shows at most one character: a longer one keeps its text in the view, so
                // this never hides more than one character.
                //
                // The answer for a group is worked out once per outermost call and kept by where
                // the group opens (`FallbackGroups`). Without that, a group that is not skipped is
                // read twice, once to answer and once in place, and so is every group nested in
                // it on each of those reads: `{\u1{\u1{\u1 ... {ab}}}}` doubled the work with
                // each level, so a file of a few hundred bytes did not finish. The answer is the
                // same wherever it is asked from: it reads the group's own text from a clean
                // state, and `variants` only changes a separated view.
                // The group's end is kept with the answer (Opus review): a group inside
                // nested ones is asked about once by each group around it, and looking for its
                // end again each time was up to 256 steps per ask.
                let known = skip > 0 ? fallbacks.known[base + i] : nil
                if skip > 0, let end = known.map({ $0.end - base }) ?? groupEnd(u, from: i, within: 256) {
                    let short: Bool
                    if let known {
                        short = known.short
                    } else {
                        short = rtfView(String(String.UnicodeScalarView(u[i..<end])), variants: variants, foldLineEnds: false,
                                        fallbacks: fallbacks, base: base + i).text.unicodeScalars.count <= 1
                        fallbacks.known[base + i] = (short, base + end)
                    }
                    if short { skip -= 1; i = end; continue }
                }
                let opens = separated && opensDestination(u, at: i, variants: variants)
                let sep = separated && ((sepStack.last ?? false) || opens)
                let bookmark = sep && openBookmark < 0 && opensBookmark(u, at: i)
                let anchor = sep && openAnchor < 0 && opensBookmark(u, at: i)
                    && anchorDestinations.contains(groupWord(u, at: i))
                // CHE-488: a formatting group in footnote, header, footer or comment text joins
                // in the reader view, as that text renders as one run.
                let flow = opens ? (variants ? flowDestinations : plainFlowDestinations).contains(groupWord(u, at: i))
                    : (flowStack.last ?? false)
                // CHE-838: an outermost destination opening mid-line. A mark a group before it
                // closed with does not end the line, so it keeps the answer that group had.
                var skips = false
                if sep, !(sepStack.last ?? false) {
                    if let tail = out.last { lastInline = tail == markScalar ? lastInline : tail != "\n" } else { lastInline = false }
                    skips = lastInline && !opensBookmark(u, at: i)
                }
                skipStack.append(skips)
                if skips { openSkipped = marks }
                ucStack.append(uc); sepStack.append(sep); bookmarkStack.append(bookmark); anchorStack.append(anchor)
                flowStack.append(flow); joinStack.append(flow && !opens ? marks : nil); skip = 0; i += 1
                groupStack.append(!sep && groupMark != nil)
                if bookmark { openBookmark = marks }
                if anchor { openAnchor = marks }
                if sep { out.append(contentsOf: breakMark.unicodeScalars); marks += 1 }
                if !sep, let groupMark { out.append(contentsOf: groupMark.unicodeScalars) }
            case "}":
                if let last = ucStack.popLast() { uc = last }
                if sepStack.popLast() == true { out.append(contentsOf: breakMark.unicodeScalars); marks += 1 }
                if groupStack.popLast() == true, let groupMark { out.append(contentsOf: groupMark.unicodeScalars) }
                if bookmarkStack.popLast() == true {
                    bookmarks.append((openBookmark, marks - 1)); openBookmark = -1
                }
                if anchorStack.popLast() == true { anchors.append((openAnchor, marks - 1)); openAnchor = -1 }
                if skipStack.popLast() == true { skipped.append((openSkipped, marks - 1)); openSkipped = -1 }
                _ = flowStack.popLast()
                if let open = joinStack.popLast() ?? nil { joins.append((open, marks - 1)) }
                skip = 0; i += 1
            case "\r", "\n":
                i += 1
            case "\\":
                guard i + 1 < u.count else { i += 1; continue }
                let n = u[i + 1]
                if isLetter(n) {
                    // A control word: letters, an optional signed number, one optional space.
                    var j = i + 1
                    while j < u.count, isLetter(u[j]) { j += 1 }
                    let word = String(String.UnicodeScalarView(u[(i + 1)..<j]))
                    var negative = false, hasParam = false, param = 0
                    if j < u.count && u[j] == "-" { negative = true; j += 1 }
                    // Every digit belongs to the word, however long (Neon N1-6); the value stops
                    // growing past ten million.
                    while j < u.count, (0x30...0x39).contains(u[j].value) {
                        if param < 10_000_000 { param = param * 10 + Int(u[j].value - 0x30) }
                        hasParam = true; j += 1
                    }
                    if negative && !hasParam { j -= 1 }    // a lone `-` is not part of the word
                    if negative { param = -param }
                    if j < u.count && u[j] == " " { j += 1 }
                    i = j
                    // A control word inside a \uN fallback counts as one fallback character and
                    // is skipped whole (its \bin bytes with it), as an RTF reader does.
                    if skip > 0 {
                        skip -= 1
                        if word == "bin" && hasParam { i = min(u.count, i + max(0, param)) }
                        continue
                    }
                    switch word {
                    case "par", "line", "sect", "page", "row": skip = 0; lit("\n")
                    case "tab", "cell": skip = 0; lit("\t")
                    case "uc": uc = max(0, param)
                    case "u" where hasParam:
                        let v = UInt32(truncatingIfNeeded: param < 0 ? param + 65536 : param) & 0xFFFF
                        skip = 0
                        if (0xD800...0xDBFF).contains(v) {
                            highSurrogate = v
                        } else if (0xDC00...0xDFFF).contains(v), let hi = highSurrogate {
                            let full = 0x10000 + ((hi - 0xD800) << 10) + (v - 0xDC00)
                            if let s = Unicode.Scalar(full) { put(s) }
                            highSurrogate = nil
                        } else if let s = Unicode.Scalar(v) {
                            put(s); highSurrogate = nil
                        }
                        skip = uc
                    case "bin" where hasParam:
                        i = min(u.count, i + max(0, param))
                    case "emspace", "enspace", "qmspace": lit(" ")
                    case "lquote": lit("\u{2018}")
                    case "rquote": lit("\u{2019}")
                    case "ldblquote": lit("\u{201C}")
                    case "rdblquote": lit("\u{201D}")
                    case "emdash": lit("\u{2014}")
                    case "endash": lit("\u{2013}")
                    case "bullet": lit("\u{2022}")
                    default: break
                    }
                } else if n == "'" {
                    // \'hh: one byte in the document's code page, read as Windows-1252.
                    if i + 3 < u.count, let hi = digit(u[i + 2], hex: true), let lo = digit(u[i + 3], hex: true) {
                        emit(cp1252(UInt8(hi * 16 + lo)))
                        i += 4
                    } else {
                        i += 2
                    }
                } else {
                    i += 2
                    switch n {
                    case "\\", "{", "}": emit(n)
                    case "~": emit("\u{00A0}")
                    case "_": emit("-")
                    case "\r", "\n": skip = 0; lit("\n")   // `\` then a newline is \par
                    default: if skip > 0 { skip -= 1 }            // \- \* \| \: and the rest; one fallback character
                    }
                }
            default:
                emit(c); i += 1
            }
        }
        return (String(out), anchors, bookmarks, joins, marks, skipped)
    }

    /// For one outermost ``rtfView(_:separated:breakMark:groupMark:variants:foldLineEnds:fallbacks:base:)``
    /// call: whether the group that opens at a place in that call's text shows at most one
    /// character, for each group asked about so far. Made by the outermost call, handed to the
    /// calls it makes on a group's text, and dropped with it.
    final class FallbackGroups {
        /// By the place of the group's `{`: the answer, and the place just past its `}`.
        var known: [Int: (short: Bool, end: Int)] = [:]
    }

    /// RTF destinations whose text a reader does not show in the body.
    static let destinations: Set<String> = plainDestinations.union(wordVariantDestinations)

    /// ``destinations`` without Word's variant words: the set before CHE-498.
    static let plainDestinations: Set<String> = [
        "fonttbl", "colortbl", "stylesheet", "info", "pict", "listtable", "listoverridetable",
        "revtbl", "rsidtbl", "generator", "title", "subject", "author", "operator", "keywords",
        "comment", "doccomm", "company", "header", "footer", "footnote", "fldinst", "object",
        "themedata", "colorschememapping", "latentstyles", "datastore", "xmlnstbl", "filetbl",
    ]

    /// Word's own header and footer words (right, left and first page), which it writes far more
    /// often than the bare `\header` and `\footer`, and its footnote and endnote separators and
    /// continuation notices (CHE-498). Their text is prose, so they are ``flowDestinations`` too.
    static let wordVariantDestinations: Set<String> = [
        "headerr", "headerl", "headerf", "footerr", "footerl", "footerf",
        "ftnsep", "ftnsepc", "ftncn", "aftnsep", "aftnsepc", "aftncn",
    ]

    /// Whether `text` names one of ``wordVariantDestinations`` as a control word.
    static func hasWordVariants(_ text: String) -> Bool {
        text.range(of: #"\\(?:header|footer)[rlf](?![A-Za-z])|\\a?ftn(?:sepc?|cn)(?![A-Za-z])"#,
                   options: .regularExpression) != nil
    }

    /// Whether the group opening at `i` (a `{`) is a destination: `{\*` or `{\<destination word>`.
    /// A raw newline after the `{` is not text, so it is skipped first (Neon N1-8). With `variants`
    /// false, ``wordVariantDestinations`` are not.
    private static func opensDestination(_ u: [Unicode.Scalar], at i: Int, variants: Bool = true) -> Bool {
        var b = i + 1
        while b < u.count, u[b] == "\r" || u[b] == "\n" { b += 1 }
        guard b + 1 < u.count, u[b] == "\\" else { return false }
        if u[b + 1] == "*" { return true }
        var j = b + 1
        while j < u.count, isLetter(u[j]) { j += 1 }
        return (variants ? destinations : plainDestinations).contains(String(String.UnicodeScalarView(u[(b + 1)..<j])))
    }

    /// Destinations whose text is one run of prose (CHE-488): a formatting group inside one joins
    /// in the reader view. `{\*\comment}` (an annotation some writers emit as a destination of its
    /// own) is prose all the same. Tables, field instructions
    /// and shape properties keep their breaks: glued, their words would read as a token.
    static let flowDestinations: Set<String> = Set(["footnote", "header", "footer", "annotation", "comment"])
        .union(wordVariantDestinations)

    /// ``flowDestinations`` without Word's variant words: the set before CHE-498.
    static let plainFlowDestinations: Set<String> = flowDestinations.subtracting(wordVariantDestinations)

    /// The anchors of CHE-288: Word's bookmark and comment-range groups, which hold no text a
    /// reader sees.
    static let anchorDestinations: Set<String> = ["bkmkstart", "bkmkend", "atrfstart", "atrfend"]

    /// `{\*\word ...}` groups whose text a reader never shows in the body: Word's bookmark and
    /// comment anchors, and the comment itself (CHE-489), which Word writes right after
    /// `\atrfend`, so inside a word when a comment ends there.
    static let asideDestinations: Set<String> = [
        "bkmkstart", "bkmkend", "atrfstart", "atrfend", "atnid", "atnauthor", "atntime", "atndate",
        "atnicn", "atnref", "atnparent", "annotation",
    ]

    /// The control word naming the group opening at `i`: its first word, after an optional `\*`,
    /// raw newlines skipped. Empty when the group opens with no control word.
    private static func groupWord(_ u: [Unicode.Scalar], at i: Int) -> String {
        var b = i + 1
        while b < u.count, u[b] == "\r" || u[b] == "\n" { b += 1 }
        if starts(u, at: b, with: "\\*") {
            b += 2
            while b < u.count, u[b] == "\r" || u[b] == "\n" { b += 1 }
        }
        guard b < u.count, u[b] == "\\" else { return "" }
        var j = b + 1
        while j < u.count, isLetter(u[j]) { j += 1 }
        return String(String.UnicodeScalarView(u[(b + 1)..<j]))
    }

    /// Whether the group opening at `i` is moved after the body in the reader view: a `{\*...}`
    /// group in ``asideDestinations``. A Word bookmark anchor (`{\*\bkmkstart`, `{\*\bkmkend`)
    /// holds a name a reader never shows, and Word writes it inside a word wherever the cursor last
    /// was (`_GoBack`). Word's comment anchors, `{\*\atrfstart N}` and `{\*\atrfend N}`, sit
    /// inside a word the same way when a comment covers part of it (Claude review of #198), and so
    /// does the comment Word writes after `\atrfend` (CHE-489): moved wherever it stands, since
    /// Word may wrap it in a run group, and a comment with no range splits a key the same way. Raw
    /// newlines are skipped as ``opensDestination(_:at:)`` skips them.
    private static func opensBookmark(_ u: [Unicode.Scalar], at i: Int) -> Bool {
        var b = i + 1
        while b < u.count, u[b] == "\r" || u[b] == "\n" { b += 1 }
        guard starts(u, at: b, with: "\\*") else { return false }
        return asideDestinations.contains(groupWord(u, at: i))
    }

    /// Just past the `}` that closes the group opening at `i`, or nil when it does not close
    /// within `limit` characters (counting the braces). A backslash takes the character after it,
    /// so `\{` and `\}` do not count. The scan stops at the limit (CHE-289), so a file of
    /// unclosed groups is not scanned to the end once per `{`.
    private static func groupEnd(_ u: [Unicode.Scalar], from i: Int, within limit: Int) -> Int? {
        var depth = 0, j = i
        let stop = min(u.count, i + limit)
        while j < stop {
            switch u[j] {
            case "\\": j += 2; continue
            case "{": depth += 1
            case "}": depth -= 1; if depth == 0 { return j + 1 }
            default: break
            }
            j += 1
        }
        return nil
    }

    /// CHE-838: control words that show text (a character, a tab, a break, `\bin` data), so a
    /// mask that covered one keeps it covered in ``rtfSyntax(_:in:)``.
    static let rtfTextWords: Set<String> = ["u", "tab", "cell", "emspace", "enspace", "qmspace", "lquote", "rquote",
                                            "ldblquote", "rdblquote", "emdash", "endash", "bullet", "bin",
                                            "par", "line", "sect", "page", "row"]

    /// CHE-838: the RTF syntax in `u[r]` that shows no text: braces, control words and the
    /// control symbols a reader does not show. A control word that runs past `r` is cut at its
    /// end; the source after the mask spells the rest.
    static func rtfSyntax(_ u: [Unicode.Scalar], in r: Range<Int>) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        // `open`: the last thing kept is a control word with no space after it; `dropped`: text
        // was left out since. Only then does it need a space to end it, and only at the mask's
        // end, before the source after the mask: everything kept starts with `\`, `{` or `}`,
        // which end a word already (Fable re-check: a space there kept a syntax-only mask).
        var open = false, dropped = false
        var i = r.lowerBound
        while i < r.upperBound {
            let c = u[i]
            if c == "{" || c == "}" { out.append(c); open = false; i += 1; continue }
            guard c == "\\" else { dropped = true; i += 1; continue }
            guard i + 1 < r.upperBound else { out.append(c); open = false; i += 1; continue }   // its partner is past the mask
            let n = u[i + 1]
            if isLetter(n) {
                var j = i + 1
                while j < u.count, isLetter(u[j]) { j += 1 }
                let word = String(String.UnicodeScalarView(u[(i + 1)..<j]))
                var k = j, param = 0, hasParam = false, negative = false
                if k + 1 < u.count, u[k] == "-", (0x30...0x39).contains(u[k + 1].value) { k += 1; negative = true }
                while k < u.count, (0x30...0x39).contains(u[k].value) {
                    if param < 10_000_000 { param = param * 10 + Int(u[k].value - 0x30) }
                    hasParam = true; k += 1
                }
                let closed = k < u.count && u[k] == " "
                if closed { k += 1 }
                let end = min(k, r.upperBound)
                if word == "bin" && hasParam {
                    // A negative count has no data, as the reader reads it.
                    dropped = true
                    i = min(r.upperBound, k + (negative ? 0 : param)); continue
                }
                if rtfTextWords.contains(word) {
                    dropped = true
                } else {
                    out += u[i..<end]
                    // A word cut by the mask's end runs on in the source after it.
                    open = end == k && !closed
                    dropped = false
                }
                i = end
            } else if n == "'" {
                dropped = true
                i = min(r.upperBound, i + 4)
            } else {
                switch n {
                case "\\", "{", "}", "~", "_", "\r", "\n": dropped = true
                default: out.append(c); out.append(n); open = false
                }
                i += 2
            }
        }
        // A word the mask held whole, with text of the mask after it: its end stays its end.
        if open, dropped, r.upperBound < u.count { out.append(" ") }
        return out
    }

    /// CHE-838: `sourcePass`, the redacted RTF source, with the syntax each mask swallowed
    /// written back after the mask. The plain-text source pass reads RTF as text, so a value rule
    /// takes `{\footer` as the value in `password:{\footer }<value>`; the views then read the
    /// group as gone and the value after it as body text after a masked value. With the syntax
    /// back, they read the groups as the file has them. A mask whose stretch is all syntax that
    /// shows no text (`{\footer`, `\rtlch\fcs1 \af0`) is left out too, so the views read the
    /// key with the real value after it (`password:{\footer } <value>`), not a placeholder that
    /// already stands for it. Nil when no mask swallowed any syntax, or when the masks cannot be
    /// placed for certain (``alignMasked(_:_:)``).
    ///
    /// ``Redactor/redactRTF(_:variants:)`` uses this reading only where it shows nothing main's
    /// reading (the bare source pass) hid.
    static func rtfKeepingSyntax(_ input: String, sourcePass: String) -> String? {
        guard sourcePass != input else { return nil }
        let s = Array(input.unicodeScalars), m = Array(sourcePass.unicodeScalars)
        guard alignMasked(s, m) != nil else { return nil }
        var out: [Unicode.Scalar] = []
        var at = 0, changed = false
        for h in Redactor.maskedStretches(s, m) {
            out += s[at..<h.s.lowerBound]
            let kept = rtfSyntax(s, in: h.s)
            if !h.s.isEmpty, kept.elementsEqual(s[h.s]),
               rtfText(String(String.UnicodeScalarView(s[h.s]))).isEmpty {
                changed = true; out += kept
            } else {
                out += m[h.m]
                if !kept.isEmpty { changed = true; out += kept }
            }
            at = h.s.upperBound
        }
        out += s[at...]
        return changed ? String(String.UnicodeScalarView(out)) : nil
    }

    // MARK: - RTF reader view (CHE-288)

    /// One piece of an RTF view built from the separated view: the text between two of its marks
    /// (segment `k` is the text after mark `k - 1` and before mark `k`), mark `k`, or a line break.
    enum ViewPiece: Equatable { case segment(Int), mark(Int), newline }

    /// The separated view as pieces: every segment, with a mark between each two.
    static func separatedPieces(marks: Int) -> [ViewPiece] {
        var pieces: [ViewPiece] = [.segment(0)]
        for k in 0..<marks { pieces.append(.mark(k)); pieces.append(.segment(k + 1)) }
        return pieces
    }

    /// The separated RTF view as a reader sees it (CHE-288, CHE-488, CHE-489): the text of each
    /// group in `moving` taken out of the body, so the body text on either side of it joins, and
    /// put after the body, each on a line break and set off by marks; and the two marks of each
    /// group in `joins` left out, so footnote, header, footer or comment text joins as it renders.
    /// Word writes a bookmark or comment anchor inside a word, and the comment itself right after
    /// its end anchor, so a key typed before it and finished after it reads whole in Word while the
    /// separated view breaks it and the joined view glues the anchor's text into it.
    ///
    /// `moving` and `joins` are ordinals from ``rtfView(_:separated:breakMark:)``; groups in
    /// `moving` do not nest, as it reports outermost groups only. Nil when nothing moves or joins.
    static func readerPieces(marks: Int, moving: [(open: Int, close: Int)],
                             joins: [(open: Int, close: Int)]) -> [ViewPiece]? {
        guard !moving.isEmpty || !joins.isEmpty else { return nil }
        let dropped = Set(joins.flatMap { [$0.open, $0.close] })
        let opens = Set(moving.map(\.open)), closes = Set(moving.map(\.close))
        var body: [ViewPiece] = [], aside: [ViewPiece] = []
        var inAside = false
        for k in 0..<marks {
            if inAside { aside.append(.segment(k)) } else { body.append(.segment(k)) }
            if opens.contains(k) {
                inAside = true; aside.append(.newline); aside.append(.mark(k))
            } else if closes.contains(k) {
                inAside = false; aside.append(.mark(k))
            } else if !dropped.contains(k) {
                if inAside { aside.append(.mark(k)) } else { body.append(.mark(k)) }
            }
        }
        if inAside { aside.append(.segment(marks)) } else { body.append(.segment(marks)) }
        return body + aside
    }

    /// The segments of a separated RTF view, carrying every mask the redaction passes over its
    /// views have made so far, so each later view is built on all of them and a view never shows
    /// a masked character again.
    struct MarkedSegments {
        private(set) var segments: [[Unicode.Scalar]]
        let mark: Unicode.Scalar
        /// The marks a mask has covered. A group with one of them stays in place in later views,
        /// as the CHE-288 reader view kept a bookmark whose mark a mask swallowed (Neon N1-1).
        private(set) var swallowed: Set<Int> = []

        /// Nil when `separated` does not hold exactly `marks` marks.
        init?(_ separated: String, mark: Unicode.Scalar, marks: Int) {
            var segments: [[Unicode.Scalar]] = [[]]
            for c in separated.unicodeScalars {
                if c == mark { segments.append([]) } else { segments[segments.count - 1].append(c) }
            }
            guard segments.count == marks + 1 else { return nil }
            self.segments = segments
            self.mark = mark
        }

        /// The view `pieces` spell, with or without its marks.
        func text(_ pieces: [ViewPiece], marks withMarks: Bool) -> String {
            String(String.UnicodeScalarView(scalars(pieces, marks: withMarks).flatMap { $0 }))
        }

        /// Each piece's characters in the view (empty for a mark left out).
        private func scalars(_ pieces: [ViewPiece], marks withMarks: Bool) -> [[Unicode.Scalar]] {
            pieces.map {
                switch $0 {
                case .segment(let k): return segments[k]
                case .mark: return withMarks ? [mark] : []
                case .newline: return ["\n"]
                }
            }
        }

        /// Lays the masks of `masked`, the view `pieces` spell after a redaction pass, back onto
        /// the segments: a mask goes to the segment it starts in (or the next segment, when it
        /// starts on a mark or line break), and the masked text of every later piece it covers
        /// goes with it. False, with nothing changed, when the masks cannot be placed for certain
        /// (``alignMasked(_:_:)`` gives no map).
        mutating func absorb(_ pieces: [ViewPiece], marks withMarks: Bool, masked: String) -> Bool {
            let parts = scalars(pieces, marks: withMarks)
            let plain = parts.flatMap { $0 }
            let b = Array(masked.unicodeScalars)
            guard let map = MarkupDecode.alignMasked(plain, b) else { return false }
            // A boundary inside a masked stretch sits where that stretch ends in `b`.
            var pos = [Int](repeating: b.count, count: map.count)
            var after = b.count
            for x in stride(from: map.count - 1, through: 0, by: -1) {
                if let p = map[x] { after = p }
                pos[x] = after
            }
            var next = segments
            var gone = swallowed
            var c = 0, x = 0
            var last: Int? = nil
            for (piece, part) in zip(pieces, parts) {
                let start = x
                x += part.count
                let hi = max(c, pos[x])
                if case .segment(let k) = piece {
                    next[k] = Array(b[c..<hi]); c = hi; last = k
                } else if Array(b[c..<hi]) == part {
                    c = hi     // the mark or line break, unmasked; otherwise it goes to the next segment
                    // A mark left out of the view is covered when its place falls inside a mask.
                    if case .mark(let k) = piece, part.isEmpty, map[start] == nil { gone.insert(k) }
                } else if case .mark(let k) = piece {
                    gone.insert(k)
                }
            }
            if c < b.count {
                guard let k = last else { return false }
                next[k] += b[c...]
            }
            segments = next
            swallowed = gone
            return true
        }
    }

    /// For text `a` and `b`, the same text after a redaction pass (stretches of `a` replaced by
    /// `[NAME]` masks, NAME being letters, digits, `_` and `-` as rule names are), where each
    /// boundary of `a` (0 through `a.count`) is in `b`; nil for a boundary inside a replaced
    /// stretch. One pass from the start: after each run of masks, the text that follows (up to 16
    /// characters, stopping at the next mask) must be found again in `a`, or, when it runs to the
    /// end of `b`, must end `a`. A mask `a` already held may cover more text in `b`. Nil when `b`
    /// does not read that way, such as a mask kept over several lines, or when a short stretch
    /// between two masks is found too early and the rest no longer lines up.
    static func alignMasked(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> [Int?]? {
        var map = [Int?](repeating: nil, count: a.count + 1)
        var i = 0, k = 0
        var runK = 0      // where the run of equal text being read started in b
        while true {
            while i < a.count, k < b.count, a[i] == b[k] { map[i] = k; i += 1; k += 1 }
            if i == a.count && k == b.count { map[i] = k; return map }
            // A mask starts at the last `[` of the equal run, or right here.
            guard !b.isEmpty, runK <= min(k, b.count - 1),
                  let p = (runK...min(k, b.count - 1)).last(where: { b[$0] == "[" }) else { return nil }
            let from = i - (k - p)
            var q = p
            while let e = maskEnd(b, at: q) { q = e }
            // q == k: the equal run read a whole mask that a already held (an earlier view's
            // `[NAME]`), and b's mask there also covers the text after it, up to a[i] at least
            // (Neon review of int-288, N1-1).
            guard q > p, q >= k, from < a.count else { return nil }
            let lowest = q == k ? i + 1 : from + 1   // the least place the masked stretch can end
            // The masked stretch of a ends where the text after the masks (up to 16 characters,
            // stopping at the next mask) is found again.
            var n = 0
            while n < 16, q + n < b.count, maskEnd(b, at: q + n) == nil { n += 1 }
            var to: Int? = nil
            if n == 0 {
                to = a.count
            } else if q + n == b.count {
                // The rest of b is plain text: it ends a, so a short tail such as one "\n" is not
                // found too early inside the masked stretch (pre-push review of 083f134).
                let t = a.count - n
                if t >= lowest, a[t...].elementsEqual(b[q...]) { to = t }
            } else {
                var j = lowest
                while j + n <= a.count {
                    if a[j] == b[q] && a[j..<(j + n)].elementsEqual(b[q..<(q + n)]) { to = j; break }
                    j += 1
                }
            }
            guard let to else { return nil }
            map[from] = p
            for x in (from + 1)..<to { map[x] = nil }
            i = to; k = q; runK = q
        }
    }

    /// Just past the `[NAME]` mask starting at `i` in `b`, or nil when none starts there.
    static func maskEnd(_ b: [Unicode.Scalar], at i: Int) -> Int? {
        guard i < b.count, b[i] == "[" else { return nil }
        var e = i + 1
        while e < b.count, isAlnum(b[e]) || b[e] == "_" || b[e] == "-" { e += 1 }
        guard e > i + 1, e < b.count, b[e] == "]" else { return nil }
        return e + 1
    }

    /// Windows-1252 bytes 0x80 to 0x9F; the five it leaves undefined, and every other byte,
    /// read as Latin-1.
    private static let cp1252High: [UInt32] = [
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
    ]

    static func cp1252(_ b: UInt8) -> Unicode.Scalar {
        if (0x80...0x9F).contains(b) { return Unicode.Scalar(cp1252High[Int(b) - 0x80]) ?? "\u{FFFD}" }
        return Unicode.Scalar(b)
    }
}

extension Redactor {
    /// Redacts markup source, then each decoded view of it, and keeps the most masked result.
    ///
    /// The source is redacted first, exactly as a plain text file is. When a decoded view holds a
    /// match the pass before it could not see, the redacted view replaces the output:
    /// - HTML and XML: first the decoded source (references decoded, tags kept), so a secret
    ///   hidden by an escape keeps its markup around it; then the rendered text (tags and comments
    ///   removed), separated and then joined, so one split by a tag or comment comes out as text.
    /// - RTF: the text a reader shows, separated and then joined; then the reader views
    ///   (``MarkupDecode/readerPieces(marks:moving:joins:)``), each separated and then joined:
    ///   when the source has Word bookmark or comment anchors, the same text with each anchor moved
    ///   after the body (CHE-288); then, when it has Word comments or formatting inside footnote,
    ///   header, footer or comment text, with each comment moved too and those formatting breaks
    ///   left out (CHE-488, CHE-489), so a key with an anchor or comment inside it reads whole, as
    ///   it does in Word. Each reader view is built on ``MarkupDecode/MarkedSegments``, the
    ///   separated view's segments with every earlier mask laid back onto them, so it never masks
    ///   less than the views before it.
    ///
    /// Separated goes first: it marks block boundaries with ``MarkupDecode/viewBreak``, so a secret
    /// glued to its neighbour's text by a removed tag still meets rules anchored on a word
    /// boundary. The joined view is the redacted separated view with those marks removed, never a
    /// second parse of decoded text, so what the separated view decoded (`\\`, a `&lt;` written
    /// out) cannot turn back into markup that hides the rest. The decoded source keeps every tag
    /// of the source (it writes decoded `<`, `>` and quotes back as references), so the rendered
    /// views see the same structure the source has. In the output a mark is a line break.
    ///
    /// HTML and XML get two more views last, the split views (CHE-403), for a key the views above
    /// cannot see: one whose first half is glued to the word before it (`<span>ID</span>AKIA<b></b>IOSF...`
    /// renders as `IDAKIAIOSF...`, where a rule anchored on a word boundary finds nothing), one
    /// split between a quoted attribute value and the body, and one split by a tag left open at
    /// the end of the file. See ``splitViewEdits(_:shown:)``. When they mask text the output above
    /// still shows, the masks go into the source (tags kept) and the views above run again on it.
    /// Not covered: a key split in three or more pieces after a glued word, and a half in an
    /// unquoted attribute value.
    ///
    /// RTF gets the same two split views last (CHE-434, ``rtfSplitViewEdits(_:shown:)``), for a key whose
    /// first half is in a group glued to the word before it (`ID{\b AKIA}IOSF...`,
    /// `see{\footnote AKIA}IOSF...`): runs are cut at every brace. When they mask text the output
    /// above still shows, the separated view with those masks in it replaces the separated view and
    /// the views after it run again on it. Not covered: a key split in three or more pieces after
    /// a glued word.
    ///
    /// When no view finds anything new, the result is the source pass, unchanged. Each view is
    /// built from already redacted text, so a secret masked earlier stays masked, and the report
    /// counts each find once: the source pass's counts plus each view's new ones.
    ///
    /// The report counts every mask a view made, including one the output does not show: a view
    /// that wins replaces the text of the views before it, so an email masked in a comment by the
    /// source pass counts as `EMAIL` even when the rendered text, which drops comments, is the
    /// output (`<p><!-- jane.doe@... --></p><p>AKIA<b></b>IOSF...</p>` comes out as
    /// `\n\n\n[AWS_KEY]\n` with one `EMAIL` and one `AWS_KEY`). A caller must not read the counts
    /// as the number of placeholders in the text.
    public func redactMarkup(_ input: String, format: MarkupDecode.Format) -> (text: String, report: RedactionReport) {
        // Every pass below runs on a copy that shares one ledger of placed and typed `[NAME]`s,
        // so a view's `redact` keeps a key-alone Bearer tail after a placeholder an earlier pass
        // placed (pre-push review of cada361c, ``Redactor/droppingTypedKeyTails(_:in:input:report:)``).
        guard ledger != nil else {
            func reading() -> (text: String, report: RedactionReport) {
                var run = self
                run.ledger = PlaceholderLedger(input: input, format: format)
                return run.redactMarkup(input, format: format)
            }
            // The added late readings (``AddedReadings``) can change which of the readings
            // below is picked: a mask of theirs in a first reading stops a later one from
            // running. When one of them found something, the file is read once more without
            // them, as it was read before they existed, and the result with them stands only
            // when it shows nothing that reading hides. A file where they find nothing is read
            // once, as before.
            let around = AddedReadings.witness
            let witness = AddedReadings.Witness()
            let added = AddedReadings.$witness.withValue(witness) { reading() }
            guard witness.hit else { return added }
            // A reading that runs inside another one's (a fresh redactor called from a view)
            // tells that one too, so its own check still runs.
            around?.hit = true
            let before = AddedReadings.$off.withValue(true) { reading() }
            return Self.addedStands(added.text, over: before.text, input: input, format: format) ? added : before
        }
        // CHE-841: the views read a decoded CR as LF. That reading is used only when main's reading
        // (the same views with their CRs as decoded, run with its own ledger) masked nothing, so
        // its output is the input, or when its output is main's with the line ends folded and
        // more masked (checked on the text, not on words, which let short words through);
        // otherwise main's output stands, so the fold never masks less than main. A view built around a CR can read differently once it is LF (a CR in a
        // bookmark paired with an LF after it, a CR and LF on either side of a block tag), and a
        // built-in bounded by `[^\n]` stops at it (Fable reviews). The check is per file: where
        // it fails, a bare-`\n` rule misses there as on main. A reading in which no view folded a
        // CR is main's reading, and runs once.
        let witness = MarkupDecode.FoldWitness()
        let folded = MarkupDecode.$foldWitness.withValue(witness) { redactMarkupReading(input, format: format) }
        guard witness.folded else { return folded }
        let main = MarkupDecode.$foldsLineEnds.withValue(false) { () -> (text: String, report: RedactionReport) in
            var mainRun = self
            mainRun.ledger = PlaceholderLedger(input: input, format: format)
            return mainRun.redactMarkupReading(input, format: format)
        }
        // Main's output or one of its views: a view's output is decoded text, so a file where
        // main masked something in the source pass is compared with the view it reads as (Neon
        // review). Each is text main's output holds, so the folded output shows nothing more.
        guard main.text != input else { return folded }
        let mainViews = format == .rtf
            ? [main.text, MarkupDecode.rtfText(main.text), MarkupDecode.rtfText(main.text, separated: true)]
            : [main.text, MarkupDecode.renderedText(main.text), MarkupDecode.decodeReferencesToFixedPoint(main.text)]
        return mainViews.contains { Self.onlyMasksMore(folded.text, than: LineEnds.lf($0)) } ? folded : main
    }

    /// Whether `added`, a file's result with the added late readings (``AddedReadings``), shows
    /// nothing that `before`, its result without them, hides. Three ways to know:
    ///
    /// - `before` is the input: that reading masked nothing, so it shows the whole file and no
    ///   result can show more. This is the file where only a view finds the late hit (a value
    ///   with a control word inside it), so the result is a view and `before` is the source.
    /// - `added` is `before`, or one of the texts `before` reads as, with more masked
    ///   (``onlyMasksMore(_:than:)``), as the check on folded line ends below compares them.
    /// - RTF only, where a mask can change which view is printed: `added` passes the three
    ///   checks ``redactRTFKeepingMain(_:variants:)`` makes before it lets one reading stand
    ///   for another (no word of any length and no run between spaces that `before`'s texts
    ///   do not show, and no run `before` hid).
    ///
    /// Anything else, and `before` stands: the result is then the one from before the added
    /// readings existed, and the late hit is lost for that file.
    static func addedStands(_ added: String, over before: String, input: String, format: MarkupDecode.Format) -> Bool {
        if before == input { return true }
        let views = format == .rtf
            ? [before, MarkupDecode.rtfText(before), MarkupDecode.rtfText(before, separated: true)]
            : [before, MarkupDecode.renderedText(before), MarkupDecode.decodeReferencesToFixedPoint(before)]
        if views.contains(where: { onlyMasksMore(added, than: $0) || onlyMasksMore(added, than: LineEnds.lf($0)) }) { return true }
        guard format == .rtf else { return false }
        return maskCheck(before: views, minWord: 1)([added])[0]
            && showsNoNewRun([added], before: views)
            && showsNoHiddenRun(added, source: input, redacted: before)
    }

    /// One reading of ``redactMarkup(_:format:)``, with the views folding line ends or not as
    /// ``MarkupDecode/foldsLineEnds`` says.
    private func redactMarkupReading(_ input: String, format: MarkupDecode.Format)
        -> (text: String, report: RedactionReport) {
        if format == .rtf {
            // CHE-498: a file with Word's variant header, footer or footnote separator words is
            // first read as before, with them as plain groups. The new reading, with them as
            // destinations, is used only when that old reading masked nothing: then the old output
            // is the input itself, so the new one cannot show anything the old one hid. Where the
            // old reading masked anything, its output stands as before (each reading takes
            // CHE-838's faithful reading only where it shows nothing main's reading hid). A mask
            // that runs across a variant group's mark can stop the reader views (a first fix on #216,
            // reverted there), and picking the new reading per file on a word check let short
            // values and glued words out (reviews of an earlier draft), so this narrow rule never
            // masks less than the old reading. A file with no variant word is read the old way
            // too: a mask can make one (a custom rule that takes `SECRETVAL` from
            // `\headerrSECRETVAL` leaves `\headerr[CUSTOM]`), and the new reading would then set
            // a mark there (Neon review).
            // Known miss (pinned in RedactionGapTests): a file where the old reading masks
            // something else still shows a key split inside a variant group, as before CHE-498.
            // Each reading has its own ledger, so the old one runs exactly as it did.
            guard MarkupDecode.hasWordVariants(input) else { return redactRTF(input, variants: false) }
            var plainRun = self
            plainRun.ledger = PlaceholderLedger(input: input, format: format, variants: false)
            let plain = plainRun.redactRTFKeepingMain(input, variants: false)
            // The gate is main's plain reading, not the guarded one: where CHE-838's reading
            // masks something main's did not, main would still have gone on to the variant
            // reading, and stopping here would show what that reading masks (Fable re-check).
            // When the two readings were the same, main's was not run and the result is its text.
            // Known miss: CHE-838's plain mask is then dropped for the variant reading, which
            // may not find that value (never less than main; Claude bot review of #365).
            if plain.text != input, (plain.main ?? plain.text) != input { return (plain.text, plain.report) }
            return redactRTF(input, variants: true)
        }
        let pass = redactMarkupViews(input, format: format)
        // The result is read with its references decoded: the split views write a run back escaped
        // (a `"` as `&quot;`), and an entity name is not a word a reader sees (Fable review).
        let check = Self.maskCheck(before: [pass.text, MarkupDecode.renderedText(pass.text),
                                            MarkupDecode.decodeReferencesToFixedPoint(pass.text)],
                                   source: [pass.source, MarkupDecode.renderedText(pass.source),
                                            MarkupDecode.decodeReferencesToFixedPoint(pass.source)],
                                   hidden: pass.hidden)
        for accept in [nil, check] {
            guard let split = splitViewEdits(pass.source, shown: pass.text, accept: accept) else { break }
            // The split views' masks are in the source now; the views run again on it. Their counts
            // replace the first run's rendered counts, which counted finds the second run makes again.
            let again = redactMarkupViews(split.text, format: .markup)
            guard again.text != pass.text else { break }
            guard check([MarkupDecode.decodeReferencesToFixedPoint(again.text)])[0] else { continue }
            var report = pass.sourceReport
            for (k, v) in split.counts { report.counts[k, default: 0] += v }
            for (k, v) in again.report.counts { report.counts[k, default: 0] += v }
            return (again.text, report)
        }
        return (pass.text, pass.report)
    }

    /// ``redactMarkup(_:format:)`` for RTF: the views, then the split views. With `variants`
    /// false, Word's variant words read as plain groups (``MarkupDecode/wordVariantDestinations``).
    /// Internal, not private, so tests can run the old reading alone.
    ///
    /// CHE-838: the views first read the file as it is written (``MarkupDecode/rtfKeepingSyntax(_:sourcePass:)``
    /// and the body view in ``redactMarkupViews(_:format:separated:variants:faithful:)``), so a
    /// value after a footer, header or font table between it and its key is masked. That reading
    /// is used only when it shows no word main's reading (the views on the bare source pass, run
    /// with its own ledger) hid, checked as the split views' backstop checks
    /// (``maskCheck(before:source:hidden:minWord:)``); otherwise main's reading stands, so this never
    /// masks less than main. When neither part of it changed anything, the two readings are the
    /// same and main's is not run again.
    func redactRTF(_ input: String, variants: Bool) -> (text: String, report: RedactionReport) {
        let result = redactRTFKeepingMain(input, variants: variants)
        return (result.text, result.report)
    }

    /// ``redactRTF(_:variants:)`` with main's text, when it ran (nil when the two readings were
    /// the same), so the CHE-498 gate does not run main's reading a third time (Claude bot review
    /// of #365).
    func redactRTFKeepingMain(_ input: String, variants: Bool)
        -> (text: String, report: RedactionReport, main: String?) {
        let faithful = redactRTFReading(input, variants: variants, faithful: true)
        guard faithful.differs else { return (faithful.text, faithful.report, nil) }
        var mainRun = self
        mainRun.ledger = PlaceholderLedger(input: input, format: .rtf, variants: variants)
        let main = mainRun.redactRTFReading(input, variants: variants, faithful: false)
        let before = [main.text, MarkupDecode.rtfText(main.text, variants: variants),
                      MarkupDecode.rtfText(main.text, separated: true, variants: variants)]
        // Kept when it is one of main's texts with more masked (nothing main showed is changed
        // but by masks); else when no word, of any length (Fable re-check: `x!9$`), and no run
        // between spaces (Neon review: `123-45-6789` whose digits stand elsewhere) shows in it
        // that main's texts do not show. The output itself is checked, not its RTF views: an
        // output that is a view already has line breaks the RTF reader would drop, gluing
        // `password:` onto the next line.
        // A run main hid also stays hidden where it shows elsewhere in main's texts: the set
        // checks would pass it, and the output would tie it to the key main hid it beside
        // (Claude bot review of #365: `password:{\footer secret}` with `secret` shown elsewhere).
        if before.contains(where: { Self.onlyMasksMore(faithful.text, than: $0) }) { return (faithful.text, faithful.report, main.text) }
        guard Self.maskCheck(before: before, minWord: 1)([faithful.text])[0],
              Self.showsNoNewRun([faithful.text], before: before),
              Self.showsNoHiddenRun(faithful.text, source: input, redacted: main.text)
        else { return (main.text, main.report, main.text) }
        return (faithful.text, faithful.report, main.text)
    }

    /// Whether `text` shows none of the runs `redacted` hid from `source`: each stretch that
    /// ``maskedStretches(_:_:)`` finds, masks and RTF syntax taken out, split at white space.
    /// A run counts where `text` shows it whole, or inside a longer run when it has four or
    /// more scalars (a shorter one, `1` or `:`, stands inside too many words to tell), and so
    /// does a piece of it of four or more scalars. This asks whether `text` shows the run
    /// anywhere, not where: stricter than position, so it fails back to main's reading.
    static func showsNoHiddenRun(_ text: String, source: String, redacted: String) -> Bool {
        func runs(_ t: String) -> [Substring] {
            t.replacingOccurrences(of: maskPattern, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\\[A-Za-z]+-?[0-9]* ?|[{}]"#, with: " ", options: .regularExpression)
                .split(whereSeparator: { $0.isWhitespace })
        }
        let s = Array(source.unicodeScalars)
        let hidden = Set(maskedStretches(s, Array(redacted.unicodeScalars)).flatMap { stretch in
            runs(String(String.UnicodeScalarView(s[stretch.s])))
        })
        guard !hidden.isEmpty else { return true }
        let shown = runs(text)
        let shownSet = Set(shown)
        let hidesWhole = hidden.allSatisfy { run in
            !shownSet.contains(run) && (run.unicodeScalars.count < 4 || !shown.contains { $0.contains(run) })
        }
        // A piece of a hidden run shown beside a mask over the rest (`[SECRET]123` where main hid
        // `secretABC123`) counts too, when it has four or more scalars outside masks (Claude bot
        // second review of #365).
        return hidesWhole && !runs(text.replacingOccurrences(of: maskPattern, with: " ", options: .regularExpression))
            .contains { piece in piece.unicodeScalars.count >= 4 && hidden.contains { $0.contains(piece) } }
    }

    /// Whether every run between white space in `texts`, masks and RTF syntax taken out, is one `before` shows
    /// too, whole or inside a longer run (main's text can glue `1` onto the value after it): a
    /// value with punctuation (`x!9$`, `123-45-6789`) is a run of its own even where each of its
    /// words stands elsewhere.
    static func showsNoNewRun(_ texts: [String], before: [String]) -> Bool {
        // Masks, RTF control words and braces are taken out first: syntax the faithful reading
        // writes back (`{\footer`) shows no text.
        func bare(_ t: String) -> String {
            t.replacingOccurrences(of: maskPattern, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\\[A-Za-z]+-?[0-9]* ?|[{}]"#, with: " ", options: .regularExpression)
        }
        func runs(_ t: String) -> [Substring] { bare(t).split(whereSeparator: { $0.isWhitespace }) }
        let known = Set(before.flatMap(runs))
        let shown = before.map(bare).joined(separator: "\n")
        return texts.allSatisfy { runs($0).allSatisfy { known.contains($0) || shown.contains($0) } }
    }

    /// Whether `text` is `base` with some stretches masked: every place they differ reads, in
    /// `text`, as `[NAME]` masks and white space only, so `text` shows nothing `base` hid.
    static func onlyMasksMore(_ text: String, than base: String) -> Bool {
        if text == base { return true }
        let t = Array(text.unicodeScalars)
        return maskedStretches(Array(base.unicodeScalars), t).allSatisfy { stretch in
            String(String.UnicodeScalarView(t[stretch.m]))
                .replacingOccurrences(of: maskPattern, with: "", options: .regularExpression)
                .unicodeScalars.allSatisfy { $0.properties.isWhitespace }
        }
    }

    /// One reading of ``redactRTF(_:variants:)``: `faithful` turns on CHE-838's syntax restore
    /// and body view. `differs` is whether either changed what the views read. Internal so tests
    /// can run main's reading alone.
    func redactRTFReading(_ input: String, variants: Bool, faithful: Bool)
        -> (text: String, report: RedactionReport, differs: Bool) {
        let pass = redactMarkupViews(input, format: .rtf, variants: variants, faithful: faithful)
        // When the whole result fails the backstop, the split views run once more and make only
        // the edits whose own stretch passes it, so one bad pair costs only its own mask, not every
        // split view mask in the file (Claude bot review of #212). The backstop still checks that
        // result, and the source pass's output stands when it fails too.
        // The result is the separated view when the output was the joined one, so the words
        // of the source's views count too, where they hold nothing a view masked (Fable review).
        let sourceViews = [pass.source, MarkupDecode.rtfText(pass.source, variants: variants),
                           MarkupDecode.rtfText(pass.source, separated: true, variants: variants)]
        let full = Self.maskCheck(before: [pass.text, MarkupDecode.rtfText(pass.text, variants: variants),
                                           MarkupDecode.rtfText(pass.text, separated: true, variants: variants)],
                                  source: sourceViews, hidden: pass.hidden)
        // CHE-488, CHE-489: or the backstop of the output before the reader views, the result
        // those views started from. The second run reads the same reader views on the split
        // views' masks, so a result can mask a line a reader view read whole in pieces
        // instead (`IOSF` and `ODNN` alone where the output showed `ODNNAKIA`); against that
        // output the pieces are words it still had, and only what the views before it masked
        // stays hidden. Each word such a result shows must still be in the text the output
        // shows, whole or glued from its words, so it reveals no letter the output hid.
        let early = pass.beforeReaders
        let fallback = early.text == pass.text ? nil
            : Self.maskCheck(before: [early.text, MarkupDecode.rtfText(early.text, variants: variants),
                                      MarkupDecode.rtfText(early.text, separated: true, variants: variants)],
                             source: sourceViews, hidden: early.hidden)
        // A word passes when the output shows it whole (one set lookup), shows it inside a
        // word (`AKIA` in `AKIAAKIA`), or shows the words the joined view glued it from
        // (`1ODNNODNNx...` from `1`, `ODNN` and `ODNNx`). Each distinct word is answered once,
        // so only words the output does not show whole scan its text.
        let shownList = Self.unmaskedRuns(pass.text)
        let shownWords = Set(shownList)
        let shownText = shownList.joined(separator: " ")
        let longest = shownWords.map { $0.unicodeScalars.count }.max() ?? 0
        var answers: [String: Bool] = [:]
        func shows(_ word: String) -> Bool {
            if word.unicodeScalars.count < 4 || shownWords.contains(word) { return true }
            if let known = answers[word] { return known }
            let r = shownText.contains(word) || Self.isGlued(word, from: shownWords, maxLength: longest)
            answers[word] = r
            return r
        }
        let check: ([String]) -> [Bool] = { texts in
            let a = full(texts)
            guard let fallback else { return a }
            return zip(texts, zip(a, fallback(texts))).map { text, r in
                r.0 || (r.1 && Self.unmaskedRuns(text).allSatisfy(shows))
            }
        }
        for accept in [nil, check] {
            // The split views compare against the output before the reader views (CHE-488,
            // CHE-489): a pair a reader view masked as one line is still split in the
            // separated view, and the second run starts from that view, so the pair needs the
            // split views' mask too, or the joined view reads it across groups.
            guard let split = rtfSplitViewEdits(pass.source, shown: pass.beforeReaders.text, accept: accept, variants: variants) else { break }
            // The views after the separated one run again on the split view's masks; the source
            // pass and every view count as in that run, plus the split views' own finds.
            let again = redactMarkupViews(input, format: .rtf, separated: split.text, variants: variants, faithful: faithful)
            guard again.text != pass.text else { break }
            guard check([again.text])[0] else { continue }
            var report = again.report
            for (k, v) in split.counts { report.counts[k, default: 0] += v }
            return (again.text, report, pass.faithfulChanged || again.faithfulChanged)
        }
        return (pass.text, pass.report, pass.faithfulChanged)
    }

    /// Whether `text`, the split views' result, shows nothing the texts `before` it (the views'
    /// output, and the text that reads as) had masked: the split views' backstop (Neon review of
    /// int-rtf-glued, N1-1 and N1-4). Every word of `text` (a run of letters and digits outside a
    /// `[NAME]` mask) four or more scalars long must be a word of `before`, except one glued to a
    /// mask, which must be in `before` somewhere: the split views mask the rest of a word the
    /// views before read whole (`ID[AWS_KEY]` from `IDAKIAIOSF...`), never one standing alone. A
    /// word an edit moved out of a mask stands next to text it was not beside, so it fails.
    ///
    /// The result can be another kind of text than the output (the source with its tags, or the
    /// separated view where the output is the joined one; Fable review), so a word of `source`
    /// (the source's own views) counts too, unless it shares its whole length (eight scalars
    /// for a longer word) with a stretch in `hidden`, the text the views after the source pass
    /// masked: a piece of a masked key that an edit left showing still fails, though the source
    /// spells it, while a word that only shares a few letters with a masked email does not.
    static func showsNothingMasked(_ text: String, before: [String], source: [String] = [],
                                   hidden: [[Unicode.Scalar]] = []) -> Bool {
        maskCheck(before: before, source: source, hidden: hidden)([text])[0]
    }

    /// A mask as ``maskCheck(before:source:hidden:minWord:)`` reads one: `[NAME]`, the name in capitals,
    /// digits, `_` and `-`.
    static let maskPattern = #"\[[A-Z0-9_-]+\]"#

    /// The words of `text` outside its masks: runs of letters and digits.
    static func unmaskedRuns(_ text: String) -> [String] {
        let bare = text.replacingOccurrences(of: maskPattern, with: " ", options: .regularExpression)
        return bare.unicodeScalars.split { !($0.properties.isAlphabetic || $0.properties.numericType != nil) }
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// Whether `word` splits into words of `words`, each `maxLength` scalars or fewer: a run the
    /// joined view glued from shown words, in any order (`1ODNNODNNx...` from `1`, `ODNN` and
    /// `ODNNx`). Linear in the word times `maxLength`.
    static func isGlued(_ word: String, from words: Set<String>, maxLength: Int) -> Bool {
        let s = Array(word.unicodeScalars)
        var reach = [Bool](repeating: false, count: s.count + 1)
        reach[0] = true
        for i in 0..<s.count where reach[i] {
            for j in (i + 1)...min(s.count, i + maxLength) where !reach[j]
                && words.contains(String(String.UnicodeScalarView(s[i..<j]))) { reach[j] = true }
        }
        return reach[s.count]
    }

    /// ``showsNothingMasked(_:before:source:hidden:)`` with its texts read once, for checking many
    /// texts against the same views: the split views check each edit's own stretch with it when
    /// the whole result fails (Claude bot review of #212). Each call answers a batch with one scan
    /// of the views, so a pass with many edits stays linear.
    static func maskCheck(before: [String], source: [String] = [],
                          hidden: [[Unicode.Scalar]] = [], minWord: Int = 4) -> ([String]) -> [Bool] {
        func isWord(_ c: Unicode.Scalar) -> Bool { c.properties.isAlphabetic || c.properties.numericType != nil }
        /// Just past the `[NAME]` mask starting at `i`, or nil when none starts there.
        func maskEnd(_ t: [Unicode.Scalar], _ i: Int) -> Int? {
            guard i < t.count, t[i] == "[" else { return nil }
            var e = i + 1
            while e < t.count, ("A"..."Z").contains(t[e]) || ("0"..."9").contains(t[e]) || t[e] == "_" || t[e] == "-" { e += 1 }
            return e > i + 1 && e < t.count && t[e] == "]" ? e + 1 : nil
        }
        /// The words of `t` outside masks, each with whether a mask is right beside it.
        func words(_ t: [Unicode.Scalar]) -> [(word: [Unicode.Scalar], glued: Bool)] {
            var out: [(word: [Unicode.Scalar], glued: Bool)] = []
            var i = 0, afterMask = false
            while i < t.count {
                if let e = maskEnd(t, i) { i = e; afterMask = true; continue }
                guard isWord(t[i]) else { i += 1; afterMask = false; continue }
                var e = i
                while e < t.count, isWord(t[e]) { e += 1 }
                out.append((Array(t[i..<e]), afterMask || maskEnd(t, e) != nil))
                i = e; afterMask = false
            }
            return out
        }
        let haystacks = before.map { Array($0.unicodeScalars) }
        var known = Set<[Unicode.Scalar]>()
        for h in haystacks { for w in words(h) { known.insert(w.word) } }
        // Every run of n scalars (4 to 8) of the hidden texts, built once per length a word asks
        // for, and each word's answer kept: linear in the hidden texts and the words (Fable review).
        var hiddenWindows: [Int: Set<[Unicode.Scalar]>] = [:]
        var holds: [[Unicode.Scalar]: Bool] = [:]
        /// Whether `w` holds `min(8, w.count)` scalars in a row that a hidden text holds.
        func holdsHidden(_ w: [Unicode.Scalar]) -> Bool {
            if let known = holds[w] { return known }
            let n = min(Self.shownPieceLimit, w.count)
            guard n >= 4 else { return false }
            if hiddenWindows[n] == nil {
                var set = Set<[Unicode.Scalar]>()
                for h in hidden where h.count >= n { for i in 0...(h.count - n) { set.insert(Array(h[i..<(i + n)])) } }
                hiddenWindows[n] = set
            }
            let answer = (0...(w.count - n)).contains { hiddenWindows[n]!.contains(Array(w[$0..<($0 + n)])) }
            holds[w] = answer
            return answer
        }
        let sourceHaystacks = source.map { Array($0.unicodeScalars) }
        var sourceWords = Set<[Unicode.Scalar]>()
        for h in sourceHaystacks { for w in words(h) { sourceWords.insert(w.word) } }
        return { texts in
            // Each text's glued words, or nil when a word standing alone already fails it.
            var asks: [[[Unicode.Scalar]]?] = []
            var index: [[Unicode.Scalar]: Int] = [:], pieces: [[Unicode.Scalar]] = []
            for text in texts {
                var glued: [[Unicode.Scalar]]? = []
                for w in words(Array(text.unicodeScalars)) where w.word.count >= minWord && !known.contains(w.word) {
                    if sourceWords.contains(w.word) && !holdsHidden(w.word) { continue }
                    guard w.glued else { glued = nil; break }
                    glued?.append(w.word)
                }
                for w in glued ?? [] where index[w] == nil { index[w] = pieces.count; pieces.append(w) }
                asks.append(glued)
            }
            // Past containsEach's distinct lengths the rest would count as found; fail safe instead.
            guard Set(pieces.map(\.count)).count <= 32 else { return asks.map { $0?.isEmpty == true } }
            let inBefore = pieces.isEmpty ? [] : Self.containsEach(pieces, in: haystacks)
            let inSource = pieces.isEmpty ? [] : Self.containsEach(pieces, in: sourceHaystacks)
            return asks.map { glued in
                guard let glued else { return false }
                return glued.allSatisfy {
                    let i = index[$0]!
                    return inBefore[i] || (inSource[i] && !holdsHidden($0))
                }
            }
        }
    }

    /// The source pass and the decoded views of ``redactMarkup(_:format:)``, without the split
    /// views. `source` is the source as the rendered views read it (the decoded source when that
    /// found something, else the source pass), and `sourceReport` the counts up to that point.
    /// For RTF, `separated` replaces the separated view (the RTF split views' masks in it, its
    /// marks where the separated view has them), and the output starts from it.
    ///
    /// `faithful` (RTF only, CHE-838) turns on the syntax restore and the body view;
    /// `faithfulChanged` says whether either changed what the views read.
    private func redactMarkupViews(_ input: String, format: MarkupDecode.Format, separated given: String? = nil,
                                   variants: Bool = true, faithful: Bool = false)
        -> (text: String, report: RedactionReport, source: String, sourceReport: RedactionReport, hidden: [[Unicode.Scalar]],
            beforeReaders: (text: String, hidden: [[Unicode.Scalar]]), faithfulChanged: Bool) {
        var (current, report) = redact(input)
        var faithfulChanged = false
        var output = current
        /// The output before the RTF reader views, nil until they start: what the RTF split views
        /// compare against (see ``redactMarkup(_:format:)``).
        var beforeReaders: (text: String, hidden: [[Unicode.Scalar]])? = nil
        /// The text of every stretch a view after `source` masked, read where it masked it: what
        /// `source` may still spell though the output masks it. What the source pass and the
        /// decoded source masked, `source` shows masked already.
        var hidden: [[Unicode.Scalar]] = []
        func hide(_ view: String, _ masked: String) {
            let v = Array(view.unicodeScalars)
            hidden += Self.maskedStretches(v, Array(masked.unicodeScalars)).map { Array(v[$0.s]) }
        }
        /// The view redacted, when that masks something; its counts go into the report.
        func found(_ view: String) -> String? {
            let (masked, more) = redact(view)
            guard masked != view else { return nil }
            for (k, v) in more.counts { report.counts[k, default: 0] += v }
            hide(view, masked)
            return masked
        }
        // Review of #212, correctness risk 6: the unjoined views. #212 joins a word across a soft
        // hyphen and decodes `&fjlig;`, so `...EXAMPLE&shy;X` reads `...EXAMPLEX` and a rule that
        // must end at a word edge (AWS_KEY's `\b`) finds nothing there. Each joined view keeps
        // reading as before, and an unjoined twin (soft hyphens as spaces, `&fjlig;` as written)
        // runs beside it; every stretch the twin masks is masked in the joined view too, wherever
        // the joined view still shows it as written. That only adds masks.
        // They run only when a twin reads differently from its joined view, that is when the
        // source decodes a soft hyphen or `&fjlig;` somewhere: comparing decodes costs far less
        // than redacting three more views of every page with a `&` in it (Fable review).
        let unjoined = format == .markup
            && (current.contains("&") || current.unicodeScalars.contains("\u{00AD}"))
            && (MarkupDecode.decodedSource(current, unjoined: true) != MarkupDecode.decodedSource(current)
                || MarkupDecode.renderedText(current, separated: true, breakMark: MarkupDecode.viewBreak, unjoined: true)
                    != MarkupDecode.renderedText(current, separated: true, breakMark: MarkupDecode.viewBreak))
        /// The rule names, so a `[NAME]` already in a view is told from bracketed text that only
        /// looks like one (`[<key>&shy;X]` joins to `[<key>X]`, which must still be read).
        let ruleNames = Set(rules.map(\.name))
        /// `target` with each stretch that `view` redacts to `masked` masked where `target` still
        /// shows it outside a mask; nil when that changes nothing. Its counts go into the report.
        /// One pass over `target`: at each place the longest stretch that starts there is masked.
        ///
        /// Anchored (Neon review, N1-1): a stretch is masked only where its neighbours in `target`
        /// are the ones it had in `view`, allowing for what tells the two apart (a soft hyphen the
        /// view reads as a space and `target` drops or keeps raw, `&fjlig;` against `fj`, and a
        /// mask edge on either side). The same text inside a longer word elsewhere is left as it
        /// was (`123-45-6789` in `123-45-67890`). A stretch with a place in `view` that anchors
        /// nowhere in `target` is masked everywhere `target` shows it, as before, so anchoring
        /// never unmasks anything.
        ///
        /// `anchoredOnly` (the mixed twin; Neon review of the CHE-624 branch, N1-1): a stretch is
        /// masked only where it anchors, never everywhere. Its readings repeat each word up to 10
        /// times, so a place that anchors nowhere is no sign of a key the view lost; masking
        /// every copy then reached into longer words elsewhere on the page.
        func patched(_ target: String, view: String, masked: String, anchoredOnly: Bool = false) -> String? {
            guard masked != view else { return nil }
            let v = Array(view.unicodeScalars), m = Array(masked.unicodeScalars)
            // Each distinct stretch once, with its mask and every place the view has it, listed
            // under its first scalar, longest first.
            var pieces: [(piece: [Unicode.Scalar], mask: [Unicode.Scalar], at: [Range<Int>])] = []
            var indexOf: [[Unicode.Scalar]: Int] = [:]
            for h in Self.maskedStretches(v, m) where !h.s.isEmpty {
                let piece = Array(v[h.s])
                if let k = indexOf[piece] { pieces[k].at.append(h.s) } else {
                    indexOf[piece] = pieces.count
                    pieces.append((piece, Array(m[h.m]), [h.s]))
                }
            }
            guard !pieces.isEmpty else { return nil }
            var byFirst: [Unicode.Scalar: [Int]] = [:]
            for (k, p) in pieces.enumerated() { byFirst[p.piece[0], default: []].append(k) }
            for key in byFirst.keys { byFirst[key]!.sort { pieces[$0].piece.count > pieces[$1].piece.count } }
            let t = Array(target.unicodeScalars)
            let space: Unicode.Scalar = " ", shy: Unicode.Scalar = "\u{00AD}"
            let fjlig = Array("&fjlig;".unicodeScalars), fj = Array("fj".unicodeScalars)
            /// A mask edge: `]` closing or `[` opening a bracket, where the two texts may differ.
            func edge(_ c: Unicode.Scalar) -> Bool { c == "]" || c == "[" }
            /// Whether `target` after `te` goes on as `view` does after `e`. A run of spaces in the
            /// view (soft hyphens, `&shy;&shy;` or `&shy;` and a raw one) is skipped as one, and so
            /// is a run then `&fjlig;` (Claude bot review of #228).
            func fitsAfter(_ e: Int, _ te: Int) -> Bool {
                if e >= v.count || te >= t.count || t[te] == v[e] || edge(t[te]) || edge(v[e]) { return true }
                var j = e
                while j < v.count, v[j] == space { j += 1 }
                if j > e, t[te] == shy || j >= v.count || t[te] == v[j] || edge(v[j]) { return true }
                return j + fjlig.count <= v.count && v[j..<(j + fjlig.count)].elementsEqual(fjlig)
                    && te + fj.count <= t.count && t[te..<(te + fj.count)].elementsEqual(fj)
            }
            /// Whether `target` before `tb` (exclusive) reads as `view` does before `b`, the same way.
            func fitsBefore(_ b: Int, _ tb: Int) -> Bool {
                if b <= 0 || tb <= 0 || t[tb - 1] == v[b - 1] || edge(t[tb - 1]) || edge(v[b - 1]) { return true }
                var j = b
                while j > 0, v[j - 1] == space { j -= 1 }
                if j < b, t[tb - 1] == shy || j <= 0 || t[tb - 1] == v[j - 1] || edge(v[j - 1]) { return true }
                return j >= fjlig.count && v[(j - fjlig.count)..<j].elementsEqual(fjlig)
                    && tb >= fj.count && t[(tb - fj.count)..<tb].elementsEqual(fj)
            }
            /// `placed[k]`: how many masks `target` already has that are stretch `k`'s own mask
            /// (its placeholder, not any rule's) standing where one of its places anchors: the
            /// joined view masked it there. A mask counts once, for the longest stretch it fits that
            /// still has a place left, so no stretch takes more masks than it has places and two
            /// values with one placeholder each keep their own (Claude second review of #228).
            /// Counted per place, so the same stretch masked in one paragraph does not stand in
            /// for its copy in another (Claude bot review of #228).
            var placed = [Int](repeating: 0, count: pieces.count)
            // Fable review of the CHE-624 branch, F-2: checking every place of a stretch at every
            // spot it shows in `target` was places times spots (the mixed twin repeats a word's
            // stretch once per reading, so 10,000 repeats of one word took 44 s). `fitsBefore`
            // reads the view only through what it sees back from a place (the scalar before it,
            // the scalar past a run of spaces, whether `&fjlig;` ends there, the view's start),
            // and `fitsAfter` likewise forward, so two places alike in both give the same answer
            // at every spot. `reps[k]` keeps one place per such pair; `at` keeps them all for the
            // counts. Same results, each spot now checks a handful of places.
            struct Side: Hashable { let edge: Bool; let near: Unicode.Scalar?; let past: Unicode.Scalar?; let pastEdge: Bool; let fj: Bool }
            func before(_ b: Int) -> Side {
                var j = b
                while j > 0, v[j - 1] == space { j -= 1 }
                return Side(edge: b <= 0, near: b > 0 ? v[b - 1] : nil, past: j > 0 ? v[j - 1] : nil, pastEdge: j <= 0,
                            fj: j >= fjlig.count && v[(j - fjlig.count)..<j].elementsEqual(fjlig))
            }
            func after(_ e: Int) -> Side {
                var j = e
                while j < v.count, v[j] == space { j += 1 }
                return Side(edge: e >= v.count, near: e < v.count ? v[e] : nil, past: j < v.count ? v[j] : nil, pastEdge: j >= v.count,
                            fj: j + fjlig.count <= v.count && v[j..<(j + fjlig.count)].elementsEqual(fjlig))
            }
            struct Pair: Hashable { let b: Side; let a: Side }
            let reps: [[Range<Int>]] = pieces.map { p in
                var seen = Set<Pair>()
                return p.at.filter { seen.insert(Pair(b: before($0.lowerBound), a: after($0.upperBound))).inserted }
            }
            var byMask: [[Unicode.Scalar]: [Int]] = [:]
            for (k, p) in pieces.enumerated() { byMask[p.mask, default: []].append(k) }
            func scan(anchored: Set<Int>, count: Bool) -> (out: [Unicode.Scalar], hits: [Int]) {
                var out: [Unicode.Scalar] = [], i = 0
                var hits = [Int](repeating: 0, count: pieces.count)
                out.reserveCapacity(t.count)
                scan: while i < t.count {
                    if let e = MarkupDecode.maskEnd(t, at: i),
                       ruleNames.contains(String(String.UnicodeScalarView(t[(i + 1)..<(e - 1)]))) {
                        if count, let k = (byMask[Array(t[i..<e])] ?? []).filter({ placed[$0] < pieces[$0].at.count
                            && reps[$0].contains(where: { fitsBefore($0.lowerBound, i) && fitsAfter($0.upperBound, e) }) })
                            .max(by: { pieces[$0].piece.count < pieces[$1].piece.count }) {
                            placed[k] += 1
                        }
                        out += t[i..<e]; i = e; continue
                    }
                    for k in byFirst[t[i]] ?? [] {
                        let piece = pieces[k].piece, end = i + piece.count
                        guard end <= t.count, t[i..<end].elementsEqual(piece) else { continue }
                        if anchored.contains(k),
                           !reps[k].contains(where: { fitsBefore($0.lowerBound, i) && fitsAfter($0.upperBound, end) }) { continue }
                        out += pieces[k].mask; i = end; hits[k] += 1; continue scan
                    }
                    out.append(t[i]); i += 1
                }
                return (out, hits)
            }
            // First every stretch anchored; any with a place left over, neither masked here nor
            // already masked by the joined view (pre-push review), then goes unanchored.
            var (out, hits) = scan(anchored: Set(pieces.indices), count: true)
            let loose = Set(pieces.indices.filter { hits[$0] + placed[$0] < pieces[$0].at.count })
            if !loose.isEmpty, !anchoredOnly {
                let again = scan(anchored: Set(pieces.indices).subtracting(loose), count: false)
                if again.hits.enumerated().contains(where: { loose.contains($0.offset) && $0.element > 0 }) { (out, hits) = again }
            }
            guard hits.contains(where: { $0 > 0 }) else { return nil }
            for (k, n) in hits.enumerated() where n > 0 {
                hidden.append(pieces[k].piece)
                let names = BearerTail.placeholderCounts(in: String(String.UnicodeScalarView(pieces[k].mask))[...])
                for (name, c) in names { report.counts[name, default: 0] += c * n }
            }
            return String(String.UnicodeScalarView(out))
        }
        /// The unjoined decoded source, redacted: what the unjoined rendered views read.
        var unjoinedSource: String? = nil
        /// The source as the markup pass got it, for the mixed twin (CHE-625 item 3).
        var mixedSource: String? = nil
        let mark = MarkupDecode.viewBreak
        let separatedView: String
        var anchors: [(open: Int, close: Int)] = []
        var bookmarks: [(open: Int, close: Int)] = []
        var joins: [(open: Int, close: Int)] = []
        var skipped: [(open: Int, close: Int)] = []
        var marks = 0
        switch format {
        case .markup:
            let sourcePass = current
            mixedSource = sourcePass
            let decoded = MarkupDecode.decodedSource(current)
            var base = decoded
            if decoded != current, let masked = found(decoded) { base = masked; current = masked; output = masked }
            if unjoined {
                let view = MarkupDecode.decodedSource(sourcePass, unjoined: true)
                let masked = redact(view).text
                if let p = patched(base, view: view, masked: masked) { current = p; output = p }
                unjoinedSource = masked
            }
            separatedView = MarkupDecode.renderedText(current, separated: true, breakMark: mark)
            // CHE-624 (Neon N1-4 on #228): the gate above reads the source. When a mask of the
            // decoded source took its place, the rendered views decode that text again, so a
            // deeper reference (`&amp;amp;amp;shy;`) can turn into a soft hyphen or `fj` only
            // there and glue a key to the letter after it. Then the unjoined rendered twins run
            // on that text too; the decoded-source twin above is not needed, since the source
            // pass already read that text as written.
            if !unjoined, current != sourcePass, current.contains("&"),
               MarkupDecode.renderedText(current, separated: true, breakMark: mark, unjoined: true) != separatedView {
                unjoinedSource = current
            }
        case .rtf:
            // CHE-838: the views read the source pass's masks with the RTF syntax those masks
            // swallowed put back after them. `output` stays the source pass, so a file where the
            // views find nothing more comes out as before. The second run (`given`) builds the
            // same text, so its marks match the split views' separated view.
            if faithful, let kept = MarkupDecode.rtfKeepingSyntax(input, sourcePass: current) {
                current = kept; faithfulChanged = true
            }
            let view = MarkupDecode.rtfView(current, separated: true, breakMark: mark, variants: variants)
            separatedView = given ?? view.text
            if let given { output = given.replacingOccurrences(of: mark, with: "\n") }
            anchors = view.anchors
            bookmarks = view.bookmarks
            joins = view.joins
            if faithful, !view.skipped.isEmpty {
                // Bookmark and comment anchors move with them, unless inside one (Fable review):
                // a key split by an anchor beside a skipped group must join here too, or this
                // view masks its first half and strands the rest.
                // One walk over both lists in order (the skipped groups are outermost, so they do
                // not overlap), not one scan of the groups per bookmark (Fable re-check, perf).
                let groups = view.skipped.sorted { $0.open < $1.open }
                var g = 0
                let free = view.bookmarks.sorted { $0.open < $1.open }.filter { b in
                    while g < groups.count, groups[g].close < b.open { g += 1 }
                    return !(g < groups.count && groups[g].open < b.open && b.close < groups[g].close)
                }
                skipped = (groups + free).sorted { $0.open < $1.open }
            }
            marks = view.marks
        }
        let source = current, sourceReport = report
        hidden = []
        guard separatedView != current else { return (output, report, source, sourceReport, hidden, beforeReaders ?? (output, hidden), faithfulChanged) }
        var separated = separatedView
        var separatedMasked: String? = nil
        if let masked = found(separatedView) {
            separated = masked
            separatedMasked = masked
            output = masked.replacingOccurrences(of: mark, with: "\n")
        }
        var unjoinedJoined: String? = nil
        if let source = unjoinedSource {
            let view = MarkupDecode.renderedText(source, separated: true, breakMark: mark, unjoined: true)
            let masked = redact(view).text
            if let p = patched(separated, view: view, masked: masked) {
                separated = p
                output = p.replacingOccurrences(of: mark, with: "\n")
            }
            unjoinedJoined = masked.replacingOccurrences(of: mark, with: "")
        }
        // CHE-625 item 3: a soft hyphen inside a key and another next to it
        // (`AKIAIOSF&shy;ODNN7EXAMPLE&shy;X`) beat both readings above: joined, `X` is glued to
        // the key; unjoined, the key is split. The mixed twin reads each word with 2 to 4 soft
        // hyphens with one or two of them as breaks and the rest joined
        // (``MarkupDecode/mixedReadings(_:mark:maxBreaks:maxRun:context:)``), with the text
        // before it on its line, and its masks go onto the separated view where they anchor
        // (Neon review of the CHE-624 branch, N1-1 and N1-3). Only when an unjoined twin ran, so
        // a page with no soft hyphen or `&fjlig;` costs nothing more.
        if let base = mixedSource, unjoinedSource != nil,
           let view = MarkupDecode.mixedReadings(
               MarkupDecode.renderedText(MarkupDecode.decodedSource(base, keepSoftHyphens: true), separated: true,
                                         breakMark: mark, keepSoftHyphens: true), mark: mark),
           let p = patched(separated, view: view, masked: redact(view).text, anchoredOnly: true) {
            separated = p
            output = p.replacingOccurrences(of: mark, with: "\n")
        }
        // CHE-838: the body view. Each outermost destination that opens mid-line (`skipped`),
        // and each bookmark or comment anchor outside one, is read after the body, so the body
        // text on either side of it joins (`password:` and the value after `{\footer page 1}`)
        // before the joined view can glue the destination's own text onto the key and mask that
        // instead. Its masks go back onto the separated view, and its segments, with the marks
        // its masks covered, are the ones the reader views below start from.
        var bodySegments: MarkupDecode.MarkedSegments? = nil
        if format == .rtf, !skipped.isEmpty, let markScalar = mark.unicodeScalars.first,
           var body = MarkupDecode.MarkedSegments(separated, mark: markScalar, marks: marks),
           let pieces = MarkupDecode.readerPieces(marks: marks, moving: skipped, joins: []) {
            let view = body.text(pieces, marks: true)
            let (masked, more) = redact(view)
            if masked != view, body.absorb(pieces, marks: true, masked: masked) {
                for (k, v) in more.counts { report.counts[k, default: 0] += v }
                hide(view, masked)
                separated = body.text(MarkupDecode.separatedPieces(marks: marks), marks: true)
                separatedMasked = separated
                output = separated.replacingOccurrences(of: mark, with: "\n")
                bodySegments = body
                faithfulChanged = true
            }
        }
        let joined = separated.replacingOccurrences(of: mark, with: "")
        var joinedMasked: String? = nil
        if joined != separated, let masked = found(joined) { output = masked; joinedMasked = masked }
        if let view = unjoinedJoined,
           let p = patched(joinedMasked ?? joined, view: view, masked: redact(view).text) { output = p }
        // CHE-288, CHE-488, CHE-489: the RTF reader views, built on the segments of the separated
        // view with every mask above laid back onto them, each separated and then joined. First
        // the anchors alone moved (CHE-288); then the comment groups moved too and formatting
        // breaks in footnote, header, footer or comment text left out. Each view's masks are laid
        // onto the segments before the next view is built, so a later view keeps every earlier
        // mask; when they cannot be placed for certain, no later view runs.
        guard format == .rtf, let markScalar = mark.unicodeScalars.first,
              var segments = MarkupDecode.MarkedSegments(separatedView, mark: markScalar, marks: marks)
        else { return (output, report, source, sourceReport, hidden, beforeReaders ?? (output, hidden), faithfulChanged) }
        // The separated masks need no alignment: the masked separated view still holds its marks,
        // so it splits into segments as the view did (pre-push review). A mask that took a mark
        // leaves too few, and no reader view runs, as before these views existed.
        // The body view's segments come first: they carry the marks its masks covered, which the
        // masked separated view, split again, would be short of (Neon review).
        if let body = bodySegments {
            segments = body
        } else if let masked = separatedMasked {
            guard let split = MarkupDecode.MarkedSegments(masked, mark: markScalar, marks: marks)
            else { return (output, report, source, sourceReport, hidden, beforeReaders ?? (output, hidden), faithfulChanged) }
            segments = split
        }
        let separatedPieces = MarkupDecode.separatedPieces(marks: marks)
        if let masked = joinedMasked,
           !segments.absorb(separatedPieces, marks: false, masked: masked) { return (output, report, source, sourceReport, hidden, beforeReaders ?? (output, hidden), faithfulChanged) }
        // Groups with a mark a mask covered stay in place (Neon N1-1), so each view is built only
        // once the masks before it are laid onto the segments.
        func intact(_ groups: [(open: Int, close: Int)]) -> [(open: Int, close: Int)] {
            groups.filter { !segments.swallowed.contains($0.open) && !segments.swallowed.contains($0.close) }
        }
        var built: [[MarkupDecode.ViewPiece]] = []
        beforeReaders = (output, hidden)
        for step in 0..<2 {
            let view = step == 0
                ? MarkupDecode.readerPieces(marks: marks, moving: intact(anchors), joins: [])
                : MarkupDecode.readerPieces(marks: marks, moving: intact(bookmarks), joins: intact(joins))
            guard let pieces = view, !built.contains(pieces) else { continue }
            built.append(pieces)
            let withMarks = segments.text(pieces, marks: true)
            if let masked = found(withMarks) {
                output = masked.replacingOccurrences(of: mark, with: "\n")
                guard segments.absorb(pieces, marks: true, masked: masked) else {
                    // The masks cannot be laid back, so no later view runs; this view is still
                    // read joined, from its masked text with the marks taken out.
                    let joined = masked.replacingOccurrences(of: mark, with: "")
                    if joined != masked, let more = found(joined) { output = more }
                    return (output, report, source, sourceReport, hidden, beforeReaders ?? (output, hidden), faithfulChanged)
                }
            }
            let joined = segments.text(pieces, marks: false)
            if joined != segments.text(pieces, marks: true), let masked = found(joined) {
                output = masked
                guard segments.absorb(pieces, marks: false, masked: masked) else { return (output, report, source, sourceReport, hidden, beforeReaders ?? (output, hidden), faithfulChanged) }
            }
        }
        return (output, report, source, sourceReport, hidden, beforeReaders ?? (output, hidden), faithfulChanged)
    }

    /// The RTF split views of `source`, the RTF source the views have already read; `shown` is
    /// their output. The separated view with the split views' masks in it, or nil when they mask
    /// nothing new.
    ///
    /// As ``splitViewEdits(_:shown:)`` does for HTML, on the separated view with every group set
    /// off (``MarkupDecode/rtfView(_:separated:breakMark:groupMark:)``): the runs are the text
    /// between braces, two views take turns joining every other place where two runs meet word to
    /// word, until two in a row edit nothing, and a pair whose redaction masks text that `shown`
    /// (or the text it reads as) still has is written back (``Redactor/splitPairEdit(_:_:cutAt:)``).
    /// Every mark stays where it was, so the result with the group marks removed is the separated
    /// view with those masks in it, and its bookmarks (CHE-288) are still where
    /// ``MarkupDecode/rtfView(_:separated:breakMark:groupMark:)`` said. The group mark is the
    /// first noncharacter from ``MarkupDecode/groupMark`` (U+FDD0 to U+FDEF) that neither the
    /// source nor its text holds, so a mark the source spells (`\u-560`) never cuts a run where no
    /// group is; skipped when they hold all 32.
    ///
    /// With `accept`, an edit is made only when `accept` passes the text it leaves around the pair:
    /// the pair's new text, with the word that ends the run before and the word that starts the
    /// run after where they meet it word to word, the only text an edit can glue to its mask. ``redactMarkup(_:format:)`` passes it when the whole result failed its
    /// backstop, so one bad pair costs only its own mask (Claude bot review of #212).
    func rtfSplitViewEdits(_ source: String, shown: String,
                           accept: (([String]) -> [Bool])? = nil,
                           variants: Bool = true) -> (text: String, counts: [String: Int])? {
        let mark = MarkupDecode.viewBreak, markScalar = mark.unicodeScalars.first!
        let used = Set(source.unicodeScalars).union(MarkupDecode.rtfView(source, separated: true, breakMark: mark, variants: variants).text.unicodeScalars)
        guard let groupScalar = (0xFDD0...0xFDEF as ClosedRange<UInt32>).lazy.compactMap({ Unicode.Scalar($0) })
            .first(where: { !used.contains($0) }) else { return nil }
        let group = String(groupScalar)
        var t = Array(MarkupDecode.rtfView(source, separated: true, breakMark: mark, groupMark: group, variants: variants).text.unicodeScalars)
        let haystacks = [Array(shown.unicodeScalars), Array(MarkupDecode.rtfText(shown, variants: variants).unicodeScalars)]
        var counts: [String: Int] = [:]
        /// The runs of `t`: each stretch of text between two marks, empty ones left out.
        func runs() -> [Range<Int>] {
            var out: [Range<Int>] = [], start = 0
            for (i, c) in t.enumerated() where c == markScalar || c == groupScalar {
                if i > start { out.append(start..<i) }
                start = i + 1
            }
            if t.count > start { out.append(start..<t.count) }
            return out
        }
        // `quiet` counts passes in a row that edited nothing; two means both views saw this text.
        // An edit empties a run, so the passes end; the cap is a backstop.
        var parity = 0, quiet = 0
        var passes = 2 * runs().count + 2
        while quiet < 2, passes > 0 {
            passes -= 1
            defer { parity ^= 1 }
            let units = runs()
            guard let first = units.first else { break }
            // Each segment is one run, or two runs joined where they meet word to word.
            var segments: [[Int]] = [[0]]
            var meeting = 0
            var previous = t[first.upperBound - 1]
            for k in 1..<max(1, units.count) {
                let wordToWord = !MarkupDecode.isMarkupSpace(previous) && !MarkupDecode.isMarkupSpace(t[units[k].lowerBound])
                previous = t[units[k].upperBound - 1]
                if wordToWord {
                    meeting += 1
                    if meeting % 2 == parity { segments[segments.count - 1].append(k); continue }
                }
                segments.append([k])
            }
            guard meeting > 0 else { break }
            let texts = segments.map { $0.map { String(String.UnicodeScalarView(t[units[$0]])) }.joined() }
            let view = texts.joined(separator: mark)
            let masked = redact(view).text
            guard masked != view else { quiet += 1; continue }
            let maskedParts = masked.components(separatedBy: mark)
            guard maskedParts.count == texts.count else { quiet += 1; continue }
            var found: [(segment: [Int], edit: SplitPairEdit, counts: [String: Int])] = []
            for (n, segment) in segments.enumerated() where maskedParts[n] != texts[n] && segment.count == 2 {
                // Redacted alone, so its counts are this segment's own.
                let (alone, more) = redact(texts[n])
                guard alone != texts[n] else { continue }
                found.append((segment, Self.splitPairEdit(Array(texts[n].unicodeScalars), Array(alone.unicodeScalars),
                                                          cutAt: units[segment[0]].count), more.counts))
            }
            // New only when the output above still shows the piece; one scan for the whole pass.
            let shownNow = Self.containsEach(found.map(\.edit.piece), in: haystacks)
            /// Whether runs `k - 1` and `k` meet word to word.
            func meets(_ k: Int) -> Bool {
                k > 0 && k < units.count && !MarkupDecode.isMarkupSpace(t[units[k - 1].upperBound - 1])
                    && !MarkupDecode.isMarkupSpace(t[units[k].lowerBound])
            }
            var keep = shownNow
            if let accept {
                // One batch for the pass: the text each edit leaves around its pair.
                let asked = found.indices.filter { shownNow[$0] }
                let answers = accept(asked.map { i in
                    let f = found[i]
                    let a = f.segment[0], b = f.segment[f.segment.count - 1]
                    var around: [Unicode.Scalar] = [" "] + (meets(a) ? Self.wordAtEnd(Array(t[units[a - 1]])) : [])
                    around += f.edit.first ?? Array(t[units[a]])
                    around += f.edit.second ?? Array(t[units[b]])
                    around += (meets(b + 1) ? Self.wordAtStart(Array(t[units[b + 1]])) : []) + [" "]
                    return String(String.UnicodeScalarView(around))
                })
                for (n, i) in asked.enumerated() { keep[i] = answers[n] }
            }
            var edits: [(range: Range<Int>, text: [Unicode.Scalar])] = []
            for (i, f) in found.enumerated() where keep[i] {
                for (k, v) in f.counts { counts[k, default: 0] += v }
                if let text = f.edit.first { edits.append((units[f.segment[0]], text)) }
                if let text = f.edit.second { edits.append((units[f.segment[1]], text)) }
            }
            guard !edits.isEmpty else { quiet += 1; continue }
            quiet = 0
            t = Self.applying(edits, to: t)
        }
        guard !counts.isEmpty else { return nil }
        return (String(String.UnicodeScalarView(t.filter { $0 != groupScalar })), counts)
    }

    /// The split views (CHE-403) of `source`, markup source the rendered views have already read;
    /// `shown` is their output. Nil when they mask nothing new.
    ///
    /// The source is cut into runs of text (``MarkupDecode/textUnits(_:)``). Where two runs meet
    /// word to word (no space on either side), the first view joins every other meeting and the
    /// second view the rest; every other place between runs is a ``MarkupDecode/viewBreak``. So
    /// each joined pair is read on its own, starting on a word boundary. An edit removes a run,
    /// which moves every later meeting to the other view, so the two views take turns until two
    /// in a row edit nothing: then every meeting of the text as it stands was joined in one of
    /// them. A pair whose redaction masks text that `shown` still has is written back into the
    /// source (``Redactor/splitPairEdit(_:_:cutAt:)``), written so it cannot add a tag or end an
    /// attribute value. Tags and comments stay. A pair the views before already masked is left
    /// as they wrote it.
    /// `accept` works as it does for ``rtfSplitViewEdits(_:shown:accept:)``, on the runs' text.
    private func splitViewEdits(_ source: String, shown: String,
                                accept: (([String]) -> [Bool])? = nil) -> (text: String, counts: [String: Int])? {
        let mark = MarkupDecode.viewBreak
        let haystacks = [Array(shown.unicodeScalars), Array(MarkupDecode.decodeReferencesToFixedPoint(shown).unicodeScalars)]
        var text = source
        var counts: [String: Int] = [:]
        /// `scalars` written so they cannot add a tag or end an attribute value.
        func escaped(_ scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
            var out = ""
            for c in scalars { out += MarkupDecode.markupEscape[c] ?? String(c) }
            return Array(out.unicodeScalars)
        }
        // `quiet` counts passes in a row that edited nothing; two means both views saw this text.
        // An edit that joins two runs removes one, so the passes end; the cap is a backstop.
        var parity = 0, quiet = 0
        var passes = 2 * MarkupDecode.textUnits(source).count + 2
        while quiet < 2, passes > 0 {
            passes -= 1
            defer { parity ^= 1 }
            let units = MarkupDecode.textUnits(text)
            guard let first = units.first else { break }
            // Each segment is one run, or two runs joined where they meet word to word.
            var segments: [[Int]] = [[0]]
            var meeting = 0
            var previous = first.text.unicodeScalars.last ?? " "
            for k in 1..<max(1, units.count) {
                let next = units[k].text.unicodeScalars
                let wordToWord = !MarkupDecode.isMarkupSpace(previous) && !MarkupDecode.isMarkupSpace(next.first ?? " ")
                previous = next.last ?? " "
                if wordToWord {
                    meeting += 1
                    if meeting % 2 == parity { segments[segments.count - 1].append(k); continue }
                }
                segments.append([k])
            }
            let texts = segments.map { $0.map { units[$0].text }.joined() }
            let view = texts.joined(separator: mark)
            let masked = redact(view).text
            guard masked != view else { quiet += 1; continue }
            let maskedParts = masked.components(separatedBy: mark)
            guard maskedParts.count == texts.count else { quiet += 1; continue }
            var found: [(segment: [Int], edit: SplitPairEdit, counts: [String: Int])] = []
            for (n, segment) in segments.enumerated() where maskedParts[n] != texts[n] {
                // Redacted alone, so its counts are this segment's own.
                let (alone, more) = redact(texts[n])
                guard alone != texts[n] else { continue }
                let cutAt = segment.count == 2 ? units[segment[0]].text.unicodeScalars.count : texts[n].unicodeScalars.count
                found.append((segment, Self.splitPairEdit(Array(texts[n].unicodeScalars), Array(alone.unicodeScalars),
                                                          cutAt: cutAt), more.counts))
            }
            // New only when the output above still shows the piece; one scan for the whole pass.
            let shownNow = Self.containsEach(found.map(\.edit.piece), in: haystacks)
            /// Whether runs `k - 1` and `k` meet word to word.
            func meets(_ k: Int) -> Bool {
                k > 0 && k < units.count && !MarkupDecode.isMarkupSpace(units[k - 1].text.unicodeScalars.last ?? " ")
                    && !MarkupDecode.isMarkupSpace(units[k].text.unicodeScalars.first ?? " ")
            }
            var keep = shownNow
            if let accept {
                // One batch for the pass: the text each edit leaves around its pair.
                let asked = found.indices.filter { shownNow[$0] }
                let answers = accept(asked.map { i in
                    let f = found[i]
                    let a = f.segment[0], b = f.segment[f.segment.count - 1]
                    // Markup sits between every two runs, so the written result never glues a
                    // neighbour to the mask: a space at each run edge reads the stretch the way
                    // the final check reads it (Claude bot second review of #212).
                    var around: [Unicode.Scalar] = [" "] + (meets(a) ? Self.wordAtEnd(Array(units[a - 1].text.unicodeScalars)) + [" "] : [])
                    around += f.edit.first ?? Array(units[a].text.unicodeScalars)
                    if f.segment.count == 2 { around += [" "] + (f.edit.second ?? Array(units[b].text.unicodeScalars)) }
                    around += (meets(b + 1) ? [" "] + Self.wordAtStart(Array(units[b + 1].text.unicodeScalars)) : []) + [" "]
                    return String(String.UnicodeScalarView(around))
                })
                for (n, i) in asked.enumerated() { keep[i] = answers[n] }
            }
            var edits: [(range: Range<Int>, text: [Unicode.Scalar])] = []
            for (i, f) in found.enumerated() where keep[i] {
                for (k, v) in f.counts { counts[k, default: 0] += v }
                if let new = f.edit.first { edits.append((units[f.segment[0]].range, escaped(new))) }
                if f.segment.count == 2, let new = f.edit.second { edits.append((units[f.segment[1]].range, escaped(new))) }
            }
            guard !edits.isEmpty else { quiet += 1; continue }
            quiet = 0
            text = String(String.UnicodeScalarView(Self.applying(edits, to: Array(text.unicodeScalars))))
        }
        return counts.isEmpty ? nil : (text, counts)
    }

    /// The letters and digits at the end of `s` (as ``showsNothingMasked(_:before:source:hidden:)``
    /// reads a word), for the text an edit leaves beside the run before.
    static func wordAtEnd(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var i = s.count
        while i > 0, s[i - 1].properties.isAlphabetic || s[i - 1].properties.numericType != nil { i -= 1 }
        return Array(s[i...])
    }

    /// The letters and digits at the start of `s`, for the text an edit leaves beside the run after.
    static func wordAtStart(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var i = 0
        while i < s.count, s[i].properties.isAlphabetic || s[i].properties.numericType != nil { i += 1 }
        return Array(s[..<i])
    }

    /// What a split view writes back for a pair of runs whose text `s` (its first `cutAt` scalars
    /// the first run) redacts to `m`. Each masked stretch (``maskedStretches(_:_:)``) is placed on
    /// its own: one that starts in the first run goes in the first run, one that crosses the
    /// meeting puts its mask at the end of the first run and the second run resumes after it, and
    /// the rest go in the second run, so text between masks (the start of another key, say) keeps
    /// its place and a mask never swallows a key it does not cover. Nil for a run that stays as it
    /// is. `piece` is the longer part of the crossing stretch (or of the one nearest it), cut where
    /// the runs meet and kept to its ``shownPieceLimit`` scalars beside the meeting, for the shown
    /// check; a piece too short to look for (under four scalars) is left empty, which every text
    /// holds.
    static func splitPairEdit(_ s: [Unicode.Scalar], _ m: [Unicode.Scalar], cutAt: Int) -> SplitPairEdit {
        // Each masked stretch on its own (Neon review of int-rtf-glued, N1-1 and N1-2): only the
        // one that crosses the meeting moves text between the runs; every other mask is written
        // where it stands, so the text between two masks stays in its run.
        let hunks = maskedStretches(s, m)
        let crossing = hunks.first { $0.s.lowerBound < cutAt && cutAt < $0.s.upperBound }
        var first: [Unicode.Scalar] = [], second: [Unicode.Scalar] = []
        var at = 0
        for h in hunks {
            let into = h.s.lowerBound < cutAt || (h.s.isEmpty && h.s.lowerBound == cutAt)
            if into {
                first += s[at..<h.s.lowerBound]; first += m[h.m]
                at = h.s.upperBound
            } else {
                if at < cutAt { first += s[at..<cutAt]; at = cutAt }
                second += s[at..<h.s.lowerBound]; second += m[h.m]
                at = h.s.upperBound
            }
        }
        if at < cutAt { first += s[at..<cutAt]; at = cutAt }
        second += s[at...]
        // The piece: the crossing stretch, else the one nearest the meeting (a glued key starts
        // right there, and a longer secret past it may be one an earlier view masked, which the
        // output no longer shows; Fable review); its longer side of the meeting, kept to the
        // scalars beside the meeting.
        func gap(_ r: Range<Int>) -> Int { r.lowerBound >= cutAt ? r.lowerBound - cutAt : max(0, cutAt - r.upperBound) }
        let chosen = crossing?.s ?? hunks.min { gap($0.s) < gap($1.s) }?.s ?? 0..<0
        let pieces = [chosen.lowerBound..<max(chosen.lowerBound, min(cutAt, chosen.upperBound)),
                      max(chosen.lowerBound, cutAt)..<max(max(chosen.lowerBound, cutAt), chosen.upperBound)]
        let longest = pieces.max { $0.count < $1.count } ?? chosen
        // Only the scalars beside the meeting (at most 8): the stretch past them can hold a second
        // secret that an earlier view already masked, which the output no longer shows as written,
        // so the whole stretch would never be found and this key's edit would be dropped.
        let near = longest.lowerBound >= cutAt
            ? longest.lowerBound..<min(longest.upperBound, longest.lowerBound + Self.shownPieceLimit)
            : max(longest.lowerBound, longest.upperBound - Self.shownPieceLimit)..<longest.upperBound
        let piece = near.count < 4 ? [] : Array(s[near])
        let firstRun = Array(s[..<cutAt]), secondRun = Array(s[cutAt...])
        return SplitPairEdit(first: first == firstRun ? nil : first, second: second == secondRun ? nil : second, piece: piece)
    }

    /// The stretches of `s` that its redaction `m` replaced, in order, each with what replaced
    /// it, read with ``MarkupDecode/alignMasked(_:_:)``. When `m` does not align that way, the one
    /// stretch from the first change to the last.
    static func maskedStretches(_ s: [Unicode.Scalar], _ m: [Unicode.Scalar]) -> [(s: Range<Int>, m: Range<Int>)] {
        if !s.isEmpty, let map = MarkupDecode.alignMasked(s, m) {
            var out: [(s: Range<Int>, m: Range<Int>)] = []
            var x = 0, k = 0               // the last boundary of s found in m, and where in m
            for y in 1...s.count {
                guard let l = map[y] else { continue }
                // Equal when one scalar of s reads as one of m; else a masked stretch.
                if !(y - x == 1 && l - k == 1 && s[x] == m[k]) {
                    if let last = out.last, last.s.upperBound == x {
                        out[out.count - 1] = (last.s.lowerBound..<y, last.m.lowerBound..<l)
                    } else {
                        out.append((x..<y, k..<l))
                    }
                }
                x = y; k = l
            }
            return out
        }
        var head = 0
        while head < min(s.count, m.count), s[head] == m[head] { head += 1 }
        var tail = 0
        while tail < min(s.count, m.count) - head, s[s.count - 1 - tail] == m[m.count - 1 - tail] { tail += 1 }
        return head == s.count && head == m.count ? [] : [(head..<(s.count - tail), head..<(m.count - tail))]
    }

    /// How many scalars beside the meeting a split view looks for in the output (CHE-434 review).
    /// A shorter piece is found more often, which only masks more.
    static let shownPieceLimit = 8

    /// `edits` (ranges that do not overlap) written into `scalars` in one pass.
    static func applying(_ edits: [(range: Range<Int>, text: [Unicode.Scalar])], to scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(scalars.count)
        var at = 0
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            out += scalars[at..<edit.range.lowerBound]
            out += edit.text
            at = edit.range.upperBound
        }
        out += scalars[at...]
        return out
    }

    /// For each piece, whether one of `texts` holds it. One rolling-hash scan of each text per
    /// distinct piece length, checked scalar by scalar on a hash match, so a pass with many
    /// pieces costs about what a few cost. Past `maxLengths` distinct lengths the longer ones
    /// count as held (the split view then masks them, which never shows more).
    static func containsEach(_ pieces: [[Unicode.Scalar]], in texts: [[Unicode.Scalar]], maxLengths: Int = 32) -> [Bool] {
        var held = [Bool](repeating: false, count: pieces.count)
        var byLength: [Int: [Int]] = [:]
        for (i, p) in pieces.enumerated() { byLength[p.count, default: []].append(i) }
        // Two 32-bit prime moduli, so a crafted text cannot make every window collide.
        let p1: UInt64 = 4_294_967_291, p2: UInt64 = 4_294_967_279, b1: UInt64 = 1_000_003, b2: UInt64 = 999_983
        func key(_ h1: UInt64, _ h2: UInt64) -> UInt64 { h1 << 32 | h2 }
        for (rank, length) in byLength.keys.sorted().enumerated() {
            let indices = byLength[length]!
            guard length > 0, rank < maxLengths else { for i in indices { held[i] = true }; continue }
            var wanted: [UInt64: [Int]] = [:]
            for i in indices {
                var h1: UInt64 = 0, h2: UInt64 = 0
                for c in pieces[i] { h1 = (h1 * b1 + UInt64(c.value)) % p1; h2 = (h2 * b2 + UInt64(c.value)) % p2 }
                wanted[key(h1, h2), default: []].append(i)
            }
            // b^(length - 1), to take the scalar leaving the window out of the hash.
            var top1: UInt64 = 1, top2: UInt64 = 1
            for _ in 1..<length { top1 = top1 * b1 % p1; top2 = top2 * b2 % p2 }
            var left = indices.count
            for text in texts where text.count >= length && left > 0 {
                var h1: UInt64 = 0, h2: UInt64 = 0
                for c in text[0..<length] { h1 = (h1 * b1 + UInt64(c.value)) % p1; h2 = (h2 * b2 + UInt64(c.value)) % p2 }
                var start = 0
                while left > 0 {
                    if let hits = wanted[key(h1, h2)] {
                        for i in hits where !held[i] && text[start..<(start + length)].elementsEqual(pieces[i]) {
                            held[i] = true
                            left -= 1
                        }
                    }
                    guard start + length < text.count else { break }
                    let out = UInt64(text[start].value), into = UInt64(text[start + length].value)
                    h1 = ((h1 + p1 - out * top1 % p1) % p1 * b1 + into) % p1
                    h2 = ((h2 + p2 - out * top2 % p2) % p2 * b2 + into) % p2
                    start += 1
                }
            }
        }
        return held
    }
}

/// What ``Redactor/splitPairEdit(_:_:cutAt:)`` writes back for a pair of runs.
struct SplitPairEdit {
    /// The first run's new text, or nil when it stays as it is.
    var first: [Unicode.Scalar]?
    /// The second run's new text, or nil when it stays as it is.
    var second: [Unicode.Scalar]?
    /// The longer part of what was masked, for the shown check; empty when too short to look for.
    var piece: [Unicode.Scalar]
}
