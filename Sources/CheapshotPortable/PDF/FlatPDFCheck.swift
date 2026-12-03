// Swift. Allowlist check for a flat PDF before it is published (CHE-55, CS-23b). Foundation only,
// so it builds on Windows.
//
// FlatPDFWriter writes a catalog, a page tree, and per page a page, an unfiltered content stream
// and one DCTDecode image XObject. This check reads a PDF and lists every way it differs from that
// shape in the ways that could carry data or behaviour (CLI parity plan, section 5.3):
//   - a forbidden name anywhere outside image data: /Info, /Metadata, /Annots, /AcroForm,
//     /EmbeddedFiles, /JavaScript, /OpenAction, /Font, /AA. Names are compared after decoding
//     #xx escapes, so /J#61vaScript is JavaScript. Strings and comments are scanned too (fail
//     closed: a false alarm costs a refused write, a miss leaks).
//   - any object stream (/ObjStm), whose compressed objects a byte scan cannot see.
//   - a /Type outside the writer's list, a /Subtype other than /Image.
//   - a stream with a filter, except one /DCTDecode on an image XObject. A compressed content
//     stream could hold anything.
//   - a stream /Length that is missing, indirect, given twice, runs past the file or is not
//     followed by endstream. Image bodies are skipped by their length, so a wrong length would
//     let the scan skip the wrong bytes: it stops the structure walk and every byte after the
//     bad stream is still name-scanned.
//   - a page with no /MediaBox, or one that is not [0 0 w h] with w and h inside the writer's
//     page side range.
//
//   - an image XObject body that does not start FF D8 and end FF D9: it is flagged and
//     name-scanned instead of skipped.
//
// Limits. It checks the writer's own output before publishing; it is not a validator for PDFs
// from elsewhere. Names are a denylist: an extra object, an extra unfiltered stream or a key not
// on the list (/Outlines, /URI) passes. It trusts the xref table and does not check that it
// points outside image bodies. It does not prove the file renders; PDFKit round trips do that on
// macOS.
import Foundation

public enum FlatPDFCheck {
    /// Names that must not appear anywhere outside image data.
    public static let forbiddenNames = ["Info", "Metadata", "Annots", "AcroForm", "EmbeddedFiles",
                                        "JavaScript", "OpenAction", "Font", "AA"]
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

