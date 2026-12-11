// Swift. `Pipeline.bandsShow`, the text path guard's test (CHE-133, plan 2): on a banded image,
// main's unbanded output wins when a line main's redaction altered shows in the banded redacted
// text, or when the banded text lacks a line main's redaction wrote (second review S1), whitespace
// aside. Pure strings, no Vision. The page lines here are plain words, not secrets. Since Neon
// N1-2 the lines overload also checks main's altered lines spatially against the banded page; those
// tests build their secret-shaped text from pieces at runtime.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class PipelineBandsGuardTests: XCTestCase {
    func show(_ raw: [String], _ red: [String], _ banded: [String]) -> Bool {
        Pipeline.bandsShow(mainRaw: raw.joined(separator: "\n"), mainRedacted: red.joined(separator: "\n"),
                           bandedRedacted: banded.joined(separator: "\n"))
    }

    func testNothingAlteredNeverShows() {
        XCTAssertFalse(show(["a", "b"], ["a", "b"], ["a", "b", "c"]))
    }

    func testAnAlteredLineShowingVerbatimInTheBandsIsCaught() {
        // A cross-line rule redacted "key" and "value"; a band line between them broke the match.
        let raw = ["intro", "key", "value"], red = ["intro", "[R]", "[R]"]
        XCTAssertTrue(show(raw, red, ["intro", "key", "small band line", "value"]))
    }

    func testTheBandsRedactingTheSameLinesIsFine() {
        let raw = ["intro", "key", "value"], red = ["intro", "[R]", "[R]"]
        XCTAssertFalse(show(raw, red, ["intro", "[R]", "small band line", "[R]"]))
    }

    /// A rule that ate a newline: the raw and redacted pages differ in line count, so altered
    /// lines are counted as a multiset.
    func testDifferentLineCountsUseTheMultiset() {
        let raw = ["intro", "key", "value", "tail"], red = ["intro", "[R]", "tail"]
        XCTAssertTrue(show(raw, red, ["intro", "key", "band", "value", "tail"]))
        XCTAssertTrue(show(raw, red, ["intro", "[R]", "band", "value", "tail"]), "one half showing is enough")
        XCTAssertFalse(show(raw, red, ["intro", "[R]", "band", "tail"]))
    }

    /// Inside a monospace run the render indents from the run's own left edge and cell width, so
    /// a band line can move the indent of a row main altered. The guard still sees the row.
    func testAnAlteredLineWithADifferentIndentIsCaught() {
        let raw = ["```", "  key", "  value", "```"], red = ["```", "[R]", "[R]", "```"]
        XCTAssertTrue(show(raw, red, ["```", "small", "    key", "    value", "```"]))
        XCTAssertTrue(show(raw, red, ["```", "[R]", "small", "value\t", "```"]), "trailing and inner whitespace too")
        XCTAssertFalse(show(raw, red, ["```", "[R]", "small", "[R]", "```"]))
    }

    /// A line altered in one place and kept in another is still altered: a set difference would
    /// miss it, since the line is in both pages.
    func testALineAlteredOnceAndKeptOnceStillCounts() {
        let raw = ["key", "value", "middle", "key"], red = ["[R]", "middle", "key"]
        XCTAssertTrue(show(raw, red, ["key", "band", "value", "middle", "key"]))
    }

    // MARK: - Second review S1: the banded page must carry every line main's redaction wrote

    /// The two pages are separate reads, so the banded page can spell an altered line one glyph
    /// differently and not match the rule at all. No altered line shows verbatim, but the lines
    /// main's redaction wrote are missing: main's page is emitted.
    func testAOneGlyphMisreadOfBothHalvesIsCaught() {
        let raw = ["intro", "key", "value"], red = ["intro", "[R]", "[R]"]
        XCTAssertTrue(show(raw, red, ["intro", "kay", "small band line", "valve"]))
    }

    /// Main wrote two redacted lines; the banded page carries one. Counted as a multiset.
    func testEachWrittenLineMustAppearAsOftenAsMainWroteIt() {
        let raw = ["intro", "key", "value"], red = ["intro", "[R]", "[R]"]
        XCTAssertTrue(show(raw, red, ["intro", "[R]", "small band line", "valve"]))
        XCTAssertFalse(show(raw, red, ["intro", "[R]", "small", "[R]", "extra [R]"]))
    }

    /// A rule that ate a newline wrote one line for two: the banded page must carry it.
    func testTheWrittenLineOfARuleThatAteANewlineMustAppear() {
        let raw = ["intro", "key", "value", "tail"], red = ["intro", "key value [R]", "tail"]
        XCTAssertTrue(show(raw, red, ["intro", "kay", "band", "valve", "tail"]))
        XCTAssertFalse(show(raw, red, ["intro", "key  value [R]", "band", "tail"]), "whitespace aside")
    }

    // MARK: - Neon N1-2

    /// Case 2: main's raw page already held a line that reads like a placeholder. The written
    /// line is needed as often as it stands in main's whole redacted page (three times), not only
    /// as often as main changed a line into it (twice), so that untouched line cannot stand in.
    func testALiteralPlaceholderLineOnMainsPageCannotStandInForAWrittenOne() {
        let raw = ["[R]", "key", "value"], red = ["[R]", "[R]", "[R]"]
        XCTAssertTrue(show(raw, red, ["[R]", "[R]", "band", "valve"]))
        XCTAssertFalse(show(raw, red, ["[R]", "[R]", "band", "[R]"]))
    }

    // The lines overload. Rows are 20 px apart, one line each unless a test says otherwise.
    func row(_ text: String, _ y: CGFloat, x: CGFloat = 10, width: CGFloat = 300, n: Int = 0) -> RenderedLine {
        RenderedLine(n: n, text: text, bbox: CGRect(x: x, y: y, width: width, height: 16), confidence: 0.9, fenced: false)
    }
    static let pw = "pass" + "word: "
    let redaction = Pipeline.Redaction.redact(Redactor())

    /// Runs the lines overload the way `readImage` does: each page redacted from its own lines.
    func show(main: [RenderedLine], banded: [RenderedLine]) -> Bool {
        Pipeline.bandsShow(main: main, mainRedacted: Pipeline.redact(Layout.text(main), with: redaction).text,
                           banded: banded, bandedRedacted: Pipeline.redact(Layout.text(banded), with: redaction).text,
                           redaction: redaction)
    }

    func testTheSecretShapedTextRedacts() {
        XCTAssertNotEqual(Redactor().redact(Self.pw + "hunter" + "22").text, Self.pw + "hunter" + "22")
        XCTAssertEqual(Redactor().redact("passw0rd: " + "hunter" + "22").text, "passw0rd: " + "hunter" + "22")
    }

    /// Case 1: the banded page misspells main's redacted row one glyph off (no rule fires), and an
    /// unrelated band-only secret elsewhere redacts to the very line main wrote. The placeholder
    /// count is met, so the string checks pass; the banded line over main's row is unaltered, so
    /// main's page is emitted.
    func testAnUnrelatedBandOnlySecretCannotMeetTheCountForAMisreadRow() {
        let main = [row("intro", 0), row(Self.pw + "hunter" + "22", 20)]
        let banded = [row("intro", 0), row("passw0rd: " + "hunter" + "22", 20), row("small", 40),
                      row(Self.pw + "other" + "77x", 60)]
        let mainRed = Pipeline.redact(Layout.text(main), with: redaction).text
        let bandedRed = Pipeline.redact(Layout.text(banded), with: redaction).text
        XCTAssertFalse(Pipeline.bandsShow(mainRaw: Layout.text(main), mainRedacted: mainRed, bandedRedacted: bandedRed),
                       "the string checks alone miss it")
        XCTAssertTrue(show(main: main, banded: banded))
    }

    /// The control: the banded page redacts the same row, with a band-only line added.
    func testTheBandsRedactingTheSameRowIsFine() {
        let main = [row("intro", 0), row(Self.pw + "hunter" + "22", 20)]
        XCTAssertFalse(show(main: main, banded: [row("intro", 0), row(Self.pw + "hunter" + "22", 21), row("small", 40)]))
    }

    /// Main altering nothing never emits main's page, whatever the banded page holds.
    func testNothingAlteredOnMainsPageNeverShows() {
        XCTAssertFalse(show(main: [row("intro", 0)], banded: [row("intro", 0), row(Self.pw + "hunter" + "22", 20)]))
    }

    /// No banded line overlaps main's altered row by half the smaller box: in doubt, main's page.
    func testNoBandedLineOverMainsAlteredRowShowsMain() {
        let main = [row("intro", 0), row(Self.pw + "hunter" + "22", 20)]
        // The banded reading of the row sits 9 px lower: 7 of 16 rows overlap, under half.
        let banded = [row("intro", 0), row(Self.pw + "hunter" + "22", 29), row(Self.pw + "hunter" + "22", 100)]
        XCTAssertTrue(show(main: main, banded: banded))
        XCTAssertFalse(show(main: main, banded: [row("intro", 0), row(Self.pw + "hunter" + "22", 27)]),
                       "9 of 16 rows overlap: over half")
    }

    /// The bands split main's row in two: the redacted half is not enough when the other half,
    /// overlapping the row by half its own box, came out unaltered.
    func testASplitRowWithOneHalfUnalteredShowsMain() {
        let main = [row(Self.pw + "hunter" + "22", 20, width: 400)]
        let banded = [row("passw0rd:", 20, width: 120), row(Self.pw + "hunter" + "22", 20, x: 140, width: 270)]
        XCTAssertTrue(show(main: main, banded: banded))
    }

    /// A page whose lines cannot rebuild its redacted text (a line holding its own newline makes
    /// `redactLines` withhold them) leaves no line to match: main's page.
    func testABandedPageItsLinesCannotRebuildShowsMain() {
        let main = [row(Self.pw + "hunter" + "22", 20)]
        let banded = [row(Self.pw + "hunter" + "22", 20), row("two\nparts", 40)]
        XCTAssertTrue(show(main: main, banded: banded))
        XCTAssertFalse(show(main: main, banded: [row(Self.pw + "hunter" + "22", 20), row("two parts", 40)]))
    }

    // MARK: - CHE-227: the same spans hidden, not only the row altered

    static let at = "@"
    /// Two emails on main's row, both hidden. The banded reading of that row misreads the second
    /// one (a space for the dot), so only the first is hidden there, and a band-only row elsewhere
    /// writes the very line main wrote, so the string checks are met. The overlapping banded row
    /// was altered, which was all the spatial check asked: main's page must be emitted.
    func testABandedRowHidingFewerSpansThanMainsRowShowsMain() {
        let main = [row("intro", 0), row("alice" + Self.at + "corp.com bob" + Self.at + "corp.com", 20)]
        let banded = [row("intro", 0), row("alice" + Self.at + "corp.com bob" + Self.at + "corp com", 20),
                      row("small", 40), row("carol" + Self.at + "x.io dave" + Self.at + "x.io", 60)]
        let mainRed = Pipeline.redact(Layout.text(main), with: redaction).text
        let bandedRed = Pipeline.redact(Layout.text(banded), with: redaction).text
        XCTAssertNotEqual(mainRed, Layout.text(main), "both emails redact on main's row")
        XCTAssertFalse(Pipeline.bandsShow(mainRaw: Layout.text(main), mainRedacted: mainRed, bandedRedacted: bandedRed),
                       "the string checks alone miss it")
        XCTAssertTrue(show(main: main, banded: banded))
    }

    /// The control: the banded row hides both emails too.
    func testABandedRowHidingTheSameSpansIsFine() {
        let main = [row("intro", 0), row("alice" + Self.at + "corp.com bob" + Self.at + "corp.com", 20)]
        let banded = [row("intro", 0), row("alice" + Self.at + "corp.com bob" + Self.at + "corp.com", 21),
                      row("small", 40)]
        XCTAssertFalse(show(main: main, banded: banded))
    }

    /// One tall banded line over two of main's altered rows cannot pay for both rows' tokens.
    func testOneBandedLineCannotStandInForTwoAlteredRows() {
        let main = [row(Self.pw + "hunter" + "22", 20), row(Self.pw + "other" + "77x", 36)]
        let tall = RenderedLine(n: 0, text: Self.pw + "hunter" + "22", bbox: CGRect(x: 10, y: 20, width: 300, height: 32),
                                confidence: 0.9, fenced: false)
        // A third, unrelated secret row far below meets the string checks' written-line count.
        let banded = [tall, row(Self.pw + "third" + "99q", 200)]
        XCTAssertFalse(Pipeline.bandsShow(mainRaw: Layout.text(main),
                                          mainRedacted: Pipeline.redact(Layout.text(main), with: redaction).text,
                                          bandedRedacted: Pipeline.redact(Layout.text(banded), with: redaction).text),
                       "the string checks alone miss it")
        XCTAssertTrue(show(main: main, banded: banded))
    }

    /// The pieces a redaction hid: the raw text between the literal parts the redacted line kept.
    func testHiddenSpans() {
        let names: Set<String> = ["EMAIL", "R"]
        XCTAssertEqual(Pipeline.hiddenSpans(raw: "a x" + Self.at + "y.com b", redacted: "a [EMAIL] b", names: names),
                       ["x" + Self.at + "y.com"])
        XCTAssertEqual(Pipeline.hiddenSpans(raw: "key value", redacted: "[R]", names: names), ["key value"])
        XCTAssertEqual(Pipeline.hiddenSpans(raw: "k1 v1 k2 v2", redacted: "k1 [R] k2 [R]", names: names), ["v1", "v2"])
        XCTAssertNil(Pipeline.hiddenSpans(raw: "abc", redacted: "xyz [R]", names: names),
                     "a kept literal missing from the raw line: no spans can be trusted")
    }

    /// A hidden span left verbatim on an overlapping banded row emits main's page, even when that
    /// row carries as many tokens of each name as main's row.
    func testAHiddenSpanShowingOnTheOverlappingBandedRowShowsMain() {
        let names: Set<String> = ["R"]
        XCTAssertTrue(Pipeline.spansShow(mainRaw: "k1 v1 k2 v2", mainOut: "k1 [R] k2 [R]",
                                         bandedOuts: ["[R] v1 k2 [R]"], names: names))
        XCTAssertFalse(Pipeline.spansShow(mainRaw: "k1 v1 k2 v2", mainOut: "k1 [R] k2 [R]",
                                          bandedOuts: ["k1 [R] k2 [R]"], names: names))
        XCTAssertTrue(Pipeline.spansShow(mainRaw: "k1 v1 k2 v2", mainOut: "k1 [R] k2 [R]",
                                         bandedOuts: ["k1 [R] k2 v2"], names: names), "a token short")
    }

    /// The banded read splits a hidden value (OCR inserts a space) and the rule fires on the first
    /// piece only: the token counts match and the whole span is on no banded line, but the rest of
    /// the value stands in the banded line's kept text. Main's page must be emitted.
    func testAPartlyHiddenValueOnTheBandedRowShowsMain() {
        let r = Redactor()
        let names = Pipeline.placeholderNames(redaction)
        let mainRaw = Self.pw + "hunter2" + "secret99 user bob" + Self.at + "corp.com"
        let bandedRaw = Self.pw + "hunter2 " + "secret99 user bob" + Self.at + "corp.com"
        let mainOut = r.redact(mainRaw).text, bandedOut = r.redact(bandedRaw).text
        XCTAssertEqual(Pipeline.tokenCounts(mainOut, names: names), Pipeline.tokenCounts(bandedOut, names: names),
                       "the counts alone pass it")
        XCTAssertTrue(bandedOut.contains("secret" + "99"), "the tail of the value stays on the banded line")
        XCTAssertTrue(Pipeline.spansShow(mainRaw: mainRaw, mainOut: mainOut, bandedOuts: [bandedOut], names: names))
    }

    /// The same split with punctuation stuck to the kept tail ("secret99,"): the whole word is no
    /// part of the span, but four characters of it are. Main's page must be emitted.
    func testAPartlyHiddenValueWithPunctuationOnItsTailShowsMain() {
        let r = Redactor()
        let names = Pipeline.placeholderNames(redaction)
        for (head, tail) in [(Self.pw, ", user bob"), (Self.pw, "; user bob"), ("token=", "&x=1")] {
            let mainRaw = head + "hunter2" + "secret99" + tail
            let bandedRaw = head + "hunter2 " + "secret99" + tail
            let mainOut = r.redact(mainRaw).text, bandedOut = r.redact(bandedRaw).text
            guard bandedOut.contains("secret" + "99") else { continue }
            XCTAssertTrue(Pipeline.spansShow(mainRaw: mainRaw, mainOut: mainOut, bandedOuts: [bandedOut], names: names),
                          "tail \(tail)")
        }
    }

    /// "Whitespace aside" means none at all: a span read with a space on main shows without it.
    /// The second case is under four characters, so only the whole-span check can catch it.
    func testAHiddenSpanShowingWithoutItsSpaceShowsMain() {
        let names: Set<String> = ["R"]
        XCTAssertTrue(Pipeline.spansShow(mainRaw: "k1 ab cd", mainOut: "k1 [R]",
                                         bandedOuts: ["[R] abcd"], names: names))
        XCTAssertTrue(Pipeline.spansShow(mainRaw: "k1 ab c", mainOut: "k1 [R]",
                                         bandedOuts: ["[R] abc"], names: names))
    }

    /// The control: kept words that are no part of a hidden span leave the banded page alone,
    /// and words under four characters are not compared.
    func testKeptWordsOutsideTheHiddenSpansAreFine() {
        let names: Set<String> = ["R"]
        XCTAssertFalse(Pipeline.spansShow(mainRaw: "token: abcdefgh note", mainOut: "token: [R] note",
                                          bandedOuts: ["token: [R] note"], names: names))
        XCTAssertFalse(Pipeline.spansShow(mainRaw: "id: abcdefgh", mainOut: "id: [R]",
                                          bandedOuts: ["id: [R] abc"], names: names), "three characters")
    }

    // MARK: - CHE-816: the guard and the row pass

    /// Main's page and the banded page both read `password:` and its value as two boxes on one
    /// row, and the row pass hides the value on both. The guard must not flip to main for that:
    /// it re-derives each page's lines from that page's own redacted text, so a row hit that a
    /// plain re-redaction of the lines would not make cannot look like a disagreement.
    func testGuardDoesNotFlipOnRowHit() throws {
        let pw = "hunter" + "2xyz"
        func l(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> OCRLine {
            OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: 16), confidence: 0.9)
        }
        let redaction = Pipeline.Redaction.redact(Redactor())
        let main = Layout.render([l("intro", 40, 60, 60), l("password:", 40, 100, 100), l(pw, 150, 101, 120)])
        let banded = Layout.render([l("intro", 40, 60, 60), l("small band line", 40, 80, 140),
                                    l("password:", 40, 100, 100), l(pw, 150, 100, 120)])
        let mainRedacted = Pipeline.redactRows(main, with: redaction).text
        let bandedRedacted = Pipeline.redactRows(banded, with: redaction).text
        XCTAssertFalse(mainRedacted.contains(pw), "fixture: the row pass hides the value on main's page: \(mainRedacted)")
        XCTAssertFalse(bandedRedacted.contains(pw), "fixture: and on the banded page: \(bandedRedacted)")
        XCTAssertFalse(Pipeline.bandsShow(main: main, mainRedacted: mainRedacted, banded: banded,
                                          bandedRedacted: bandedRedacted, redaction: redaction))
        // The control: a banded page that did not hide the value still emits main's.
        XCTAssertTrue(Pipeline.bandsShow(main: main, mainRedacted: mainRedacted, banded: banded,
                                         bandedRedacted: Layout.text(banded), redaction: redaction))
    }

    /// Both pages read `Authorization: Bearer` and the token as two boxes, and the BEARER hit
    /// takes the space between them. The token's box must not print an empty line: the guard
    /// lays each altered line over its raw text, and an empty line lays over nothing, so it
    /// read as a disagreement and the banded page's own lines were dropped (Fable F6).
    func testGuardDoesNotFlipOnSwallowedSeparator() throws {
        let bearer = "abcdefghijklmnop" + "qrstuvwxyz012345"
        func l(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> OCRLine {
            OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: 16), confidence: 0.9)
        }
        let redaction = Pipeline.Redaction.redact(Redactor())
        let main = Layout.render([l("intro", 40, 60, 60), l("Authorization: Bearer", 40, 100, 200), l(bearer, 250, 100, 300)])
        let banded = Layout.render([l("intro", 40, 60, 60), l("small band line", 40, 80, 140),
                                    l("Authorization: Bearer", 40, 100, 200), l(bearer, 250, 100, 300)])
        let mainRedacted = Pipeline.redactRows(main, with: redaction).text
        let bandedRedacted = Pipeline.redactRows(banded, with: redaction).text
        XCTAssertFalse(mainRedacted.contains(bearer), mainRedacted)
        XCTAssertFalse(bandedRedacted.contains(bearer), bandedRedacted)
        XCTAssertFalse(Pipeline.bandsShow(main: main, mainRedacted: mainRedacted, banded: banded,
                                          bandedRedacted: bandedRedacted, redaction: redaction))
    }
}
