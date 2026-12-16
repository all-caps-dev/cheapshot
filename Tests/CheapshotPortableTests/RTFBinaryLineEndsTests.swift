// Swift. CHE-843: CHE-806 folds each CRLF to one LF before redaction, but RTF `\binN` names N
// bytes of binary data and the RTF reader skips N scalars, so a CRLF inside the data made the
// skip run one scalar past it for each one and the views lost what came after (here the `\` of
// an escape, so an escaped key read as `'41KIA...` and was not masked). `LineEnds.lfRTF` folds
// line ends the same way and writes each such N as the data's new length. Portable, so it runs
// on Windows and Linux too (scripts/check-redaction-tests.sh).
//
// The fake key is built from parts with the GoldenTests join marker; it is not a credential.
import XCTest
@testable import CheapshotPortable

final class RTFBinaryLineEndsTests: XCTestCase {
    /// An AWS-shaped key with its first letter written as the escape `\'41`, so only the decoded
    /// views read it whole.
    static let tail = GoldenTests.assemble("KIAIOSF" + GoldenTests.joinMarker + "ODNN7EXAMPLE")
    static let escapedKey = "\\'41" + tail

    // MARK: - lfRTF

    func testCRLFInBinaryDataRewritesTheCount() {
        XCTAssertEqual(LineEnds.lfRTF("x\\bin6 ab\r\ncd\\'41"), "x\\bin5 ab\ncd\\'41")
        XCTAssertEqual(LineEnds.lfRTF("\\bin4\r\nab}"), "\\bin3\nab}", "no space after the count")
        XCTAssertEqual(LineEnds.lfRTF("\\bin6 \r\n\r\nab}"), "\\bin4 \n\nab}")
        XCTAssertEqual(LineEnds.lfRTF("{\\bin2 \r\n}{\\bin3 a\r\n}"), "{\\bin1 \n}{\\bin2 a\n}")
    }

    /// Line ends outside the data fold as `lf` folds them.
    func testLineEndsOutsideTheDataFoldAsLF() {
        XCTAssertEqual(LineEnds.lfRTF("a\r\n\\bin2 \r\nb\r\n"), "a\n\\bin1 \nb\n")
        XCTAssertEqual(LineEnds.lfRTF("{\\rtf1\r\na\\par\r\nb}"), LineEnds.lf("{\\rtf1\r\na\\par\r\nb}"))
    }

    /// A lone CR keeps the data's length, so the count stays; the CR still becomes LF.
    func testLoneCRInDataKeepsTheCount() {
        XCTAssertEqual(LineEnds.lfRTF("\\bin3 a\rb}"), "\\bin3 a\nb}")
    }

    /// Only a real `\bin` with a count has data: an escaped backslash, another word, no count or
    /// a negative one fold as plain text.
    func testOnlyARealBinHasData() {
        for s in ["\\\\bin4 \r\nab", "\\binx4 \r\nab", "\\bin \r\nab", "\\bin-4 \r\nab", "\\b in4 \r\nab"] {
            XCTAssertEqual(LineEnds.lfRTF(s), LineEnds.lf(s), s.debugDescription)
        }
    }

    /// The data is not read as RTF: a `\bin` inside it is data, and the count is the outer one.
    func testDataIsNotReadAsRTF() {
        XCTAssertEqual(LineEnds.lfRTF("\\bin6 \\bin2 \r\n"), "\\bin6 \\bin2 \n")
        XCTAssertEqual(LineEnds.lfRTF("\\bin8 \\bin2 \r\nx\r\n"), "\\bin7 \\bin2 \nx\n")
    }

    /// A count past the end of the text takes the rest, as the reader does.
    func testCountPastTheEnd() {
        XCTAssertEqual(LineEnds.lfRTF("\\bin99 a\r\nb"), "\\bin3 a\nb")
    }

    func testTextWithNoCRIsUnchanged() {
        for s in ["", "{\\rtf1 a\\bin3 xyz b}", "a\nb", "\\bin2 \n\n"] {
            XCTAssertEqual(LineEnds.lfRTF(s), s)
        }
    }

