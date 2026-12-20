import XCTest
import CoreGraphics
import CoreText
import PDFKit
@testable import CheapshotCore

/// CHE-780: the input guards on `PDFLayerBoxes.boxes(page:dpi:redactor:)` (docs/analysis/
/// test-gaps-pdf G20 and G21, their rows at `test-gaps-pdf.md:89-90` and their pins at `:124-125`).
/// A dpi that is not positive and finite, or an empty crop box, makes the guard at
/// `PDFLayerBoxes.swift:40` fail, so the text layer is never read at all: `layerLines == 0` and no
/// boxes. Only PDFKit's text layer is used here, no OCR. The fake key and its rule come from
/// `PDFLayerBoxesTests`, so both files pin the same fixture.
final class PDFLayerBoxesGuardTests: XCTestCase {
    var tmp: URL!
    /// Documents are kept alive for the test, as in `PDFLayerBoxesTests`.
    var docs: [PDFDocument] = []

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("layer-guard-tests-\(UUID().uuidString)")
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

    struct Line {
        var text: String
        var x: CGFloat
        var y: CGFloat
        var size: CGFloat
        var grey: CGFloat
    }

    /// A real PDF with a real text layer, drawn with CoreText so PDFKit can read it back. The
    /// crop box and `/Rotate` are set through PDFKit and written out (a copy of
    /// `PDFLayerBoxesTests.makePDF`, which is an instance method on that class).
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

    /// The one line that holds the key, and one that does not: the same pair of fixtures for every
    /// guard, so each test shows both sides of the backstop in `PDFLayerBoxes.flagged`.
    static let keyLine = Line(text: "api key: " + PDFLayerBoxesTests.key, x: 72, y: 704, size: 12, grey: 0)
    static let plainLine = Line(text: "Quarterly revenue grew twelve percent", x: 72, y: 704, size: 12, grey: 0)

    /// The guard's contract: nothing was read, so nothing can be boxed. `holdsKey` is what
    /// `page.string` itself reported (step 4 of `flagged` counts one unplaced hit only when that
    /// text holds a hit the unread layer cannot account for).
    private func pin(_ result: PDFLayerBoxes.Result, holdsKey: Bool, _ label: String) {
        XCTAssertEqual(result.layerLines, 0, "\(label): a failing guard must not read the layer, got \(result)")
        XCTAssertTrue(result.boxes.isEmpty, "\(label): an unread layer gives no boxes, got \(result.boxes.map(\.rect))")
        XCTAssertEqual(result.unplaced, holdsKey ? 1 : 0, "\(label): got \(result)")
    }

