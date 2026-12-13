// Swift. VisionHealth's decision, with stub reads (CHE-393): no Vision, so it runs in test-core.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class VisionHealthTests: XCTestCase {
    let rows = [CGRect(x: 40, y: 40, width: 600, height: 24), CGRect(x: 40, y: 80, width: 700, height: 24),
                CGRect(x: 40, y: 120, width: 500, height: 24)]

    func testEveryRowReadIsHealthy() {
        XCTAssertNil(VisionHealth.verdict(rows: rows, read: .success(rows)))
    }

    /// The 2026-12-12 failure: a read that comes back short with no error.
    func testAShortReadIsDegraded() throws {
        let p = try XCTUnwrap(VisionHealth.verdict(rows: rows, read: .success(Array(rows.prefix(1)))))
        XCTAssertTrue(p.hasPrefix("Vision degraded on this machine:"), p)
        XCTAssertTrue(p.contains("left 2 of 3 rows unread (1 lines read)"), p)
        XCTAssertTrue(p.contains("CHE-393"), p)
    }

    func testAnEmptyReadIsDegraded() throws {
        let p = try XCTUnwrap(VisionHealth.verdict(rows: rows, read: .success([])))
        XCTAssertTrue(p.contains("left 3 of 3 rows unread"), p)
    }

    /// The other 2026-12-12 failure: CRImageReaderError.
    func testAFailedReadIsDegradedAndNamesTheError() throws {
        let err = OCR.Failure(message: "CRImageReaderError 1")
        let p = try XCTUnwrap(VisionHealth.verdict(rows: rows, read: .failure(err)))
        XCTAssertTrue(p.hasPrefix("Vision degraded on this machine: the health read"), p)
        XCTAssertTrue(p.contains("CRImageReaderError 1"), p)
    }

    func testDegradedCarriesItsMessageThroughNSError() {
        let error: Error = VisionHealth.Degraded(description: "Vision read 3 of 15 rows")
        XCTAssertEqual((error as NSError).localizedDescription, "Vision read 3 of 15 rows")
    }

    /// The health page is the easy one the comment promises: rows drawn, none on a band edge, no token pairs.
    func testTheHealthPageHasRowsAndNoPairs() {
        let fx = BandingFixtures.make(VisionHealth.spec, edgeHeights: [], pairEdges: [])
        XCTAssertGreaterThanOrEqual(fx.rows.count, 10)
        XCTAssertTrue(fx.pairs.isEmpty)
        XCTAssertNil(fx.headline)
    }
}
