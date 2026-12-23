// Swift. CHE-838: a value after a destination group the body does not show (a footer, header,
// font table and the like) between a key and that value. Portable, so it runs on Windows and
// Linux too (scripts/check-redaction-tests.sh).
//
// The fake value is built from parts with the GoldenTests join marker, so no whole
// secret-shaped string sits in the file; none is a credential.
import XCTest
@testable import CheapshotPortable

final class RTFSkippedGroupJoinTests: XCTestCase {
    private static let m = GoldenTests.joinMarker
    /// The value, and two pieces of it that must not show either.
    static let value = GoldenTests.assemble("hunt" + m + "er22zq")
    static let pieces = [value, "hunt", "er22zq"]

    /// `src` through the RTF redaction shows no piece of the value.
    func assertValueMasked(_ src: String, file: StaticString = #filePath, line: UInt = #line) {
        let r = Redactor().redactMarkup(src, format: .rtf)
        for p in Self.pieces {
            XCTAssertFalse(r.text.contains(p), "leaks \(p): \(src) -> \(r.text)", file: file, line: line)
        }
    }

    /// Main's reading alone (no syntax restore, no body view), with its own ledger.
    static func mainReading(_ src: String) -> String {
        var run = Redactor()
        run.ledger = Redactor.PlaceholderLedger(input: src, format: .rtf, variants: false)
        return run.redactRTFReading(src, variants: false, faithful: false).text
    }

    /// `password:`, then `group`, then the value, in a one-paragraph file.
    func file(_ group: String, before: String = "password:") -> String {
        "{\\rtf1\\ansi \(before)\(group)\(Self.value)\\par}"
    }

    // MARK: - the card's leak and empty groups

    /// The card: `{\rtf1\ansi password:{\footer }<value>\par}` read as `password:[SECRET] }<value>`.
    func testValueAfterAnEmptyFooterIsMasked() {
        assertValueMasked(file("{\\footer }"))
    }

    func testValueAfterEveryEmptySkippedDestinationIsMasked() {
        for group in [
            "{\\footer}", "{\\header }", "{\\footnote }", "{\\fonttbl }", "{\\colortbl ;}", "{\\info }",
            "{\\info{\\author }}", "{\\pict }", "{\\*\\generator }", "{\\*\\bkmkstart a}",
            "{\\*\\bkmkstart a}{\\*\\bkmkend a}", "{\\*\\annotation }", "{\\*\\fldinst }",
        ] {
            assertValueMasked(file(group))
        }
    }

    /// Word's header, footer and separator words (CHE-498), empty.
    func testValueAfterAnEmptyWordVariantGroupIsMasked() {
        for word in MarkupDecode.wordVariantDestinations.sorted() {
            assertValueMasked(file("{\\\(word) }"))
        }
    }

    // MARK: - groups with text

    /// The group's own text must not glue onto the key and take the mask from the value.
    func testValueAfterASkippedGroupWithTextIsMasked() {
        for group in [
            "{\\footer page 1}", "{\\header Confidential draft}", "{\\footnote see below}",
            "{\\fonttbl{\\f0 Arial;}}", "{\\info{\\author Jo}{\\title Plan}}", "{\\*\\generator Riched20 10.0}",
        ] {
            assertValueMasked(file(group))
        }
    }

    /// A field: the instruction is skipped, the result shows, and the value is the result.
    func testValueInAFieldResultIsMasked() {
        assertValueMasked("{\\rtf1\\ansi password:{\\field{\\*\\fldinst }{\\fldrslt \(Self.value)}}\\par}")
    }

    // MARK: - nesting

    func testValueAfterNestedSkippedGroupsIsMasked() {
        for group in [
            "{\\footer {\\b a}{\\i b}}", "{\\footer {\\header {\\b x}}}", "{\\b {\\footer x}}",
            "{\\footer }{\\header }", "{\\footer a}{\\header b}", "{\\*\\bkmkstart a}{\\footer }{\\*\\bkmkend a}",
            "{\\footer {\\*\\bkmkstart a}}",
        ] {
            assertValueMasked(file(group))
        }
    }

    // MARK: - formatting the source pass read as the value

    /// The plain-text source pass took the control words after the key as its value; the views
    /// must still read the value that follows them.
    func testValueAfterFormattingWordsIsMasked() {
        assertValueMasked(file("\\plain "))
        assertValueMasked("{\\rtf1\\ansi password:{\\rtlch\\fcs1 \\af0 \(Self.value)}\\par}")
        assertValueMasked("{\\rtf1\\ansi password:\\b0\\i0 \(Self.value)\\par}")
    }