    /// The point of the count: the RTF reader reads the folded file as it reads the file as
    /// written (it skips raw line ends outside the data), while plain `lf` makes it skip past
    /// the data.
    func testTheReaderReadsTheFoldedFileAsWritten() {
        for s in [
            "{\\rtf1 x\\bin6 ab\r\ncd\(Self.escapedKey)\\par}",
            "{\\rtf1 {\\*\\blob\\bin4 \r\n\r\n}\(Self.escapedKey)\\par}",
            "{\\rtf1\r\n\\bin5 a\r\nbcafter\\par\r\n}",
        ] {
            XCTAssertEqual(MarkupDecode.rtfText(LineEnds.lfRTF(s)), MarkupDecode.rtfText(s), s.debugDescription)
            XCTAssertNotEqual(MarkupDecode.rtfText(LineEnds.lf(s)), MarkupDecode.rtfText(s), "the CHE-843 overrun: \(s.debugDescription)")
        }
    }

    /// A CR that ends the data and the LF after it are one line end, as `lf` reads them (Fable
    /// review): the plain-text pass must not see an extra line break there.
    func testCRLFAcrossTheDataEnd() {
        XCTAssertEqual(LineEnds.lfRTF("\\bin5 a\r\nb\r\ncreds"), "\\bin4 a\nb\ncreds")
        XCTAssertEqual(LineEnds.lfRTF("\\bin3 ab\r\ncreds"), "\\bin3 ab\ncreds")
    }

    /// Counts: leading zeros, a count that loses a digit, the ten-million cap, and `\bin0`.
    func testCountForms() {
        XCTAssertEqual(LineEnds.lfRTF("\\bin004 a\r\nb}"), "\\bin3 a\nb}")
        XCTAssertEqual(LineEnds.lfRTF("\\bin10 abcd\r\nefgh}"), "\\bin9 abcd\nefgh}")
        XCTAssertEqual(LineEnds.lfRTF("\\bin123456789 a\r\nb"), "\\bin3 a\nb")
        XCTAssertEqual(LineEnds.lfRTF("\\bin0 \r\nx"), LineEnds.lf("\\bin0 \r\nx"))
    }

    /// A `\bin` the reader skips as one `\uN` fallback character takes its data with it, and the
    /// rewritten count keeps that skip on the data.
    func testBinAsAFallbackCharacter() {
        let s = "{\\rtf1 \\u65\\bin4 a\r\nbKIA}"
        XCTAssertEqual(MarkupDecode.rtfText(LineEnds.lfRTF(s)), MarkupDecode.rtfText(s))
    }

    /// Seeded: `lfRTF` is `lf` with some `\bin` counts rewritten, and nothing else.
    func testOnlyTheCountsDifferFromLF() {
        let parts = ["\\bin", "\\bin2 ", "\\bin3", "\\bin10 ", "\\bin-2 ", "\r", "\n", "\r\n", "a", " ", "\\\\",
                     "\\'0d", "{", "}", "\\u65", "9", "0", "\\par"]
        var state: UInt64 = 0xC4E2_8843
        func next(_ n: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(n))
        }
        func counts(_ s: String) -> String {
            s.replacingOccurrences(of: #"\\bin-?[0-9]*"#, with: "\\\\bin", options: .regularExpression)
        }
        for n in 0..<5_000 {
            var s = ""
            for _ in 0..<next(30) { s += parts[next(parts.count)] }
            XCTAssertEqual(counts(LineEnds.lfRTF(s)), counts(LineEnds.lf(s)), "#\(n): \(s.debugDescription)")
        }
    }

    // MARK: - redaction

    /// The card's leak: an escaped key right after `\bin` data with a CRLF in it is masked.
    func testEscapedKeyAfterBinaryDataWithCRLFIsMasked() {
        let raw = "{\\rtf1 x \\bin6 ab\r\ncd\(Self.escapedKey)\\par}"
        // Before: plain `lf` lost the backslash of the escape, and the key showed.
        let before = Redactor().redactMarkup(LineEnds.lf(raw), format: .rtf).text
        XCTAssertTrue(before.contains(Self.tail), before)
        let r = Redactor().redactMarkup(LineEnds.lfRTF(raw), format: .rtf)
        XCTAssertFalse(r.text.contains(Self.tail), r.text)
        XCTAssertFalse(r.text.contains("ODNN7"), r.text)
        XCTAssertEqual(r.report.counts["AWS_KEY"], 1, r.text)
    }
}
