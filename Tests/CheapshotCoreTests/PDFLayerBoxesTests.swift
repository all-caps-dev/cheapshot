import XCTest
import CoreGraphics
import CoreText
import PDFKit
@testable import CheapshotCore

/// CS-61: text-layer boxes for lines a redaction rule changes, in the raster pixel space of
/// `PDFSource.renderCropBox`. Every fake secret below is committed as parts joined with the
/// join marker and assembled at runtime, so no whole secret-shaped string sits in the file.
/// No OCR runs here: the layer is what these boxes come from.
final class PDFLayerBoxesTests: XCTestCase {
    var tmp: URL!
    /// Documents are kept alive for the test: a PDFPage drawn after its PDFDocument is gone
    /// logs "Drawing a PDFPage when its PDFDocument is nil is unsupported".
    var docs: [PDFDocument] = []

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("layer-box-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        docs = []
        try? FileManager.default.removeItem(at: tmp)
    }

    func page(of url: URL) throws -> PDFPage {
        let doc = try XCTUnwrap(PDFDocument(url: url))
        docs.append(doc)
        return try XCTUnwrap(doc.page(at: 0))
    }

    /// The fixture join marker, U+27E6 U+27E7, as in GoldenTests.
    static let joinMarker = "\u{27E6}\u{27E7}"
    static func assemble(_ raw: String) -> String { raw.replacingOccurrences(of: joinMarker, with: "") }
    /// A fake live key, assembled from parts.
    static let key = assemble("sk" + joinMarker + "-" + joinMarker + "live" + joinMarker + "_"
                              + joinMarker + "51H" + joinMarker + "8q" + joinMarker + "2L")

    /// The test rule: a Redactor whose only rule matches the fake key. A test may pass the real Redactor too.
    static let keyRedactor = Redactor(rules: [Rule(name: "KEY", pattern: NSRegularExpression.escapedPattern(for: key), options: [])])

    struct Line {
        var text: String
        var x: CGFloat
        var y: CGFloat
        var size: CGFloat
        var grey: CGFloat
    }