    /// The value itself split by a group: formatting, and a skipped destination.
    func testValueSplitByAGroupIsMasked() {
        let (a, b) = ("hunt", "er22zq")
        assertValueMasked("{\\rtf1\\ansi password:\(a){\\b \(b)}\\par}")
        assertValueMasked("{\\rtf1\\ansi password:\(a){\\footer }\(b)\\par}")
        assertValueMasked("{\\rtf1\\ansi password:{\\footer }\(a){\\b \(b)}\\par}")
    }

    // MARK: - space after the group (Fable review, finding 3)

    /// The source pass's mask on syntax alone (`{\footer`) is left out of the views' text, so a
    /// value with a space before it is read as the key's value, not as text after a placeholder.
    func testValueAfterASpaceAfterTheGroupIsMasked() {
        assertValueMasked(file("{\\footer } "))
        assertValueMasked(file(" {\\footer page 1} ", before: "password:"))
        assertValueMasked("{\\rtf1\\ansi password:{\\rtlch\\fcs1 \\af0  \(Self.value)}\\par}")
        // A control word right before `\\`, `{` or `}` needs no space to end it, so the syntax
        // written back is the stretch itself and the syntax-only mask is left out (Fable re-check).
        for group in ["{\\footer}", "{\\header}", "{\\fonttbl}", "{\\footer\\pard }", "\\plain\\f0 ", "\\b0\\i0 "] {
            assertValueMasked("{\\rtf1\\ansi password:\(group) \(Self.value)\\par}")
        }
    }

    // MARK: - never less than main (Fable review, findings 1 and 2)

    static let k1 = GoldenTests.assemble("AKIA" + m + "IOSF"), k2 = GoldenTests.assemble("ODNN7" + m + "EXAMPLE")

    /// A key split by an anchor beside a skipped group: main masked it whole in a later view, so
    /// the body view must not mask its first half and strand the rest.
    func testKeySplitByAnAnchorBesideASkippedGroupStaysMasked() {
        for src in [
            "{\\rtf1 password: {\\footnote see below. }\(Self.k1){\\*\\atrfstart 1}\(Self.k2){\\*\\atrfend 1}\\par}",
            "{\\rtf1 password:{\\footer page 1 }\(Self.k1){\\*\\bkmkstart a}\(Self.k2)\\par}",
        ] {
            XCTAssertFalse(Self.mainReading(src).contains(Self.k2), "main should mask it: \(src)")
            let out = Redactor().redactMarkup(src, format: .rtf).text
            XCTAssertFalse(out.contains(Self.k2), "\(src) -> \(out)")
        }
        assertValueMasked(file("{\\footer page 1}{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}"))
    }

