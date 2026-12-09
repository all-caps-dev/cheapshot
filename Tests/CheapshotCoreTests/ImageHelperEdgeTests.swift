// Swift. CHE-704: the image helper edges the other suites leave untested. Three arms from
// docs/analysis/test-gaps-image-io.md: L4 (pixelSize on unreadable bytes), E1 (clamped on a
// non-finite quality) and E17 (the unsupported and encode failure descriptions).
//
// Tests only: every assertion pins behaviour the source already has. Fixtures are synthetic
// bytes, no file and no secret.
import XCTest
import Foundation
@testable import CheapshotCore

final class ImageHelperEdgeTests: XCTestCase {

    /// L4: bytes ImageIO cannot make an image from have no pixel size. The path variants of
    /// `pixelSize` already return nil for junk (ImageLoaderTests.testUnreadableInputIsNil);
    /// this pins the in-memory one, which no test called with bad bytes before.
    func testPixelSizeOfUnreadableDataIsNil() {
        XCTAssertNil(ImageLoader.pixelSize(data: Data("not an image".utf8)))
    }

    /// E1: a non-finite quality falls back to RedactDefaults.quality instead of reaching ImageIO
    /// (min/max would turn NaN into NaN). Finite out-of-range asks are covered by ImageEncoderTests.
    func testNonFiniteQualityUsesTheDefault() {
        XCTAssertEqual([ImageEncoder.clamped(.nan),
                        ImageEncoder.clamped(.infinity),
                        ImageEncoder.clamped(-Double.infinity)],
                       [RedactDefaults.quality, RedactDefaults.quality, RedactDefaults.quality])
    }

    /// E17: the failure text for an unsupported format names the format, and `.encode` passes its
    /// reason through unchanged. Only `.metadataCheck` was asserted anywhere before, indirectly.
    func testFailureDescriptionsNameTheFormat() {
        XCTAssertEqual([ImageEncoder.Failure.unsupported(.heic).description,
                        ImageEncoder.Failure.encode("why").description],
                       ["this system cannot write heic files", "why"])
    }
}
