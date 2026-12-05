// Swift. Allowlist check for a flat PDF before it is published (CHE-55, CS-23b). Foundation only,
// so it builds on Windows.
//
// FlatPDFWriter writes a catalog, a page tree, and per page a page, an unfiltered content stream
// and one DCTDecode image XObject. This check reads a PDF and lists every way it differs from that
// shape in the ways that could carry data or behaviour (CLI parity plan, section 5.3):
//   - a forbidden name anywhere outside image data: /Info, /Metadata, /Annots, /AcroForm,
//     /EmbeddedFiles, /JavaScript, /OpenAction, /Font, /AA, /Encrypt, and since CHE-416 /Outlines,
//     /A, /URI, /Launch (an outline item has no /Type, and its /A action can open a URI or launch
//     a file) and /ID (the writer writes no trailer /ID). Names are compared after decoding #xx
//     escapes, so /J#61vaScript is JavaScript, and #00 is a broken escape. Strings and comments
//     are scanned too, and a closed hex string is decoded and its bytes scanned the same way, so
//     <2F496E666F> is /Info (fail closed: a false alarm costs a refused write, a miss leaks).
//   - any literal string, and an unclosed hex string or one with a character that is not a hex
//     digit. The writer writes no strings, and a literal string may span any bytes, whole
//     objects included, which would hide them from the structure walk.
//   - any object stream (/ObjStm), whose compressed objects a byte scan cannot see.
//   - a /Type outside the writer's list, a /Subtype other than /Image.
//   - a stream with a filter, except one /DCTDecode on an image XObject, or any /FFilter. A
//     compressed content stream could hold anything. A stream object must be exactly one
//     dictionary, so a second dictionary (or anything else) before "stream" counts as filtered.
//   - an inline image (BI, ID or EI) in an unfiltered stream: it could carry raw or compressed
//     pixels, with any filter, inside the page's own content stream.
//   - a stream /Length that is missing, indirect, given twice, runs past the file or is not
//     followed by endstream. Image bodies are skipped by their length, so a wrong length would
//     let the scan skip the wrong bytes: it stops the structure walk and every byte after the
//     bad stream is still name-scanned.
//   - a page with no /MediaBox, or one that is not [0 0 w h] with w and h inside the writer's
//     page side range.
//   - a file with no catalog, no page, or no %%EOF at its end (a header alone, a cut file). The
//     catalog and the page are an object's own top-level /Type, never a nested one. When the walk
//     reads the whole file, it must also end with xref, trailer, startxref and one number before
//     %%EOF (the startxref offset itself is not checked).
//   - an image XObject body that MetadataScrubJPEG.check(keepingICC: false) does not pass: an
//     Exif, XMP or comment segment, an ICC profile, or bytes it cannot parse. It is flagged and
//     name-scanned instead of skipped. The entropy-coded scan data is still not inspected.
//
// Stream and page checks read only the object's own top-level dictionary entries, so a nested
// dictionary (/X << /Type /XObject /Subtype /Image >>) cannot make a stream count as an image,
// and a nested /Length or /MediaBox is not the object's own.
//
// Limits. It checks the writer's own output before publishing; it is not a validator for PDFs
// from elsewhere. Names are a denylist: an extra object, an extra unfiltered stream or a key not
// on the list (/Names, /Dests) passes. It trusts the xref table and the startxref offset and does
// not check that they point outside image bodies. It does not prove the file renders; PDFKit round trips do that on
// macOS.
import Foundation

public enum FlatPDFCheck {
    /// Names that must not appear anywhere outside image data.
    public static let forbiddenNames = ["Info", "Metadata", "Annots", "AcroForm", "EmbeddedFiles",
                                        "JavaScript", "OpenAction", "Font", "AA", "Encrypt",
                                        "Outlines", "A", "URI", "Launch", "ID"]
    /// The only /Type values FlatPDFWriter writes.
    public static let allowedTypes: Set<String> = ["Catalog", "Pages", "Page", "XObject"]

