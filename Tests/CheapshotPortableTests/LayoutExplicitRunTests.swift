import XCTest
@testable import CheapshotPortable

/// Closes items 1, 2 and 3 under "Not covered" in docs/analysis/test-gaps-tokens-layout.md.
/// Each test pins what the current source renders for an input no existing test reaches.
final class LayoutExplicitRunTests: XCTestCase {
    /// A monospace line: 8 px per character, 16 px tall, top-left origin.
    func mono(_ text: String, x: CGFloat, y: CGFloat, cell: CGFloat = 8) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: x, y: y, width: cell * CGFloat(text.count), height: 16), confidence: 0.95)
    }

    // Item 1: Layout.render skips an out-of-range run silently (Layout.swift:351). A run whose
    // lower bound is negative or whose upper bound is past the line count must not fence or
    // indent anything, and must not trap.
    func testOutOfRangeRunsAreSkippedSilently() {
        let lines = [mono("def main():", x: 100, y: 0), mono("x = compute()", x: 132, y: 16)]
        // 1..<99 starts inside the lines and ends past them, so a guard on the lower bound alone
        // would still let it through and trap.
        let r = Layout.render(lines, runs: [-1..<2, 1..<99, 2..<99])
        XCTAssertEqual(r.map(\.text), ["def main():", "x = compute()"],
                       "an out-of-range run changed the rendered text")
        XCTAssertFalse(r.contains(where: \.fenced), "an out-of-range run fenced lines")
    }

    // Item 1, continued: an out-of-range run is skipped, not a reason to stop. A valid run listed
    // after it is still fenced and indented.
    func testValidRunAfterOutOfRangeRunsStillRenders() {
        let lines = [mono("def main():", x: 100, y: 0), mono("x = compute()", x: 132, y: 16)]
        let r = Layout.render(lines, runs: [-1..<2, 1..<99, 0..<2])
        XCTAssertEqual(r.map(\.fenced), [true, true], "the valid run after the bad ones was dropped")
        XCTAssertEqual(r.map(\.text), ["def main():", "    x = compute()"],
                       "the valid run lost its 4-cell indent (32 px at 8 px per cell)")
    }

    // Item 2: Layout.render skips a run with no evidence at all (Layout.swift:358-359). Each case
    // is a run whose only line has no voter even after the cellWidth fallback, so it is not
    // rendered as code. One case per nil arm of Layout.cellWidth (Layout.swift:91 and :93).
    func testRunWithNoEvidenceIsSkipped() {
        // Too short to measure: 3 characters, under Layout.minimumVotingChars (4).
        let short = OCRLine(text: "abc", bbox: CGRect(x: 0, y: 0, width: 0, height: 16), confidence: 0.9)
        let r = Layout.render([short], runs: [0..<1])
        XCTAssertEqual(r.map(\.text), ["abc"], "a run with no evidence indented its only line")
        XCTAssertEqual(r.map(\.fenced), [false], "a run with no evidence fenced its only line")
    }

    // Long enough to vote, but no measured cell and a zero-width box: the bbox.width > 0 guard
    // (Layout.swift:93) is the only thing that keeps it from voting.
    func testRunWithZeroWidthBoxIsSkipped() {
        let flat = OCRLine(text: "abcd", bbox: CGRect(x: 0, y: 0, width: 0, height: 16), confidence: 0.9)
        XCTAssertNil(Layout.cellWidth(flat), "a zero-width box must give no cell width")
        let r = Layout.render([flat], runs: [0..<1])
        XCTAssertEqual(r.map(\.text), ["abcd"], "a zero-width run indented its only line")
        XCTAssertEqual(r.map(\.fenced), [false], "a zero-width run fenced its only line")
    }

    // Item 3: Layout.cellWidth falls back to the box width over the character count when the
    // measured cell is zero or negative (Layout.swift:92). Only a positive measurement wins.
    func testNonPositiveMeasuredCellFallsBackToBoxWidth() {
        let text = String(repeating: "a", count: 20)
        let box = CGRect(x: 0, y: 0, width: 200, height: 16)
        XCTAssertEqual(Layout.cellWidth(OCRLine(text: text, bbox: box, confidence: 1, cellWidth: 0)), 10,
                       "a zero measured cell must fall back to 200 / 20")
        XCTAssertEqual(Layout.cellWidth(OCRLine(text: text, bbox: box, confidence: 1, cellWidth: -4)), 10,
                       "a negative measured cell must fall back to 200 / 20")
    }
}