    /// A real PDF with a real text layer, drawn with CoreText so PDFKit can read it back.
    /// The crop box and `/Rotate` are set through PDFKit and written back out, as a viewer-
    /// facing page carries them.
    func makePDF(_ lines: [Line], media: CGRect = CGRect(x: 0, y: 0, width: 612, height: 792),
                 crop: CGRect? = nil, rotation: Int = 0, name: String) throws -> URL {
        let source = tmp.appendingPathComponent("source-" + name)
        var box = media
        let ctx = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        for line in lines {
            let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
            let attr = NSAttributedString(string: line.text,
                                          attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.setFillColor(CGColor(gray: line.grey, alpha: 1))
            ctx.textPosition = CGPoint(x: line.x, y: line.y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
        let doc = try XCTUnwrap(PDFDocument(url: source))
        let page = try XCTUnwrap(doc.page(at: 0))
        if let crop { page.setBounds(crop, for: .cropBox) }
        page.rotation = rotation
        let out = tmp.appendingPathComponent(name)
        XCTAssertTrue(doc.write(to: out))
        return out
    }

    /// The line's tight glyph rectangle in PDF page space (bottom-left origin, y up), computed
    /// independently of PDFKit's selection bounds.
    func glyphRect(_ line: Line) -> CGRect {
        let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
        let attr = NSAttributedString(string: line.text,
                                      attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        let ctLine = CTLineCreateWithAttributedString(attr)
        let bounds = CTLineGetBoundsWithOptions(ctLine, .useGlyphPathBounds)
        return bounds.offsetBy(dx: line.x, dy: line.y)
    }

    /// Where a page-space rect belongs in `renderCropBox`'s raster: crop box relative, scaled by
    /// dpi/72, top-left origin, turned clockwise by `/Rotate`. Written out here so the test's
    /// expectation does not come from the implementation.
    func expectedPixels(_ rect: CGRect, crop: CGRect, rotation: Int, dpi: CGFloat) -> CGRect {
        let scale = dpi / 72
        let w = crop.width, h = crop.height
        let x0 = rect.minX - crop.minX, x1 = rect.maxX - crop.minX
        let y0 = rect.minY - crop.minY, y1 = rect.maxY - crop.minY
        func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            switch (((rotation % 360) + 360) % 360) {
            case 90:  return CGPoint(x: y * scale, y: x * scale)
            case 180: return CGPoint(x: (w - x) * scale, y: y * scale)
            case 270: return CGPoint(x: (h - y) * scale, y: (w - x) * scale)
            default:  return CGPoint(x: x * scale, y: (h - y) * scale)
            }
        }
        let corners = [map(x0, y0), map(x0, y1), map(x1, y0), map(x1, y1)]
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0,
                      width: (xs.max() ?? 0) - (xs.min() ?? 0),
                      height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    /// Mutation P2 ("skip the layer boxes"): returning [] makes this fail, because the key line
    /// must come back as exactly one box and the other two lines must not.
    func testBoxesFindsOnlyTheRedactedLine() throws {
        let lines = [
            Line(text: "Quarterly revenue grew twelve percent", x: 72, y: 720, size: 12, grey: 0),
            Line(text: "api key: " + Self.key, x: 72, y: 704, size: 12, grey: 0),
            Line(text: "Operating costs fell by three percent", x: 72, y: 688, size: 12, grey: 0),
        ]
        let url = try makePDF(lines, name: "three-lines.pdf")
        let page = try page(of: url)
        let boxes = PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.keyRedactor).boxes.map(\.rect)
        XCTAssertEqual(boxes.count, 1, "exactly the key line changes; got \(boxes)")
        let box = try XCTUnwrap(boxes.first)
        let crop = page.bounds(for: .cropBox)
        let keyRect = expectedPixels(glyphRect(lines[1]), crop: crop, rotation: 0, dpi: 144)
        let above = expectedPixels(glyphRect(lines[0]), crop: crop, rotation: 0, dpi: 144)
        let below = expectedPixels(glyphRect(lines[2]), crop: crop, rotation: 0, dpi: 144)
        XCTAssertTrue(box.contains(keyRect.insetBy(dx: 3, dy: 3)),
                      "box \(box) must cover the key line \(keyRect)")
        XCTAssertLessThan(abs(box.midY - keyRect.midY), abs(box.midY - above.midY),
                          "box \(box) sits with the key line, not the line above \(above)")
        XCTAssertLessThan(abs(box.midY - keyRect.midY), abs(box.midY - below.midY),
                          "box \(box) sits with the key line, not the line below \(below)")
    }

    /// Pale grey at a small size: Vision would miss it, but the layer still holds the line, so
    /// its box must come back.
    func testPaleGreySmallKeyStillYieldsItsBox() throws {
        let line = Line(text: "token " + Self.key, x: 72, y: 700, size: 8, grey: 0.92)
        let url = try makePDF([line], name: "pale.pdf")
        let page = try page(of: url)
        XCTAssertTrue((page.string ?? "").contains(Self.key), "the layer must hold the pale line")
        let boxes = PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.keyRedactor).boxes.map(\.rect)
        XCTAssertEqual(boxes.count, 1, "the pale key line must still produce a box; got \(boxes)")
        let box = try XCTUnwrap(boxes.first)
        let expected = expectedPixels(glyphRect(line), crop: page.bounds(for: .cropBox), rotation: 0, dpi: 144)
        XCTAssertTrue(box.contains(expected.insetBy(dx: 2, dy: 2)), "box \(box) must cover \(expected)")
    }

    /// The same page with /Rotate 90: the box must land where `renderCropBox` draws the line,
    /// inside a raster of the quarter-turned crop box's size.
    func testRotatedPageBoxIsUprightAndMatchesTheRasterSize() throws {
        let line = Line(text: "api key: " + Self.key, x: 72, y: 720, size: 12, grey: 0)
        let url = try makePDF([line], rotation: 90, name: "rotated.pdf")
        let page = try page(of: url)
        XCTAssertEqual(page.rotation, 90, "the fixture must actually be rotated")
        let image = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))
        XCTAssertEqual(image.width, 1584, "a quarter-turned 612x792 crop box at 144dpi")
        XCTAssertEqual(image.height, 1224)
        let boxes = PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.keyRedactor).boxes.map(\.rect)
        XCTAssertEqual(boxes.count, 1, "got \(boxes)")
        let box = try XCTUnwrap(boxes.first)
        let expected = expectedPixels(glyphRect(line), crop: page.bounds(for: .cropBox), rotation: 90, dpi: 144)
        XCTAssertTrue(box.contains(expected.insetBy(dx: 3, dy: 3)),
                      "box \(box) must cover the turned line \(expected)")
        XCTAssertGreaterThanOrEqual(box.minX, 0)
        XCTAssertGreaterThanOrEqual(box.minY, 0)
        XCTAssertLessThanOrEqual(box.maxX, CGFloat(image.width))
        XCTAssertLessThanOrEqual(box.maxY, CGFloat(image.height))
        // Upright: the line high on the unrotated page belongs toward the displayed top-right.
        XCTAssertGreaterThan(box.minX, CGFloat(image.width) / 2)
        XCTAssertLessThan(box.minY, CGFloat(image.height) / 2)
    }

    /// The other quarter turn, so the 270 branch of the mapping is not left unexercised.
    func testRotation270PlacesTheLineAtTheDisplayedBottomLeft() throws {
        let line = Line(text: "api key: " + Self.key, x: 72, y: 720, size: 12, grey: 0)
        let url = try makePDF([line], rotation: 270, name: "rotated270.pdf")
        let page = try page(of: url)
        let image = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))
        XCTAssertEqual(image.width, 1584)
        XCTAssertEqual(image.height, 1224)
        let boxes = PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.keyRedactor).boxes.map(\.rect)
        XCTAssertEqual(boxes.count, 1, "got \(boxes)")
        let box = try XCTUnwrap(boxes.first)
        let expected = expectedPixels(glyphRect(line), crop: page.bounds(for: .cropBox), rotation: 270, dpi: 144)
        XCTAssertTrue(box.contains(expected.insetBy(dx: 3, dy: 3)),
                      "box \(box) must cover the turned line \(expected)")
        XCTAssertLessThan(box.maxX, CGFloat(image.width) / 2)
        XCTAssertGreaterThan(box.minY, CGFloat(image.height) / 2)
    }

    /// A crop box that does not start at (0,0): boxes are relative to the crop box, the frame
    /// `renderCropBox` renders, not to the media box.
    func testOffsetCropBoxGivesBoxesRelativeToTheCropBox() throws {
        let line = Line(text: "api key: " + Self.key, x: 150, y: 400, size: 12, grey: 0)
        let crop = CGRect(x: 100, y: 150, width: 300, height: 400)
        let url = try makePDF([line], crop: crop, name: "offset-crop.pdf")
        let page = try page(of: url)
        XCTAssertEqual(page.bounds(for: .cropBox).minX, 100, "the fixture must carry the offset crop box")
        XCTAssertEqual(page.bounds(for: .cropBox).minY, 150)
        let image = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))
        XCTAssertEqual(image.width, 600)
        XCTAssertEqual(image.height, 800)
        let boxes = PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.keyRedactor).boxes.map(\.rect)
        XCTAssertEqual(boxes.count, 1, "got \(boxes)")
        let box = try XCTUnwrap(boxes.first)
        let expected = expectedPixels(glyphRect(line), crop: crop, rotation: 0, dpi: 144)
        XCTAssertTrue(box.contains(expected.insetBy(dx: 3, dy: 3)),
                      "box \(box) must cover \(expected), relative to the crop box")
        XCTAssertEqual(box.minX, expected.minX, accuracy: 6,
                       "a media-box mapping would put it at x \(line.x * 2), not \(expected.minX)")
        XCTAssertEqual(box.minY, expected.minY, accuracy: 6)
        XCTAssertLessThanOrEqual(box.maxX, 600)
        XCTAssertLessThanOrEqual(box.maxY, 800)
    }

    /// The real Redactor is what the painter will pass in: a custom rule over the same page.
    func testRealRedactorRuleProducesTheBox() throws {
        let rule = Rule(name: "APIKEY", pattern: #"sk-[a-z]+_[A-Za-z0-9]+"#)
        let redactor = Redactor(customRules: [rule])
        let lines = [
            Line(text: "Quarterly revenue grew twelve percent", x: 72, y: 720, size: 12, grey: 0),
            Line(text: "api key: " + Self.key, x: 72, y: 704, size: 12, grey: 0),
        ]
        let url = try makePDF(lines, name: "redactor.pdf")
        let page = try page(of: url)
        let boxes = PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: redactor).boxes.map(\.rect)
        XCTAssertEqual(boxes.count, 1, "got \(boxes)")
        let expected = expectedPixels(glyphRect(lines[1]), crop: page.bounds(for: .cropBox), rotation: 0, dpi: 144)
        let box = try XCTUnwrap(boxes.first)
        XCTAssertTrue(box.contains(expected.insetBy(dx: 3, dy: 3)), "box \(box) must cover \(expected)")
    }

    // MARK: - Fail-closed cases (CS-61 review, CHE-78)

    /// A rule whose pattern spans two lines, here "alpha" then "bravo".
    static let pairRedactor = Redactor(rules: [Rule(name: "PAIR", pattern: #"alpha\nbravo"#, options: [])])

    /// Distinct, usable raster rects for pure tests, one per line index.
    static func rect(_ i: Int) -> CGRect { CGRect(x: 10, y: 10 + CGFloat(i) * 20, width: 100, height: 14) }

    /// A page with no text at all, only filled shapes, built like `PDFSourceTests.makeBoxPDF`.
    func makeFillPDF(fills: [(CGRect, CGColor)], name: String) throws -> URL {
        let out = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(out as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        for (rect, colour) in fills {
            ctx.setFillColor(colour)
            ctx.fill(rect)
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return out
    }

    /// The image as RGBA bytes with a top-left origin (copied from `PDFSourceTests`).
    private func raster(_ image: CGImage) throws -> (bytes: [UInt8], width: Int, height: Int) {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        try bytes.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                              bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (bytes, w, h)
    }

    /// The bounding box of every pixel with any channel under 200: the ink the renderer drew.
    private func inkBounds(_ px: (bytes: [UInt8], width: Int, height: Int)) -> CGRect? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<px.height {
            for x in 0..<px.width {
                let i = (y * px.width + x) * 4
                guard px.bytes[i] < 200 || px.bytes[i + 1] < 200 || px.bytes[i + 2] < 200 else { continue }
                minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// A secret wrapped across two layer lines: neither line matches on its own, so a per-line
    /// check paints nothing. Both halves must be boxed, and the unrelated line must not.
    func testSecretWrappedAcrossTwoLayerLinesBoxesBothLines() {
        let texts = ["x alpha", "bravo y", "plain"]
        let lines = texts.enumerated().map { (text: $0.element, rect: Self.rect($0.offset)) }
        let result = PDFLayerBoxes.flagged(lines, pageString: texts.joined(separator: "\n"), redactor: Self.pairRedactor)
        XCTAssertEqual(result.boxes.map(\.rect), [Self.rect(0), Self.rect(1)], "got \(result)")
        XCTAssertEqual(result.unplaced, 0)
        XCTAssertEqual(result.layerLines, 3)
    }

    /// A rule spanning three lines collapses them into one token, so the redacted page has fewer
    /// lines and `Masker.flag` skips its whole-page check. The whole span must still be boxed.
    func testRuleThatChangesTheLineCountBoxesTheWholeSpan() {
        let redactor = Redactor(rules: [Rule(name: "SPAN", pattern: #"BEGIN\nmiddle\nEND"#, options: [])])
        let texts = ["one", "BEGIN", "middle", "END", "five"]
        let lines = texts.enumerated().map { (text: $0.element, rect: Self.rect($0.offset)) }
        let result = PDFLayerBoxes.flagged(lines, pageString: texts.joined(separator: "\n"), redactor: redactor)
        XCTAssertEqual(result.boxes.map(\.rect), [Self.rect(1), Self.rect(2), Self.rect(3)], "got \(result)")
        XCTAssertEqual(result.unplaced, 0)
        XCTAssertEqual(result.layerLines, 5)
    }

    /// The oracle is the rendered pixels, not a copy of the mapping: on every rotation, with an
    /// offset crop box, the padded box `Masker.paint` would fill covers every inked pixel, and
    /// the unpadded box is no larger than one line (a whole-page box fails the area bound).
    func testPaintedBoxCoversTheRenderedInkOnEveryRotation() throws {
        let line = Line(text: "api key: " + Self.key, x: 150, y: 400, size: 12, grey: 0)
        let crop = CGRect(x: 100, y: 150, width: 300, height: 400)
        for rotation in [0, 90, 180, 270] {
            let url = try makePDF([line], crop: crop, rotation: rotation, name: "ink-\(rotation).pdf")
            let page = try page(of: url)
            XCTAssertEqual(page.bounds(for: .cropBox), crop, "the fixture must carry the offset crop box")
            XCTAssertEqual(page.rotation, rotation, "the fixture must actually be rotated")
            let image = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))
            let ink = try XCTUnwrap(inkBounds(try raster(image)), "rotation \(rotation): nothing was drawn")
            let result = PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.keyRedactor)
            XCTAssertEqual(result.boxes.count, 1, "rotation \(rotation): got \(result)")
            XCTAssertEqual(result.unplaced, 0, "rotation \(rotation)")
            let box = try XCTUnwrap(result.boxes.first).rect
            let painted = Masker.painted(box, width: image.width, height: image.height)
            XCTAssertTrue(painted.contains(ink), "rotation \(rotation): painted \(painted) must cover ink \(ink)")
            XCTAssertLessThanOrEqual(box.width * box.height, 3 * ink.width * ink.height,
                                     "rotation \(rotation): box \(box) is more than one line around ink \(ink)")
        }
    }

    /// A flagged line PDFKit gave no usable bounds for: it cannot be boxed, so it must be
    /// counted, never silently dropped.
    func testFlaggedLineWithoutUsableBoundsIsCountedNotDropped() {
        let text = "api key: " + Self.key
        let result = PDFLayerBoxes.flagged([(text: text, rect: .zero)], pageString: text, redactor: Self.keyRedactor)
        XCTAssertEqual(result.boxes, [])
        XCTAssertEqual(result.unplaced, 1)
        XCTAssertEqual(result.layerLines, 1)
    }

    /// No text layer: no boxes and nothing unplaced, and `layerLines == 0` tells the caller the
    /// layer could not help (only OCR can).
    func testPageWithoutATextLayerReportsZeroLayerLines() throws {
        let url = try makeFillPDF(fills: [(CGRect(x: 100, y: 100, width: 200, height: 50), CGColor(gray: 0, alpha: 1))],
                                  name: "no-text.pdf")
        let page = try page(of: url)
        let result = PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.keyRedactor)
        XCTAssertEqual(result.boxes, [])
        XCTAssertEqual(result.unplaced, 0)
        XCTAssertEqual(result.layerLines, 0)
    }

    /// The page string holds a hit that no line, pair or span of the layer lines accounts for
    /// (the selection order disagrees with `page.string`): no box can be placed, so it is counted.
    func testPageHitThatNoLineAccountsForIsCountedUnplaced() {
        let lines = ["alpha", "plain", "bravo"].enumerated().map { (text: $0.element, rect: Self.rect($0.offset)) }
        let result = PDFLayerBoxes.flagged(lines, pageString: "alpha\nbravo\nplain", redactor: Self.pairRedactor)
        XCTAssertEqual(result.boxes, [])
        XCTAssertEqual(result.unplaced, 1)
    }

    /// The same disagreement on a page where another line is boxed: one placed hit must not
    /// hide a second hit that no line accounts for (pre-push review finding).
    func testUnaccountedPageHitIsCountedEvenWhenAnotherLineIsBoxed() {
        let redactor = Redactor(rules: [
            Rule(name: "PAIR", pattern: #"alpha\nbravo"#, options: []),
            Rule(name: "KEY", pattern: NSRegularExpression.escapedPattern(for: Self.key), options: []),
        ])
        let keyLine = "api key: " + Self.key
        let lines = ["alpha", "plain", "bravo", keyLine].enumerated().map { (text: $0.element, rect: Self.rect($0.offset)) }
        let result = PDFLayerBoxes.flagged(lines, pageString: "alpha\nbravo\n" + keyLine + "\nplain", redactor: redactor)
        XCTAssertEqual(result.boxes.map(\.rect), [Self.rect(3)], "got \(result)")
        XCTAssertEqual(result.unplaced, 1, "the alpha/bravo hit in the page text has no box")
    }

    // MARK: - Fable diff review (CHE-78)

    /// An open-ended rule: it matches as much of a token as it can see.
    static let openRedactor = Redactor(rules: [Rule(name: "KEY", pattern: "KEY[a-z0-9]+", options: [])])

    /// The token is whole in page.string but split across two layer lines: the layer matches only
    /// its first half, so the counts agree while the second half stays unboxed. It must count.
    func testTokenWholeInPageStringButSplitInTheLayerIsCounted() {
        let lines = ["api key: KEYabc", "123xyz tail"].enumerated().map { (text: $0.element, rect: Self.rect($0.offset)) }
        let result = PDFLayerBoxes.flagged(lines, pageString: "api key: KEYabc123xyz tail", redactor: Self.openRedactor)
        XCTAssertEqual(result.boxes.map(\.rect), [Self.rect(0)], "got \(result)")
        XCTAssertEqual(result.unplaced, 1, "the second half of the token has no box")
    }

    /// The same on a real PDF: three lines drawn lowest first, so page.string joins the second and
    /// third visual lines with no break while selectionsByLine() splits them.
    func testOutOfOrderDrawingThatSplitsATokenIsCounted() throws {
        let url = tmp.appendingPathComponent("out-of-order.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        for (text, y) in [("123xyz and more words", CGFloat(688)), ("An ordinary first line", 720), ("the secret is KEYabc", 704)] {
            let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
            let attr = NSAttributedString(string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.textPosition = CGPoint(x: 72, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
        let page = try page(of: url)
        let string = page.string ?? ""
        // The fixture only means something while page.string holds the token whole.
        XCTAssertTrue(string.contains("KEYabc123xyz"), "fixture no longer joins the token in page.string: \(string.debugDescription)")
        let result = PDFLayerBoxes.boxes(page: page, dpi: 144, redactor: Self.openRedactor)
        XCTAssertEqual(result.unplaced, 1, "the split token's second half has no box; got \(result)")
    }

    /// A two-line rule where the layer pairs the cue with a different second line than
    /// page.string does: the counts agree, but the value page.string pairs it with is unboxed.
    func testTwoLineRuleThatPairsDifferentlyInTheLayerIsCounted() {
        let redactor = Redactor(rules: [Rule(name: "CREDS", pattern: #"creds-begin\n[0-9a-f]{8}"#, options: [])])
        let lines = ["creds-begin", "0badf00d", "deadbeef"].enumerated().map { (text: $0.element, rect: Self.rect($0.offset)) }
        let result = PDFLayerBoxes.flagged(lines, pageString: "creds-begin\ndeadbeef\n0badf00d", redactor: redactor)
        XCTAssertEqual(result.boxes.map(\.rect), [Self.rect(0), Self.rect(1)], "got \(result)")
        XCTAssertEqual(result.unplaced, 1, "deadbeef follows the cue in page.string and has no box")
    }

    /// Pins step 1's cross-line checks (Masker.flag): a lookbehind rule changes only the value
    /// line, and only when it is read after the cue line, so a plain per-line check misses it.
    /// The line count is kept, and another line on the page is boxed too.
    func testCrossLineHitThatKeepsTheLineCountBoxesTheValueLine() {
        let redactor = Redactor(rules: [
            Rule(name: "VAL", pattern: #"(?<=cue-line\n)[0-9a-f]{8}"#, options: []),
            Rule(name: "KEY", pattern: "KEY[a-z0-9]+", options: []),
        ])
        let texts = ["cue-line", "deadbeef", "plain", "has KEYabc"]
        let lines = texts.enumerated().map { (text: $0.element, rect: Self.rect($0.offset)) }
        let result = PDFLayerBoxes.flagged(lines, pageString: texts.joined(separator: "\n"), redactor: redactor)
        let rects = result.boxes.map(\.rect)
        XCTAssertTrue(rects.contains(Self.rect(1)), "the value line must be boxed; got \(result)")
        XCTAssertTrue(rects.contains(Self.rect(3)), "the KEY line must be boxed; got \(result)")
        XCTAssertFalse(rects.contains(Self.rect(2)), "the plain line must not be boxed; got \(result)")
        XCTAssertEqual(result.unplaced, 0)
    }
}