    public enum Violation: Equatable, Hashable, CustomStringConvertible {
        case notPDF
        case forbiddenName(String)
        case malformedName
        case objectStream
        case disallowedType(String)
        case disallowedSubtype(String)
        case filteredStream
        case badImageData
        case badStreamLength
        case badMediaBox
        case malformedString
        case incomplete
        case inlineImage

        // Kinds only. A type or subtype name comes from the file, so it is cut to 32 characters
        // and anything outside printable ASCII becomes "?".
        public var description: String {
            switch self {
            case .notPDF: return "not a PDF"
            case .forbiddenName(let n): return "forbidden name /\(n)"
            case .malformedName: return "name with a broken #xx escape"
            case .objectStream: return "object stream"
            case .disallowedType(let n): return "object type /\(Self.printable(n)) not allowed"
            case .disallowedSubtype(let n): return "subtype /\(Self.printable(n)) not allowed"
            case .filteredStream: return "stream filter other than DCTDecode on an image"
            case .badImageData: return "image stream is not JPEG data"
            case .badStreamLength: return "stream length missing, indirect or wrong"
            case .badMediaBox: return "page media box missing or out of range"
            case .malformedString: return "literal string or broken hex string"
            case .inlineImage: return "inline image in a content stream"
            case .incomplete: return "file incomplete: catalog, page, trailer or end marker missing"
            }
        }

        static func printable(_ s: String) -> String {
            String(s.unicodeScalars.prefix(32).map { (0x21...0x7E).contains($0.value) ? Character($0) : "?" })
        }
    }

    /// Every violation in `data`, in the order first found, each kind and name once.
    /// An empty list means the file passed.
    public static func check(_ data: Data) -> [Violation] {
        let b = [UInt8](data)
        guard b.starts(with: Array("%PDF-".utf8)) else { return [.notPDF] }
        var found: [Violation] = []
        func add(_ v: Violation) { if !found.contains(v) { found.append(v) } }

        let (skip, types, tailOK) = walk(b, add)
        scanNames(b, skipping: skip, add)
        if !types.contains("Catalog") || !types.contains("Page") || !tailOK || !endsWithEOF(b) { add(.incomplete) }
        return found
    }

    // MARK: - Structure walk

    enum Token: Equatable {
        case name(String?)   // nil: broken #xx escape
        case word(String)    // number, keyword, true, false, null
        case open, close     // [ ]
        case dictOpen, dictClose
        case string          // a well-formed hex string; its contents do not matter here
        case badString       // any literal string, or an unclosed or non-hex hex string
    }

    /// What is wrong with an unfiltered stream body, if anything: a literal or broken string (a
    /// literal one could hide a % that comments out the rest of the line), or an inline image
    /// operator. A well-formed hex string passes: it holds only hex digits and whitespace.
    static func contentViolation(_ body: [UInt8]) -> Violation? {
        var i = 0
        while let (token, next) = nextToken(body, from: i) {
            if token == .badString { return .malformedString }
            if case .word(let w) = token, w == "BI" || w == "ID" || w == "EI" { return .inlineImage }
            i = next
        }
        return nil
    }

    /// True when the file ends with %%EOF, optionally followed by one end-of-line.
    static func endsWithEOF(_ b: [UInt8]) -> Bool {
        var end = b.count
        if end >= 2, b[end - 2] == 0x0D, b[end - 1] == 0x0A { end -= 2 }
        else if end >= 1, b[end - 1] == 0x0A || b[end - 1] == 0x0D { end -= 1 }
        return b[..<end].suffix(5).elementsEqual(Array("%%EOF".utf8))
    }

