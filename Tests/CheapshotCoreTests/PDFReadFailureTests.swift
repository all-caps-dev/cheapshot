import XCTest
import CoreGraphics
import PDFKit
@testable import CheapshotCore

/// The two document-level refusal paths in `PDFSource.pages` that nothing pinned (CHE-700, gaps G4
/// and G6 in docs/analysis/test-gaps-pdf.md): a page whose media box has no usable raster size, and
/// an OCR reader that throws. Both make the document read throw instead of returning pages.
final class PDFReadFailureTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pdf-read-failure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    struct Boom: Error {}

    /// A one-page PDF written with `media` as its media box, so PDFKit reads that box back from the
    /// file. Returns the URL, the reopened document (a page's document link is weak, so the caller
    /// keeps it alive) and its page, so a caller can assert PDFKit kept the box it
    /// was given instead of normalising it.
    func makePDF(media: CGRect, name: String) throws -> (url: URL, doc: PDFDocument, page: PDFPage) {
        let url = tmp.appendingPathComponent(name)
        var box = media
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 72, y: 72, width: 200, height: 100))
        ctx.endPDFPage()
        ctx.closePDF()
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(doc.page(at: 0))
        return (url, doc, page)
    }

    /// G4: a crafted page over the 16,384 pt side cap makes `pixelSize` nil inside `process`, and
    /// that refusal must fail the whole document read through `pages`, not only through
    /// `pixelSize` (CHE-143 fail-closed contract).
    func testPagesRefusesAPageWithAnAbsurdMediaBox() throws {
        var kept: CGFloat? = nil
        for side: CGFloat in [40_000, 20_000, 1e7, 1e20] {
            let (url, doc, page) = try makePDF(media: CGRect(x: 0, y: 0, width: side, height: 792),
                                               name: "absurd-\(Int(side.squareRoot())).pdf")
            let box = withExtendedLifetime(doc) { page.bounds(for: .mediaBox) }
            // PDFKit clamps some absurd boxes on read; a box it kept at or under the cap cannot refuse.
            guard !box.width.isFinite || box.width > 16_384 else { continue }
            // Any kept box over the 16,384 pt cap must be refused by pixelSize itself, so a raised
            // or broken cap fails here instead of skipping the fixture.
            let size = withExtendedLifetime(doc) { PDFSource.pixelSize(page) }
            XCTAssertNil(size, "kept media box \(box) is over the cap")
            // A broken cap stops here: the read below would allocate a huge bitmap.
            guard size == nil else { continue }
            kept = box.width
            // The internal overload with a reader that fails the test, so this can never reach Vision.
            XCTAssertThrowsError(try PDFSource.pages(of: url, range: nil, minConfidence: 0.3,
                                                     ocr: { (_: CGImage, _: Float) throws -> OCR.CheckedLayout in
                                                         XCTFail("the absurd page reached OCR")
                                                         throw Boom()
                                                     }),
                                 "kept media box \(box) must fail the document read") { error in
                XCTAssertTrue("\(error)".contains("media box too large or invalid"), "\(error)")
            }
        }
        XCTAssertNotNil(kept, "PDFKit clamped every absurd media box, so the refusal path was not tested")
        if let kept { print("absurd media width kept by PDFKit: \(kept)") }
    }

    /// G6: a reader that throws must propagate out of `pages` unchanged, not be swallowed into an
    /// empty page or a lane choice.
    func testPagesRethrowsAFailingOCRReader() throws {
        let (url, _, _) = try makePDF(media: CGRect(x: 0, y: 0, width: 612, height: 792), name: "ocr-throws.pdf")
        XCTAssertThrowsError(try PDFSource.pages(of: url, range: nil, minConfidence: 0.3,
                                                 ocr: { (_: CGImage, _: Float) throws -> OCR.CheckedLayout in
                                                     throw Boom()
                                                 })) { error in
            XCTAssertTrue(error is Boom, "\(error)")
        }
    }
}
