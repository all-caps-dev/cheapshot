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

    /// A bitmap of `text` (Menlo, black on white, 2 px per point) and its glyph bounds in bitmap
    /// pixels, bottom-left origin.
    static func picture(_ text: String, widthPt: CGFloat, heightPt: CGFloat) throws -> (image: CGImage, ink: CGRect) {
        let w = Int(widthPt * 2), h = Int(heightPt * 2)
        let ctx = try RedactEngineTests.context(w, h)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Menlo" as CFString, 24, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
        let origin = CGPoint(x: 12, y: 18)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.textPosition = origin
        CTLineDraw(line, ctx)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).offsetBy(dx: origin.x, dy: origin.y)
        return (try XCTUnwrap(ctx.makeImage()), ink)
    }

    func testCardFixtureEveryKeyBlackAndNoTextLeft() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("redact-pdf-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let normal = T.normalLines
        let layerKey = T.keyLine(y: 640)
        let paleKey = T.keyLine(y: 600, grey: 0.85)
        let pictureRect = CGRect(x: 72, y: 520, width: 468, height: 30)
        let pic = try Self.picture("token " + T.key, widthPt: pictureRect.width, heightPt: pictureRect.height)

        // The page: CoreText lines in the text layer, the picture as an image with no text.
        let url = tmp.appendingPathComponent("card.pdf")
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &media, nil))
        ctx.beginPDFPage(nil)
        for line in normal + [layerKey, paleKey] {
            let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
            let attr = NSAttributedString(string: line.text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.setFillColor(CGColor(gray: line.grey, alpha: 1))
            ctx.textPosition = CGPoint(x: line.x, y: line.y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        ctx.draw(pic.image, in: pictureRect)
        ctx.endPDFPage()
        ctx.closePDF()
        let data = try Data(contentsOf: url)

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
        let crop = media
        for (name, rect) in [("layer key", T.glyphRect(layerKey)), ("pale key", T.glyphRect(paleKey))] {
            let px = T.expectedPixels(rect, crop: crop, rotation: 0)
            XCTAssertLessThanOrEqual(pixels.worst(in: px).brightest, 60, "\(name) must be black")
        }
        // The picture key's ink, bitmap pixels (2 per point) to page points to output pixels.
        let inkPt = CGRect(x: pictureRect.minX + pic.ink.minX / 2, y: pictureRect.minY + pic.ink.minY / 2,
                           width: pic.ink.width / 2, height: pic.ink.height / 2)
        // The token half of the picture line (the right two thirds): "token " may be left as words.
        let tokenPt = CGRect(x: inkPt.minX + inkPt.width / 3, y: inkPt.minY, width: inkPt.width * 2 / 3, height: inkPt.height)
        XCTAssertLessThanOrEqual(pixels.worst(in: T.expectedPixels(tokenPt, crop: crop, rotation: 0)).brightest, 60,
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