    /// Walks the objects, checks types, streams and media boxes, and returns the byte ranges of
    /// image data the name scan must skip, each object's own top-level /Type, and whether the
    /// file ends with the xref, trailer, startxref tail. Stops at the first bad stream length or
    /// broken string; the tail then counts as seen, and the %%EOF check alone judges the end.
    static func walk(_ b: [UInt8], _ add: (Violation) -> Void) -> (skip: [Range<Int>], types: Set<String>, tailOK: Bool) {
        var skip: [Range<Int>] = []
        var types: Set<String> = []
        var objectTokens: [Token] = []   // tokens since the last "obj"
        var i = 0
        var previous: Token?
        var hadStream = false   // this object already had its stream
        // CHE-416: the tail, as a small state machine over the last tokens: 1 after "xref", 2 after
        // "trailer", 3 after "startxref", 4 after its number. Only 4 at the end is a finished file.
        var tail = 0
        // Only an object's own top-level /Type counts toward "has a catalog and a page" (CHE-416):
        // a nested << /Type /Page >> inside the catalog is not a page.
        // Tokens count only inside an object opened by "obj": the trailer dictionary's /Type is
        // not a page or a catalog (pre-push review).
        var inObject = false
        func endObject() {
            guard inObject else { return }
            if let type = ownType(objectTokens) { types.insert(type) }
            if pageLacksGoodMediaBox(objectTokens) { add(.badMediaBox) }
        }
        while let (token, next) = nextToken(b, from: i) {
            i = next
            if token == .badString {
                add(.malformedString)
                endObject()
                return (skip, types, true)   // the rest is name-scanned whole
            }
            switch (token, tail) {
            case (.word("xref"), _): tail = 1
            case (.word("trailer"), 1): tail = 2
            case (.word("startxref"), 2): tail = 3
            case (.word(let w), 3) where !w.isEmpty && w.count <= 20 && w.allSatisfy({ $0.isASCII && $0.isNumber }): tail = 4
            case (_, 3), (_, 4), (.word("obj"), _), (.word("endobj"), _), (.word("stream"), _): tail = 0
            default: break
            }
            // Types and subtypes, wherever they appear.
            // Types and subtypes must be direct names the check can read: a reference ("7 0 R")
            // or any other token after /Type or /Subtype is reported as "?". A broken #xx escape
            // is left to the name scan (.malformedName).
            if case .name(let key)? = previous, key == "Type" || key == "Subtype" {
                switch token {
                case .name(let value?):
                    if key == "Type" {
                        if value == "ObjStm" { add(.objectStream) }
                        else if !allowedTypes.contains(value) { add(.disallowedType(value)) }
                    } else if value != "Image" {
                        add(.disallowedSubtype(value))
                    }
                case .name(nil): break
                default: add(key == "Type" ? .disallowedType("?") : .disallowedSubtype("?"))
                }
            }
            previous = token
            guard case .word(let word) = token else { objectTokens.append(token); continue }
            switch word {
            case "obj", "endobj":
                // Check the object that just ended, also when its endobj is missing.
                endObject()
                objectTokens = []
                hadStream = false
                inObject = word == "obj"
            case "xref", "trailer":
                // The tail is not an object: close any object left open and stop counting.
                endObject()
                objectTokens = []
                hadStream = false
                inObject = false
            case "stream":
                // One stream per object: a second one would reuse this dictionary and its skip.
                guard !hadStream, let body = streamBody(b, after: i, dictionary: objectTokens) else {
                    add(.badStreamLength)
                    endObject()
                    return (skip, types, true)   // the rest is name-scanned whole
                }
                hadStream = true
                let data = b[body.data]
                switch streamKind(objectTokens) {
                case .image:
                    // The dictionary alone does not buy a skip: the body must be a JPEG the
                    // scrubber passes with no ICC profile, as FlatPDFWriter writes it (CHE-416).
                    // FF D8 ... FF D9 alone let an Exif APP1 or a comment ride inside.
                    if MetadataScrubJPEG.check(Data(data), keepingICC: false).isEmpty {
                        skip.append(body.data)
                    } else {
                        add(.badImageData)   // and the name scan reads it
                    }
                case .plain:
                    // Content-stream syntax: the name scan reads it, but an inline image would
                    // put pixels (and any filter) straight into the page.
                    if let v = contentViolation(Array(data)) { add(v) }
                case .filtered: add(.filteredStream); skip.append(body.data)   // opaque bytes
                }
                i = body.end
                previous = nil
            default:
                objectTokens.append(token)
            }
        }
        endObject()   // a page cut off at the end
        return (skip, types, tail == 4)
    }

