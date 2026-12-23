import Foundation

/// A second reading for PRIVATE_KEY: the body lines of a PEM or PGP private key block.
///
/// The rule's own pass takes the `-----BEGIN ... PRIVATE KEY-----` header. The body below it was
/// left to TOKEN, which refuses a run that opens with `/` (it reads as a path), and about one
/// base64 line in 64 opens that way, so that line of the key stayed. Here every body line after
/// a header goes, each as its own `[PRIVATE_KEY]`: no hit crosses a line break, so the text
/// keeps its lines.
///
/// A body line is a line of base64 characters (`A-Z a-z 0-9 + / =`, spaces between runs as OCR
/// leaves them) that reads as key material and not as words: one of its runs is 16 or more
/// characters and holds a digit, `+`, `/`, `=` or a capital after a small letter. The short
/// last line of a block counts too (one run, with the `-----END` line or PGP's `=XXXX`
/// checksum line next), and so does that checksum line. Blank lines, code-fence lines and the
/// armor's `Name: value` lines (`Proc-Type:`, `DEK-Info:`, `Version:`) are read past and kept.
/// The block ends at its `-----END` line, at the first line that is none of these, or after
/// ``maxLines`` lines, so a line of plain words under a header stays.
///
/// A block that is closed, with a `-----END` line within ``maxLines`` lines and no other
/// `-----BEGIN` before it, is read to that line whatever its lines look like, and every line in
/// it that holds key material goes whole. So one character OCR misread (`|`, `.`), a quote
/// mark, a `> ` or `# ` in front of each line, or a token an earlier rule already wrote into a
/// line no longer ends the block there with the rest of the key still readable. A line in it
/// with no such run (plain words) stays, except the short last line and the checksum line of a
/// block quoted that way, which are judged without the mark in front of them.
///
/// The ranges are the rule's late hits (``Rule/lateMatcher``): every rule reads the text it
/// read before, and these go in at the end, taking in the `[TOKEN]` a body line already became.
public enum KeyBlock {
    /// The same header the PRIVATE_KEY rule matches.
    static let header = try! NSRegularExpression(pattern: #"-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----"#)

    /// The most lines read below one header. A 16,384-bit RSA key is about 200 lines.
    static let maxLines = 512

    /// Swift: the UTF-16 range of each body line, top to bottom.
    public static func bodyRanges(in text: String) -> [NSRange] {
        let ns = text as NSString
        guard ns.range(of: "-----BEGIN ").location != NSNotFound else { return [] }
        let matches = header.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }
        let u = Array(text.utf16)
        var out: [NSRange] = []
        var readTo = 0     // the end of the last block: a header inside it starts no new one
        for m in matches where m.range.location >= readTo {
            // To the end of the header's own line.
            var i = NSMaxRange(m.range)
            while i < u.count, !PassPhrase.isLineEnd(u[i]) { i += 1 }
            // Where the line that closes this block starts, when one does.
            let closedAt = closingLine(u, after: i)
            var lines = 0
            while i < u.count, lines < maxLines {
                // Past one line break (CRLF is one).
                if u[i] == 0x0D, i + 1 < u.count, u[i + 1] == 0x0A { i += 2 } else { i += 1 }
                let lineStart = i
                var e = i
                while e < u.count, !PassPhrase.isLineEnd(u[e]) { e += 1 }
                lines += 1
                var a = lineStart, b = e
                while a < b, u[a] == 0x20 || u[a] == 0x09 { a += 1 }
                while b > a, u[b - 1] == 0x20 || u[b - 1] == 0x09 { b -= 1 }
                i = e
                if a == b { continue }                                     // blank
                let line = u[a..<b]
                if isEnd(line) { break }
                if let closedAt, lineStart >= closedAt { break }           // an END line with a prefix
                if Redactor.FenceFreeView.isFence(u[lineStart..<e]) || isArmorHeader(line) { continue }
                if line.allSatisfy({ isBase64($0) || $0 == 0x20 }),
                   isKeyMaterial(line) || isChecksum(line) || (isOneRun(line) && closesNext(u, after: e)) {
                    out.append(NSRange(location: a, length: b - a))
                    continue
                }
                // In a closed block a line that holds key material among other characters goes
                // whole, and one that holds none is read past. So does a quoted block's short
                // last line and its checksum line (`> Qk1Gc2RA`, `> =AbC1`): what a quote or a
                // comment puts around a line is set aside before the line is judged.
                if closedAt != nil {
                    let core = unquoted(line)
                    if isKeyMaterial(line)
                        || (!core.isEmpty && core.allSatisfy(isBase64) && (isChecksum(core) || closesNext(u, after: e))) {
                        out.append(NSRange(location: a, length: b - a))
                    }
                    continue
                }
                // In an open one any other line ends the block; a header on it may start the next.
                i = lineStart
                break
            }
            readTo = i
        }
        return out
    }

    private static let endMark = Array("-----END".utf16)
    private static let beginMark = Array("-----BEGIN".utf16)
    private static func isEnd(_ line: ArraySlice<UInt16>) -> Bool { line.starts(with: endMark) }

