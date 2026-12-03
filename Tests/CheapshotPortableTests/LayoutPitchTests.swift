import XCTest
@testable import CheapshotPortable

/// Pins `Layout.rowPitch`, `Layout.isTight` and `Layout.median` on finite inputs. `rowPitch` and
/// `isTight` had no direct test before this; `median` was only reached through other calls. NaN
/// ordering is out of scope here (CHE-140 covers it).
final class LayoutPitchTests: XCTestCase {
    /// A line whose box has the given height. Only the height matters to these functions.
    func line(_ height: CGFloat, y: CGFloat = 0) -> OCRLine {
        OCRLine(text: "line", bbox: CGRect(x: 0, y: y, width: 40, height: height), confidence: 1)
    }

    /// A line at the given y, so a fixture reads as a page rather than a pile of boxes.
    func lines(_ heights: [CGFloat]) -> [OCRLine] {
        heights.enumerated().map { i, h in line(h, y: CGFloat(i) * h) }
    }

    // MARK: - rowPitch

    func testRowPitchIsOneForNoLines() {
        XCTAssertEqual(Layout.rowPitch([]), 1, "an empty page has no pitch to measure")
    }

    func testRowPitchIsOneWhenEveryHeightIsZero() {
        XCTAssertEqual(Layout.rowPitch(lines([0, 0])), 1, "zero-height boxes carry no pitch")
    }

    func testRowPitchIsTheMedianLineHeight() {
        XCTAssertEqual(Layout.rowPitch(lines([10, 20, 30])), 20, "odd count: the middle height")
        XCTAssertEqual(Layout.rowPitch(lines([10, 20])), 15, "even count: the mean of the middle two")
        XCTAssertEqual(Layout.rowPitch(lines([0, 12])), 12, "a zero-height box does not vote, leaving one height")
    }

    // MARK: - isTight

    func testIsTightAcceptsWidthsInsideTheTolerance() {
        XCTAssertTrue(Layout.isTight([]), "no widths is vacuously tight")
        XCTAssertTrue(Layout.isTight([10]), "a single width has no spread")
        XCTAssertTrue(Layout.isTight([10, 10.2]), "0.2 over a median of 10.1 is inside monospaceTolerance")
        XCTAssertTrue(Layout.isTight([10, 10.3, 10.1]), "0.3 over a median of 10.1 is inside monospaceTolerance")
    }

    func testIsTightRejectsWidthsOutsideTheTolerance() {
        XCTAssertFalse(Layout.isTight([10, 10.4]), "0.4 over a median of 10.2 exceeds monospaceTolerance")
        XCTAssertFalse(Layout.isTight([0, 0]), "a zero median has no spread to measure against")
    }

    // MARK: - median

    func testMedianOfAnOddCount() {
        XCTAssertEqual(Layout.median([3, 1, 2]), 2, "odd count: the middle value")
    }

    func testMedianOfAnEvenCount() {
        XCTAssertEqual(Layout.median([4, 1, 3, 2]), 2.5, "even count: the mean of the middle two")
    }
}
