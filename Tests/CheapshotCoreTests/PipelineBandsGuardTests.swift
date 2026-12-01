// Swift. `Pipeline.bandsShow`, the text path guard's test (CHE-133, plan 2): on a banded image,
// main's unbanded output wins when a line main's redaction altered shows in the banded redacted
// text, or when the banded text lacks a line main's redaction wrote (second review S1), whitespace
// aside. Pure strings, no Vision. The page lines here are plain words, not secrets.
import XCTest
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
}
