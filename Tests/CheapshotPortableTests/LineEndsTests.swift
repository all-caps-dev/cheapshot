import XCTest
@testable import CheapshotPortable

/// CHE-806: `LineEnds.lf` turns every CRLF and every lone CR into LF before text is redacted, so a
/// custom rule written with a bare `\n` matches a file saved on Windows (CRLF) or classic Mac OS
/// (CR). It must never drop or change any other scalar: a slip there would hide text from every
/// rule. Runs on the Windows and Linux jobs too, through the redaction floor.
final class LineEndsTests: XCTestCase {
    func testCRLFBecomesLF() {
        XCTAssertEqual(LineEnds.lf("a\r\nb\r\nc"), "a\nb\nc")
        XCTAssertEqual(LineEnds.lf("a\r\n"), "a\n")
        XCTAssertEqual(LineEnds.lf("\r\na"), "\na")
    }

    func testLoneCRBecomesLF() {
        XCTAssertEqual(LineEnds.lf("a\rb\rc"), "a\nb\nc")
        XCTAssertEqual(LineEnds.lf("a\r"), "a\n")
    }

    /// The F6 string of the plan: an LF, a CRLF and a lone CR in one text.
    func testMixedLineEnds() {
        let hex = "b1946ac924" + "92d2347f2a"
        XCTAssertEqual(LineEnds.lf("creds-begin\n\(hex)\r\nnext\rlast"), "creds-begin\n\(hex)\nnext\nlast")
    }

    /// A CR right before a CRLF is a line end of its own: two breaks, not one.
    func testCRThenCRLF() {
        XCTAssertEqual(LineEnds.lf("a\r\r\nb"), "a\n\nb")
        XCTAssertEqual(LineEnds.lf("a\n\rb"), "a\n\nb", "LF then CR is two breaks too")
    }

    func testOnlyCRsAndEmpty() {
        XCTAssertEqual(LineEnds.lf(""), "")
        XCTAssertEqual(LineEnds.lf("\r"), "\n")
        XCTAssertEqual(LineEnds.lf("\r\r\r"), "\n\n\n")
        XCTAssertEqual(LineEnds.lf("\r\n\r\n"), "\n\n")
    }

    /// Text with no CR comes back as it went in, scalar for scalar: other line-ish separators
    /// (U+2028, U+0085) are not this change's business, and a combining mark, an emoji and NUL
    /// stay where they were.
    func testNoCRReturnsTheInputUnchanged() {
        for s in ["", "plain", "a\nb\n", "\u{1F511} key", "e\u{301}", "a\u{2028}b", "a\u{0085}b", "a\u{0}b",
                  "tab\there\u{0B}vt\u{0C}ff"] {
            let out = LineEnds.lf(s)
            XCTAssertEqual(Array(out.unicodeScalars), Array(s.unicodeScalars), s.debugDescription)
        }
    }

    /// The scalars on either side of a CR are kept as they are, even where the CR shares a
    /// Character with them ("\r\n" is one Character, and so is a CR followed by a combining mark).
    func testScalarsBesideCRAreKept() {
        let cases: [(String, String)] = [
            ("e\u{301}\r\n", "e\u{301}\n"),
            ("\r\u{301}x", "\n\u{301}x"),
            ("\u{1F511}\r\nb", "\u{1F511}\nb"),
        ]
        for (input, want) in cases {
            XCTAssertEqual(Array(LineEnds.lf(input).unicodeScalars), Array(want.unicodeScalars), input.debugDescription)
        }
    }
}
