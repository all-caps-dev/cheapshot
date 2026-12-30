// Swift. CHE-765: branches of `Redact.pdf` (Sources/CheapshotCore/Redact/RedactPDF.swift) that no
// other test reached at main 53c6b83. The gap list and the reasoning per branch are in
// docs/analysis/test-gaps-redact-engine.md. OCR is stubbed per page through `RedactOCR` (the
// helpers in RedactEngineTests and RedactPDFTests), and the public `pdf(url:)` cases all fail
// before any page is drawn, so no Vision runs here and these tests may run outside the Vision lock.
//
// What these pin:
//   - the option gates not yet pinned (quality, maxPages, a range starting at 0), and a redactor
//     with a rule that did not compile;
//   - `pdf(url:)`: rules first, then missing, folder, non-file URL and an over-limit file, each
//     mapped to its PDF failure;
//   - progress is reported only for pages that passed;
//   - a writer that throws is a `.write` failure; the read-back's own refusals;
//   - the hits-only page: its metadata-check refusal, its encoder failure, and `hitsOnly` itself;
//   - an engine refusal other than unread on a page with layer paint is not drawn from scratch;
//   - every `PDFFailure` reason and sentence.
//
// The fake key is built from parts and is not a real credential.
import XCTest
import CoreGraphics
import CoreText
import PDFKit
@testable import CheapshotCore
import CheapshotPortable

