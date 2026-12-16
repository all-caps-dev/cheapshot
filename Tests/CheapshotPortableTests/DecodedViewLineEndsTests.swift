// Swift. CHE-841: CHE-806 folds CRLF and lone CR to LF in the source before redaction, but a
// markup reference (`&#13;`, `&#xD;`, `&amp;#13;`) or an RTF escape (`\'0d`, `\u13`) writes a CR
// only in the decoded views, after that fold, so a custom rule written with a bare `\n` missed
// the view. The views now fold their line ends the same way. Portable, so it runs on Windows
// and Linux too (scripts/check-redaction-tests.sh).
//
// The fake values are built from parts with the GoldenTests join marker; none is a credential.
import XCTest
@testable import CheapshotPortable

final class DecodedViewLineEndsTests: XCTestCase {
    static let hex = GoldenTests.assemble("b1946ac924" + GoldenTests.joinMarker + "92d2347f2a")
    static let mark = MarkupDecode.viewBreak

    func credsRedactor() throws -> Redactor {
        let list = [["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]]
        return Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: list)))
    }

    // MARK: - markup views

    func testMarkupReferencesToCRReadAsLF() {
        for (src, want) in [
            ("a&#13;b", "a\nb"), ("a&#xD;b", "a\nb"), ("a&#13b", "a\nb"), ("a&amp;#13;b", "a\nb"),
            ("a&amp;amp;#13;b", "a\nb"), ("a&#13;&#10;b", "a\nb"), ("a&#13;\nb", "a\nb"),
            ("a&#13;&#13;b", "a\n\nb"), ("a&#10;&#13;b", "a\n\nb"),
        ] {
            XCTAssertEqual(MarkupDecode.decodedSource(src), want, src)
            XCTAssertEqual(MarkupDecode.renderedText(src), want, src)
        }
    }

    /// An inline tag or comment between the CR and the LF goes with nothing in its place, so
    /// they are one line end; a block tag is a mark when separated, so the joined view (the marks
    /// taken out) keeps two. In an attribute value that holds markup, the same.
    func testTagsBetweenCRAndLF() {
        XCTAssertEqual(MarkupDecode.renderedText("<p>a&#13;<b></b>&#10;b</p>"), "a\nb")
        XCTAssertEqual(MarkupDecode.renderedText("<p>a&#13;<!-- x -->&#10;b</p>"), "a\nb")
        let separated = MarkupDecode.renderedText("a&#13;<div></div>&#10;b", separated: true, breakMark: Self.mark)
        XCTAssertEqual(separated.replacingOccurrences(of: Self.mark, with: ""), "a\n\nb")
        XCTAssertFalse(MarkupDecode.renderedText("<a title=\"<b>x&#13;</b>&#10;y\">z</a>").unicodeScalars.contains("\r"))
    }

    /// The rendered view folds once, whole: a CR at the end of a quoted value and the line break
    /// the next value starts on are one CRLF, so they read as one line end.
    func testRenderedViewIsFoldedWhole() {
        let src = "<a title=\"<b>x</b>&#13;\" alt=\"<i>y</i>\">z</a>"
        XCTAssertEqual(MarkupDecode.renderedText(src), "z\nx\ny")
        XCTAssertFalse(MarkupDecode.renderedText(src).unicodeScalars.contains("\r"))
    }

    func testMarkupWithNoCRIsUnchanged() {
        for src in ["<p>a\nb</p>", "a&amp;b", "<div>x</div>\n<p>y</p>"] {
            XCTAssertFalse(MarkupDecode.renderedText(src).contains("\r"))
            XCTAssertEqual(MarkupDecode.decodedSource(src), MarkupDecode.decodeReferencesToFixedPoint(src, keepMarkup: true))
        }
    }

    // MARK: - RTF views

    func testRTFEscapesToCRReadAsLF() {
        for (src, want) in [
            ("{\\rtf1 a\\'0db}", "a\nb"), ("{\\rtf1 a\\'0d\\'0ab}", "a\nb"), ("{\\rtf1 a\\u13?b}", "a\nb"),
            ("{\\rtf1 a\\u13?\\u10?b}", "a\nb"), ("{\\rtf1 a\\'0d\\'0d\\'0ab}", "a\n\nb"),
            ("{\\rtf1 a\\'0d{\\b \\'0a}b}", "a\nb"),
        ] {
            XCTAssertEqual(MarkupDecode.rtfText(src), want, src)
        }
    }

    /// A break, a tab or a character a control word writes ends the CR's pair, so the LF after
    /// it is a line end of its own and nothing is glued onto the line before it.
    func testControlWordTextEndsTheCRPair() {
        XCTAssertEqual(MarkupDecode.rtfText("{\\rtf1 a\\'0d\\par b}"), "a\n\nb")
        XCTAssertEqual(MarkupDecode.rtfText("{\\rtf1 a\\'0d\\bullet\\'0ab}"), "a\n\u{2022}\nb")
        XCTAssertEqual(MarkupDecode.rtfText("{\\rtf1 a\\'0d\\tab\\'0ab}"), "a\n\t\nb")
    }

    /// Marks do not end the pair, so the joined view is still the separated one with its marks
    /// taken out.
    func testSeparatedViewMinusMarksIsTheJoinedView() {
        for src in ["{\\rtf1 a\\'0d{\\*\\x y}\\'0ab}", "{\\rtf1 a\\'0d{\\footer }\\'0ab}", "{\\rtf1 a\\'0d{\\b \\'0a}b}"] {
            let separated = MarkupDecode.rtfText(src, separated: true, breakMark: Self.mark)
            XCTAssertEqual(separated.replacingOccurrences(of: Self.mark, with: ""), MarkupDecode.rtfText(src), src)
        }
    }

    /// The \uN fallback group check counts characters as written: a group with a CR and an LF in
    /// it shows two, so it is not taken as the one fallback character and its text stays, as on
    /// main, instead of gluing the key's start onto the rest (`AKIA`).
    func testFallbackGroupWithCRLFIsNotOneCharacter() {
        XCTAssertEqual(MarkupDecode.rtfText("{\\rtf1 \\u65{\\'0d\\'0a}KIA}"), "A\nKIA")
    }

    // MARK: - redaction

    /// The card's case and its spellings: a bare-`\n` rule matches the decoded view.
    func testBareLFRuleMatchesADecodedCR() throws {
        let r = try credsRedactor()
        for (src, format) in [
            ("<page>creds-begin&amp;#13;\n\(Self.hex)</page>", MarkupDecode.Format.markup),
            ("<p>creds-begin&#13;\(Self.hex)</p>", .markup),
            ("<p>creds-begin&#xD;&#10;\(Self.hex)</p>", .markup),
            ("<p>creds-begin&#13;<b></b>&#10;\(Self.hex)</p>", .markup),
            ("{\\rtf1 creds-begin\\'0d\\'0a\(Self.hex)\\par}", .rtf),
            ("{\\rtf1 creds-begin\\'0d\(Self.hex)\\par}", .rtf),
            ("{\\rtf1 creds-begin\\u13?\\u10?\(Self.hex)\\par}", .rtf),
        ] {
            let out = r.redactMarkup(src, format: format)
            XCTAssertFalse(out.text.contains(Self.hex), "\(src.debugDescription) -> \(out.text.debugDescription)")
            XCTAssertGreaterThanOrEqual(out.report.counts["MYCREDS"] ?? 0, 1, src.debugDescription)
        }
    }

    func redactor(_ pattern: String) throws -> Redactor {
        let list = [["name": "CREDS", "pattern": pattern]]
        return Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: list)))
    }

    /// The folded reading is used only where it hides all that the reading with the CR kept hides
    /// (Fable review of CHE-841): a CR in a bookmark paired with an LF after it, a CR and LF on
    /// either side of a block tag or `\par`, a split view whose piece holds the CR, and a built-in
    /// bounded by `[^\n]` each show a value main's reading masked once folded, so main's stands.
    func testNeverShowsWhatTheUnfoldedReadingHid() throws {
        let key = "AKIA" + GoldenTests.assemble("IOSF" + GoldenTests.joinMarker + "ODNN7EXAMPLE")
        let digits = GoldenTests.assemble("40213" + GoldenTests.joinMarker + "877120")
        let lf = #"creds-begin\n[0-9a-f]{20}"#, crlf = #"creds-begin\r?\n[0-9a-f]{20}"#
        let space = #"\bcreds-begin\s[0-9a-f]{20}"#
        let short = GoldenTests.assemble("ab!c" + GoldenTests.joinMarker + "d!ef")
        let cases: [(String, MarkupDecode.Format, String?, String)] = [
            ("{\\rtf1 ID{\\*\\bkmkstart a\\'0d}\\'0aAKIA{\\*\\bkmkstart b}\(key.dropFirst(4))\\par}", .rtf, nil, String(key.suffix(12))),
            ("{\\rtf1 creds-begin{\\*\\bkmkstart nm\\'0d}\\'0a\(Self.hex)\\par}", .rtf, lf, Self.hex),
            ("<p>creds-begin&#13;<b></b>&#10;\(Self.hex)</p><p>&#65;\(key.dropFirst())</p>", .markup, crlf, Self.hex),
            ("<p>AK<b></b>\(key.dropFirst(2))</p><span>ID</span>creds-<b></b>begin&#13;\(Self.hex)", .markup, space, Self.hex),
            ("<p>creds-begin&#13;<div></div>&#10;\(Self.hex)</p>", .markup, crlf, Self.hex),
            ("{\\rtf1 creds-begin\\'0d\\par \(Self.hex)}", .rtf, crlf, Self.hex),
            ("{\\rtf1 creds-begin\\'0d{\\*\\bkmkstart nm}\\'0a\(Self.hex)\\par}", .rtf, crlf, Self.hex),
            ("<p>account:&#13;\(digits)</p>", .markup, nil, digits),
            ("{\\rtf1 account:\\'0d\(digits)\\par}", .rtf, nil, digits),
            ("<p>&amp;#65;\(key.dropFirst())</p><p>account:&amp;amp;amp;amp;#13;\(digits)</p>", .markup, nil, digits),
            ("<p>creds-begin&amp;amp;amp;amp;#13;<div></div>&#10;\(Self.hex)</p><p>&#65;\(key.dropFirst())</p>", .markup, crlf, Self.hex),
            ("<pre>docker login -u bob&#13; -p \(short)</pre>", .markup, nil, short),
        ]
        for (src, format, pattern, secret) in cases {
            let r = try pattern.map(redactor) ?? Redactor()
            let main = MarkupDecode.$foldsLineEnds.withValue(false) { r.redactMarkup(src, format: format) }
            XCTAssertFalse(main.text.contains(secret), "main shows it: \(src.debugDescription) -> \(main.text.debugDescription)")
            let out = r.redactMarkup(src, format: format)
            XCTAssertFalse(out.text.contains(secret), "\(src.debugDescription) -> \(out.text.debugDescription)")
        }
    }

    /// The witness: main's reading runs beside the folded one only when a view folded a CR, also
    /// one a source-pass mask or a decode past the input's own fixed point brings out.
    func testFoldWitness() {
        func fires(_ src: String, _ format: MarkupDecode.Format) -> Bool {
            let w = MarkupDecode.FoldWitness()
            _ = MarkupDecode.$foldWitness.withValue(w) {
                format == .rtf ? MarkupDecode.rtfText(src) : MarkupDecode.renderedText(src)
            }
            return w.folded
        }
        XCTAssertTrue(fires("<p>a&#13;b</p>", .markup))
        XCTAssertTrue(fires("{\\rtf1 a\\'0Db\\par}", .rtf))
        XCTAssertFalse(fires("<p>a&#10;b</p>", .markup))
        XCTAssertFalse(fires("{\\rtf1 a\\'0ab\\par}", .rtf))
        let w = MarkupDecode.FoldWitness()
        XCTAssertEqual(MarkupDecode.$foldWitness.withValue(w) { MarkupDecode.$foldsLineEnds.withValue(false) {
            MarkupDecode.renderedText("a&#13;b") } }, "a\rb")
        XCTAssertFalse(w.folded)
    }

    /// `onlyMasksMore`: the folded output passes only where it differs from main's by masks.
    func testOnlyMasksMore() {
        XCTAssertTrue(Redactor.onlyMasksMore("a\n[CREDS] b", than: "a\nxyz b"))
        XCTAssertTrue(Redactor.onlyMasksMore("a [X] b", than: "a [X] b"))
        XCTAssertFalse(Redactor.onlyMasksMore("pw ab!cd!ef", than: "pw [SECRET]"))
        XCTAssertFalse(Redactor.onlyMasksMore("account:\n40213877120", than: "account:\n[BANK_ACCT]"))
    }

    /// Neon review: a file where main masked something in the source pass, and whose output is
    /// a decoded view (`&lt;` read as `<`), still takes the folded reading's mask.
    func testFoldedReadingKeptBesideAnotherSecret() throws {
        let r = try credsRedactor()
        let pw = GoldenTests.assemble("hunt" + GoldenTests.joinMarker + "er22zq")
        for (src, format) in [
            ("<p>a &lt; b</p><p>creds-begin&#13;\(Self.hex)</p><p>password: \(pw)</p>", MarkupDecode.Format.markup),
            ("{\\rtf1 caf\\'e9\\par creds-begin\\'0d\(Self.hex)\\par password: \(pw)\\par}", .rtf),
        ] {
            let out = r.redactMarkup(src, format: format).text
            XCTAssertFalse(out.contains(Self.hex), "\(src.debugDescription) -> \(out.debugDescription)")
            XCTAssertFalse(out.contains(pw), out)
        }
    }

    /// A built-in key next to a decoded CR is still masked.
    func testBuiltInKeyBesideADecodedCRStaysMasked() {
        let body = GoldenTests.assemble("ODNN7" + GoldenTests.joinMarker + "EXAMPLE")
        for (src, format) in [
            ("<p>x&#13;\nAKIA&#73;OSF\(body)</p>", MarkupDecode.Format.markup),
            ("{\\rtf1 x\\'0d\\'0aAKIA\\'49OSF\(body)\\par}", .rtf),
        ] {
            let out = Redactor().redactMarkup(src, format: format)
            XCTAssertFalse(out.text.contains(body), out.text)
            XCTAssertEqual(out.report.counts["AWS_KEY"], 1, out.text)
        }
    }
}
