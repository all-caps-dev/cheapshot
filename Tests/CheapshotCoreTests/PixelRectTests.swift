import XCTest
import CoreGraphics
@testable import CheapshotCore

/// CHE-173: pins the pure geometry half of `PDFLayerBoxes`, which until now was only reached
/// end to end through rendered PDFs. `pixelRect` maps a page-space selection rect onto the
/// raster `PDFSource.renderCropBox` produces, and `withoutWhitespace` is the backstop's
/// comparison. Both are internal, so the test imports `CheapshotCore` with `@testable`.
final class PixelRectTests: XCTestCase {
    /// The raster rect the mapping must produce for a page-space rect, per rotation. The
    /// expected values are the spec's, not a copy of the implementation.
    private func assertPixelRect(_ rect: CGRect, crop: CGRect, rotation: Int, scale: CGFloat,
                                 equals expected: CGRect,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let got = PDFLayerBoxes.pixelRect(rect, crop: crop, rotation: rotation, scale: scale)
        XCTAssertEqual(got.minX, expected.minX, accuracy: 0.001, "minX at rotation \(rotation)", file: file, line: line)
        XCTAssertEqual(got.minY, expected.minY, accuracy: 0.001, "minY at rotation \(rotation)", file: file, line: line)
        XCTAssertEqual(got.width, expected.width, accuracy: 0.001, "width at rotation \(rotation)", file: file, line: line)
        XCTAssertEqual(got.height, expected.height, accuracy: 0.001, "height at rotation \(rotation)", file: file, line: line)
    }

    /// A page-space rect inside a crop box that starts at the origin, scaled 2: no rotation
    /// leaves it crop-relative and flips the bottom-left origin to the raster's top-left one.
    func testRotationZeroGivesCropRelativeTopLeftRect() {
        assertPixelRect(CGRect(x: 10, y: 20, width: 30, height: 40),
                        crop: CGRect(x: 0, y: 0, width: 100, height: 200),
                        rotation: 0, scale: 2,
                        equals: CGRect(x: 20, y: 280, width: 60, height: 80))
    }

    /// A quarter turn swaps the axes, so the mapped rect trades width for height.
    func testRotation90SwapsTheAxes() {
        assertPixelRect(CGRect(x: 10, y: 20, width: 30, height: 40),
                        crop: CGRect(x: 0, y: 0, width: 100, height: 200),
                        rotation: 90, scale: 2,
                        equals: CGRect(x: 40, y: 20, width: 80, height: 60))
    }

    /// A half turn mirrors both axes across the crop box.
    func testRotation180MirrorsBothAxes() {
        assertPixelRect(CGRect(x: 10, y: 20, width: 30, height: 40),
                        crop: CGRect(x: 0, y: 0, width: 100, height: 200),
                        rotation: 180, scale: 2,
                        equals: CGRect(x: 120, y: 40, width: 60, height: 80))
    }

    /// The other quarter turn, so the 270 branch is pinned too.
    func testRotation270SwapsTheAxesTheOtherWay() {
        assertPixelRect(CGRect(x: 10, y: 20, width: 30, height: 40),
                        crop: CGRect(x: 0, y: 0, width: 100, height: 200),
                        rotation: 270, scale: 2,
                        equals: CGRect(x: 280, y: 120, width: 80, height: 60))
    }

    /// Any angle that is not a quarter turn is treated as upright: PDFKit only reports
    /// multiples of 90, and the default branch is the 0 branch.
    func testRotation45BehavesLikeZero() {
        assertPixelRect(CGRect(x: 10, y: 20, width: 30, height: 40),
                        crop: CGRect(x: 0, y: 0, width: 100, height: 200),
                        rotation: 45, scale: 2,
                        equals: CGRect(x: 20, y: 280, width: 60, height: 80))
    }

    /// An offset crop box is subtracted first, so the raster rect is relative to the crop box
    /// and not the media box. Scale 1 keeps the numbers the spec's.
    func testOffsetCropBoxIsSubtractedAtScaleOne() {
        assertPixelRect(CGRect(x: 60, y: 70, width: 30, height: 40),
                        crop: CGRect(x: 50, y: 50, width: 100, height: 200),
                        rotation: 0, scale: 1,
                        equals: CGRect(x: 10, y: 140, width: 30, height: 40))
    }

    // MARK: - withoutWhitespace

    /// Every whitespace character goes, including the no-break space, so a line break in one
    /// text and a space or nothing in the other compare equal.
    func testWithoutWhitespaceRemovesSpacesTabsNewlinesAndNoBreakSpace() {
        let input = "a b\n\tc\u{00A0}d\r\ne"
        XCTAssertEqual(PDFLayerBoxes.withoutWhitespace(input), "abcde")
    }

    /// Empty input stays empty.
    func testWithoutWhitespaceOfEmptyStringStaysEmpty() {
        XCTAssertEqual(PDFLayerBoxes.withoutWhitespace(""), "")
    }

    /// A non-whitespace character is kept, so the comparison still tells different text apart.
    func testWithoutWhitespaceKeepsNonWhitespaceCharacters() {
        XCTAssertEqual(PDFLayerBoxes.withoutWhitespace("a-b"), "a-b")
    }
}
