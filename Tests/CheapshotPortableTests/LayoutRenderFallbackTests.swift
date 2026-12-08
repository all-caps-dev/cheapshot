import XCTest
@testable import CheapshotPortable

/// Tests-only file for items 7, 8 and 9 under "Not covered" in
/// docs/analysis/test-gaps-tokens-layout.md. No source change; each test pins the current
/// rendered output so a later change cannot move it silently.
final class LayoutRenderFallbackTests: XCTestCase {

    /// A monospace line: `cell` px per character, 16 px tall, top-left origin.
    func mono(_ text: String, x: CGFloat, y: CGFloat, cell: CGFloat = 8,
              cellVariation: CGFloat? = nil) -> OCRLine {
        OCRLine(text: text,
                bbox: CGRect(x: x, y: y, width: cell * CGFloat(text.count), height: 16),
                confidence: 0.95, cellVariation: cellVariation)
    }

    // MARK: - Item 7: readingOrder final tie-break

    /// Two lines share a row (tops 0 and 3 quantize to the same row under a 16 px pitch) and a
    /// left edge, so only the final `p.top < q.top` arm can order them. The earlier top sorts
    /// first regardless of input order: the order of the text output depends on it.
    func testReadingOrderSameRowSameLeftTieBreaksOnTop() {
        let lines = [
            mono("second in reading order", x: 0, y: 3),   // index 0, lower on the page
            mono("first in reading order", x: 0, y: 0),    // index 1, higher on the page
        ]
        XCTAssertEqual(Layout.rowPitch(lines), 16, "precondition: a 16 px pitch")
        XCTAssertEqual(Layout.readingOrder([0, 1], in: lines), [1, 0],
                       "the earlier top must sort first in a same-row same-left tie")
    }

    // MARK: - Item 8: render's no-voter fallback

    /// The second OCR pass rewrites a run's text after detection, so none of the rewritten lines
    /// may vote on its own. The run the caller asked for must still be fenced, and its indents
    /// must come from the lines' box cell (8 px here), not be dropped for lack of voters.
    func testRenderFencesAnExplicitRunWithNoVotingLines() {
        let text = String(repeating: "a", count: 20)
        let lines = [
            mono(text, x: 0, y: 0, cellVariation: 0.2),    // vetoed by word variation
            mono(text, x: 8, y: 16, cellVariation: 0.2),   // one cell in
            mono(text, x: 0, y: 32, cellVariation: 0.2),
        ]
        XCTAssertTrue(lines.allSatisfy { Layout.vote($0) == nil },
                      "precondition: no line votes, so the fallback arm is the only one that runs")
        XCTAssertEqual(Layout.cellWidth(lines[1]), 8, "precondition: the box cell is 8 px")
        let r = Layout.render(lines, runs: [0..<3])
        XCTAssertEqual(r.map(\.text), [text, " " + text, text],
                       "the no-voter run must stay fenced and indent from the 8 px box cell")
        XCTAssertTrue(r.allSatisfy(\.fenced))
    }

    // MARK: - Item 9: render's NaN indent guard

    /// A voter box narrower than its character count gives a cell of 0 (leastNonzeroMagnitude / 4
    /// rounds to 0 while the width is still positive). A run of such lines makes `(lo - minX) /
    /// cell` equal 0 / 0, which is NaN, and every line must still come out fenced at indent 0
    /// without trapping. This pins the outcome, not the `!cells.isNaN` arm (Layout.swift:376):
    /// `max(0, NaN)` already returns 0 in the clamp, so the guard is a second line of defence.
    func testRenderKeepsZeroCellRunFencedAtIndentZero() {
        let w = CGFloat.leastNonzeroMagnitude
        func tiny(_ y: CGFloat) -> OCRLine {
            OCRLine(text: "abcd", bbox: CGRect(x: 0, y: y, width: w, height: 16),
                    confidence: 0.9)
        }
        let lines = [tiny(0), tiny(16), tiny(32)]
        XCTAssertEqual(Layout.cellWidth(lines[0]), 0,
                       "precondition: a box under the character count gives a zero cell")
        let r = Layout.render(lines, runs: [0..<3])
        XCTAssertEqual(r.map(\.text), ["abcd", "abcd", "abcd"],
                       "an aligned zero-cell run (0 / 0 = NaN) must not trap or indent; every line stays at 0")
        XCTAssertTrue(r.allSatisfy(\.fenced))
    }
}