    /// An object's own /Type: exactly one top-level /Type entry whose value is one direct name.
    /// The object must be exactly one dictionary, as in `streamKind`: a dictionary inside an
    /// array, or after or before another token, is not the object's own (CHE-416 bot review).
    /// A real stream reaches here holding only its dictionary, since `walk` skips the body.
    static func ownType(_ tokens: [Token]) -> String? {
        guard tokens.first == .dictOpen, valueEnd(tokens, from: 0) == tokens.count,
              let e = entries(tokens) else { return nil }
        let t = e.filter { $0.key == "Type" }
        guard t.count == 1, t[0].value.count == 1, case .name(let value?)? = t[0].value.first else { return nil }
        return value
    }

    /// The next token from `i`, and the index after it. Nil at the end of the data.
    static func nextToken(_ b: [UInt8], from start: Int) -> (Token, Int)? {
        var i = start
        while i < b.count {
            let c = b[i]
            if isWhite(c) { i += 1; continue }
            if c == 0x25 {   // % comment to end of line
                while i < b.count, b[i] != 0x0A, b[i] != 0x0D { i += 1 }
                continue
            }
            switch c {
            case 0x2F:   // /
                let (name, end) = readName(b, from: i + 1)
                return (.name(name), end)
            case 0x28:   // ( literal string: the writer writes none, and a closed one may still
                         // span whole objects, so any literal string is refused
                return (.badString, i + 1)
            case 0x3C:   // < hex string, or << dictionary
                if i + 1 < b.count, b[i + 1] == 0x3C { return (.dictOpen, i + 2) }
                var j = i + 1
                while j < b.count, b[j] != 0x3E {
                    guard isWhite(b[j]) || hex(b[j]) != nil else { return (.badString, j) }
                    j += 1
                }
                return j < b.count ? (.string, j + 1) : (.badString, b.count)
            case 0x3E:
                if i + 1 < b.count, b[i + 1] == 0x3E { return (.dictClose, i + 2) }
                return (.word(">"), i + 1)
            case 0x5B: return (.open, i + 1)
            case 0x5D: return (.close, i + 1)
            case 0x29, 0x7B, 0x7D: return (.word(String(UnicodeScalar(c))), i + 1)
            default:
                var j = i
                while j < b.count, !isWhite(b[j]), !isDelimiter(b[j]) { j += 1 }
                return (.word(String(decoding: b[i..<j], as: UTF8.self)), j)
            }
        }
        return nil
    }

    /// Where a stream's data sits and where scanning resumes, from its dictionary's /Length.
    /// Nil when the length is missing, indirect, given twice or wrong.
    static func streamBody(_ b: [UInt8], after keyword: Int, dictionary: [Token]) -> (data: Range<Int>, end: Int)? {
        // One top-level /Length whose value is a single number; an indirect "9 0 R" is three tokens.
        guard let lengths = entries(dictionary)?.filter({ $0.key == "Length" }), lengths.count == 1,
              lengths[0].value.count == 1, case .word(let text)? = lengths[0].value.first,
              text.count <= 12, !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
              let length = Int(text) else { return nil }
        // "stream" is followed by CRLF or LF (ISO 32000-1, 7.3.8.1).
        var start = keyword
        if start + 1 < b.count, b[start] == 0x0D, b[start + 1] == 0x0A { start += 2 }
        else if start < b.count, b[start] == 0x0A { start += 1 }
        else { return nil }
        guard length <= b.count - start else { return nil }
        // The data, then an optional end-of-line, then "endstream".
        var j = start + length
        if j + 1 < b.count, b[j] == 0x0D, b[j + 1] == 0x0A { j += 2 }
        else if j < b.count, b[j] == 0x0A || b[j] == 0x0D { j += 1 }
        let endstream = Array("endstream".utf8)
        guard b.count - j >= endstream.count, b[j..<j + endstream.count].elementsEqual(endstream) else { return nil }
        return (start..<start + length, j + endstream.count)
    }

    enum StreamKind { case image, plain, filtered }

