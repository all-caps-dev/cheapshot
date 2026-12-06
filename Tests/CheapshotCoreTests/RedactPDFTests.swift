// Swift. CHE-79 (CS-62): `Redact.pdf`, the flattened redacted PDF, with OCR stubbed per page
// through `RedactOCR` so no Vision runs. The live card fixture is in RedactPDFLiveTests.
//
// Each mutation from the CLI parity plan (section 7.2) has a named test that goes red under it:
//   P1 copy the source page instead of drawing it  -> testOutputIsPicturesOnlyAndLayerKeyIsBlack
//   P2 skip the layer boxes                        -> testOutputIsPicturesOnlyAndLayerKeyIsBlack
//   P3 render the media box                        -> testCropBoxIsWhatIsRendered
//   P4 write a partial file when a page fails      -> testARefusedPageMeansNoOutput, testAPageThatThrowsMeansNoOutput
//   P5 add an Info dictionary                      -> testNothingFromTheSourceCarriesOver, testWriterAddingInfoIsCaught
//   P6 treat blank as unread                       -> testBlankMiddlePagePasses
//   P7 ignore rotation                             -> testQuarterTurnedPageKeepsItsTurn
//   P8 keep annotations                            -> testNothingFromTheSourceCarriesOver
//
// CHE-80 (CS-63) adds the card fixture with stub OCR, the layer-only pale key, the attachment,
// JavaScript, form and Info canaries, and the failed-page run that leaves no file. The fixtures
// that are long to build inline are in Fixtures/PDFFixtures.swift.
//
// The fake key is built from parts and is not a real credential. Canary strings are made up.
import XCTest
import CoreGraphics
import CoreText
import PDFKit
@testable import CheapshotCore
import CheapshotPortable

final class RedactPDFTests: XCTestCase {
    var tmp: URL!
    /// Documents stay alive for the test: a PDFPage drawn after its PDFDocument is gone logs a warning.
    var docs: [PDFDocument] = []

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("redact-pdf-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        docs = []
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - Fixtures

    /// A fake GitHub token the default rules redact, assembled from parts.
    static let key = "ghp_" + "Fake1234Test5678" + "Demo9012Abcd"
    static let dpi: CGFloat = 144

    struct Line {
        var text: String
        var x: CGFloat = 72
        var y: CGFloat
        var size: CGFloat = 14
        var grey: CGFloat = 0
    }

    struct PageSpec {
        var lines: [Line] = []
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        var crop: CGRect?
        var rotation = 0
    }

    static let normalLines = [
        Line(text: "Quarterly revenue grew twelve percent", y: 720),
        Line(text: "Operating costs fell by three percent", y: 690),
    ]
    static func keyLine(y: CGFloat = 660, grey: CGFloat = 0) -> Line { Line(text: "api token " + key, y: y, grey: grey) }

    /// A real PDF with a real text layer, drawn with CoreText so PDFKit reads it back. Crop box and
    /// `/Rotate` are set through PDFKit and written back out.
    func makePDF(_ pages: [PageSpec], name: String = "source.pdf",
                 edit: ((PDFDocument) -> Void)? = nil,
                 writeOptions: [PDFDocumentWriteOption: Any] = [:]) throws -> Data {
        let source = tmp.appendingPathComponent("raw-" + name)
        var first = pages.first?.media ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &first, nil))
        for spec in pages {
            var media = spec.media
            let box = Data(bytes: &media, count: MemoryLayout<CGRect>.size)
            ctx.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
            for line in spec.lines {
                let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
                // CoreText draws in its own foreground colour (black) unless told to use the context's.
                let attr = NSAttributedString(string: line.text,
                                              attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                           kCTForegroundColorFromContextAttributeName as NSAttributedString.Key: true])
                ctx.setFillColor(CGColor(gray: line.grey, alpha: 1))
                ctx.textPosition = CGPoint(x: line.x, y: line.y)
                CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        let doc = try XCTUnwrap(PDFDocument(url: source))
        docs.append(doc)
        for (i, spec) in pages.enumerated() {
            let page = try XCTUnwrap(doc.page(at: i))
            if let crop = spec.crop { page.setBounds(crop, for: .cropBox) }
            page.rotation = spec.rotation
        }
        edit?(doc)
        let out = tmp.appendingPathComponent(name)
        XCTAssertTrue(doc.write(to: out, withOptions: writeOptions))
        return try Data(contentsOf: out)
    }

