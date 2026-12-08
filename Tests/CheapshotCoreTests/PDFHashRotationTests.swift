import XCTest
import CoreGraphics
import PDFKit
@testable import CheapshotCore

/// Pins two gaps from `docs/analysis/test-gaps-pdf.md`: G17 (`sha256` rethrows a read failure for a
/// missing file) and G19 (a negative `/Rotate` is normalised before `pixelSize` swaps the axes).
/// Tests only; no source file changes. Each pin describes what main does.
final class PDFHashRotationTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hash-rotation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// G17: `sha256` reads the whole file, so a missing path throws instead of returning a digest.
    /// Through `pages` this branch is defensive (the file was opened just before), so it is tested
    /// directly against `sha256`.
    func testSHA256ThrowsForAMissingFile() {
        let missing = tmp.appendingPathComponent("missing.bin")
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path), "the fixture must not exist")
        XCTAssertThrowsError(try PDFSource.sha256(of: missing))
    }

    /// G19: a page written 612 x 792 with `/Rotate -90` is quarter-turned. `pixelSize` normalises
    /// the rotation before deciding the axes, so the width is the page's 792 pt height at 2x (1584)
    /// and the height is the 612 pt width at 2x (1224). On this PDFKit, setting -90 reads back as
    /// 270, so the negative arithmetic is defensive on this path; the kept value is recorded in
    /// every failure message, because the pin is the behaviour on main, not the number the fixture
    /// asked for. The test below drives a page that really reports -90.
    func testRotationSetToMinus90IsStoredAndSizedAs270() throws {
        let url = try makePDF(media: CGRect(x: 0, y: 0, width: 612, height: 792), name: "negative-rotation.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(doc.page(at: 0))
        page.rotation = -90
        let keptRotation = page.rotation
        let keptBox = page.bounds(for: .mediaBox)
        let size = PDFSource.pixelSize(page)
        XCTAssertEqual(size?.width, 1584, "kept /Rotate \(keptRotation), kept media box \(keptBox)")
        XCTAssertEqual(size?.height, 1224, "kept /Rotate \(keptRotation), kept media box \(keptBox)")
        withExtendedLifetime(doc) {}
    }

    /// G19, the negative arithmetic itself: PDFKit's setter turns -90 into 270, so a page that
    /// reports -90 is built by hand. `pixelSize` must still swap the axes (a bare `r % 360` would
    /// leave -90, not 90, and keep them unswapped).
    func testPixelSizeSwapsAxesForARotationReportedAsMinus90() {
        let page = MinusNinetyPage()
        XCTAssertEqual(page.rotation, -90, "fixture check: the page must report -90")
        let size = PDFSource.pixelSize(page)
        XCTAssertEqual(size?.width, 1584)
        XCTAssertEqual(size?.height, 1224)
    }

    /// A 612 x 792 page that reports `rotation == -90` and ignores writes to it.
    final class MinusNinetyPage: PDFPage {
        override var rotation: Int { get { -90 } set {} }
        override func bounds(for box: PDFDisplayBox) -> CGRect { CGRect(x: 0, y: 0, width: 612, height: 792) }
    }

    /// A one-page PDF with the given media box, drawn with CGContext. Same helper as
    /// `PDFPixelSizePinTests.makePDF`, copied because that one is an instance method of another class.
    func makePDF(media: CGRect, name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = media
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }
}
