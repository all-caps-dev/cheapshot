import XCTest
import CoreGraphics
import PDFKit
@testable import CheapshotCore

/// Render refusals the existing suite leaves unpinned (docs/analysis/test-gaps-pdf.md G11, G12,
/// G15): an empty crop box, a crop box that rounds to zero pixels, and a render at zero size.
/// Every fixture is written, reopened from disk, and checked against what PDFKit kept, so a test
/// only asserts a refusal when the page really carries the box it means to.
final class PDFRenderRefusalTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pdf-refusal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// A one-page PDF with a grey block, an optional crop box set through PDFKit, written back
    /// out and reopened. Reopening is the point: the test sees the box PDFKit stored, not the one
    /// it was handed. The document is returned with the page because a page draws only while its
    /// document is alive.
    func makePage(crop: CGRect?, name: String) throws -> (doc: PDFDocument, page: PDFPage) {
        let source = tmp.appendingPathComponent("source-" + name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 72, y: 72, width: 200, height: 100))
        ctx.endPDFPage()
        ctx.closePDF()
        let doc = try XCTUnwrap(PDFDocument(url: source))
        let page = try XCTUnwrap(doc.page(at: 0))
        if let crop { page.setBounds(crop, for: .cropBox) }
        let out = tmp.appendingPathComponent(name)
        XCTAssertTrue(doc.write(to: out))
        let reopened = try XCTUnwrap(PDFDocument(url: out))
        return (reopened, try XCTUnwrap(reopened.page(at: 0)))
    }

    /// G11: an empty crop box has no raster. The page is otherwise ordinary, so a non-nil result
    /// would be a bitmap of nothing rather than a refusal.
    func testRenderCropBoxRefusesAnEmptyCropBox() throws {
        #if !os(macOS)
        throw XCTSkip("iOS PDFKit swaps an empty crop box for the media box, so no page here has one (CHE-497)")
        #endif
        let (doc, page) = try makePage(crop: .zero, name: "crop-empty.pdf")
        withExtendedLifetime(doc) {
            let kept = page.bounds(for: .cropBox)
            print("empty crop box kept as \(kept)")
            XCTAssertEqual(kept.width, 0, "the fixture must keep an empty crop box")
            XCTAssertEqual(kept.height, 0)
            XCTAssertNil(PDFSource.renderCropBox(page: page, dpi: 144))
            // Control: a normal box on the same page does render, so nil above is the empty box.
            page.setBounds(CGRect(x: 0, y: 0, width: 100, height: 100), for: .cropBox)
            XCTAssertNotNil(PDFSource.renderCropBox(page: page, dpi: 72))
        }
    }

    /// G12: 0.4 pt at 72 DPI rounds to 0 px on both sides, so there is no raster even though the
    /// box is not empty. The kept box is checked first so a PDFKit clamp cannot fake the refusal.
    func testRenderCropBoxRefusesACropBoxThatRoundsToZeroPixels() throws {
        let (doc, page) = try makePage(crop: CGRect(x: 0, y: 0, width: 0.4, height: 0.4),
                                       name: "crop-subpixel.pdf")
        withExtendedLifetime(doc) {
            let kept = page.bounds(for: .cropBox)
            print("sub-point crop box kept as \(kept)")
            XCTAssertEqual(kept.width, 0.4, accuracy: 0.001, "the fixture must keep a sub-point crop box")
            XCTAssertEqual(kept.height, 0.4, accuracy: 0.001)
            XCTAssertNil(PDFSource.renderCropBox(page: page, dpi: 72))
            // The same box at 144 DPI is 0.8 px, which rounds to 1: it renders.
            XCTAssertNotNil(PDFSource.renderCropBox(page: page, dpi: 144))
        }
    }

    /// G11 and G12 on one side only: a crop box empty or under half a pixel on just one side has
    /// no raster either, so a guard that needed both sides bad would show up here.
    func testRenderCropBoxRefusesAOneSidedDegenerateCropBox() throws {
        let cases: [(CGRect, String)] = [
            (CGRect(x: 0, y: 0, width: 0, height: 100), "crop-0x100.pdf"),
            (CGRect(x: 0, y: 0, width: 100, height: 0), "crop-100x0.pdf"),
            (CGRect(x: 0, y: 0, width: 0.4, height: 100), "crop-0.4x100.pdf"),
            (CGRect(x: 0, y: 0, width: 100, height: 0.4), "crop-100x0.4.pdf"),
        ]
        for (crop, name) in cases {
            #if !os(macOS)
            // iOS PDFKit swaps a zero-area crop box for the media box; the 0.4 pt cases still run (CHE-497).
            if crop.width == 0 || crop.height == 0 { continue }
            #endif
            let (doc, page) = try makePage(crop: crop, name: name)
            withExtendedLifetime(doc) {
                let kept = page.bounds(for: .cropBox)
                XCTAssertEqual(kept.width, crop.width, accuracy: 0.001, "the fixture must keep \(crop), kept \(kept)")
                XCTAssertEqual(kept.height, crop.height, accuracy: 0.001, "the fixture must keep \(crop), kept \(kept)")
                XCTAssertNil(PDFSource.renderCropBox(page: page, dpi: 72), "\(crop) at 72 DPI")
            }
        }
    }

    /// G15: a zero-size bitmap cannot be allocated, so `render` throws rather than returning an
    /// empty image. Both a zero square and a zero on one side are refused.
    func testRenderThrowsWhenTheBitmapCannotBeAllocated() throws {
        let (doc, page) = try makePage(crop: nil, name: "render-zero.pdf")
        try withExtendedLifetime(doc) {
            for (w, h) in [(0, 0), (0, 10), (10, 0)] {
                XCTAssertThrowsError(try PDFSource.render(page, width: w, height: h), "\(w)x\(h)") { error in
                    XCTAssertTrue("\(error)".contains("cannot allocate"), "\(error)")
                }
            }
            // Control: a 1 px square does render, so the throws above are the zero sides.
            XCTAssertNoThrow(try PDFSource.render(page, width: 1, height: 1))
        }
    }
}