    /// Seeded fuzz: whatever piece main's reading hides, the result hides too. The guard in
    /// `redactRTF` keeps main's output whenever the new reading would show a word main's hid.
    ///
    /// Two results are checked, each against its own main reading. A file where a late
    /// reading (``AddedReadings``) hit is read twice: with the late readings, and as before
    /// they existed. The reading with them is checked against main's reading with them; the
    /// final result, which is one of the two, is checked against main's reading without them,
    /// since that is the reading it falls back to (seed 556 does: its late hit changes which
    /// view prints).
    func testNeverShowsAPieceMainHid() {
        let parts = [
            "{\\footer ", "{\\header page 1}", "{\\footnote see below. }", "}", "{", "{\\*\\bkmkstart a}",
            "{\\*\\atrfstart 1}", "{\\*\\atrfend 1}", "{\\fonttbl{\\f0 Arial;}}", "{\\b ", "\\plain ",
            "{\\rtlch\\fcs1 \\af0 ", "\\pin0 ", "\\par ", " ", "\n", "password:", "apikey=q", "Cookie: d=",
            "token=", "ID", Self.k1, Self.k2, "hunt", "er22zq", "Zx9q" + "LmW4", "x!9$", "kQ" + "#2",
        ]
        let watched = ["er22zq", Self.k2, "Zx9q" + "LmW4", "kQ" + "#2"]
        var state: UInt64 = 0xC4E2_8838
        func next(_ n: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(n))
        }
        for n in 0..<600 {
            var src = "{\\rtf1 "
            for _ in 0..<(4 + next(16)) { src += parts[next(parts.count)] }
            src += "\\par}"
            let main = Self.mainReading(src)
            var withLate = Redactor()
            withLate.ledger = Redactor.PlaceholderLedger(input: src, format: .rtf)
            let late = withLate.redactMarkup(src, format: .rtf).text
            for p in watched where !main.contains(p) {
                XCTAssertFalse(late.contains(p), "#\(n) shows \(p) that main hid: \(src.debugDescription) -> \(late.debugDescription)")
            }
            let mainBefore = AddedReadings.$off.withValue(true) { Self.mainReading(src) }
            let out = Redactor().redactMarkup(src, format: .rtf).text
            for p in watched where !mainBefore.contains(p) {
                XCTAssertFalse(out.contains(p), "#\(n) shows \(p) that main hid: \(src.debugDescription) -> \(out.debugDescription)")
            }
        }
    }

    /// Fable re-check of the guard: the variant flow gates on main's plain reading, and the guard
    /// counts every word, so a value of short runs main hid stays hidden.
    func testGuardHoldsForVariantsAndShortRuns() {
        let header = GoldenTests.assemble("I44QH8DG" + Self.m + "BEXAMPLE")
        let variant = "{\\rtf1 {\\headerr AK{\\b IA}\(header)}x\\par a \(Self.k1){\\footer page 1}\(Self.k2)\\par}"
        XCTAssertFalse(Redactor().redactMarkup(variant, format: .rtf).text.contains(header))
        let short = "{\\rtf1 {\\footer password: }token:{\\footer password: }x!9$\n{\\headerf x}kQ#2\\par}"
        let out = Redactor().redactMarkup(short, format: .rtf).text
        XCTAssertFalse(out.contains("kQ#2"), out)
        XCTAssertFalse(out.contains("x!9$"), out)
        // Neon review: the short value's words also stand elsewhere in the file.
        let page = Redactor().redactMarkup(short.replacingOccurrences(of: "{\\rtf1 ", with: "{\\rtf1 page 9 "), format: .rtf).text
        XCTAssertFalse(page.contains("kQ#2"), page)
        XCTAssertFalse(page.contains("x!9$"), page)
        // Neon review: a body mask across a mark keeps the reader views, so a key split in a
        // footnote is masked too.
        let body = "{\\rtf1 a{\\footer \(Self.value)}password:\\par {\\footnote \(Self.k1.prefix(4)){\\b \(Self.k1.dropFirst(4))}\(Self.k2)}\\par}"
        XCTAssertFalse(Redactor().redactMarkup(body, format: .rtf).text.contains(Self.k2))
    }

    // MARK: - no regression

    /// A key and value inside the footer still mask, as before.
    func testValueInsideAFooterStillMasks() {
        assertValueMasked("{\\rtf1\\ansi {\\footer password: \(Self.value)}\\par}")
        assertValueMasked("{\\rtf1\\ansi {\\footer password:{\\b  \(Self.value)}}\\par}")
    }

    /// A file the source pass masks with no RTF syntax in the mask comes out as before, byte
    /// for byte; a file with nothing to mask is unchanged.
    func testFilesWithNoSwallowedSyntaxAreUnchanged() {
        let plain = "{\\rtf1\\ansi{\\fonttbl{\\f0 Arial;}}{\\colortbl;\\red0\\green0\\blue0;}\\f0 Hello world\\par}"
        XCTAssertEqual(Redactor().redactMarkup(plain, format: .rtf).text, plain)
        let src = "{\\rtf1\\ansi{\\fonttbl{\\f0 Arial;}}\\f0 password: \(Self.value)\\par}"
        let r = Redactor().redactMarkup(src, format: .rtf)
        XCTAssertEqual(r.text, Redactor().redact(src).text)
        XCTAssertFalse(r.text.contains(Self.value), r.text)
    }

    // MARK: - the pieces

    /// The syntax a mask swallowed is written back after the mask; text it swallowed is not.
    func testKeepingSyntaxWritesTheSwallowedSyntaxBack() {
        let input = "password:{\\footer }x"
        // A mask on syntax alone is left out: the views read the group and the value after it.
        XCTAssertEqual(MarkupDecode.rtfKeepingSyntax(input, sourcePass: "password:[SECRET] }x"),
                       "password:{\\footer }x")
        // A mask that covered text too stays, with the syntax after it.
        XCTAssertEqual(MarkupDecode.rtfKeepingSyntax("password:ab{\\footer }x", sourcePass: "password:[SECRET] }x"),
                       "password:[SECRET]{\\footer }x")
        // Text, escapes, characters and breaks the mask covered stay covered.
        XCTAssertEqual(MarkupDecode.rtfSyntax(Array("ab\\'41\\u66?\\par\\tab\\{\\b0 c}".unicodeScalars), in: 0..<27),
                       Array("\\b0 }".unicodeScalars))
        // A negative \bin count has no data, as the reader reads it: the brace after it stays syntax.
        let negative = Array("\\bin-4 ab}".unicodeScalars)
        XCTAssertEqual(MarkupDecode.rtfSyntax(negative, in: 0..<negative.count).last, "}")
        // A positive count skips its data, braces included.
        let positive = Array("\\bin3 a}b".unicodeScalars)
        XCTAssertFalse(MarkupDecode.rtfSyntax(positive, in: 0..<positive.count).contains("}"))
        // A mask with no syntax in it changes nothing.
        XCTAssertNil(MarkupDecode.rtfKeepingSyntax("password: abcdef", sourcePass: "password: [SECRET]"))
        XCTAssertNil(MarkupDecode.rtfKeepingSyntax("abc", sourcePass: "abc"))
    }

    /// A run main hid is not shown again, even where main shows it elsewhere: the set checks
    /// pass it, this one does not (Claude bot reviews of #365). It asks whether, not where.
    func testShowsNoHiddenRunRejectsWhatMainHid() {
        let v = Self.value
        let source = "{\\rtf1 password:{\\footer \(v)} note \(v)}"
        let main = "{\\rtf1 password:{\\footer [SECRET]} note \(v)}"
        // The value main hid beside the key shows again, glued or whole: rejected.
        XCTAssertFalse(Redactor.showsNoHiddenRun("{\\rtf1 password: note \(v) {\\footer \(v)}}", source: source, redacted: main))
        XCTAssertFalse(Redactor.showsNoHiddenRun("password:\(v)", source: source, redacted: main))
        // Main's own output, or one that masks it too, passes.
        XCTAssertTrue(Redactor.showsNoHiddenRun("{\\rtf1 password: [SECRET] note [SECRET]}", source: source, redacted: main))
        XCTAssertTrue(Redactor.showsNoHiddenRun("anything", source: source, redacted: source))
        // A piece of a hidden run beside a mask over the rest is rejected too.
        let partSource = "{\\rtf1 password: secretABC123 note 1234}"
        let partMain = "{\\rtf1 password: [SECRET] note 1234}"
        XCTAssertFalse(Redactor.showsNoHiddenRun("{\\rtf1 password: [SECRET]C123 note 1234}", source: partSource, redacted: partMain))
        XCTAssertTrue(Redactor.showsNoHiddenRun(partMain, source: partSource, redacted: partMain))
        // A short hidden run inside a longer word is not a match.
        XCTAssertTrue(Redactor.showsNoHiddenRun("pin 1234", source: "pin 12", redacted: "pin [PIN]"))
    }

    /// `skipped`: outermost destinations that open mid-line, not anchors or comments, and not
    /// one that opens a line.
    func testSkippedListsMidLineDestinationsOnly() {
        let mark = MarkupDecode.viewBreak
        func skipped(_ s: String) -> [[Int]] {
            MarkupDecode.rtfView(s, separated: true, breakMark: mark).skipped.map { [$0.open, $0.close] }
        }
        XCTAssertEqual(skipped("{\\rtf1 a{\\footer x}b}"), [[0, 1]])
        XCTAssertEqual(skipped("{\\rtf1 a{\\footer {\\b x}}b}"), [[0, 3]])
        XCTAssertEqual(skipped("{\\rtf1 a{\\footer x}{\\header y}b}"), [[0, 1], [2, 3]])
        XCTAssertEqual(skipped("{\\rtf1 a\\par {\\footer x}b}"), [])
        XCTAssertEqual(skipped("{\\rtf1 {\\fonttbl{\\f0 Arial;}}b}"), [])
        XCTAssertEqual(skipped("{\\rtf1 a{\\*\\bkmkstart x}b}"), [])
        XCTAssertEqual(skipped("{\\rtf1 a{\\b x}b}"), [])
        XCTAssertEqual(skipped("{\\rtf1 a\\par {\\*\\bkmkstart a}{\\footer x}b}"), [])
        // An unclosed group closes nothing, so it is not listed.
        XCTAssertEqual(skipped("{\\rtf1 a{\\footer x"), [])
        XCTAssertEqual(MarkupDecode.rtfView("{\\rtf1 a{\\footer x}b}").skipped.count, 0)
    }
}
