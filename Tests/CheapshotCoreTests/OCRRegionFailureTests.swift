import XCTest
import CoreGraphics
@testable import CheapshotCore

/// Pins three defensive failures the OCR region and band code can hit (CHE-705, gaps G1, G4 and
/// G10 in docs/analysis/test-gaps-ocr.md). Each test reaches the guard without starting a Vision
/// request: the crop guards throw before `read` runs, and `cellStatistics` is a pure function.
final class OCRRegionFailureTests: XCTestCase {
    /// An image tall enough for `Bands.plan` to return several bands, with no pixels written.
    func tall(_ height: Int) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// G1: a band top within `Bands.height` of the bottom clips the crop, so it comes back shorter
    /// than a band and the read fails whole. No band request runs.
    func testABandRectPastTheImageHeightFailsTheRead() throws {
        let image = try tall(3 * Bands.height)
        // The last 10 px of the image cannot hold a full band, so `CGImage.cropping` returns a
        // clipped (or nil) crop and the height guard throws before the stub read is called.
        let tops = [image.height - 10]
        XCTAssertThrowsError(try OCR.readBands(image, tops: tops, whole: [], minConfidence: 0) { _ in
            XCTFail("a clipped band must fail before any request runs")
            return []
        }) { error in
            guard let f = error as? OCR.Failure else { return XCTFail("expected OCR.Failure, got \(error)") }
            XCTAssertTrue(f.message.contains("could not cut the band"), f.message)
            XCTAssertFalse(f.timedOut, "a crop guard is not a timeout: \(f.message)")
            XCTAssertFalse(f.outOfBudget, "a crop guard is not a spent budget: \(f.message)")
        }
    }

    /// G4: a run region entirely outside the image is clamped to nothing, so `regionRead` throws
    /// before `recognize` runs. The failure is not a timeout, so `regionLines` would turn it into
    /// nil and the run would keep its first-pass lines.
    func testARunRegionThatCannotBeCutFailsTheRead() throws {
        let image = try tall(8)
        // Wholly to the right and below an 8 x 8 image: the intersection with the image is empty.
        let region = CGRect(x: 100, y: 100, width: 40, height: 40)
        // A budget already spent: if the budget were asked before the crop guard, the failure
        // would come back out of budget instead of "could not cut".
        let spent = ReadBudget(total: 0, now: { 0 })
        XCTAssertLessThanOrEqual(spent.remaining, 0)
        XCTAssertThrowsError(try OCR.regionRead(image, region: region, minConfidence: 0, budget: spent)) { error in
            guard let f = error as? OCR.Failure else { return XCTFail("expected OCR.Failure, got \(error)") }
            XCTAssertTrue(f.message.contains("could not cut a run region"), f.message)
            XCTAssertFalse(f.timedOut, "the region policy keeps first-pass lines on an ordinary failure")
            XCTAssertFalse(f.outOfBudget, "the guard runs before the budget is asked")
        }
    }

    /// G10: widths that pass every filter but underflow to a zero cell give a mean of 0, and the
    /// guard returns nil instead of a NaN coefficient of variation (0 / 0).
    func testWidthsThatUnderflowToZeroCellsAreNoEvidence() {
        // `leastNonzeroMagnitude / 3` rounds to 0, so three such words are three zero cells.
        let cell = CGFloat.leastNonzeroMagnitude / 3
        XCTAssertEqual(cell, 0, "the subnormal cell underflows to zero")
        let words = Array(repeating: (width: CGFloat.leastNonzeroMagnitude, count: 3), count: 3)
        XCTAssertNil(OCR.cellStatistics(words: words, lineWidth: 200),
                     "three zero cells give a mean of 0, which the guard turns into nil, not 0 / 0")
        // Control: the same shape with a cell of exactly leastNonzeroMagnitude passes every filter
        // and the guard, so the nil above comes from the mean guard, not an earlier filter.
        let control = Array(repeating: (width: 3 * CGFloat.leastNonzeroMagnitude, count: 3), count: 3)
        XCTAssertNotNil(OCR.cellStatistics(words: control, lineWidth: 200),
                        "a nonzero subnormal cell is still evidence")
    }
}