    /// The line's tight glyph rectangle in page space (bottom-left origin), from CoreText, not PDFKit.
    static func glyphRect(_ line: Line) -> CGRect {
        let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
        let attr = NSAttributedString(string: line.text,
                                      attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        let bounds = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(attr), .useGlyphPathBounds)
        return bounds.offsetBy(dx: line.x, dy: line.y)
    }

    /// Where a page-space rect lands in a crop-box raster at `dpi`: crop relative, top-left origin,
    /// turned clockwise by `/Rotate`. Written out here so the expectation is not the implementation's.
    static func expectedPixels(_ rect: CGRect, crop: CGRect, rotation: Int, dpi: CGFloat = dpi) -> CGRect {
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
                      width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    /// A stub for a page with ordinary text: one checked line, scans that see one line and no risky
    /// box (or `boxes`), so the engine writes it.
    static func textPage(boxes: [MaskBox] = [], calls: RedactEngineTests.Calls = .init()) -> RedactOCR {
        RedactEngineTests.stub(checkedLines: [RedactEngineTests.line("Quarterly revenue", CGRect(x: 144, y: 140, width: 400, height: 24))],
                               screenshotLike: false,
                               scans: [Masker.Scan(boxes: boxes, lineCount: 1), Masker.Scan(boxes: [], lineCount: 1)], calls: calls)
    }

    /// A stub for a page with nothing on it: screenshot-like, empty after its retry, nothing seen.
    static func emptyPage(calls: RedactEngineTests.Calls = .init()) -> RedactOCR {
        RedactEngineTests.stub(screenshotLike: true, retried: true, scans: [RedactEngineTests.none], calls: calls)
    }

    func run(_ data: Data, options: Redact.PDFOptions = Redact.PDFOptions(), redactor: Redactor = Redactor(),
             limits: Redact.Limits = .standard, ocr: @escaping (Int) -> RedactOCR) throws -> Redact.PDFResult {
        try Redact.pdf(data: data, redactor: redactor, options: options, ocr: ocr, limits: limits)
    }

    func written(_ r: Redact.PDFResult, file: StaticString = #filePath, line: UInt = #line) throws -> Redact.PDFCopy {
        guard case .written(let copy) = r else {
            XCTFail("expected written, got \(r)", file: file, line: line)
            throw XCTSkip("not written")
        }
        return copy
    }

    func refusal(_ r: Redact.PDFResult, file: StaticString = #filePath, line: UInt = #line) -> Redact.PDFRefusal? {
        guard case .refused(let refusal) = r else { XCTFail("expected refused, got \(r)", file: file, line: line); return nil }
        return refusal
    }

    func failure(_ body: () throws -> Redact.PDFResult, file: StaticString = #filePath, line: UInt = #line) -> Redact.PDFFailure? {
        do {
            let r = try body()
            XCTFail("expected a failure, got \(r)", file: file, line: line)
            return nil
        } catch let f as Redact.PDFFailure {
            return f
        } catch {
            XCTFail("expected Redact.PDFFailure, got \(error)", file: file, line: line)
            return nil
        }
    }

    /// The output's page `n` (1-based) rendered back at `dpi`.
    func rendered(_ data: Data, page n: Int) throws -> CGImage {
        let doc = try XCTUnwrap(PDFDocument(data: data))
        docs.append(doc)
        let page = try XCTUnwrap(doc.page(at: n - 1))
        return try XCTUnwrap(PDFSource.renderCropBox(page: page, dpi: Self.dpi))
    }

    /// The round-trip proof every written copy must pass: image-only, no text, no annotations, no
    /// attributes, and the allowlist check clean.
    func assertPicturesOnly(_ data: Data, pages: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(FlatPDFCheck.check(data), [], file: file, line: line)
        let doc = try XCTUnwrap(PDFDocument(data: data), file: file, line: line)
        docs.append(doc)
        XCTAssertEqual(doc.pageCount, pages, file: file, line: line)
        XCTAssertEqual(doc.string ?? "", "", "the copy must have no text layer", file: file, line: line)
        XCTAssertTrue((doc.documentAttributes ?? [:]).isEmpty, "no document attributes", file: file, line: line)
        for i in 0..<doc.pageCount {
            let page = try XCTUnwrap(doc.page(at: i), file: file, line: line)
            XCTAssertEqual(page.string ?? "", "", file: file, line: line)
            XCTAssertEqual(page.annotations.count, 0, file: file, line: line)
        }
    }

    // MARK: - P1, P2: pictures of pages, with the layer key painted

    /// The key sits only in the text layer as far as this stub OCR knows: the layer box is the
    /// only thing that can paint it (P2). The copy holds no text, and the key's glyphs are black
    /// in what a viewer renders (P1: a copied source page keeps its text layer).
    func testOutputIsPicturesOnlyAndLayerKeyIsBlack() throws {
        let key = Self.keyLine()
        let data = try makePDF([PageSpec(lines: Self.normalLines + [key])])
        let copy = try written(try run(data) { _ in Self.textPage() })
        try assertPicturesOnly(copy.data, pages: 1)
        XCTAssertEqual(copy.pageCount, 1)
        XCTAssertEqual(copy.pagesWritten, [1])
        XCTAssertEqual(copy.pages.map(\.layerBoxes), [1])

        let image = try rendered(copy.data, page: 1)
        let crop = CGRect(x: 0, y: 0, width: 612, height: 792)
        XCTAssertEqual(image.width, 1224); XCTAssertEqual(image.height, 1584)
        let pixels = try RedactEngineTests.Pixels(image)
        let keyRect = Self.expectedPixels(Self.glyphRect(key), crop: crop, rotation: 0)
        XCTAssertLessThanOrEqual(pixels.worst(in: keyRect).brightest, 60, "the layer key must be black")
        let normalRect = Self.expectedPixels(Self.glyphRect(Self.normalLines[0]), crop: crop, rotation: 0)
        XCTAssertLessThan(pixels.worst(in: normalRect).darkShare, 0.5, "an ordinary line is left alone")
    }

    /// An OCR box (text only in the picture, say) is painted too: the union of both sources.
    func testOCRBoxIsPaintedBesideTheLayerBox() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines + [Self.keyLine()])])
        let ocrBox = MaskBox(rect: CGRect(x: 200, y: 900, width: 500, height: 40), reason: .redacted)
        let copy = try written(try run(data) { _ in Self.textPage(boxes: [ocrBox]) })
        XCTAssertEqual(copy.pages.first?.boxCount, 2)
        let pixels = try RedactEngineTests.Pixels(try rendered(copy.data, page: 1))
        XCTAssertLessThanOrEqual(pixels.worst(in: ocrBox.rect).brightest, 60)
    }

    /// Same input, same bytes.
    func testSameInputGivesTheSameBytes() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines + [Self.keyLine()])])
        let a = try written(try run(data) { _ in Self.textPage() })
        let b = try written(try run(data) { _ in Self.textPage() })
        XCTAssertEqual(a.data, b.data)
        XCTAssertEqual(a.sha256, b.sha256)
    }

    // MARK: - P3: the crop box, not the media box

    /// A key outside the crop box is cropped away by the author: rendering the media box would
    /// bring it back. The copy's page is the crop box's size, and its picture is the crop box at
    /// the DPI.
    func testCropBoxIsWhatIsRendered() throws {
        let crop = CGRect(x: 72, y: 144, width: 300, height: 400)
        let inside = Line(text: "Inside the crop box", x: 100, y: 400)
        let outside = Self.keyLine(y: 700)   // above the crop box's top (544)
        let data = try makePDF([PageSpec(lines: [inside, outside], crop: crop)])
        let copy = try written(try run(data) { _ in Self.textPage() })
        try assertPicturesOnly(copy.data, pages: 1)
        let doc = try XCTUnwrap(PDFDocument(data: copy.data)); docs.append(doc)
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox).size, CGSize(width: 300, height: 400))
        let image = try rendered(copy.data, page: 1)
        XCTAssertEqual(image.width, 600); XCTAssertEqual(image.height, 800)
        // The inside line is still there, where the crop box puts it.
        let pixels = try RedactEngineTests.Pixels(image)
        let insideRect = Self.expectedPixels(Self.glyphRect(inside), crop: crop, rotation: 0)
        XCTAssertGreaterThan(pixels.worst(in: insideRect).darkShare, 0.02)
    }

    /// A layer box that lands wholly off the raster is clipped away by the painter, so the page
    /// report does not count it as painted or call the page masked (CHE-79 review).
    func testALayerBoxOffTheRasterIsNotCounted() throws {
        let saved = Redact.layerBoxer
        defer { Redact.layerBoxer = saved }
        Redact.layerBoxer = { page, dpi, redactor in
            var r = saved(page, dpi, redactor)
            r.boxes.append(MaskBox(rect: CGRect(x: -400, y: -400, width: 200, height: 20), reason: .redacted))
            return r
        }
        let data = try makePDF([PageSpec(lines: Self.normalLines)])
        let copy = try written(try run(data) { _ in Self.textPage() })
        XCTAssertEqual(copy.pages[0].layerBoxes, 0)
        XCTAssertEqual(copy.pages[0].boxCount, 0)
        XCTAssertEqual(copy.pages[0].reason, .noMatches)
    }

    // MARK: - P7: rotation

    /// A `/Rotate 90` page comes out upright and landscape: the page size is the crop box turned,
    /// and the key is black where the turned page puts it.
    func testQuarterTurnedPageKeepsItsTurn() throws {
        let key = Self.keyLine()
        let crop = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = try makePDF([PageSpec(lines: Self.normalLines + [key], rotation: 90)])
        let copy = try written(try run(data) { _ in Self.textPage() })
        try assertPicturesOnly(copy.data, pages: 1)
        let doc = try XCTUnwrap(PDFDocument(data: copy.data)); docs.append(doc)
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox).size, CGSize(width: 792, height: 612))
        XCTAssertEqual(page.rotation, 0)
        let pixels = try RedactEngineTests.Pixels(try rendered(copy.data, page: 1))
        let keyRect = Self.expectedPixels(Self.glyphRect(key), crop: crop, rotation: 90)
        XCTAssertLessThanOrEqual(pixels.worst(in: keyRect).brightest, 60)
    }

    // MARK: - P4: all or nothing

    /// Page 2 of 3 refused: no bytes, and the refusal names the page and the engine's reason.
    func testARefusedPageMeansNoOutput() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines)])
        var asked: [Int] = []
        let r = try run(data) { n in
            asked.append(n)
            // Page 2: screenshot-like, empty after the retry, but the page has text (not uniform): unread.
            return n == 2 ? Self.emptyPage() : Self.textPage()
        }
        let refused = try XCTUnwrap(refusal(r))
        XCTAssertEqual(refused.page, 2)
        XCTAssertEqual(refused.reason, .unread)
        XCTAssertEqual(refused.pageCount, 3)
        XCTAssertEqual(asked, [1, 2], "work stops at the first refused page")
    }

    /// Page 2 of 3 throws in OCR: the whole document fails, no bytes.
    func testAPageThatThrowsMeansNoOutput() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines)])
        struct Boom: Error {}
        let f = failure {
            try run(data) { n in
                guard n == 2 else { return Self.textPage() }
                return RedactOCR(checked: { _, _ in throw Boom() }, scan: { _, _, _ in throw Boom() }, fast: { _, _ in nil })
            }
        }
        guard case .page(let n, let inner)? = f else { return XCTFail("expected a page failure, got \(String(describing: f))") }
        XCTAssertEqual(n, 2)
        XCTAssertEqual(inner.reason, "unreadable")
        XCTAssertEqual(f?.reason, "unreadable")
    }

    // MARK: - P6: blank pages pass

    /// A blank separator page between two text pages is `blank`, not `unread`: the document is written.
    func testBlankMiddlePagePasses() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines), PageSpec(), PageSpec(lines: Self.normalLines)])
        let copy = try written(try run(data) { n in n == 2 ? Self.emptyPage() : Self.textPage() })
        try assertPicturesOnly(copy.data, pages: 3)
        XCTAssertEqual(copy.pages.map(\.blank), [false, true, false])
        XCTAssertEqual(copy.pages.map(\.reason), [.noMatches, .blank, .noMatches])
    }

    /// The mask policy (blank screenshots refused) refuses that same document: the policy reaches
    /// every page, and blank is a policy question, not a PDF exception.
    func testMaskPolicyRefusesTheBlankPage() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines), PageSpec(), PageSpec(lines: Self.normalLines)])
        var options = Redact.PDFOptions()
        options.policy = .mask
        let refused = try XCTUnwrap(refusal(try run(data, options: options) { n in n == 2 ? Self.emptyPage() : Self.textPage() }))
        XCTAssertEqual(refused.page, 2)
        XCTAssertEqual(refused.reason, .unread)
    }

    // MARK: - A page of nothing but hits (CHE-79 review)

    /// A page whose only text is a key: once the layer hit is painted, the engine reads nothing on
    /// a plain page with a black bar and refuses it as unread. Everything outside the bar is one
    /// colour, so the page is written, drawn from scratch, under either policy: it is not blank.
    func testPageOfOnlyLayerHitsIsWritten() throws {
        let key = Self.keyLine()
        let data = try makePDF([PageSpec(lines: Self.normalLines), PageSpec(lines: [key]), PageSpec(lines: Self.normalLines)])
        for policy in [Redact.PDFOptions().policy, .mask] {
            var options = Redact.PDFOptions()
            options.policy = policy
            let copy = try written(try run(data, options: options) { n in n == 2 ? Self.emptyPage() : Self.textPage() })
            try assertPicturesOnly(copy.data, pages: 3)
            XCTAssertEqual(copy.pages[1].reason, .masked)
            XCTAssertEqual(copy.pages[1].layerBoxes, 1)
            XCTAssertEqual(copy.pages[1].boxCount, 1)
            let pixels = try RedactEngineTests.Pixels(try rendered(copy.data, page: 2))
            let crop = CGRect(x: 0, y: 0, width: 612, height: 792)
            XCTAssertLessThanOrEqual(pixels.worst(in: Self.expectedPixels(Self.glyphRect(key), crop: crop, rotation: 0)).brightest, 60)
            // The rest of the page, above and below the bar, is plain.
            XCTAssertEqual(pixels.worst(in: CGRect(x: 0, y: 0, width: 1224, height: 200)).darkShare, 0)
            XCTAssertEqual(pixels.worst(in: CGRect(x: 0, y: 400, width: 1224, height: 1184)).darkShare, 0)
        }
    }

    /// The same read (nothing at all) on a page that also holds ordinary text stays unread: the
    /// rest of the page is not one colour, so a cold read cannot be told from an empty page.
    func testColdReadBesideOtherTextStaysRefused() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines + [Self.keyLine()])])
        let refused = try XCTUnwrap(refusal(try run(data) { _ in Self.emptyPage() }))
        XCTAssertEqual(refused.page, 1)
        XCTAssertEqual(refused.reason, .unread)
    }

    // MARK: - Page cap and range

    /// Over the cap fails before any page is read, naming the count and the cap.
    func testOverThePageCapFailsBeforeAnyPage() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines)])
        var options = Redact.PDFOptions()
        options.maxPages = 2
        var asked = 0
        let f = failure { try run(data, options: options) { _ in asked += 1; return Self.textPage() } }
        XCTAssertEqual(f, .overPageCap(pages: 3, cap: 2))
        XCTAssertEqual(f?.reason, "over_page_cap")
        XCTAssertTrue(f?.description.contains("--pages") ?? false)
        XCTAssertEqual(asked, 0)
    }

    func testDefaultCapIs200() {
        XCTAssertEqual(Redact.PDFOptions().maxPages, 200)
        XCTAssertEqual(Redact.PDFOptions().dpi, 144)
        XCTAssertEqual(Redact.PDFOptions().quality, 0.85)
    }

    /// A range under the cap is written, and the copy holds only those pages.
    func testRangeUnderTheCapWritesOnlyThosePages() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines)])
        var options = Redact.PDFOptions()
        options.maxPages = 2
        options.pages = 2...3
        var asked: [Int] = []
        let copy = try written(try run(data, options: options) { n in asked.append(n); return Self.textPage() })
        try assertPicturesOnly(copy.data, pages: 2)
        XCTAssertEqual(copy.pagesWritten, [2, 3])
        XCTAssertEqual(copy.pageCount, 3)
        XCTAssertEqual(asked, [2, 3])
    }

    func testRangeOutsideTheDocumentFails() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines)])
        var options = Redact.PDFOptions()
        options.pages = 1...2
        let f = failure { try run(data, options: options) { _ in Self.textPage() } }
        XCTAssertEqual(f, .pageRange(1...2, count: 1))
        XCTAssertEqual(f?.reason, "usage")
    }

    // MARK: - Input failures

    func testLockedPDFFails() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines)], name: "locked.pdf",
                               writeOptions: [.userPasswordOption: "user-pw", .ownerPasswordOption: "owner-pw"])
        XCTAssertTrue(try XCTUnwrap(PDFDocument(data: data)).isLocked, "fixture must be locked")
        let f = failure { try run(data) { _ in Self.textPage() } }
        XCTAssertEqual(f, .locked)
        XCTAssertEqual(f?.reason, "locked_pdf")
    }

    func testNotAPDFFails() {
        XCTAssertEqual(failure { try run(Data("not a pdf at all".utf8)) { _ in Self.textPage() } }, .unreadable)
        XCTAssertEqual(failure { try run(Data()) { _ in Self.textPage() } }, .unreadable)
    }

    func testOverTheByteLimitFailsBeforeParsing() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines)])
        let f = failure { try run(data, limits: Redact.Limits(maxInputBytes: 100, maxPixels: Redact.maxPixels)) { _ in Self.textPage() } }
        XCTAssertEqual(f, .tooLarge)
    }

    func testRulesThatRedactNothingFail() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines)])
        let f = failure { try run(data, redactor: Redactor(rules: [])) { _ in Self.textPage() } }
        XCTAssertEqual(f, .unusableRules)
        XCTAssertEqual(f?.reason, "usage")
    }

    func testBadDPIFails() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines)])
        for dpi in [0, -1, .nan, .infinity, 10, 2000] as [Double] {
            var options = Redact.PDFOptions()
            options.dpi = dpi
            XCTAssertEqual(failure { try run(data, options: options) { _ in Self.textPage() } }?.reason, "usage", "dpi \(dpi)")
        }
    }

    // MARK: - P5, P8: nothing from the source carries over

    /// Info, annotations (a free-text note, a link) and a form field in the source: none reach
    /// the copy, and no canary string is anywhere in its bytes.
    func testNothingFromTheSourceCarriesOver() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines)], edit: { doc in
            doc.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Canary Title Xq",
                                      PDFDocumentAttribute.authorAttribute: "Canary Author Xq"]
            guard let page = doc.page(at: 0) else { return }
            let note = PDFAnnotation(bounds: CGRect(x: 72, y: 500, width: 300, height: 40), forType: .freeText, withProperties: nil)
            note.contents = "Canary Note Xq"
            page.addAnnotation(note)
            let link = PDFAnnotation(bounds: CGRect(x: 72, y: 450, width: 200, height: 20), forType: .link, withProperties: nil)
            link.url = URL(string: "https://canary-link-xq.invalid/")
            page.addAnnotation(link)
            let field = PDFAnnotation(bounds: CGRect(x: 72, y: 400, width: 200, height: 24), forType: .widget, withProperties: nil)
            field.widgetFieldType = .text
            field.fieldName = "CanaryFieldXq"
            field.widgetStringValue = "Canary Value Xq"
            page.addAnnotation(field)
        })
        let source = try XCTUnwrap(PDFDocument(data: data)); docs.append(source)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(source.page(at: 0)).annotations.count, 3, "fixture must carry annotations")
        let copy = try written(try run(data) { _ in Self.textPage() })
        try assertPicturesOnly(copy.data, pages: 1)
        for canary in ["Canary", "canary", "Xq"] {
            XCTAssertNil(copy.data.range(of: Data(canary.utf8)), "\(canary) must not be in the bytes")
        }
    }

    /// A writer that adds an Info dictionary (P5's shape) is caught by the allowlist check after
    /// writing: a failure, and no bytes.
    func testWriterAddingInfoIsCaught() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines)])
        let saved = Redact.pdfWriter
        defer { Redact.pdfWriter = saved }
        Redact.pdfWriter = { pages in
            var out = try FlatPDFWriter.write(pages: pages)
            out.append(Data("\n1 0 obj << /Info << /Title (x) >> >> endobj\n%%EOF\n".utf8))
            return out
        }
        let f = failure { try run(data) { _ in Self.textPage() } }
        guard case .check? = f else { return XCTFail("expected a check failure, got \(String(describing: f))") }
        XCTAssertEqual(f?.reason, "encode")
    }

    /// A writer that keeps an annotation (P8's shape), even one a byte check would miss if PDFKit
    /// alone were asked: the round trip finds it.
    func testWriterKeepingAnAnnotationIsCaught() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines)])
        let saved = Redact.pdfWriter
        defer { Redact.pdfWriter = saved }
        Redact.pdfWriter = { pages in
            let flat = try FlatPDFWriter.write(pages: pages)
            guard let doc = PDFDocument(data: flat), let page = doc.page(at: 0) else { return flat }
            page.addAnnotation(PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .square, withProperties: nil))
            return doc.dataRepresentation() ?? flat
        }
        let f = failure { try run(data) { _ in Self.textPage() } }
        guard case .check? = f else { return XCTFail("expected a check failure, got \(String(describing: f))") }
    }

    // MARK: - The layer gates

    /// A layer hit with no box (unplaced) refuses the page: the painter cannot cover what it cannot place.
    func testUnplacedLayerHitRefusesThePage() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines)])
        let saved = Redact.layerBoxer
        defer { Redact.layerBoxer = saved }
        Redact.layerBoxer = { _, _, _ in PDFLayerBoxes.Result(boxes: [], unplaced: 1, layerLines: 2) }
        var asked = 0
        let refused = try XCTUnwrap(refusal(try run(data) { _ in asked += 1; return Self.textPage() }))
        XCTAssertEqual(refused.page, 1)
        XCTAssertEqual(refused.reason, .verifyFailed)
        XCTAssertEqual(asked, 0, "no OCR for a page already refused")
    }

    /// The layer boxes are proved black in the bytes the engine wrote, not just on the canvas it
    /// was handed: an encoder that loses the paint is refused.
    func testLayerPaintLostInEncodingIsRefused() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines + [Self.keyLine()])])
        // The engine's encoder seam, so the file passes the engine's own metadata and exit checks
        // and only the layer proof can see the paint is gone.
        let saved = Redact.encoder
        defer { Redact.encoder = saved }
        Redact.encoder = { image, format, quality in
            try ImageEncoder.encode(try RedactEngineTests.uniform(width: image.width, height: image.height), as: format, quality: quality)
        }
        let refused = try XCTUnwrap(refusal(try run(data) { _ in Self.textPage() }))
        XCTAssertEqual(refused.page, 1)
        XCTAssertEqual(refused.reason, .verifyFailed)
    }

    /// Every page goes through the engine as a JPEG at the PDF quality, with the caller's floor.
    func testEachPageIsEncodedAsJPEGAtThePDFQuality() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines)])
        let saved = ImageEncoder.rawEncoder
        defer { ImageEncoder.rawEncoder = saved }
        var seen: [(ImageFormat, Double)] = []
        ImageEncoder.rawEncoder = { image, format, quality in
            seen.append((format, quality))
            return try ImageEncoder.rawEncode(image, as: format, quality: quality)
        }
        var options = Redact.PDFOptions()
        options.minConfidence = 0.5
        let calls = RedactEngineTests.Calls()
        _ = try written(try run(data, options: options) { _ in Self.textPage(calls: calls) })
        XCTAssertEqual(seen.map(\.0), [.jpeg, .jpeg])
        XCTAssertEqual(seen.map(\.1), [0.85, 0.85])
        XCTAssertEqual(calls.checkedFloors, [0.5, 0.5])
    }

    // MARK: - CHE-80 (CS-63): the card fixture, the pale layer key, carry-over canaries, no file

    /// The card's page with OCR stubbed: the stub reports the picture-only key where the page puts
    /// it, the text layer gives the plain and the pale key. All three come out black, ordinary
    /// lines are left alone, and nothing in the copy can be selected or extracted.
    func testCardFixtureKeyInLayerAndPictureBothBlackAndNoText() throws {
        let card = try PDFFixtures.cardPage(in: tmp)
        let source = try XCTUnwrap(PDFDocument(data: card.data)); docs.append(source)
        XCTAssertTrue((source.string ?? "").contains(Self.key), "fixture: the key is in the source's text layer")
        XCTAssertEqual((source.string ?? "").components(separatedBy: Self.key).count - 1, 2,
                       "fixture: only the two layer keys are text; the picture key is not")

        let pictureBox = MaskBox(rect: Self.expectedPixels(card.pictureToken, crop: card.media, rotation: 0), reason: .redacted)
        let copy = try written(try run(card.data) { _ in Self.textPage(boxes: [pictureBox]) })
        try assertPicturesOnly(copy.data, pages: 1)
        XCTAssertEqual(copy.pages.first?.layerBoxes, 2, "both layer keys boxed from the text layer")
        XCTAssertEqual(copy.pages.first?.boxCount, 3)
        for canary in [Self.key, "ghp_", "Quarterly"] {
            XCTAssertNil(copy.data.range(of: Data(canary.utf8)), "\(canary) must not be in the bytes")
        }

        let pixels = try RedactEngineTests.Pixels(try rendered(copy.data, page: 1))
        for (name, rect) in [("layer key", Self.glyphRect(card.layerKey)), ("pale key", Self.glyphRect(card.paleKey)),
                             ("picture key", card.pictureToken)] {
            XCTAssertLessThanOrEqual(pixels.worst(in: Self.expectedPixels(rect, crop: card.media, rotation: 0)).brightest, 60,
                                     "\(name) must be black")
        }
        let normalPx = Self.expectedPixels(Self.glyphRect(Self.normalLines[0]), crop: card.media, rotation: 0)
        XCTAssertLessThan(pixels.worst(in: normalPx).darkShare, 0.5, "an ordinary line is left alone")
    }

    /// A pale key (grey 0.85) that OCR does not see at all: the text layer is the only source, and
    /// its box alone makes the key black. Without the layer box the key would stay pale grey.
    func testLayerOnlyPaleKeyIsBlack() throws {
        let pale = Self.keyLine(grey: 0.85)
        let data = try makePDF([PageSpec(lines: Self.normalLines + [pale])])
        let crop = CGRect(x: 0, y: 0, width: 612, height: 792)
        let rect = Self.expectedPixels(Self.glyphRect(pale), crop: crop, rotation: 0)

        // The fixture's key really is pale before redaction: no pixel in its glyph box is dark.
        let sourceDoc = try XCTUnwrap(PDFDocument(data: data)); docs.append(sourceDoc)
        let before = try RedactEngineTests.Pixels(try XCTUnwrap(PDFSource.renderCropBox(page: try XCTUnwrap(sourceDoc.page(at: 0)), dpi: Self.dpi)))
        XCTAssertEqual(before.worst(in: rect).darkShare, 0, "fixture: the pale key has no dark pixels")

        let copy = try written(try run(data) { _ in Self.textPage() })
        try assertPicturesOnly(copy.data, pages: 1)
        XCTAssertEqual(copy.pages.first?.layerBoxes, 1)
        XCTAssertEqual(copy.pages.first?.boxCount, 1)
        XCTAssertEqual(copy.pages.first?.reason, .masked)
        let after = try RedactEngineTests.Pixels(try rendered(copy.data, page: 1))
        XCTAssertLessThanOrEqual(after.worst(in: rect).brightest, 60, "the pale layer key must be black")
    }

    /// An attachment (annotation and EmbeddedFiles), document and page-open JavaScript, an
    /// /OpenAction, a form field and an Info dictionary in the source: no canary string and none
    /// of those PDF structures is anywhere in the copy's bytes.
    func testAttachmentScriptFormAndInfoCanariesAreAbsent() throws {
        let data = PDFFixtures.carryOverCanaryPDF()
        // The fixture is a real, readable PDF that holds every canary.
        let source = try XCTUnwrap(PDFDocument(data: data), "fixture must open"); docs.append(source)
        XCTAssertTrue((source.string ?? "").contains("Quarterly revenue"), "fixture: the text layer reads back")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(source.page(at: 0)).annotations.count, 2, "fixture: attachment and widget")
        for canary in PDFFixtures.carryOverCanaries + PDFFixtures.carryOverNames {
            XCTAssertNotNil(data.range(of: Data(canary.utf8)), "fixture must hold \(canary)")
        }

        let copy = try written(try run(data) { _ in Self.textPage() })
        try assertPicturesOnly(copy.data, pages: 1)
        // Six bytes or more: checked against every byte, image included (a chance match in the
        // JPEG is negligible at that length).
        for canary in PDFFixtures.carryOverCanaries + ["Canary", "canary", "app.alert"] {
            XCTAssertNil(copy.data.range(of: Data(canary.utf8)), "\(canary) must not be in the bytes")
        }
        // Short strings and PDF names: checked outside stream bodies only, where structure lives.
        // The page JPEG is raw binary and holds two- and three-byte runs like "Xq" or "/JS" by chance.
        let sourceStructure = PDFFixtures.outsideStreams(data)
        XCTAssertNotNil(sourceStructure.range(of: Data("/OpenAction".utf8)), "helper keeps objects")
        XCTAssertNil(sourceStructure.range(of: Data("CanaryAttachmentBodyXq".utf8)), "helper drops stream bodies")
        let structure = PDFFixtures.outsideStreams(copy.data)
        for name in PDFFixtures.carryOverNames + ["Xq"] {
            XCTAssertNil(structure.range(of: Data(name.utf8)), "\(name) must not be in the PDF structure")
        }
        let doc = try XCTUnwrap(PDFDocument(data: copy.data)); docs.append(doc)
        XCTAssertNil(doc.outlineRoot)
    }

    /// Page 2 of 3 fails in stub OCR, run the way the CLI runs it: Redact.pdf, then publish only a
    /// written copy. The output folder is left empty: no copy, no partial file, no temp.
    func testOCRFailingOnPageTwoOfThreeLeavesNoFile() throws {
        let data = try makePDF([PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines), PageSpec(lines: Self.normalLines)])
        let input = tmp.appendingPathComponent("three.pdf")
        try data.write(to: input)
        let outDir = tmp.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let final = outDir.appendingPathComponent("three-redacted.pdf")
        struct Boom: Error {}
        var asked: [Int] = []
        var threw: Error?
        do {
            let r = try run(data) { n in
                asked.append(n)
                guard n == 2 else { return Self.textPage() }
                return RedactOCR(checked: { _, _ in throw Boom() }, scan: { _, _, _ in throw Boom() }, fast: { _, _ in nil })
            }
            if case .written(let copy) = r { _ = try Redact.publish(copy.data, to: final, inputs: [input]) }
        } catch {
            threw = error
        }
        guard case .page(2, _)? = threw as? Redact.PDFFailure else {
            return XCTFail("expected a page 2 failure, got \(String(describing: threw))")
        }
        XCTAssertEqual(asked, [1, 2], "page 3 is never read")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outDir.path), [], "no file is left behind")
        XCTAssertEqual(try Data(contentsOf: input), data, "the input is untouched")
    }
}