    /// The start of the line that closes the block whose header line ends at `i`: the first of
    /// the next ``maxLines`` lines that holds `-----END`, when no line before it holds
    /// `-----BEGIN` (the next block's header, or a certificate's). Nil for a block left open.
    /// Each call stops at the next `-----BEGIN` line, so the calls for all headers together
    /// read each line a bounded number of times.
    private static func closingLine(_ u: [UInt16], after i: Int) -> Int? {
        var i = i, lines = 0
        while i < u.count, lines < maxLines {
            if u[i] == 0x0D, i + 1 < u.count, u[i + 1] == 0x0A { i += 2 } else { i += 1 }
            let lineStart = i
            while i < u.count, !PassPhrase.isLineEnd(u[i]) { i += 1 }
            lines += 1
            let line = u[lineStart..<i]
            if holds(line, endMark) { return lineStart }
            if holds(line, beginMark) { return nil }
        }
        return nil
    }

    /// True when `line` holds `mark`, which opens with five hyphens: only a hyphen can start it.
    private static func holds(_ line: ArraySlice<UInt16>, _ mark: [UInt16]) -> Bool {
        guard line.count >= mark.count else { return false }
        var k = line.startIndex
        let last = line.endIndex - mark.count
        while k <= last {
            if line[k] == 0x2D, line[k..<(k + mark.count)].elementsEqual(mark) { return true }
            k += 1
        }
        return false
    }

    /// One run of 16 or more base64 characters that is not a word: it holds a digit, `+`, `/`,
    /// `=`, or a capital right after a small letter. 16 random base64 characters miss all of
    /// these about once in 100,000 lines. Any other character ends a run, as a space does.
    private static func isKeyMaterial(_ line: ArraySlice<UInt16>) -> Bool {
        var run = 0, mixed = false, prevLower = false
        for c in line {
            if !isBase64(c) {
                if run >= 16, mixed { return true }
                run = 0; mixed = false; prevLower = false
                continue
            }
            run += 1
            let upper = c >= 0x41 && c <= 0x5A
            if !isLetter(c) || (upper && prevLower) { mixed = true }
            prevLower = c >= 0x61 && c <= 0x7A
        }
        return run >= 16 && mixed
    }

    private static func isOneRun(_ line: ArraySlice<UInt16>) -> Bool { !line.contains(0x20) }

    /// PGP armor's checksum line: `=` and four base64 characters.
    private static func isChecksum(_ line: ArraySlice<UInt16>) -> Bool {
        line.count == 5 && line.first == 0x3D && line.dropFirst().allSatisfy { isBase64($0) && $0 != 0x3D }
    }

    /// True when the next line with text after `e` (a line end) is the `-----END` line or the
    /// checksum line: the line before it is then the short last line of the body. Blank lines
    /// are read past, eight at most.
    private static func closesNext(_ u: [UInt16], after e: Int) -> Bool {
        var i = e, blanks = 0
        while i < u.count, blanks <= 8 {
            if u[i] == 0x0D, i + 1 < u.count, u[i + 1] == 0x0A { i += 2 } else { i += 1 }
            var a = i
            while a < u.count, u[a] == 0x20 || u[a] == 0x09 { a += 1 }
            var b = a
            while b < u.count, !PassPhrase.isLineEnd(u[b]) { b += 1 }
            var t = b
            while t > a, u[t - 1] == 0x20 || u[t - 1] == 0x09 { t -= 1 }
            if a < t {
                if holds(u[a..<t], endMark) { return true }
                // A quote mark alone on a line (`>`) is a blank line of a quoted block.
                let core = unquoted(u[a..<t])
                if !core.isEmpty { return isChecksum(core) }
            }
            blanks += 1
            i = b
        }
        return false
    }

    /// `line` without what a quote or a comment puts in front of each line (`> `, `# `, `| `,
    /// `* `, a quote mark) and without a quote mark, a comma or a backslash after it.
    private static func unquoted(_ line: ArraySlice<UInt16>) -> ArraySlice<UInt16> {
        func lead(_ c: UInt16) -> Bool { c == 0x3E || c == 0x23 || c == 0x7C || c == 0x2A || c == 0x22 || c == 0x27 || c == 0x60 || c == 0x20 || c == 0x09 }
        func tail(_ c: UInt16) -> Bool { c == 0x22 || c == 0x27 || c == 0x60 || c == 0x2C || c == 0x5C || c == 0x7C || c == 0x20 || c == 0x09 }
        var a = line.startIndex, b = line.endIndex
        while a < b, lead(line[a]) { a += 1 }
        while b > a, tail(line[b - 1]) { b -= 1 }
        return line[a..<b]
    }

    /// `Name: value`, as PEM and PGP armor write their header lines.
    private static func isArmorHeader(_ line: ArraySlice<UInt16>) -> Bool {
        guard let first = line.first, isLetter(first) else { return false }
        var k = line.startIndex
        while k < line.endIndex, k - line.startIndex <= 30, isLetter(line[k]) || isDigit(line[k]) || line[k] == 0x2D { k += 1 }
        return k + 1 < line.endIndex && line[k] == 0x3A && line[k + 1] == 0x20
    }

    private static func isLetter(_ c: UInt16) -> Bool { (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A }
    private static func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }
    private static func isBase64(_ c: UInt16) -> Bool {
        isLetter(c) || isDigit(c) || c == 0x2B || c == 0x2F || c == 0x3D
    }
}