    /// `dpi == 0`: `dpi > 0` fails, so the layer is not read and the page hit is counted
    /// unplaced (G20).
    func testDpiZeroReadsNoLayerAndCountsThePageHit() throws {
        let withKey = try page(of: try makePDF([Self.keyLine], name: "guard-dpi0-key.pdf"))
        let without = try page(of: try makePDF([Self.plainLine], name: "guard-dpi0-plain.pdf"))
        XCTAssertTrue((withKey.string ?? "").contains(PDFLayerBoxesTests.key), "the key fixture must hold the key")
        XCTAssertFalse((without.string ?? "").contains(PDFLayerBoxesTests.key), "the plain fixture must have no hit")
        pin(PDFLayerBoxes.boxes(page: withKey, dpi: 0, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: true, "dpi 0, key on the page")
        pin(PDFLayerBoxes.boxes(page: without, dpi: 0, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: false, "dpi 0, no key on the page")
    }

    /// `dpi == .nan`: `dpi > 0` is false for NaN, so the layer is not read (G20).
    func testDpiNaNReadsNoLayerAndCountsThePageHit() throws {
        let withKey = try page(of: try makePDF([Self.keyLine], name: "guard-dpinan-key.pdf"))
        let without = try page(of: try makePDF([Self.plainLine], name: "guard-dpinan-plain.pdf"))
        XCTAssertTrue((withKey.string ?? "").contains(PDFLayerBoxesTests.key), "the key fixture must hold the key")
        XCTAssertFalse((without.string ?? "").contains(PDFLayerBoxesTests.key), "the plain fixture must have no hit")
        pin(PDFLayerBoxes.boxes(page: withKey, dpi: .nan, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: true, "dpi NaN, key on the page")
        pin(PDFLayerBoxes.boxes(page: without, dpi: .nan, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: false, "dpi NaN, no key on the page")
    }

    /// `dpi == .infinity`: `dpi.isFinite` fails, so the layer is not read (G20).
    func testDpiInfinityReadsNoLayerAndCountsThePageHit() throws {
        let withKey = try page(of: try makePDF([Self.keyLine], name: "guard-dpiinf-key.pdf"))
        let without = try page(of: try makePDF([Self.plainLine], name: "guard-dpiinf-plain.pdf"))
        XCTAssertTrue((withKey.string ?? "").contains(PDFLayerBoxesTests.key), "the key fixture must hold the key")
        XCTAssertFalse((without.string ?? "").contains(PDFLayerBoxesTests.key), "the plain fixture must have no hit")
        pin(PDFLayerBoxes.boxes(page: withKey, dpi: .infinity, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: true, "dpi infinity, key on the page")
        pin(PDFLayerBoxes.boxes(page: without, dpi: .infinity, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: false, "dpi infinity, no key on the page")
    }

    /// A negative finite dpi: `dpi > 0` fails while `dpi.isFinite` holds, so this is the case that
    /// tells the sign check apart from the finiteness check (G20).
    func testNegativeDpiReadsNoLayerAndCountsThePageHit() throws {
        let withKey = try page(of: try makePDF([Self.keyLine], name: "guard-dpineg-key.pdf"))
        let without = try page(of: try makePDF([Self.plainLine], name: "guard-dpineg-plain.pdf"))
        XCTAssertTrue((withKey.string ?? "").contains(PDFLayerBoxesTests.key), "the key fixture must hold the key")
        XCTAssertFalse((without.string ?? "").contains(PDFLayerBoxesTests.key), "the plain fixture must have no hit")
        pin(PDFLayerBoxes.boxes(page: withKey, dpi: -144, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: true, "dpi -144, key on the page")
        pin(PDFLayerBoxes.boxes(page: without, dpi: -144, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: false, "dpi -144, no key on the page")
    }

    /// An empty crop box at a normal dpi (G21). Measured here, as the gap doc asks: PDFKit keeps
    /// the zero crop box, and on such a page `page.string` is nil, so the backstop has no page
    /// text to count and `unplaced` stays 0 on both fixtures. Because PDFKit reports no text
    /// there, this pins the outcome (nothing read, nothing boxed) but cannot isolate the
    /// `crop.width > 0, crop.height > 0` guard from PDFKit's own empty answer. The last block
    /// shows a normal crop box reads the same page.
    func testEmptyCropBoxReadsNoLayerAndHasNoPageText() throws {
        #if !os(macOS)
        throw XCTSkip("iOS PDFKit swaps an empty crop box for the media box, so no page here has one (CHE-497)")
        #endif
        let withKey = try page(of: try makePDF([Self.keyLine], crop: .zero, name: "guard-crop0-key.pdf"))
        let without = try page(of: try makePDF([Self.plainLine], crop: .zero, name: "guard-crop0-plain.pdf"))
        XCTAssertEqual(withKey.bounds(for: .cropBox), .zero, "PDFKit must keep the empty crop box for this pin")
        XCTAssertEqual(without.bounds(for: .cropBox), .zero, "PDFKit must keep the empty crop box for this pin")
        XCTAssertNil(withKey.string, "an empty crop box leaves PDFKit with no page text to report")
        XCTAssertNil(without.string)
        pin(PDFLayerBoxes.boxes(page: withKey, dpi: 144, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: false, "empty crop box at 144 dpi, key line drawn")
        pin(PDFLayerBoxes.boxes(page: without, dpi: 144, redactor: PDFLayerBoxesTests.keyRedactor),
            holdsKey: false, "empty crop box at 144 dpi, plain line drawn")

        // The contrast, same dpi and same key line, with the default crop box kept.
        let normal = try page(of: try makePDF([Self.keyLine], name: "guard-cropnormal-key.pdf"))
        XCTAssertNotEqual(normal.bounds(for: .cropBox), .zero, "the contrast fixture has a crop box")
        XCTAssertTrue((normal.string ?? "").contains(PDFLayerBoxesTests.key), "the contrast fixture holds the key")
        let read = PDFLayerBoxes.boxes(page: normal, dpi: 144, redactor: PDFLayerBoxesTests.keyRedactor)
        XCTAssertEqual(read.layerLines, 1, "a normal crop box reads the layer; got \(read)")
        XCTAssertEqual(read.boxes.count, 1, "the key line gets its box; got \(read)")
        XCTAssertEqual(read.unplaced, 0, "the hit was placed; got \(read)")
    }
}
