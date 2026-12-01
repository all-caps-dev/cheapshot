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
}