final class RedactPDFGapTests: XCTestCase {
    typealias E = RedactEngineTests
    typealias P = RedactPDFTests

    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("redact-pdf-gap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - Fixtures

    /// A US Letter PDF, one page per entry, each line drawn with CoreText so PDFKit reads it back
    /// as a text layer (the same drawing as RedactPDFTests.makePDF, without the PDFKit rewrite).
    static func pdf(_ pages: [[P.Line]]) throws -> Data {
        let out = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(data: out as CFMutableData))
        let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &media, nil))
        for lines in pages {
            ctx.beginPDFPage(nil)
            for line in lines {
                let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
                let attr = NSAttributedString(string: line.text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
                ctx.textPosition = CGPoint(x: line.x, y: line.y)
                CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return out as Data
    }

    func run(_ data: Data, options: Redact.PDFOptions = Redact.PDFOptions(), redactor: Redactor = Redactor(),
             progress: ((Int, Int) -> Void)? = nil, ocr: @escaping (Int) -> RedactOCR) throws -> Redact.PDFResult {
        try Redact.pdf(data: data, redactor: redactor, options: options, ocr: ocr, limits: .standard, progress: progress)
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

    // MARK: - Option gates (RedactPDF.swift:188-201)

    /// Quality outside 0.5...1, or not a number, fails as a usage error before any page is read.
    func testQualityOutOfRangeFails() throws {
        let data = try Self.pdf([P.normalLines])
        for quality in [0.49, 1.01, 0, -1, .nan, .infinity] as [Double] {
            var options = Redact.PDFOptions()
            options.quality = quality
            var asked = 0
            let f = failure { try run(data, options: options) { _ in asked += 1; return P.textPage() } }
            XCTAssertEqual(f, .badOption("quality"), "quality \(quality)")
            XCTAssertEqual(f?.reason, "usage")
            XCTAssertEqual(asked, 0)
        }
        // Both ends of the range are allowed.
        for quality in [0.5, 1.0] {
            var options = Redact.PDFOptions()
            options.quality = quality
            if case .written = try run(data, options: options, ocr: { _ in P.textPage() }) {} else { XCTFail("quality \(quality)") }
        }
    }

    /// A page cap of 0 or less fails as a usage error (not as "over the cap").
    func testMaxPagesBelowOneFails() throws {
        let data = try Self.pdf([P.normalLines])
        for cap in [0, -1] {
            var options = Redact.PDFOptions()
            options.maxPages = cap
            XCTAssertEqual(failure { try run(data, options: options) { _ in P.textPage() } }, .badOption("maxPages"), "cap \(cap)")
        }
    }

    /// A range that starts at page 0 is outside the document, like one that ends past it.
    func testRangeStartingAtZeroFails() throws {
        let data = try Self.pdf([P.normalLines, P.normalLines])
        var options = Redact.PDFOptions()
        options.pages = 0...1
        XCTAssertEqual(failure { try run(data, options: options) { _ in P.textPage() } }, .pageRange(0...1, count: 2))
    }

    /// A redactor whose rule did not compile is refused like one with no rules (the second half of
    /// the guard; RedactPDFTests.testRulesThatRedactNothingFail covers the first).
    func testRuleThatDidNotCompileFails() throws {
        let data = try Self.pdf([P.normalLines])
        let broken = Redactor(rules: Rule.builtin + [Rule(name: "broken", pattern: "([unclosed")])
        XCTAssertFalse(broken.compileFailures.isEmpty, "fixture: the rule must fail to compile")
        XCTAssertEqual(failure { try run(data, redactor: broken) { _ in P.textPage() } }, .unusableRules)
    }

    // MARK: - pdf(url:) (RedactPDF.swift:168-182)

    /// The public URL entry: the rules are checked before the file is touched, then each read
    /// failure maps to its PDF failure. Every case throws before a page is drawn, so the live OCR
    /// this entry point uses is never called.
    func testURLEntryMapsEachReadFailure() throws {
        let missing = tmp.appendingPathComponent("nope.pdf")
        XCTAssertEqual(failure { try Redact.pdf(url: missing, redactor: Redactor(rules: [])) }, .unusableRules,
                       "rules first, even for a file that does not exist")
        XCTAssertEqual(failure { try Redact.pdf(url: missing, redactor: Redactor()) }, .missing)
        XCTAssertEqual(failure { try Redact.pdf(url: tmp, redactor: Redactor()) }, .unreadable, "a folder")
        let web = try XCTUnwrap(URL(string: "https://example.invalid/doc.pdf"))
        XCTAssertEqual(failure { try Redact.pdf(url: web, redactor: Redactor()) }, .unreadable, "not a file URL")

        // One byte over the limit, as a sparse file: the size is checked on the open descriptor
        // before anything is read, so no 256 MB is written or read.
        let big = tmp.appendingPathComponent("big.pdf")
        XCTAssertTrue(FileManager.default.createFile(atPath: big.path, contents: nil))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(Redact.maxInputBytes + 1))
        try handle.close()
        XCTAssertEqual(failure { try Redact.pdf(url: big, redactor: Redactor()) }, .tooLarge)
    }

    // MARK: - Progress (RedactPDF.swift:286)

    /// Progress is (pages done, pages selected), once per page that passed, and never for a page
    /// that was refused.
    func testProgressCountsOnlyPassedPages() throws {
        let data = try Self.pdf([P.normalLines, P.normalLines, P.normalLines])
        var seen: [[Int]] = []
        guard case .written = try run(data, progress: { seen.append([$0, $1]) }, ocr: { _ in P.textPage() }) else {
            return XCTFail("expected written")
        }
        XCTAssertEqual(seen, [[1, 3], [2, 3], [3, 3]])

        seen = []
        var options = Redact.PDFOptions()
        options.pages = 2...3
        _ = try run(data, options: options, progress: { seen.append([$0, $1]) }, ocr: { _ in P.textPage() })
        XCTAssertEqual(seen, [[1, 2], [2, 2]], "counted over the selected pages")

        seen = []
        let r = try run(data, progress: { seen.append([$0, $1]) }) { n in n == 2 ? P.emptyPage() : P.textPage() }
        guard case .refused(let refusal) = r else { return XCTFail("expected refused, got \(r)") }
        XCTAssertEqual(refusal.page, 2)
        XCTAssertEqual(seen, [[1, 3]], "page 2 was refused, so it is never reported done")
    }

    // MARK: - The writer and the read-back (RedactPDF.swift:290-297, :362-374)

    /// A writer that throws is a `.write` failure with the writer's words, and no bytes.
    func testWriterThatThrowsIsAWriteFailure() throws {
        struct DiskFull: Error, CustomStringConvertible { var description: String { "disk full" } }
        let data = try Self.pdf([P.normalLines])
        let saved = Redact.pdfWriter
        defer { Redact.pdfWriter = saved }
        Redact.pdfWriter = { _ in throw DiskFull() }
        let f = failure { try run(data) { _ in P.textPage() } }
        XCTAssertEqual(f, .write("disk full"))
        XCTAssertEqual(f?.reason, "encode")
    }

    /// The read-back on its own: a good file passes; a different page count, a different page size,
    /// bytes PDFKit cannot open, a page with text and a turned page are each a `.check` failure.
    func testReadBackRefusals() throws {
        let jpeg = try ImageEncoder.encode(try E.uniform(width: 100, height: 50), as: .jpeg, quality: 0.85)
        let file = try FlatPDFWriter.write(pages: [(jpeg: jpeg, widthPt: 200, heightPt: 100)])
        XCTAssertNoThrow(try Redact.readBack(file, sizes: [(200, 100)]))
        func check(_ body: () throws -> Void) -> Redact.PDFFailure? {
            do { try body(); return nil } catch { return error as? Redact.PDFFailure }
        }
        XCTAssertEqual(check { try Redact.readBack(file, sizes: [(200, 100), (200, 100)]) }, .check("page count changed"))
        XCTAssertEqual(check { try Redact.readBack(file, sizes: [(200, 101)]) }, .check("page 1 size changed"))
        XCTAssertEqual(check { try Redact.readBack(Data("not a pdf".utf8), sizes: [(200, 100)]) }, .check("PDFKit cannot read it back"))

        // A page that still carries a text layer (RedactPDF.swift:367) is refused by its own words.
        let text = try Self.pdf([[P.Line(text: "plain words", y: 700)]])
        XCTAssertEqual(check { try Redact.readBack(text, sizes: [(612, 792)]) }, .check("page 1 has text"))

        // The same flat page turned a quarter (RedactPDF.swift:370): the media box is unchanged, so
        // only the rotation check can catch it.
        let doc = try XCTUnwrap(PDFDocument(data: file))
        doc.page(at: 0)?.rotation = 90
        let turned = try XCTUnwrap(doc.dataRepresentation())
        XCTAssertEqual(check { try Redact.readBack(turned, sizes: [(200, 100)]) }, .check("page 1 size changed"))
    }

    // MARK: - The hits-only page (RedactPDF.swift:256-272, :309-336)

    /// `hitsOnly` itself: a plain page with one painted box is drawn from scratch as a JPEG with the
    /// box black; no box, a page that is all box, and anything else on the page each give nil.
    func testHitsOnlyDrawsOnlyAPlainPageWithItsBoxes() throws {
        let box = MaskBox(rect: CGRect(x: 20, y: 20, width: 60, height: 10), reason: .redacted)
        let plain = try E.uniform(width: 120, height: 80, grey: 0.9)
        let data = try XCTUnwrap(try Redact.hitsOnly(plain, painted: [box], quality: 0.85))
        let decoded = try E.Pixels(try E.decode(data))
        XCTAssertEqual(E.type(data), "public.jpeg")
        XCTAssertLessThanOrEqual(decoded.worst(in: box.rect).brightest, Verify.blackCeiling(for: .jpeg))

        XCTAssertNil(try Redact.hitsOnly(plain, painted: [], quality: 0.85), "no box: not a hits-only page")
        let whole = MaskBox(rect: CGRect(x: 0, y: 0, width: 120, height: 80), reason: .redacted)
        XCTAssertNil(try Redact.hitsOnly(plain, painted: [whole], quality: 0.85), "all box: no background to draw")
        XCTAssertNil(try Redact.hitsOnly(try E.canvas(width: 120, height: 80), painted: [box], quality: 0.85),
                     "grey bars outside the box: other content")
    }

    /// The page of nothing but a key, where the engine reads nothing (unread) and the copy is drawn
    /// from scratch: an encoder whose metadata check refuses refuses the page as
    /// metadata_check_failed; any other encoder error is a page failure (`encode`), and no bytes.
    func testHitsOnlyEncoderRefusalAndFailure() throws {
        let data = try Self.pdf([[P.keyLine()]])
        let saved = Redact.encoder
        defer { Redact.encoder = saved }

        Redact.encoder = { _, _, _ in throw ImageEncoder.Failure.metadataCheck(["exif"]) }
        let r = try run(data) { _ in P.emptyPage() }
        guard case .refused(let refusal) = r else { return XCTFail("expected refused, got \(r)") }
        XCTAssertEqual(refusal.page, 1)
        XCTAssertEqual(refusal.reason, .metadataCheckFailed)

        Redact.encoder = { _, _, _ in throw ImageEncoder.Failure.encode("no space") }
        let f = failure { try run(data) { _ in P.emptyPage() } }
        guard case .page(1, .encode)? = f else { return XCTFail("expected a page 1 encode failure, got \(String(describing: f))") }
        XCTAssertEqual(f?.reason, "encode")
    }

    /// A page with a layer key and ordinary text whose engine run is refused for a reason other
    /// than unread keeps that reason: only an unread page with layer paint may be drawn from scratch.
    func testNonUnreadRefusalWithLayerPaintKeepsItsReason() throws {
        let data = try Self.pdf([P.normalLines + [P.keyLine()]])
        let saved = Redact.verifier
        defer { Redact.verifier = saved }
        var verifies = 0
        Redact.verifier = { _, _, _ in verifies += 1; return .undecodable }
        let r = try run(data) { _ in P.textPage() }
        guard case .refused(let refusal) = r else { return XCTFail("expected refused, got \(r)") }
        XCTAssertEqual(refusal.page, 1)
        XCTAssertEqual(refusal.reason, .verifyFailed)
        XCTAssertEqual(verifies, 1, "the refusal came from the engine's Verify, not the PDF-side checks")
    }

    // MARK: - Failure reasons and sentences (RedactPDF.swift:74-104)

    /// Every case's reason code and the sentence the CLI prints. Counts, page numbers and option
    /// names only.
    func testEveryPDFFailureReasonAndSentence() {
        let cases: [(Redact.PDFFailure, String, String)] = [
            (.missing, "missing", "no such file"),
            (.unreadable, "unreadable", "not a PDF this engine can read"),
            (.notPDF, "unreadable", "not a PDF this engine can read"),
            (.tooLarge, "too_large", "the PDF is over the size limit (256 MB)"),
            (.locked, "locked_pdf", "the PDF is password protected"),
            (.overPageCap(pages: 3, cap: 2), "over_page_cap", "3 pages is over the 2-page limit; choose fewer with --pages"),
            (.pageRange(4...5, count: 3), "usage", "pages 4-5 are not in this 3-page PDF"),
            (.unusableRules, "usage", "the rules redact nothing (none given, or one did not compile), so no copy is made"),
            (.badOption("dpi"), "usage", "dpi is out of range"),
            (.page(2, .ocr("vision: cold")), "unreadable", "page 2: OCR failed: vision: cold"),
            (.page(1, .encode("x")), "encode", "page 1: could not encode the copy: x"),
            (.render(page: 4), "unreadable", "page 4 could not be drawn"),
            (.write("disk full"), "encode", "could not write the PDF: disk full"),
            (.check("page count changed"), "encode", "the written PDF failed its check: page count changed"),
        ]
        for (failure, reason, words) in cases {
            XCTAssertEqual(failure.reason, reason, "\(failure)")
            XCTAssertEqual(failure.description, words, "\(failure)")
        }
    }
}
