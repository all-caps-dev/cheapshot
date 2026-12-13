import XCTest
import CoreGraphics
import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers
@testable import CheapshotCore

final class PDFSourceTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        VisionWarmUp.ensure()  // a cold Vision's model compile outlasts the 25 s read budget (CHE-737)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pdf-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    enum Page { case text([String], font: String); case blank }

    /// A real PDF with a real text layer, drawn with CoreText so PDFKit can read it back.
    func makePDF(_ pages: [Page], name: String = "t.pdf") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for page in pages {
            ctx.beginPDFPage(nil)
            switch page {
            case .text(let lines, let fontName):
                let font = CTFontCreateWithName(fontName as CFString, 12, nil)
                var y: CGFloat = 720
                for l in lines {
                    let attr = NSAttributedString(string: l, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
                    ctx.textPosition = CGPoint(x: 72, y: y)
                    CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
                    y -= 16
                }
            case .blank:
                ctx.setFillColor(CGColor(gray: 0.9, alpha: 1))
                ctx.fill(CGRect(x: 72, y: 72, width: 200, height: 100))
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    /// A page whose visible words are pixels (an image, so no text layer of their own) with an
    /// invisible text layer on top, the way an OCR'd scan is built. `layer` is what PDFKit reads
    /// back; `visible` is what a person, and Vision, sees. Making them disagree is the bug.
    func makeScanWithLayerPDF(visible: [String], layer: [String], name: String = "scan.pdf") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        // The visible words, drawn into a 2x bitmap and placed as an image.
        let bmp = try XCTUnwrap(CGContext(data: nil, width: 1224, height: 1584, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bmp.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); bmp.fill(CGRect(x: 0, y: 0, width: 1224, height: 1584))
        let font = CTFontCreateWithName("Helvetica" as CFString, 28, nil)
        var y: CGFloat = 1440
        for l in visible {
            let attr = NSAttributedString(string: l, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            bmp.textPosition = CGPoint(x: 144, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), bmp)
            y -= 48
        }
        ctx.draw(try XCTUnwrap(bmp.makeImage()), in: box)
        // The text layer, invisible, at the same positions in points.
        ctx.setTextDrawingMode(.invisible)
        let small = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        y = 720
        for l in layer {
            let attr = NSAttributedString(string: l, attributes: [kCTFontAttributeName as NSAttributedString.Key: small])
            ctx.textPosition = CGPoint(x: 72, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            y -= 24
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    static let prose = ["Quarterly revenue grew twelve percent this year",
                        "Operating costs fell by three percent overall",
                        "The board approved the budget for next spring"]

    /// Reported 2026-09-29 on real papers: the layer was `! " % &` and the old 20-character test
    /// took it as text, so the garbage came out instead of the words on the page.
    func testGarbledTextLayerFallsBackToOCR() throws {
        let garbage = ["! \" % & ' ! \" % & ' ! \" %", "\" % ! & ' \" % ! & ' \" %", "% & ! \" ' % & ! \" ' %"]
        let url = try makeScanWithLayerPDF(visible: Self.prose, layer: garbage)
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        XCTAssertGreaterThanOrEqual((page.string ?? "").filter { !$0.isWhitespace }.count, PDFSource.scanLaneThreshold,
                                    "the fixture must pass the old character-count test, or it does not reproduce the bug")
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3).pages[0]
        XCTAssertEqual(p.lane, .scan)
        let text = Layout.text(p.lines)
        XCTAssertTrue(text.contains("revenue grew twelve"), text)
        XCTAssertFalse(text.contains("! \" %"), text)
    }

    /// The other report: a layer that reads as words but silently leaves out a line.
    func testTextLayerThatDropsALineFallsBackToOCR() throws {
        let url = try makeScanWithLayerPDF(visible: Self.prose, layer: [Self.prose[0], Self.prose[2]])
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3).pages[0]
        XCTAssertEqual(p.lane, .scan)
        XCTAssertTrue(Layout.text(p.lines).contains("costs fell by three"), Layout.text(p.lines))
    }

    /// A layer that says what the page shows stays on the text lane, exact and unfenced.
    func testFaithfulTextLayerStaysOnTheTextLane() throws {
        let url = try makeScanWithLayerPDF(visible: Self.prose, layer: Self.prose)
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3).pages[0]
        XCTAssertEqual(p.lane, .text)
        XCTAssertEqual(p.lines.map(\.text), Self.prose)
    }

    func testForceOCRSkipsAGoodTextLayer() throws {
        let url = try makePDF([.text(Self.prose, font: "Helvetica")])
        XCTAssertEqual(try PDFSource.pages(of: url, range: nil, minConfidence: 0.3).pages[0].lane, .text)
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3, forceOCR: true).pages[0]
        XCTAssertEqual(p.lane, .scan)
        XCTAssertTrue(Layout.text(p.lines).contains("Operating costs fell"), Layout.text(p.lines))
    }

    /// The comparison itself, without Vision: which OCR lines the layer does not account for.
    func testLayerMissesCountsOnlyLinesTheLayerLacks() {
        let layer = Self.prose.joined(separator: "\n")
        XCTAssertEqual(PDFSource.layerMisses(layer: layer, ocrLines: Self.prose), 0)
        // OCR noise on one word of a line is not a missing line.
        XCTAssertEqual(PDFSource.layerMisses(layer: layer, ocrLines: ["Quarterly revenue grew twelve percenl this year"]), 0)
        XCTAssertEqual(PDFSource.layerMisses(layer: layer, ocrLines: ["Staff numbers stayed flat across every region"]), 1)
        XCTAssertEqual(PDFSource.layerMisses(layer: "! \" % & ' ! \" % &", ocrLines: Self.prose), 3)
        // Too few words to judge: headings, code, page numbers never count against the layer.
        XCTAssertEqual(PDFSource.layerMisses(layer: layer, ocrLines: ["Table 3", "def main():", "264"]), 0)
        // A ligature in the layer and the plain letters in OCR are the same word.
        XCTAssertEqual(PDFSource.layerMisses(layer: "the ﬁnal ﬁgures were ﬁled on time", ocrLines: ["the final figures were filed on time"]), 0)
    }

    func testTextLaneReadsLinesWithBoxesAndMonospaceFence() throws {
        let url = try makePDF([.text(["def main():", "return 1", "print(main())"], font: "Menlo")])
        let doc = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3)
        XCTAssertEqual(doc.pageCount, 1)
        XCTAssertEqual(doc.pages.count, 1)
        let p = doc.pages[0]
        XCTAssertEqual(p.n, 1)
        XCTAssertEqual(p.lane, .text)
        XCTAssertEqual(p.lines.map(\.text), ["def main():", "return 1", "print(main())"])
        XCTAssertEqual(p.lines.map(\.n), [1, 2, 3])
        XCTAssertTrue(p.lines.allSatisfy { $0.confidence == 1.0 })
        XCTAssertTrue(p.lines.allSatisfy(\.fenced), "Menlo is fixed pitch, so the lines are fenced")
        XCTAssertEqual(p.lines[0].bbox.minX, 72, accuracy: 3)
        XCTAssertLessThan(p.lines[0].bbox.minY, p.lines[1].bbox.minY, "top-left origin: first line has the smaller y")
        XCTAssertEqual(p.width, 1224); XCTAssertEqual(p.height, 1584)
        XCTAssertEqual(PDFSource.text(of: doc), "--- page 1 ---\n```\ndef main():\nreturn 1\nprint(main())\n```")
    }

    func testProportionalFontIsNotFenced() throws {
        let url = try makePDF([.text(["Quarterly report", "Revenue grew twelve percent."], font: "Helvetica")])
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3).pages[0]
        XCTAssertEqual(p.lane, .text)
        XCTAssertFalse(p.lines.contains(where: \.fenced))
    }

    func testScanLaneForPageWithoutText() throws {
        let url = try makePDF([.blank])
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3).pages[0]
        XCTAssertEqual(p.lane, .scan)       // OCR content is not asserted; a grey box has no text
        XCTAssertEqual(p.width, 1224)
    }

    // MARK: - checked OCR per page (CHE-41, CS-10b)

    /// A checked reader for `PDFSource.pages(ocr:)` that runs OCR.checked's real retry decision
    /// over scripted passes instead of Vision: every pass is timed as cold (10 s) and pass i
    /// returns `passes[i]` (the last one repeats). The probe finds nothing, so only the empty or
    /// cold rules can ask for the retry.
    func scripted(_ passes: [[String]], screenshotLike: Bool = false) -> (CGImage, Float) throws -> OCR.CheckedLayout {
        var i = 0
        return { _, _ in
            var clock = 0.0
            return try OCR.checked(
                screenshotLike: screenshotLike,
                run: {
                    defer { i += 1 }
                    let texts = passes[min(i, passes.count - 1)]
                    return texts.enumerated().map { RenderedLine(n: $0.offset + 1, text: $0.element,
                                                                 bbox: CGRect(x: 10, y: 10 + 30 * $0.offset, width: 200, height: 20),
                                                                 confidence: 0.9, fenced: false) }
                },
                probe: { [] },
                now: { defer { clock += 10 }; return clock })
        }
    }

    /// The card's acceptance: a scanned page whose cold first pass reads empty is read again,
    /// the retry's lines are the page, and the page says so.
    func testColdEmptyScanPageIsRetriedAndReported() throws {
        let url = try makePDF([.blank])
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3,
                                    ocr: scripted([[], ["Recovered on the warm second pass"]])).pages[0]
        XCTAssertEqual(p.lane, .scan)
        XCTAssertEqual(p.lines.map(\.text), ["Recovered on the warm second pass"])
        XCTAssertEqual(p.ocrStatus, .ok)
        XCTAssertTrue(p.retried)
        XCTAssertFalse(p.thin)
    }

    /// Still empty after the retry: the page reports "empty" with the retry, so a caller can tell
    /// a failed read from a page with no text.
    func testScanPageStillEmptyAfterRetryReportsEmpty() throws {
        let url = try makePDF([.blank])
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3, ocr: scripted([[]])).pages[0]
        XCTAssertEqual(p.lane, .scan)
        XCTAssertTrue(p.lines.isEmpty)
        XCTAssertEqual(p.ocrStatus, .empty)
        XCTAssertTrue(p.retried)
    }

    /// A text-lane page is judged by the same checked pass, and carries what that pass reported.
    func testTextLanePageCarriesTheCheckedPass() throws {
        let url = try makePDF([.text(Self.prose, font: "Helvetica")])
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3, ocr: scripted([[], Self.prose])).pages[0]
        XCTAssertEqual(p.lane, .text)
        XCTAssertEqual(p.lines.map(\.text), Self.prose, "the layer's lines, not the OCR's")
        XCTAssertEqual(p.ocrStatus, .ok)
        XCTAssertTrue(p.retried)
    }

    /// Real Vision: every page PDFSource reads carries a status. A blank white page is
    /// screenshot-like, so its empty read is retried and still reports "empty".
    func testRealReadReportsStatusPerPage() throws {
        let url = try makePDF([.text(Self.prose, font: "Helvetica"), .blank])
        let pages = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3).pages
        XCTAssertEqual(pages[0].ocrStatus, .ok)
        XCTAssertEqual(pages[1].ocrStatus, .empty)
        XCTAssertTrue(pages[1].retried, "an empty read of a flat page is always retried")
    }

    /// A page built by hand, not read, has no status.
    func testHandBuiltPageHasNoStatus() {
        let p = PDFPageResult(n: 1, lane: .text, lines: [], width: 1, height: 1)
        XCTAssertNil(p.ocrStatus)
        XCTAssertFalse(p.retried)
        XCTAssertFalse(p.thin)
    }

    func testPageRangeAndValidation() throws {
        let url = try makePDF([.text(["one"], font: "Helvetica"), .text(["two two two two two"], font: "Helvetica"), .text(["three three three three"], font: "Helvetica")])
        let doc = try PDFSource.pages(of: url, range: 2...2, minConfidence: 0.3)
        XCTAssertEqual(doc.pageCount, 3)
        XCTAssertEqual(doc.pages.map(\.n), [2])
        XCTAssertThrowsError(try PDFSource.pages(of: url, range: 3...4, minConfidence: 0.3))
        XCTAssertThrowsError(try PDFSource.pages(of: tmp.appendingPathComponent("missing.pdf"), range: nil, minConfidence: 0.3))
    }

    /// A locked document opens: `PDFDocument(url:)` returns non-nil with a real `pageCount`, but
    /// every `page.string` is nil and every render is blank. Without the guard the whole file went
    /// to the scan lane, OCR'd to nothing, and exited 0 with a fabricated saving.
    func testPasswordProtectedPDFThrows() throws {
        let plain = try makePDF([.text(["a page with plenty of readable text on it"], font: "Helvetica")], name: "plain.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: plain))
        let locked = tmp.appendingPathComponent("locked.pdf")
        XCTAssertTrue(doc.write(to: locked, withOptions: [.userPasswordOption: "x", .ownerPasswordOption: "x"]))
        let reopened = try XCTUnwrap(PDFDocument(url: locked))
        XCTAssertTrue(reopened.isLocked, "the fixture has to actually be locked")
        XCTAssertGreaterThan(reopened.pageCount, 0, "and to report pages, which is what fooled the scan lane")
        XCTAssertThrowsError(try PDFSource.pages(of: locked, range: nil, minConfidence: 0.3)) { error in
            XCTAssertTrue("\(error)".contains("password-protected"), "\(error)")
            XCTAssertTrue("\(error)".contains("locked.pdf"), "\(error)")
        }
    }

    func testSHA256() throws {
        let f = tmp.appendingPathComponent("abc.bin")
        try Data("abc".utf8).write(to: f)
        XCTAssertEqual(try PDFSource.sha256(of: f), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let url = try makePDF([.blank], name: "s.pdf")
        XCTAssertEqual(try PDFSource.pages(of: url, range: nil, minConfidence: 0.3).sha256, try PDFSource.sha256(of: url))
    }

    /// A one-page PDF whose media box does not start at the origin, with one filled bar whose
    /// position in the render is known exactly: 10pt in from the box's left edge and 50pt down
    /// from its top, so at 2x the ink must land at x 20-220, y 100-200 from the top-left.
    func makeOffsetBoxPDF(name: String = "offset.pdf") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 50, y: 100, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 60, y: 792, width: 100, height: 50))
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    /// A one-page PDF, no text layer, with a filled bar high on the page: far enough up that a
    /// quarter-turn maps it past 612pt horizontally, so it clips away entirely if the bitmap is
    /// sized from the unrotated box. That is what makes the blank-render assertion below bite.
    func makeHighBarPDF(name: String = "bar.pdf") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 72, y: 700, width: 200, height: 60))
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    /// The same document with `/Rotate` set on its first page, written back out by PDFKit.
    func rotated(_ url: URL, by degrees: Int, name: String) throws -> URL {
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(doc.page(at: 0))
        page.rotation = degrees
        let out = tmp.appendingPathComponent(name)
        XCTAssertTrue(doc.write(to: out))
        return out
    }

    /// How much of the bitmap is not white, and where that ink sits in top-left pixel coordinates.
    /// A rendered page that comes back blank is the bug this measures; OCR would not catch it.
    func ink(_ image: CGImage) throws -> (fraction: Double, box: CGRect) {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        try bytes.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                              bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var n = 0, minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                guard bytes[i] < 240 || bytes[i + 1] < 240 || bytes[i + 2] < 240 else { continue }
                n += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard n > 0 else { return (0, .null) }
        return (Double(n) / Double(w * h),
                CGRect(x: CGFloat(minX), y: CGFloat(minY), width: CGFloat(maxX - minX + 1), height: CGFloat(maxY - minY + 1)))
    }

    func testRotatedPageRendersItsInkAndSwapsTheBitmap() throws {
        let url = try rotated(try makeHighBarPDF(name: "upright.pdf"), by: 90, name: "turned.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertEqual(page.rotation, 90)
        // bounds(for:) ignores /Rotate, so the size has to come from pixelSize, not from the box.
        XCTAssertEqual(page.bounds(for: .mediaBox).width, 612)
        let size = try XCTUnwrap(PDFSource.pixelSize(page))
        XCTAssertEqual(size.width, 1584); XCTAssertEqual(size.height, 1224)
        let measured = try ink(try PDFSource.render(page, width: size.width, height: size.height))
        XCTAssertGreaterThan(measured.fraction, 0.005, "a quarter-turned page must not render blank")
        let p = try PDFSource.pages(of: url, range: nil, minConfidence: 0.3).pages[0]
        XCTAssertEqual(p.lane, .scan)
        XCTAssertEqual(p.width, 1584); XCTAssertEqual(p.height, 1224)
    }

    func testOffsetMediaBoxIsNotShiftedTwice() throws {
        let url = try makeOffsetBoxPDF()
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox).minX, 50)
        let size = try XCTUnwrap(PDFSource.pixelSize(page))
        XCTAssertEqual(size.width, 1224); XCTAssertEqual(size.height, 1584)
        let measured = try ink(try PDFSource.render(page, width: size.width, height: size.height))
        XCTAssertGreaterThan(measured.fraction, 0.005)
        XCTAssertEqual(measured.box.minX, 20, accuracy: 3, "the bar sits 10pt in from the box's left edge")
        XCTAssertEqual(measured.box.maxX, 220, accuracy: 3)
        XCTAssertEqual(measured.box.minY, 100, accuracy: 3, "and 50pt down from the box's top edge")
        XCTAssertEqual(measured.box.maxY, 200, accuracy: 3)
    }

    // MARK: - Crop box render (NOV-154)

    /// A one-page PDF with explicit boxes and optional fills. The crop box and /Rotate are set
    /// through PDFKit and written back out, the way a viewer-facing page carries them.
    func makeBoxPDF(media: CGRect, crop: CGRect?, rotation: Int, fills: [(CGRect, CGColor)],
                    name: String) throws -> URL {
        let source = tmp.appendingPathComponent("source-" + name)
        var box = media
        let ctx = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        for (rect, colour) in fills {
            ctx.setFillColor(colour)
            ctx.fill(rect)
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

    /// The image as RGBA bytes with a top-left origin, for probing single pixels.
    func raster(_ image: CGImage) throws -> (bytes: [UInt8], width: Int, height: Int) {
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

    func pixel(_ px: (bytes: [UInt8], width: Int, height: Int), x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let i = (y * px.width + x) * 4
        return (px.bytes[i], px.bytes[i + 1], px.bytes[i + 2])
    }

    func isRed(_ px: (bytes: [UInt8], width: Int, height: Int), x: Int, y: Int) -> Bool {
        let p = pixel(px, x: x, y: y)
        return p.r > 200 && p.g < 80 && p.b < 80
    }

    func hasBlue(_ px: (bytes: [UInt8], width: Int, height: Int)) -> Bool {
        for i in stride(from: 0, to: px.bytes.count, by: 4) {
            if px.bytes[i] < 80 && px.bytes[i + 1] < 80 && px.bytes[i + 2] > 200 { return true }
        }
        return false
    }

    /// The raster is what a viewer shows, so its size comes from the crop box at the chosen DPI.
    func testCropBoxRenderSizesTheCropBoxAtTheChosenDPI() throws {
        let url = try makeBoxPDF(media: CGRect(x: 0, y: 0, width: 612, height: 792),
                                 crop: CGRect(x: 0, y: 0, width: 300, height: 400),
                                 rotation: 0, fills: [], name: "crop-size.pdf")
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        XCTAssertEqual(page.bounds(for: .cropBox).width, 300, "the fixture must carry the crop box")
        XCTAssertEqual(page.bounds(for: .cropBox).height, 400)
        let at144 = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))
        XCTAssertEqual(at144.width, 600)
        XCTAssertEqual(at144.height, 800)
        let at72 = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 72))
        XCTAssertEqual(at72.width, 300)
        XCTAssertEqual(at72.height, 400)
    }

    /// /Rotate 90 turns the page clockwise for display, so a marker in the crop box's top-left
    /// corner (unrotated) belongs at the displayed top-right. Checked by pixel colour, not by eye.
    func testCropBoxRenderIsUprightPerRotation() throws {
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        let url = try makeBoxPDF(media: CGRect(x: 0, y: 0, width: 612, height: 792),
                                 crop: CGRect(x: 0, y: 0, width: 300, height: 400),
                                 rotation: 90,
                                 fills: [(CGRect(x: 0, y: 380, width: 20, height: 20), red)],
                                 name: "crop-rotated.pdf")
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        XCTAssertEqual(page.rotation, 90, "the fixture must actually be rotated")
        let image = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))
        XCTAssertEqual(image.width, 800)
        XCTAssertEqual(image.height, 600)
        let px = try raster(image)
        XCTAssertTrue(isRed(px, x: 780, y: 20), "the crop box's top-left corner belongs at the displayed top-right")
        XCTAssertFalse(isRed(px, x: 20, y: 20))
        XCTAssertFalse(isRed(px, x: 780, y: 580))
    }

    /// Ink inside the media box but outside the crop box must not reach the raster. The crop box
    /// is offset and the blue block sits in the region a media-box draw would still rasterise, so
    /// mutation P3 ("render the media box") makes this test fail rather than pass on a clip.
    func testCropBoxRenderLeavesOutInkOutsideTheCropBox() throws {
        let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        let url = try makeBoxPDF(media: CGRect(x: 0, y: 0, width: 612, height: 792),
                                 crop: CGRect(x: 100, y: 150, width: 300, height: 400),
                                 rotation: 0,
                                 fills: [(CGRect(x: 50, y: 50, width: 40, height: 40), blue),
                                         (CGRect(x: 350, y: 500, width: 40, height: 40), red)],
                                 name: "crop-clip.pdf")
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        XCTAssertEqual(page.bounds(for: .cropBox).minX, 100, "the fixture must carry the offset crop box")
        XCTAssertEqual(page.bounds(for: .cropBox).minY, 150)
        let image = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))
        XCTAssertEqual(image.width, 600)
        XCTAssertEqual(image.height, 800)
        let px = try raster(image)
        XCTAssertTrue(isRed(px, x: 540, y: 40), "the marker inside the crop box must be there")
        XCTAssertFalse(hasBlue(px), "ink outside the crop box must not be in the raster")
    }

    /// For each /Rotate: the expected raster size at dpi 144 for a 300 x 400 crop box, the
    /// top-left-origin sample where the crop box's top-left marker must land, and the other three
    /// corner samples, which must not be red. A viewer turns the page clockwise by /Rotate.
    let cropCornerTable: [(rotation: Int, width: Int, height: Int, red: (Int, Int), others: [(Int, Int)])] = [
        (0, 600, 800, (20, 20), [(580, 20), (580, 780), (20, 780)]),
        (90, 800, 600, (780, 20), [(20, 20), (780, 580), (20, 580)]),
        (180, 600, 800, (580, 780), [(20, 20), (580, 20), (20, 780)]),
        (270, 800, 600, (20, 580), [(20, 20), (780, 20), (780, 580)]),
    ]

    /// The marker in the crop box's top-left corner (unrotated) lands in the displayed corner for
    /// every quarter turn, and the raster's sides swap on 90 and 270.
    func testCropBoxRenderPutsTheTopLeftMarkerInTheRightCornerForEveryRotation() throws {
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        for row in cropCornerTable {
            let url = try makeBoxPDF(media: CGRect(x: 0, y: 0, width: 612, height: 792),
                                     crop: CGRect(x: 0, y: 0, width: 300, height: 400),
                                     rotation: row.rotation,
                                     fills: [(CGRect(x: 0, y: 380, width: 20, height: 20), red)],
                                     name: "crop-corner-\(row.rotation).pdf")
            let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
            XCTAssertEqual(page.rotation, row.rotation, "the fixture must carry /Rotate \(row.rotation)")
            let image = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))
            XCTAssertEqual(image.width, row.width, "/Rotate \(row.rotation)")
            XCTAssertEqual(image.height, row.height, "/Rotate \(row.rotation)")
            let px = try raster(image)
            XCTAssertTrue(isRed(px, x: row.red.0, y: row.red.1),
                          "/Rotate \(row.rotation): the top-left marker belongs at \(row.red)")
            for (x, y) in row.others {
                XCTAssertFalse(isRed(px, x: x, y: y), "/Rotate \(row.rotation): no marker at (\(x), \(y))")
            }
        }
    }

    /// The same corners with the crop box offset inside the media box, so a render that forgets
    /// the crop origin (or draws the media box) moves the marker and lets the blue block in.
    func testCropBoxRenderHandlesRotationWithAnOffsetCropBox() throws {
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
        let crop = CGRect(x: 100, y: 150, width: 300, height: 400)
        for row in cropCornerTable {
            let url = try makeBoxPDF(media: CGRect(x: 0, y: 0, width: 612, height: 792),
                                     crop: crop,
                                     rotation: row.rotation,
                                     fills: [(CGRect(x: 100, y: 530, width: 20, height: 20), red),
                                             (CGRect(x: 50, y: 50, width: 40, height: 40), blue)],
                                     name: "crop-offset-\(row.rotation).pdf")
            let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
            XCTAssertEqual(page.bounds(for: .cropBox), crop, "the fixture must carry the offset crop box")
            XCTAssertEqual(page.rotation, row.rotation, "the fixture must carry /Rotate \(row.rotation)")
            let image = try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: 144))
            XCTAssertEqual(image.width, row.width, "/Rotate \(row.rotation)")
            XCTAssertEqual(image.height, row.height, "/Rotate \(row.rotation)")
            let px = try raster(image)
            XCTAssertTrue(isRed(px, x: row.red.0, y: row.red.1),
                          "/Rotate \(row.rotation): the crop box's top-left marker belongs at \(row.red)")
            for (x, y) in row.others {
                XCTAssertFalse(isRed(px, x: x, y: y), "/Rotate \(row.rotation): no marker at (\(x), \(y))")
            }
            XCTAssertFalse(hasBlue(px), "/Rotate \(row.rotation): ink outside the crop box must not be in the raster")
        }
    }

    /// No raster for a DPI that cannot size one. `Int(.infinity)` traps, so infinity must be
    /// refused before the size is computed, not after.
    func testCropBoxRenderRefusesANonPositiveOrNonFiniteDPI() throws {
        let url = try makeBoxPDF(media: CGRect(x: 0, y: 0, width: 612, height: 792),
                                 crop: CGRect(x: 0, y: 0, width: 300, height: 400),
                                 rotation: 0, fills: [], name: "crop-dpi.pdf")
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        for dpi: CGFloat in [0, -72, .infinity, .nan] {
            XCTAssertNil(PDFSource.renderCropBox(page: page, dpi: dpi), "dpi \(dpi)")
        }
    }

    /// The crop box is the document's, not the caller's: a crafted page with a huge box must give
    /// nil at an ordinary DPI, not trap in Int(_:) or try to allocate a giant bitmap (PR #52 review).
    func testCropBoxRenderRefusesAnAbsurdDocumentBox() throws {
        var tried: [CGFloat] = []
        for side: CGFloat in [1e20, 1e7, 40_000] {
            let box = CGRect(x: 0, y: 0, width: side, height: side)
            let url = try makeBoxPDF(media: box, crop: box, rotation: 0, fills: [], name: "crop-huge-\(Int(side.squareRoot())).pdf")
            let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
            guard page.bounds(for: .cropBox).width > 20_000 else {
                // PDFKit clamps some absurd boxes on read; then there is nothing absurd to refuse.
                continue
            }
            tried.append(page.bounds(for: .cropBox).width)
            XCTAssertNil(PDFSource.renderCropBox(page: page, dpi: 144), "box side \(side)")
        }
        XCTAssertFalse(tried.isEmpty, "PDFKit clamped every absurd box, so nothing was tested")
        print("absurd crop widths tried: \(tried)")
        // Each side under the cap but the area over it (14,000 pt square at 144 DPI is 28,000 px a
        // side, about 3 GiB) is refused too: the side cap alone let this through (PR #52 second review).
        let square = CGRect(x: 0, y: 0, width: 14_000, height: 14_000)
        let squareURL = try makeBoxPDF(media: square, crop: square, rotation: 0, fills: [], name: "crop-huge-area.pdf")
        let squarePage = try XCTUnwrap(PDFDocument(url: squareURL)?.page(at: 0))
        if squarePage.bounds(for: .cropBox).width > 10_000 {
            XCTAssertNil(PDFSource.renderCropBox(page: squarePage, dpi: 144), "square box over the pixel cap")
        }
        // Just under the cap still renders: 16,000 pt at 144 DPI is 32,000 px.
        let ok = CGRect(x: 0, y: 0, width: 16_000, height: 10)
        let url = try makeBoxPDF(media: ok, crop: ok, rotation: 0, fills: [], name: "crop-under-cap.pdf")
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        XCTAssertNotNil(PDFSource.renderCropBox(page: page, dpi: 144))
    }

    /// The media box is the document's, so a crafted page can make `renderScale` times its side
    /// too big for Int (`Int(_:)` traps) or too big to allocate. `pixelSize` must refuse it the
    /// way `renderCropBox` does (nil), never crash and never clamp (a smaller bitmap drawn at
    /// `renderScale` would crop the page). The largest valid page still gets its size (CHE-143).
    func testPixelSizeRefusesAnAbsurdOrNonFiniteMediaBox() throws {
        let url = try makePDF([.blank], name: "pixel-box.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(doc.page(at: 0))
        var sawAbsurd = false
        for box in [CGRect(x: 0, y: 0, width: 1e20, height: 1e20),
                    CGRect(x: 0, y: 0, width: CGFloat.infinity, height: CGFloat.infinity),
                    CGRect(x: 0, y: 0, width: CGFloat.nan, height: 100),
                    CGRect(x: 0, y: 0, width: 20_000, height: 100)] {     // one side over the cap
            page.setBounds(box, for: .mediaBox)
            let kept = page.bounds(for: .mediaBox)
            if !(kept.width.isFinite && kept.width < 1e7) { sawAbsurd = true }
            XCTAssertNil(PDFSource.pixelSize(page), "box \(box), kept as \(kept)")
        }
        XCTAssertTrue(sawAbsurd, "PDFKit normalised every box, so the overflow guard was not exercised")
        // 14,400 pt is the largest page side PDF allows: still sized, as main sized it (no
        // area cap, so a large poster page is read, not refused).
        page.setBounds(CGRect(x: 0, y: 0, width: 14_400, height: 14_400), for: .mediaBox)
        let largest = try XCTUnwrap(PDFSource.pixelSize(page))
        XCTAssertEqual(largest.width, 28_800); XCTAssertEqual(largest.height, 28_800)
    }

    /// The page-level attributed string is what the fence verdict indexes into, so its index space
    /// has to agree with `page.string`. When it stops agreeing, `textLines` fences nothing.
    func testPageAttributedStringSharesTheIndexSpaceOfPageString() throws {
        let url = try makePDF([.text(["def main():", "return 1", "print(main())"], font: "Menlo")])
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        let string = try XCTUnwrap(page.string)
        XCTAssertEqual(page.attributedString?.length, (string as NSString).length)
        XCTAssertEqual(page.attributedString?.string, string)
    }

    /// CHE-809: synthetic PDF whose only text is burned into a PNG placed on the page (zero text
    /// layer). Vision OCR reads those words on the scan lane, and no `data:image` URI appears.
    func testImageOnlyPDFBurnedInTextIsReadWithNoDataURI() throws {
        // Render synthetic words into an actual PNG first, then decode and embed it on a PDF page.
        let w = 1224, h = 400
        let bmp = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bmp.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        bmp.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 42, nil)
        let lines = ["SYNTHETIC BEACON ALPHA", "BURNED INTO RASTER PNG"]
        var y: CGFloat = 260
        for line in lines {
            let attr = try XCTUnwrap(CFAttributedStringCreate(nil, line as CFString,
                                                              [kCTFontAttributeName: font] as CFDictionary))
            bmp.textPosition = CGPoint(x: 80, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), bmp)
            y -= 90
        }
        let rendered = try XCTUnwrap(bmp.makeImage())
        let pngData = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(pngData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, rendered, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let src = try XCTUnwrap(CGImageSourceCreateWithData(pngData as CFData, nil))
        let pngImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))

        let url = tmp.appendingPathComponent("burned-in-png.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(box)
        ctx.draw(pngImage, in: CGRect(x: 0, y: 392, width: 612, height: 200))
        ctx.endPDFPage()
        ctx.closePDF()

        let rawLayer = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0)).string ?? ""
        XCTAssertTrue(rawLayer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      "fixture must have no PDF text layer: \(rawLayer)")

        let read = try Pipeline.readPDF(url: url, pages: nil, minConfidence: 0.3, forceOCR: false,
                                        redaction: .redact(Redactor()))
        XCTAssertEqual(read.document.pages.count, 1)
        XCTAssertEqual(read.document.pages[0].lane, .scan)
        XCTAssertTrue(read.text.contains("SYNTHETIC BEACON ALPHA"), read.text)
        XCTAssertTrue(read.text.contains("BURNED INTO RASTER PNG"), read.text)
        XCTAssertFalse(read.text.contains("data:image"), read.text)
    }
}
