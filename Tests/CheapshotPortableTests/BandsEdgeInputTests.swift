// Swift. Tests for Bands edge inputs: a band height at the overlap (CHE-706, follow-up 1 of
// docs/analysis/test-gaps-portable-ocr.md) and NaN boxes reaching `merge` (follow-up 2).
// These pin the behaviour of the code as it stands; no source file changes.
import XCTest
@testable import CheapshotPortable
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class BandsEdgeInputTests: XCTestCase {
    let h = Bands.height

    func line(_ text: String, y: CGFloat, height: CGFloat = 16, x: CGFloat = 40, width: CGFloat = 600,
              confidence: Float = 0.9) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: x, y: y, width: width, height: height), confidence: confidence)
    }

    // MARK: - plan: the second guard (Bands.swift:34)

    /// `plan` refuses a band height at or below `overlap`: `bandHeight > overlap` is the second
    /// half of the guard, so `bandHeight == overlap` and anything under it yields no bands.
    func testPlanRefusesABandHeightAtOrBelowTheOverlap() {
        XCTAssertEqual(Bands.plan(height: 1000, bandHeight: Bands.overlap), [])
        XCTAssertEqual(Bands.plan(height: 1000, bandHeight: Bands.overlap - 1), [])
        XCTAssertEqual(Bands.plan(height: 1000, bandHeight: 100), [])
        // One pixel above the overlap the guard passes and the plan is built as usual.
        let tops = Bands.plan(height: 1000, bandHeight: Bands.overlap + 1)
        XCTAssertFalse(tops.isEmpty)
        XCTAssertEqual(tops.first, 0)
        XCTAssertEqual(tops.last, 1000 - (Bands.overlap + 1))
    }

    /// The first half of the same guard: a band height at or above the image also yields no bands.
    func testPlanRefusesABandHeightAtOrAboveTheImage() {
        XCTAssertEqual(Bands.plan(height: 1000, bandHeight: 1000), [])
        XCTAssertEqual(Bands.plan(height: 1000, bandHeight: 1001), [])
    }

    // MARK: - merge: NaN boxes (Bands.swift:195, Bands.swift:197)

    /// A NaN band box is unusable, so `coveredShare` returns 1 (Bands.swift:195): rule 3 treats
    /// the line as covered by the whole pass and never adds it to the page. No whole-pass line
    /// with its exact text overlaps it, so the reading goes to `alternates` for mask.
    func testMergeWithANaNBandBoxTreatsItAsCovered() {
        let whole = [line("alpha", y: 10)]
        let nan = CGRect(x: CGFloat.nan, y: CGFloat.nan, width: CGFloat.nan, height: CGFloat.nan)
        let bandLine = OCRLine(text: "beta", bbox: nan, confidence: 0.5)
        let m = Bands.merge(whole: whole, bands: [(top: 0, lines: [bandLine])], imageHeight: 2000)
        // OCRLine's synthesized Equatable compares bbox, and NaN is never equal to itself, so
        // compare by text rather than by whole value.
        XCTAssertEqual(m.lines.map(\.text), ["alpha"])
        XCTAssertEqual(m.alternates.map(\.text), ["beta"])
        XCTAssertEqual(m.alternates.first?.confidence, 0.5)
        // The arm itself: an unusable box counts as fully covered.
        XCTAssertEqual(Bands.coveredShare(nan, by: []), 1)
    }

    /// A NaN whole-pass box is skipped by `coveredShare` (Bands.swift:197), so it contributes no
    /// coverage: an uncut band line the whole pass missed is added to the page.
    func testMergeWithANaNWholeBoxSkipsIt() {
        let nan = CGRect(x: CGFloat.nan, y: CGFloat.nan, width: CGFloat.nan, height: CGFloat.nan)
        let wholeLine = OCRLine(text: "alpha", bbox: nan, confidence: 0.9)
        let bandLine = line("beta", y: 400)
        let m = Bands.merge(whole: [wholeLine], bands: [(top: 0, lines: [bandLine])], imageHeight: 2000)
        XCTAssertEqual(m.lines.map(\.text), ["alpha", "beta"])
        XCTAssertTrue(m.alternates.isEmpty)
        // The arm itself: an unusable `by` box covers nothing.
        XCTAssertEqual(Bands.coveredShare(bandLine.bbox, by: [nan]), 0)
    }
}
