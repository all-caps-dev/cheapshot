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

    /// The source with every character reference decoded and CDATA markers removed; tags,
    /// comments and attributes stay where they are. Decoding repeats (up to three rounds) so a
    /// doubly escaped `&amp;#65;` comes out as `A` too.
    ///
    /// The tags stay exactly the tags of the source: a reference that decodes to `<`, `>`, `"` or
    /// `'`, and those characters inside CDATA, come out as references (`&lt;` and the like), so a
    /// decoded `&lt;!--` never opens a comment that hides the rest of the file from the rendered
    /// views built after this one.
    public static func decodedSource(_ text: String) -> String {
        decodeReferencesToFixedPoint(escapingCDATA(text), keepMarkup: true)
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
    public static func renderedText(_ text: String, separated: Bool = false, breakMark: String = "\n") -> String {
        let u = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var aside = String.UnicodeScalarView()   // markup inside attribute values, after the body
        var segment = String.UnicodeScalarView()
        func flush() {
            guard !segment.isEmpty else { return }
            out.append(contentsOf: decodeReferencesToFixedPoint(String(segment)).unicodeScalars)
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
                    let rendered = renderedText(value, separated: separated, breakMark: breakMark)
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

    static func decodeReferencesToFixedPoint(_ s: String, keepMarkup: Bool = false) -> String {
        var cur = s
        for _ in 0..<3 {
            let next = decodeReferences(cur, keepMarkup: keepMarkup)
            if next == cur { break }
            cur = next
        }
        return cur
    }

    /// Named references that decode to an ASCII character (the ones a secret can be written
    /// with), plus the space-like `nbsp`. Names are case-sensitive, as in HTML.
    static let named: [String: String] = [
        "Tab": "\t", "NewLine": "\n", "excl": "!", "quot": "\"", "QUOT": "\"", "num": "#",
        "dollar": "$", "percnt": "%", "amp": "&", "AMP": "&", "apos": "'", "lpar": "(", "rpar": ")",
        "ast": "*", "midast": "*", "plus": "+", "comma": ",", "period": ".", "sol": "/",
        "colon": ":", "semi": ";", "lt": "<", "LT": "<", "equals": "=", "gt": ">", "GT": ">",
        "quest": "?", "commat": "@", "lsqb": "[", "lbrack": "[", "bsol": "\\", "rsqb": "]",
        "rbrack": "]", "Hat": "^", "lowbar": "_", "UnderBar": "_", "grave": "`",
        "DiacriticalGrave": "`", "lcub": "{", "lbrace": "{", "verbar": "|", "vert": "|",
        "VerticalLine": "|", "rcub": "}", "rbrace": "}", "nbsp": "\u{00A0}",
        "NonBreakingSpace": "\u{00A0}",
    ]
    /// The names a browser still decodes with no `;` after them.
    static let legacyNoSemicolon: Set<String> = ["amp", "AMP", "lt", "LT", "gt", "GT", "quot", "QUOT", "nbsp"]

    /// One pass of reference decoding: `&#65;`, `&#x41;` (either with no `;` and with leading
    /// zeros, as browsers accept), and the named references above. A legacy name with no `;`
    /// decodes even with letters after it (`&quotAKIA` is `"AKIA`), as in browser text.
    ///
    /// `keepMarkup` writes a decoded `<`, `>`, `"` or `'` back as a reference
    /// (``decodedSource(_:)``), so decoding never adds a tag or ends an attribute value.
    static func decodeReferences(_ s: String, keepMarkup: Bool = false) -> String {
        guard s.contains("&") else { return s }
        let u = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
        func put(_ c: Unicode.Scalar) {
            if keepMarkup, let e = markupEscape[c] { out.append(contentsOf: e.unicodeScalars) } else { out.append(c) }
        }
        var i = 0
        while i < u.count {
            guard u[i] == "&", i + 1 < u.count else { out.append(u[i]); i += 1; continue }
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
                if let v = named[name] {
                    if j < u.count && u[j] == ";" {
                        v.unicodeScalars.forEach(put); i = j + 1; continue
                    }
                    if legacyNoSemicolon.contains(name) {
                        v.unicodeScalars.forEach(put); i = j; continue
                    }
                }
                // A legacy name with letters glued after it (Neon N1-5): the longest such prefix.
                if let legacy = legacyNoSemicolon.filter({ name.count > $0.count && name.hasPrefix($0) })
                    .max(by: { $0.count < $1.count }), let v = named[legacy] {
                    v.unicodeScalars.forEach(put); i += 1 + legacy.unicodeScalars.count; continue
                }
            }
            out.append(u[i]); i += 1
        }
        return String(out)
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
    public static func rtfText(_ text: String, separated: Bool = false, breakMark: String = "\n") -> String {
        rtfView(text, separated: separated, breakMark: breakMark).text
    }

    /// ``rtfText(_:separated:breakMark:)``, plus where its bookmarks are (CHE-288): for each
    /// outermost `{\*\bkmkstart ...}` or `{\*\bkmkend ...}` group, the ordinals (counting from 0)
    /// of the two `breakMark`s that open and close it, and how many marks the view emitted in all.
    /// Only a separated view has them; joined, `bookmarks` is empty.
    static func rtfView(_ text: String, separated: Bool = false, breakMark: String = "\n")
        -> (text: String, bookmarks: [(open: Int, close: Int)], marks: Int) {
        let u = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var ucStack: [Int] = []
        var sepStack: [Bool] = []   // per group: set off by line breaks (separated view only)
        var bookmarkStack: [Bool] = []   // per group: opens an outermost bookmark (separated only)
        var bookmarks: [(open: Int, close: Int)] = []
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
        func put(_ c: Unicode.Scalar) {
            out.append(c)
            if c == markScalar { marks += 1 }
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
                if skip > 0, let end = groupEnd(u, from: i, within: 256),
                   rtfText(String(String.UnicodeScalarView(u[i..<end]))).unicodeScalars.count <= 1 {
                    skip -= 1; i = end; continue
                }
                let sep = separated && ((sepStack.last ?? false) || opensDestination(u, at: i))
                let bookmark = sep && openBookmark < 0 && opensBookmark(u, at: i)
                ucStack.append(uc); sepStack.append(sep); bookmarkStack.append(bookmark); skip = 0; i += 1
                if bookmark { openBookmark = marks }
                if sep { out.append(contentsOf: breakMark.unicodeScalars); marks += 1 }
            case "}":
                if let last = ucStack.popLast() { uc = last }
                if sepStack.popLast() == true { out.append(contentsOf: breakMark.unicodeScalars); marks += 1 }
                if bookmarkStack.popLast() == true {
                    bookmarks.append((openBookmark, marks - 1)); openBookmark = -1
                }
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
                    case "par", "line", "sect", "page", "row": skip = 0; out.append("\n")
                    case "tab", "cell": skip = 0; out.append("\t")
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
                    case "emspace", "enspace", "qmspace": out.append(" ")
                    case "lquote": out.append("\u{2018}")
                    case "rquote": out.append("\u{2019}")
                    case "ldblquote": out.append("\u{201C}")
                    case "rdblquote": out.append("\u{201D}")
                    case "emdash": out.append("\u{2014}")
                    case "endash": out.append("\u{2013}")
                    case "bullet": out.append("\u{2022}")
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
                    case "\r", "\n": skip = 0; out.append("\n")   // `\` then a newline is \par
                    default: if skip > 0 { skip -= 1 }            // \- \* \| \: and the rest; one fallback character
                    }
                }
            default:
                emit(c); i += 1
            }
        }
        return (String(out), bookmarks, marks)
    }

    /// RTF destinations whose text a reader does not show in the body.
    static let destinations: Set<String> = [
        "fonttbl", "colortbl", "stylesheet", "info", "pict", "listtable", "listoverridetable",
        "revtbl", "rsidtbl", "generator", "title", "subject", "author", "operator", "keywords",
        "comment", "doccomm", "company", "header", "footer", "footnote", "fldinst", "object",
        "themedata", "colorschememapping", "latentstyles", "datastore", "xmlnstbl", "filetbl",
    ]

    /// Whether the group opening at `i` (a `{`) is a destination: `{\*` or `{\<destination word>`.
    /// A raw newline after the `{` is not text, so it is skipped first (Neon N1-8).
    private static func opensDestination(_ u: [Unicode.Scalar], at i: Int) -> Bool {
        var b = i + 1
        while b < u.count, u[b] == "\r" || u[b] == "\n" { b += 1 }
        guard b + 1 < u.count, u[b] == "\\" else { return false }
        if u[b + 1] == "*" { return true }
        var j = b + 1
        while j < u.count, isLetter(u[j]) { j += 1 }
        return destinations.contains(String(String.UnicodeScalarView(u[(b + 1)..<j])))
    }

    /// Whether the group opening at `i` is a Word bookmark anchor, `{\*\bkmkstart` or
    /// `{\*\bkmkend`: a destination whose text (the bookmark's name) a reader never shows, and
    /// which Word writes inside a word wherever the cursor last was (`_GoBack`). Word's comment
    /// anchors, `{\*\atrfstart N}` and `{\*\atrfend N}`, sit inside a word the same way when a
    /// comment covers part of it, so they count too (Claude review of #198). Raw newlines are
    /// skipped as ``opensDestination(_:at:)`` skips them.
    private static func opensBookmark(_ u: [Unicode.Scalar], at i: Int) -> Bool {
        var b = i + 1
        while b < u.count, u[b] == "\r" || u[b] == "\n" { b += 1 }
        guard starts(u, at: b, with: "\\*") else { return false }
        b += 2
        while b < u.count, u[b] == "\r" || u[b] == "\n" { b += 1 }
        guard starts(u, at: b, with: "\\bkmk") || starts(u, at: b, with: "\\atrf") else { return false }
        var j = b + 1
        while j < u.count, isLetter(u[j]) { j += 1 }
        let word = String(String.UnicodeScalarView(u[(b + 1)..<j]))
        return word == "bkmkstart" || word == "bkmkend" || word == "atrfstart" || word == "atrfend"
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

    // MARK: - RTF reader view (CHE-288)

    /// The separated RTF view as a reader sees its bookmarks: the text of each bookmark anchor
    /// (`{\*\bkmkstart _GoBack}`) taken out of the body, so the body text on either side of it
    /// joins, and put after the body, each one on a line break and set off by `mark`. Word writes a
    /// bookmark inside a word, so a key typed before it and finished after it reads whole in Word
    /// while the separated view breaks it and the joined view glues the name into it.
    ///
    /// Built on the text the earlier views left, so every mask they made stays: `separated` is the
    /// separated view after its redaction pass, `bookmarks` and `marks` are what
    /// ``rtfView(_:separated:breakMark:)`` reported for it, and `joinedMasked` is the joined view
    /// after its pass when that pass masked something. The joined masks are kept by laying the
    /// separated view's marks back onto `joinedMasked`; a mark that falls inside a mask is left
    /// out, and a bookmark with a mark left out stays where it is. The view only adds marks to that
    /// text and moves stretches of it, so it never shows a masked character again.
    ///
    /// Nil when there is nothing to move, or when the marks cannot be placed for certain (a mask
    /// swallowed a mark, the source holds the mark character, a mask is not a plain `[NAME]`):
    /// the caller then keeps the views it has, exactly as before this view existed.
    static func bookmarkReaderView(separated: String, joinedMasked: String?,
                                   bookmarks: [(open: Int, close: Int)], marks: Int,
                                   mark: Unicode.Scalar) -> String? {
        guard !bookmarks.isEmpty else { return nil }
        // The separated text without its marks, and where each mark sat in it.
        var plain: [Unicode.Scalar] = []
        var at: [Int] = []
        for c in separated.unicodeScalars {
            if c == mark { at.append(plain.count) } else { plain.append(c) }
        }
        guard at.count == marks else { return nil }
        // Where each mark sits in the text the view is built on.
        let base: [Unicode.Scalar]
        var place: [Int?] = at
        if let joinedMasked {
            base = Array(joinedMasked.unicodeScalars)
            guard let map = alignMasked(plain, base) else { return nil }
            place = at.map { map[$0] }
        } else {
            base = plain
        }
        // Bookmarks whose two marks both have a place move; the rest stay.
        let moving = bookmarks.filter { place[$0.open] != nil && place[$0.close] != nil }
        guard !moving.isEmpty else { return nil }
        var body = String.UnicodeScalarView(), aside = String.UnicodeScalarView()
        var next = 0      // next base character to copy
        var m = 0         // next mark to place
        /// Copies base up to `end`, putting each mark before `stop` (an ordinal) at its place.
        func copy(to end: Int, marksBefore stop: Int, into out: inout String.UnicodeScalarView) {
            while m < stop {
                if let p = place[m] {
                    if p > next { out.append(contentsOf: base[next..<p]); next = p }
                    out.append(mark)
                }
                m += 1
            }
            if end > next { out.append(contentsOf: base[next..<end]); next = end }
        }
        for b in moving {
            guard let from = place[b.open], let to = place[b.close] else { continue }
            copy(to: from, marksBefore: b.open, into: &body)
            m = b.open + 1                         // the opening mark goes with the bookmark
            aside.append("\n"); aside.append(mark)
            copy(to: to, marksBefore: b.close, into: &aside)
            aside.append(mark)
            m = b.close + 1
        }
        copy(to: base.count, marksBefore: place.count, into: &body)
        return String(body) + String(aside)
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
    private static func maskEnd(_ b: [Unicode.Scalar], at i: Int) -> Int? {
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
    /// - RTF: the text a reader shows, separated and then joined; then, when the source has Word
    ///   bookmarks, the same text with each bookmark's name moved after the body, separated and
    ///   then joined (``MarkupDecode/bookmarkReaderView(separated:joinedMasked:bookmarks:marks:mark:)``),
    ///   so a key with a bookmark inside it reads whole, as it does in Word.
    ///
    /// Separated goes first: it marks block boundaries with ``MarkupDecode/viewBreak``, so a secret
    /// glued to its neighbour's text by a removed tag still meets rules anchored on a word
    /// boundary. The joined view is the redacted separated view with those marks removed, never a
    /// second parse of decoded text, so what the separated view decoded (`\\`, a `&lt;` written
    /// out) cannot turn back into markup that hides the rest. The decoded source keeps every tag
    /// of the source (it writes decoded `<`, `>` and quotes back as references), so the rendered
    /// views see the same structure the source has. In the output a mark is a line break.
    ///
    /// When no view finds anything new, the result is the source pass, unchanged. Each view is
    /// built from already redacted text, so a secret masked earlier stays masked, and the report
    /// counts each find once: the source pass's counts plus each view's new ones.
    public func redactMarkup(_ input: String, format: MarkupDecode.Format) -> (text: String, report: RedactionReport) {
        var (current, report) = redact(input)
        var output = current
        /// The view redacted, when that masks something; its counts go into the report.
        func found(_ view: String) -> String? {
            let (masked, more) = redact(view)
            guard masked != view else { return nil }
            for (k, v) in more.counts { report.counts[k, default: 0] += v }
            return masked
        }
        let mark = MarkupDecode.viewBreak
        let separatedView: String
        var bookmarks: [(open: Int, close: Int)] = []
        var marks = 0
        switch format {
        case .markup:
            let decoded = MarkupDecode.decodedSource(current)
            if decoded != current, let masked = found(decoded) { current = masked; output = masked }
            separatedView = MarkupDecode.renderedText(current, separated: true, breakMark: mark)
        case .rtf:
            let view = MarkupDecode.rtfView(current, separated: true, breakMark: mark)
            separatedView = view.text
            bookmarks = view.bookmarks
            marks = view.marks
        }
        guard separatedView != current else { return (output, report) }
        var separated = separatedView
        if let masked = found(separatedView) {
            separated = masked
            output = masked.replacingOccurrences(of: mark, with: "\n")
        }
        let joined = separated.replacingOccurrences(of: mark, with: "")
        var joinedMasked: String? = nil
        if joined != separated, let masked = found(joined) { output = masked; joinedMasked = masked }
        // CHE-288: RTF bookmark text moved out of the body, separated and then joined, on top of
        // every mask above.
        if let reader = MarkupDecode.bookmarkReaderView(separated: separated, joinedMasked: joinedMasked,
                                                        bookmarks: bookmarks, marks: marks,
                                                        mark: mark.unicodeScalars.first!) {
            var readerSeparated = reader
            if let masked = found(reader) {
                readerSeparated = masked
                output = masked.replacingOccurrences(of: mark, with: "\n")
            }
            let readerJoined = readerSeparated.replacingOccurrences(of: mark, with: "")
            if readerJoined != readerSeparated, let masked = found(readerJoined) { output = masked }
        }
        return (output, report)
    }
}