    /// An image XObject with exactly one /DCTDecode filter is image data; a stream with no filter
    /// is plain; anything else is filtered. Only the top-level entries count, except /FFilter
    /// (a filter for an external file), which marks the stream filtered wherever it is. The
    /// object must be exactly one dictionary before "stream" (CHE-416): `entries` reads only the
    /// first, so a second one declaring /Filter /FlateDecode would otherwise go unread.
    static func streamKind(_ dictionary: [Token]) -> StreamKind {
        guard dictionary.first == .dictOpen, valueEnd(dictionary, from: 0) == dictionary.count else { return .filtered }
        guard !dictionary.contains(.name("FFilter")), let e = entries(dictionary) else { return .filtered }
        func only(_ key: String) -> [Token]? {
            let m = e.filter { $0.key == key }
            return m.count == 1 ? Array(m[0].value) : nil
        }
        guard e.contains(where: { $0.key == "Filter" }) else { return .plain }
        if only("Filter") == [.name("DCTDecode")], only("Type") == [.name("XObject")], only("Subtype") == [.name("Image")] {
            return .image
        }
        return .filtered
    }

    /// The top-level entries of the first dictionary in `tokens`, as key and value tokens (a value
    /// is one token, a "n g R" reference, or a whole array or dictionary). Nil when there is no
    /// dictionary or it does not read as key, value pairs closed by >>.
    static func entries(_ tokens: [Token]) -> [(key: String, value: ArraySlice<Token>)]? {
        guard let open = tokens.firstIndex(of: .dictOpen) else { return nil }
        var out: [(key: String, value: ArraySlice<Token>)] = []
        var i = open + 1
        while i < tokens.count {
            if tokens[i] == .dictClose { return out }
            guard case .name(let key?) = tokens[i], let end = valueEnd(tokens, from: i + 1) else { return nil }
            out.append((key, tokens[(i + 1)..<end]))
            i = end
        }
        return nil   // never closed
    }

    /// The index after the value that starts at `i`, or nil when there is none or its brackets
    /// do not match.
    static func valueEnd(_ t: [Token], from i: Int) -> Int? {
        guard i < t.count else { return nil }
        switch t[i] {
        case .open, .dictOpen:
            var stack: [Token] = []
            var j = i
            while j < t.count {
                switch t[j] {
                case .open: stack.append(.close)
                case .dictOpen: stack.append(.dictClose)
                case .close, .dictClose:
                    guard stack.popLast() == t[j] else { return nil }
                default: break
                }
                j += 1
                if stack.isEmpty { return j }
            }
            return nil
        case .close, .dictClose:
            return nil
        case .word:
            // "9 0 R" is one value.
            if i + 2 < t.count, case .word = t[i + 1], t[i + 2] == .word("R") { return i + 3 }
            return i + 1
        default:
            return i + 1
        }
    }

    static func adjacent(_ tokens: [Token], _ a: Token, _ b: Token) -> Bool {
        tokens.indices.dropLast().contains { tokens[$0] == a && tokens[$0 + 1] == b }
    }

    /// True for a /Type /Page object without exactly one top-level /MediaBox [0 0 w h], w and h in
    /// range. An object whose dictionary does not parse counts as a page if /Type /Page appears
    /// anywhere in it.
    static func pageLacksGoodMediaBox(_ tokens: [Token]) -> Bool {
        guard let e = entries(tokens) else { return adjacent(tokens, .name("Type"), .name("Page")) }
        guard e.contains(where: { $0.key == "Type" && Array($0.value) == [.name("Page")] }) else { return false }
        let boxes = e.filter { $0.key == "MediaBox" }
        guard boxes.count == 1 else { return true }
        let v = Array(boxes[0].value)
        guard v.count == 6, v[0] == .open, v[5] == .close, v[1] == .word("0"), v[2] == .word("0"),
              case .word(let w) = v[3], case .word(let h) = v[4],
              let width = pdfNumber(w), let height = pdfNumber(h) else { return true }
        return !FlatPDFWriter.pageSideRange.contains(width) || !FlatPDFWriter.pageSideRange.contains(height)
    }