        let skip = walk(b, add)
        scanNames(b, skipping: skip, add)
        return found
    }

    // MARK: - Structure walk

    enum Token: Equatable {
        case name(String?)   // nil: broken #xx escape
        case word(String)    // number, keyword, true, false, null
        case open, close     // [ ]
        case dictOpen, dictClose
        case string          // literal or hex; its contents do not matter here
    }

    /// Walks the objects, checks types, streams and media boxes, and returns the byte ranges of
    /// image data the name scan must skip. Stops at the first bad stream length.
    static func walk(_ b: [UInt8], _ add: (Violation) -> Void) -> [Range<Int>] {
        var skip: [Range<Int>] = []
        var objectTokens: [Token] = []   // tokens since the last "obj"
        var i = 0
        var previous: Token?
        var hadStream = false   // this object already had its stream
        while let (token, next) = nextToken(b, from: i) {
            i = next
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
                if pageLacksGoodMediaBox(objectTokens) { add(.badMediaBox) }
                objectTokens = []
                hadStream = false
            case "stream":
                // One stream per object: a second one would reuse this dictionary and its skip.
                guard !hadStream, let body = streamBody(b, after: i, dictionary: objectTokens) else {
                    add(.badStreamLength)
                    return skip   // the rest is name-scanned whole
                }
                hadStream = true
                let data = b[body.data]
                switch streamKind(objectTokens) {
                case .image:
                    // The dictionary alone does not buy a skip: the body must look like a JPEG.
                    if data.starts(with: [0xFF, 0xD8]), data.count >= 4, data.suffix(2).elementsEqual([0xFF, 0xD9]) {
                        skip.append(body.data)
                    } else {
                        add(.badImageData)   // and the name scan reads it
                    }
                case .plain: break   // content-stream syntax: the name scan reads it
                case .filtered: add(.filteredStream); skip.append(body.data)   // opaque bytes
                }
                i = body.end
                previous = nil
            default:
                objectTokens.append(token)
            }
        }
        if pageLacksGoodMediaBox(objectTokens) { add(.badMediaBox) }   // a page cut off at the end
        return skip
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
            case 0x28:   // ( literal string, nested parentheses, backslash escapes
                var depth = 0, j = i
                while j < b.count {
                    if b[j] == 0x5C { j += 2; continue }
                    if b[j] == 0x28 { depth += 1 } else if b[j] == 0x29 { depth -= 1; if depth == 0 { break } }
                    j += 1
                }
                return (.string, min(j + 1, b.count))
            case 0x3C:   // < hex string, or << dictionary
                if i + 1 < b.count, b[i + 1] == 0x3C { return (.dictOpen, i + 2) }
                var j = i + 1
                while j < b.count, b[j] != 0x3E { j += 1 }
                return (.string, min(j + 1, b.count))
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
        let lengths = dictionary.indices.filter { dictionary[$0] == .name("Length") }
        guard lengths.count == 1, lengths[0] + 1 < dictionary.count,
              case .word(let text) = dictionary[lengths[0] + 1],
              text.count <= 12, !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
              let length = Int(text) else { return nil }
        // An indirect reference: "9 0 R".
        if lengths[0] + 3 < dictionary.count, dictionary[lengths[0] + 3] == .word("R") { return nil }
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
    /// is plain; anything else is filtered.
    static func streamKind(_ dictionary: [Token]) -> StreamKind {
        guard let f = dictionary.firstIndex(of: .name("Filter")) else { return .plain }
        let isImage = dictionary.contains(.name("XObject")) && dictionary.contains(.name("Image"))
            && adjacent(dictionary, .name("Type"), .name("XObject"))
            && adjacent(dictionary, .name("Subtype"), .name("Image"))
        let filters = dictionary.filter { $0 == .name("Filter") }.count
        if isImage, filters == 1, f + 1 < dictionary.count, dictionary[f + 1] == .name("DCTDecode") { return .image }
        return .filtered
    }

    static func adjacent(_ tokens: [Token], _ a: Token, _ b: Token) -> Bool {
        tokens.indices.dropLast().contains { tokens[$0] == a && tokens[$0 + 1] == b }
    }

    /// True for a /Type /Page object without exactly one /MediaBox [0 0 w h], w and h in range.
    static func pageLacksGoodMediaBox(_ tokens: [Token]) -> Bool {
        guard adjacent(tokens, .name("Type"), .name("Page")) else { return false }
        let boxes = tokens.indices.filter { tokens[$0] == .name("MediaBox") }
        guard boxes.count == 1 else { return true }
        let k = boxes[0]
        guard k + 6 < tokens.count, tokens[k + 1] == .open, tokens[k + 6] == .close,
              tokens[k + 2] == .word("0"), tokens[k + 3] == .word("0"),
              case .word(let w) = tokens[k + 4], case .word(let h) = tokens[k + 5],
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

    /// Every name outside the skipped ranges, decoded, checked against the forbidden list.
    static func scanNames(_ b: [UInt8], skipping skip: [Range<Int>], _ add: (Violation) -> Void) {
        let ranges = skip.sorted { $0.lowerBound < $1.lowerBound }
        var r = 0
        var i = 0
        while i < b.count {
            if r < ranges.count, i >= ranges[r].lowerBound {
                i = max(i, ranges[r].upperBound); r += 1; continue
            }
            guard b[i] == 0x2F else { i += 1; continue }
            // A name never runs into image data: cut it at the next skipped range.
            let limit = r < ranges.count ? ranges[r].lowerBound : b.count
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
                guard k + 2 < j, let hi = hex(b[k + 1]), let lo = hex(b[k + 2]) else { return (nil, j) }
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
