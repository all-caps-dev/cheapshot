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

    /// The source with every character reference decoded and CDATA markers removed; tags,
    /// comments and attributes stay where they are. Decoding repeats (up to three rounds) so a
    /// doubly escaped `&amp;#65;` comes out as `A` too.
    public static func decodedSource(_ text: String) -> String {
        decodeReferencesToFixedPoint(removeCDATAMarkers(text))
    }

    /// The text a reader sees: comments removed, CDATA content kept, references decoded.
    /// Attribute values go with their tags; ``decodedSource(_:)`` is the view that keeps them.
    ///
    /// Joined (the default), every tag goes with nothing in its place, so `AK<b></b>IA` and
    /// `AK<div></div>IA` are each one word. Separated, only the inline HTML tags (`<b>`, `<span>`,
    /// `<a>` and the like) go that way; every other tag, block HTML and every XML element, becomes
    /// a line break, as it renders, so `<td>ID</td><td>AKIA...` is not glued into `IDAKIA...`,
    /// where a rule anchored on a word boundary cannot see the key.
    public static func renderedText(_ text: String, separated: Bool = false) -> String {
        var s = removeComments(text)
        s = removeCDATAMarkers(s)
        s = removeTags(s, separated: separated)
        return decodeReferencesToFixedPoint(s)
    }

    /// `<!-- ... -->`, removed whole. An unclosed comment runs to the end, as in a browser.
    static func removeComments(_ s: String) -> String {
        var out = "", rest = s[...]
        while let open = rest.range(of: "<!--") {
            out += rest[..<open.lowerBound]
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "-->") else { return out }
            rest = after[close.upperBound...]
        }
        return out + rest
    }

    /// `<![CDATA[` and `]]>` removed, their content kept as is.
    static func removeCDATAMarkers(_ s: String) -> String {
        s.replacingOccurrences(of: "<![CDATA[", with: "").replacingOccurrences(of: "]]>", with: "")
    }

    /// A tag starts with `<` and a letter, `/`, `!` or `?`, and runs to the next `>`. `a < b` and
    /// `<3` are text, as in a browser.
    private static let tag = try! NSRegularExpression(pattern: "<[A-Za-z/!?][^>]*>")
    /// The tag name: letters and digits after `<` or `</`.
    private static let tagName = try! NSRegularExpression(pattern: "^</?([A-Za-z][A-Za-z0-9]*)")

    /// HTML's inline (phrasing) elements: text on either side renders as one run.
    static let inlineTags: Set<String> = [
        "a", "abbr", "b", "bdi", "bdo", "cite", "code", "data", "del", "dfn", "em", "font", "i",
        "ins", "kbd", "mark", "q", "rp", "rt", "ruby", "s", "samp", "small", "span", "strike",
        "strong", "sub", "sup", "time", "tt", "u", "var", "wbr",
    ]

    static func removeTags(_ s: String, separated: Bool = false) -> String {
        let ns = s as NSString
        guard separated else {
            return tag.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        var out = "", last = 0
        for m in tag.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let t = ns.substring(with: m.range)
            var name = ""
            if let n = tagName.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) {
                name = (t as NSString).substring(with: n.range(at: 1)).lowercased()
            }
            out += inlineTags.contains(name) ? "" : "\n"
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    static func decodeReferencesToFixedPoint(_ s: String) -> String {
        var cur = s
        for _ in 0..<3 {
            let next = decodeReferences(cur)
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
    /// zeros, as browsers accept), and the named references above.
    static func decodeReferences(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let u = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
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
                    out.append(Unicode.Scalar(value).flatMap { value == 0 ? nil : $0 } ?? "\u{FFFD}")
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
                        out.append(contentsOf: v.unicodeScalars); i = j + 1; continue
                    }
                    if legacyNoSemicolon.contains(name) {
                        out.append(contentsOf: v.unicodeScalars); i = j; continue
                    }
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
    public static func rtfText(_ text: String, separated: Bool = false) -> String {
        let u = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var ucStack: [Int] = []
        var sepStack: [Bool] = []   // per group: set off by line breaks (separated view only)
        var uc = 1            // fallback characters to skip after each \uN
        var skip = 0          // fallback characters still to skip
        var highSurrogate: UInt32? = nil
        var i = 0

        func emit(_ c: Unicode.Scalar) {
            if skip > 0 { skip -= 1; return }
            out.append(c)
        }

        while i < u.count {
            let c = u[i]
            switch c {
            case "{":
                let sep = separated && ((sepStack.last ?? false) || opensDestination(u, at: i))
                ucStack.append(uc); sepStack.append(sep); skip = 0; i += 1
                if sep { out.append("\n") }
            case "}":
                if let last = ucStack.popLast() { uc = last }
                if sepStack.popLast() == true { out.append("\n") }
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
                    while j < u.count, (0x30...0x39).contains(u[j].value), param < 10_000_000 {
                        param = param * 10 + Int(u[j].value - 0x30); hasParam = true; j += 1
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
                            if let s = Unicode.Scalar(full) { out.append(s) }
                            highSurrogate = nil
                        } else if let s = Unicode.Scalar(v) {
                            out.append(s); highSurrogate = nil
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
        return String(out)
    }

    /// RTF destinations whose text a reader does not show in the body.
    static let destinations: Set<String> = [
        "fonttbl", "colortbl", "stylesheet", "info", "pict", "listtable", "listoverridetable",
        "revtbl", "rsidtbl", "generator", "title", "subject", "author", "operator", "keywords",
        "comment", "doccomm", "company", "header", "footer", "footnote", "fldinst", "object",
        "themedata", "colorschememapping", "latentstyles", "datastore", "xmlnstbl", "filetbl",
    ]

    /// Whether the group opening at `i` (a `{`) is a destination: `{\*` or `{\<destination word>`.
    private static func opensDestination(_ u: [Unicode.Scalar], at i: Int) -> Bool {
        guard i + 2 < u.count, u[i + 1] == "\\" else { return false }
        if u[i + 2] == "*" { return true }
        var j = i + 2
        while j < u.count, isLetter(u[j]) { j += 1 }
        return destinations.contains(String(String.UnicodeScalarView(u[(i + 2)..<j])))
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
    /// The source is redacted first, exactly as a plain text file is. When a decoded view of that
    /// output holds a match the source pass could not see, the redacted view replaces it:
    /// - HTML and XML: first the decoded source (tags kept), then the rendered text of whatever
    ///   stands at that point (tags and comments removed), separated and then joined, so a secret
    ///   hidden by an escape keeps its markup around it, and one split by a tag or comment comes
    ///   out as plain text.
    /// - RTF: the text a reader shows, separated and then joined.
    ///
    /// Separated goes first: it renders block boundaries as line breaks, so a secret glued to its
    /// neighbour's text by a removed tag still meets rules anchored on a word boundary. Joined then
    /// catches a secret split across any tag or group.
    ///
    /// When no view finds anything new, the result is the source pass, unchanged. A view is built
    /// from already redacted text, so a secret the source pass masked stays masked, and the report
    /// counts each find once: the source pass's counts plus each view's new ones.
    public func redactMarkup(_ input: String, format: MarkupDecode.Format) -> (text: String, report: RedactionReport) {
        var (text, report) = redact(input)
        func tryView(_ view: String) {
            guard view != text else { return }
            let (masked, found) = redact(view)
            guard masked != view else { return }
            text = masked
            for (k, v) in found.counts { report.counts[k, default: 0] += v }
        }
        switch format {
        case .markup:
            tryView(MarkupDecode.decodedSource(text))
            tryView(MarkupDecode.renderedText(text, separated: true))
            tryView(MarkupDecode.renderedText(text))
        case .rtf:
            tryView(MarkupDecode.rtfText(text, separated: true))
            tryView(MarkupDecode.rtfText(text))
        }
        return (text, report)
    }
}
