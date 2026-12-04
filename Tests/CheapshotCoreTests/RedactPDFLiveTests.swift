// Swift. CHE-79 (CS-62): `Redact.pdf` end to end with real Vision. Every test in this file calls
// Vision: run it under the Vision lock.
//
// The card's fixture: one page with ordinary lines, a key in the text layer, the same kind of key
// in pale grey (the text layer holds it whether or not Vision reads it), and a key that exists
// only as a picture (no text layer, so only OCR can find it). All three keys come out black,
// ordinary lines are left alone, and the copy has no text a viewer could select or extract.
//
// The fake key is built from parts and is not a real credential.
import XCTest
import CoreGraphics
import CoreText
import PDFKit
@testable import CheapshotCore
import CheapshotPortable

final class RedactPDFLiveTests: XCTestCase {
    typealias T = RedactPDFTests

    func testCardFixtureEveryKeyBlackAndNoTextLeft() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("redact-pdf-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // The page is built in Fixtures/PDFFixtures.swift (CHE-80), shared with the stub-OCR test.
        let card = try PDFFixtures.cardPage(in: tmp)
        let normal = T.normalLines
        let layerKey = card.layerKey, paleKey = card.paleKey
        let data = card.data

        guard case .written(let copy) = try Redact.pdf(data: data, redactor: Redactor()) else {
            return XCTFail("expected written")
        }
        XCTAssertEqual(FlatPDFCheck.check(copy.data), [])
        let doc = try XCTUnwrap(PDFDocument(data: copy.data))
        XCTAssertEqual(doc.pageCount, 1)
        XCTAssertEqual(doc.string ?? "", "")
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertEqual(page.annotations.count, 0)
        XCTAssertGreaterThanOrEqual(copy.pages.first?.layerBoxes ?? 0, 2, "both layer keys boxed from the text layer")

        let image = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: T.dpi))
        let pixels = try RedactEngineTests.Pixels(image)
        let crop = card.media
        for (name, rect) in [("layer key", T.glyphRect(layerKey)), ("pale key", T.glyphRect(paleKey))] {
            let px = T.expectedPixels(rect, crop: crop, rotation: 0)
            XCTAssertLessThanOrEqual(pixels.worst(in: px).brightest, 60, "\(name) must be black")
        }
        XCTAssertLessThanOrEqual(pixels.worst(in: T.expectedPixels(card.pictureToken, crop: crop, rotation: 0)).brightest, 60,
                                 "the picture-only key must be black")
        let normalPx = T.expectedPixels(T.glyphRect(normal[0]), crop: crop, rotation: 0)
        XCTAssertLessThan(pixels.worst(in: normalPx).darkShare, 0.5, "an ordinary line is left alone")
    }

    /// A page that holds nothing but a key (CHE-79 review): once the layer hit is painted, Vision
    /// reads nothing, and the page is written from scratch instead of refusing the document.
    func testPageWithOnlyAKeyIsWritten() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("redact-pdf-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let key = T.keyLine()
        let url = tmp.appendingPathComponent("key-only.pdf")
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &media, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, key.size, nil)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.textPosition = CGPoint(x: key.x, y: key.y)
        CTLineDraw(CTLineCreateWithAttributedString(
            NSAttributedString(string: key.text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])), ctx)
        ctx.endPDFPage()
        ctx.closePDF()

        guard case .written(let copy) = try Redact.pdf(data: try Data(contentsOf: url), redactor: Redactor()) else {
            return XCTFail("expected written")
        }
        XCTAssertEqual(FlatPDFCheck.check(copy.data), [])
        XCTAssertEqual(copy.pages.first?.reason, .masked)
        let doc = try XCTUnwrap(PDFDocument(data: copy.data))
        XCTAssertEqual(doc.string ?? "", "")
        let image = try XCTUnwrap(PDFSource.renderCropBox(page: try XCTUnwrap(doc.page(at: 0)), dpi: T.dpi))
        let px = T.expectedPixels(T.glyphRect(key), crop: media, rotation: 0)
        XCTAssertLessThanOrEqual(try RedactEngineTests.Pixels(image).worst(in: px).brightest, 60, "the key must be black")
    }
}