    /// A plain decimal PDF number (digits and at most one point), no sign or exponent.
    static func pdfNumber(_ s: String) -> Double? {
        guard !s.isEmpty, s.count <= 16, s.filter({ $0 == "." }).count <= 1,
              s.allSatisfy({ $0 == "." || ($0.isASCII && $0.isNumber) }), s != "." else { return nil }
        return Double(s)
    }

    // MARK: - Name scan

    /// Every name outside the skipped ranges, decoded, checked against the forbidden list. A
    /// closed hex string is decoded and its bytes scanned the same way (CHE-416), so a name
    /// spelled in hex is still a name. Each decode halves the bytes, so the work stays linear.
    static func scanNames(_ b: [UInt8], skipping skip: [Range<Int>], _ add: (Violation) -> Void) {
        let ranges = skip.sorted { $0.lowerBound < $1.lowerBound }
        var r = 0
        var i = 0
        while i < b.count {
            if r < ranges.count, i >= ranges[r].lowerBound {
                i = max(i, ranges[r].upperBound); r += 1; continue
            }
            // A name or hex string never runs into image data: cut it at the next skipped range.
            let limit = r < ranges.count ? ranges[r].lowerBound : b.count
            if b[i] == 0x3C {   // <
                if i + 1 < limit, b[i + 1] == 0x3C { i += 2; continue }   // << opens a dictionary
                // Hex digits and white space up to >. Anything else stops the read, and the scan
                // carries on from that byte, so a / there is still read as a name.
                var nibbles: [UInt8] = []
                var j = i + 1
                while j < limit {
                    if let d = hex(b[j]) { nibbles.append(d) } else if !isWhite(b[j]) { break }
                    j += 1
                }
                if j < limit, b[j] == 0x3E {
                    if nibbles.count % 2 == 1 { nibbles.append(0) }   // an odd last digit is followed by 0
                    let decoded = stride(from: 0, to: nibbles.count, by: 2).map { nibbles[$0] << 4 | nibbles[$0 + 1] }
                    scanNames(decoded, skipping: [], add)
                    i = j + 1
                } else {
                    i = j
                }
                continue
            }
            guard b[i] == 0x2F else { i += 1; continue }
            let (name, end) = readName(b, from: i + 1, end: limit)
            if let name {
                if forbiddenNames.contains(name) { add(.forbiddenName(name)) }
                if name == "ObjStm" { add(.objectStream) }
            } else {
                add(.malformedName)
            }
            i = end
        }
    }

    /// Reads a name's characters from `start` (just after the slash) and decodes #xx escapes.
    /// Returns nil for a broken escape, and the index after the name.
    /// `end` bounds the name (the start of the next skipped range) without copying the bytes.
    static func readName(_ b: [UInt8], from start: Int, end: Int? = nil) -> (String?, Int) {
        let stop = min(end ?? b.count, b.count)
        var j = start
        while j < stop, !isWhite(b[j]), !isDelimiter(b[j]) { j += 1 }
        var bytes: [UInt8] = []
        var k = start
        while k < j {
            if b[k] == 0x23 {   // # needs two hex digits, both inside the name
                // #00 would put a NUL in the name, so /Info#00 would slip past the list: broken.
                guard k + 2 < j, let hi = hex(b[k + 1]), let lo = hex(b[k + 2]), hi | lo != 0 else { return (nil, j) }
                bytes.append(hi << 4 | lo)
                k += 3
            } else {
                bytes.append(b[k]); k += 1
            }
        }
        return (String(decoding: bytes, as: UTF8.self), j)
    }

    static func hex(_ c: UInt8) -> UInt8? {
        switch c {
        case 0x30...0x39: return c - 0x30
        case 0x41...0x46: return c - 0x41 + 10
        case 0x61...0x66: return c - 0x61 + 10
        default: return nil
        }
    }

    static func isWhite(_ c: UInt8) -> Bool { c == 0x00 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D || c == 0x20 }

    static func isDelimiter(_ c: UInt8) -> Bool {
        c == 0x28 || c == 0x29 || c == 0x3C || c == 0x3E || c == 0x5B || c == 0x5D
            || c == 0x7B || c == 0x7D || c == 0x2F || c == 0x25
    }
}
