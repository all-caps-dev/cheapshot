// Swift. Tests for `cheapshot redact` on PDF inputs (CHE-13; parity plan 4.2, CS-65). The engine
// (Redact.pdf, CHE-79) has its own tests; these pin the wiring: naming, flags, progress lines, the
// JSON row, the failure words, and the card's done-when, end to end through the command.
// Most tests here run the real engine, so they call Vision: run this file under the Vision lock.
//
// The card's done-when: a PDF with a fake key in its text layer and in an image comes out as a
// PDF whose text extraction returns nothing and whose rendered page shows both keys black.
//
// Pages are rendered back here with CGPDFDocument, not with the engine's renderer, so the check
// does not share code with what it checks. The fake key is built from parts and is not real.
import XCTest
import CoreGraphics
import CoreText
import PDFKit
@testable import CheapshotCLI
@testable import CheapshotCore

extension RedactCommandTests {

    // MARK: - PDF fixtures

    /// A line of text in the PDF's text layer: Helvetica, black, at (x, y) in page points.
    struct PDFLine { var text: String; var x: CGFloat = 72; var y: CGFloat; var size: CGFloat = 14 }

    static let pdfNormal = PDFLine(text: "Quarterly revenue grew twelve percent", y: 720)
    static let pdfKey = PDFLine(text: "api token " + fakeToken, y: 660)
    /// Where the picture of a key sits on the page (points, bottom-left origin).
    static let pictureRect = CGRect(x: 72, y: 560, width: 468, height: 30)
    static let pageBox = CGRect(x: 0, y: 0, width: 612, height: 792)

    /// The line's glyph rectangle in page points, from CoreText.
    static func glyphRect(_ line: PDFLine) -> CGRect {
        let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
        let attr = NSAttributedString(string: line.text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        return CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(attr), .useGlyphPathBounds)
            .offsetBy(dx: line.x, dy: line.y)
    }

    /// A bitmap of "token <key>" (Menlo, black on white, 2 px per point) and the ink of the key part
    /// in page points, once the bitmap is drawn into `pictureRect`.
    static func keyPicture() throws -> (image: CGImage, keyInk: CGRect) {
        let rect = pictureRect
        let w = Int(rect.width * 2), h = Int(rect.height * 2)
        let ctx = try context(w, h)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Menlo" as CFString, 24, nil)
        func line(_ s: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
        }
        let origin = CGPoint(x: 12, y: 18)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.textPosition = origin
        CTLineDraw(line("token " + fakeToken), ctx)
        // The key starts where "token " ends; its ink runs to the end of the full line.
        let prefix = CTLineGetTypographicBounds(line("token "), nil, nil, nil)
        let full = CTLineGetBoundsWithOptions(line("token " + fakeToken), .useGlyphPathBounds).offsetBy(dx: origin.x, dy: origin.y)
        let keyPx = CGRect(x: origin.x + prefix, y: full.minY, width: full.maxX - (origin.x + prefix), height: full.height)
        let keyPt = CGRect(x: rect.minX + keyPx.minX / 2, y: rect.minY + keyPx.minY / 2,
                           width: keyPx.width / 2, height: keyPx.height / 2)
        return (try XCTUnwrap(ctx.makeImage()), keyPt)
    }

    /// Writes a PDF: page 1 holds an ordinary line and a key in the text layer, plus `picture` (a key
    /// that exists only as pixels) when given; every later page holds one ordinary line.
    @discardableResult
    func makePDF(_ name: String, pages: Int = 1, picture: CGImage? = nil, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? tmp).appendingPathComponent(name)
        var media = Self.pageBox
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &media, nil))
        for n in 1...pages {
            ctx.beginPDFPage(nil)
            let lines = n == 1 ? [Self.pdfNormal, Self.pdfKey] : [PDFLine(text: "Page \(n) holds ordinary words only", y: 720)]
            for l in lines {
                let font = CTFontCreateWithName("Helvetica" as CFString, l.size, nil)
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                ctx.textPosition = CGPoint(x: l.x, y: l.y)
                CTLineDraw(CTLineCreateWithAttributedString(
                    NSAttributedString(string: l.text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])), ctx)
            }
            if n == 1, let picture { ctx.draw(picture, in: Self.pictureRect) }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    /// Page `n` (1-based) of the PDF at `url`, drawn at `dpi` onto white with CGPDFDocument, as
    /// pixels with a top-left origin. Also returns the page's crop box.
    func renderPDF(_ url: URL, page n: Int = 1, dpi: CGFloat = 144) throws -> (pixels: Pixels, crop: CGRect) {
        let doc = try XCTUnwrap(CGPDFDocument(url as CFURL))
        let page = try XCTUnwrap(doc.page(at: n))
        let crop = page.getBoxRect(.cropBox)
        let scale = dpi / 72
        let w = Int((crop.width * scale).rounded()), h = Int((crop.height * scale).rounded())
        let ctx = try Self.context(w, h)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -crop.minX, y: -crop.minY)
        ctx.drawPDFPage(page)
        let image = try XCTUnwrap(ctx.makeImage())
        return (Pixels(width: w, height: h, rgba: try XCTUnwrap(ImageEncoder.premultipliedBytes(image))), crop)
    }

    /// A page-space rect (points, bottom-left origin) in the pixels `renderPDF` returns.
    static func pixelRect(_ r: CGRect, crop: CGRect, dpi: CGFloat = 144) -> CGRect {
        let s = dpi / 72
        return CGRect(x: (r.minX - crop.minX) * s, y: (crop.maxY - r.maxY) * s, width: r.width * s, height: r.height * s)
    }

    /// The copy holds pictures only: no text a viewer can select, search or extract, no annotations,
    /// and the key in none of its byte encodings.
    func assertNoText(_ url: URL, pages: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let doc = try XCTUnwrap(PDFDocument(url: url), file: file, line: line)
        XCTAssertEqual(doc.pageCount, pages, file: file, line: line)
        XCTAssertEqual(doc.string ?? "", "", "text extraction must return nothing", file: file, line: line)
        for i in 0..<doc.pageCount {
            let page = try XCTUnwrap(doc.page(at: i), file: file, line: line)
            XCTAssertEqual(page.string ?? "", "", "page \(i + 1) text", file: file, line: line)
            XCTAssertEqual(page.annotations.count, 0, "page \(i + 1) annotations", file: file, line: line)
        }
        let bytes = try Data(contentsOf: url)
        for e in Self.encodings(Self.fakeToken) {
            XCTAssertNil(bytes.range(of: e), "the key's bytes survived", file: file, line: line)
        }
    }

    // MARK: - The card's done-when

    /// CHE-13 done-when: a key in the text layer and a key only in an image both come out black,
    /// text extraction returns nothing, the original is untouched, and the run says what it did.
    func testPDFWithKeyInTextLayerAndImageComesOutBlackWithNoText() async throws {
        let pic = try Self.keyPicture()
        let source = try makePDF("card.pdf", picture: pic.image)
        let before = try sha(source)
        // The fixture really has the key in its text layer.
        XCTAssertTrue(try XCTUnwrap(PDFDocument(url: source)).string?.contains(Self.fakeToken) == true, "fixture text layer")
        let out = tmp.appendingPathComponent("out")

        let r = await run(["redact", "--json", "--out-dir", out.path, source.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(listing(out), ["card-redacted.pdf"])
        XCTAssertEqual(try sha(source), before, "the original is never changed")
        let copy = out.appendingPathComponent("card-redacted.pdf")
        try assertNoText(copy, pages: 1)

        let (pixels, crop) = try renderPDF(copy)
        XCTAssertLessThanOrEqual(pixels.worst(in: Self.pixelRect(Self.glyphRect(Self.pdfKey), crop: crop)).brightest, 60,
                                 "the text-layer key must be black")
        XCTAssertLessThanOrEqual(pixels.worst(in: Self.pixelRect(pic.keyInk, crop: crop)).brightest, 60,
                                 "the picture-only key must be black")
        XCTAssertLessThan(pixels.worst(in: Self.pixelRect(Self.glyphRect(Self.pdfNormal), crop: crop)).darkShare, 0.5,
                          "an ordinary line is left alone")

        // The JSON row: counts and page facts only (rule 30), never text.
        let row = try row(try json(r), source)
        XCTAssertEqual(row["status"] as? String, "written")
        XCTAssertEqual(row["reason"] as? String, "masked")
        XCTAssertEqual(row["output"] as? String, copy.path)
        XCTAssertEqual(row["format"] as? String, "pdf")
        XCTAssertEqual(row["source_format"] as? String, "pdf")
        XCTAssertEqual(row["converted"] as? Bool, false)
        XCTAssertEqual(row["page_count"] as? Int, 1)
        XCTAssertEqual(row["pages_written"] as? [Int], [1])
        XCTAssertEqual(row["dpi"] as? Double, 144)
        XCTAssertEqual(row["page_encoding"] as? String, "jpeg")
        XCTAssertGreaterThanOrEqual(row["box_count"] as? Int ?? 0, 2, "both keys painted")
        let pages = try XCTUnwrap(row["pages"] as? [[String: Any]])
        XCTAssertEqual(pages.count, 1)
        XCTAssertEqual(pages[0]["n"] as? Int, 1)
        XCTAssertGreaterThanOrEqual(pages[0]["layer_boxes"] as? Int ?? 0, 1, "the layer key was boxed from the text layer")
        XCTAssertEqual(pages[0]["blank"] as? Bool, false)
        XCTAssertNotNil(pages[0]["ocr_status"] as? String)
        XCTAssertEqual(row["bytes"] as? Int, try Data(contentsOf: copy).count)
        XCTAssertEqual(row["sha256"] as? String, try sha(copy))
        XCTAssertFalse(r.out.contains(Self.fakeToken), "no text in stdout")
        XCTAssertFalse(r.err.contains(Self.fakeToken), "no text in stderr")

        // One progress line per page on stderr (parity plan 4.2), and the summary counts the boxes.
        XCTAssertTrue(r.err.contains("cheapshot: \(source.path) page 1 of 1\n"), r.err)
        XCTAssertTrue(r.err.contains("1 written"), r.err)
        // One ledger line for the run, mode redact, no file names.
        let entries = try ledger.entries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.mode, "redact")
        XCTAssertGreaterThanOrEqual(entries.first?.redactions ?? 0, 2)
    }

    // MARK: - Flags, naming and progress

    /// --pages and --dpi reach the engine: the copy holds only the chosen pages, at the chosen size,
    /// with one progress line each; beside the original, the name keeps .pdf and the marker.
    func testPagesAndDPIReachTheEngineBesideTheOriginal() async throws {
        let source = try makePDF("Report.PDF", pages: 3)
        let r = await run(["redact", "--json", "--beside", "--pages", "2-3", "--dpi", "72", source.path])
        XCTAssertEqual(r.code, 0, r.err)
        let copy = tmp.appendingPathComponent("Report-redacted.pdf")
        try assertNoText(copy, pages: 2)
        let row = try row(try json(r), source)
        XCTAssertEqual(row["page_count"] as? Int, 3)
        XCTAssertEqual(row["pages_written"] as? [Int], [2, 3])
        XCTAssertEqual(row["dpi"] as? Double, 72)
        XCTAssertEqual((row["pages"] as? [[String: Any]])?.compactMap { $0["n"] as? Int }, [2, 3])
        // Page size in points is kept; the picture is the chosen DPI (72 DPI: one pixel per point).
        let page = try XCTUnwrap(PDFDocument(url: copy)?.page(at: 0))
        XCTAssertEqual(page.bounds(for: .cropBox).size, Self.pageBox.size)
        XCTAssertTrue(r.err.contains("cheapshot: \(source.path) page 1 of 2\n"), r.err)
        XCTAssertTrue(r.err.contains("cheapshot: \(source.path) page 2 of 2\n"), r.err)
        XCTAssertFalse(r.err.contains("page 3 of"), r.err)
    }

    /// A dry run of a PDF runs the engine, names the target and writes nothing.
    func testDryRunPDFWritesNothing() async throws {
        let source = try makePDF("plan.pdf")
        let out = tmp.appendingPathComponent("out")
        let r = await run(["redact", "--json", "--dry-run", "--out-dir", out.path, source.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertNil(listing(out), "a dry run makes no folder")
        let row = try row(try json(r), source)
        XCTAssertEqual(row["status"] as? String, "would_write")
        XCTAssertEqual(row["output"] as? String, out.appendingPathComponent("plan-redacted.pdf").path)
        XCTAssertEqual(row["format"] as? String, "pdf")
        XCTAssertEqual(try ledger.entries().count, 0, "a dry run records nothing")
    }

    /// The PDF flags are for PDFs: an image run with them is written exactly as without them.
    func testPDFFlagsDoNotChangeAnImageRun() async throws {
        let good = try photo("good.png")
        let a = tmp.appendingPathComponent("a"), b = tmp.appendingPathComponent("b")
        let r1 = await run(["redact", "--no-ledger", "--out-dir", a.path, good.path])
        let r2 = await run(["redact", "--no-ledger", "--out-dir", b.path, "--pages", "1-2", "--max-pages", "1", "--dpi", "300", good.path])
        XCTAssertEqual(r1.code, 0, r1.err); XCTAssertEqual(r2.code, 0, r2.err)
        XCTAssertEqual(try sha(a.appendingPathComponent("good-redacted.png")), try sha(b.appendingPathComponent("good-redacted.png")))
    }

    // MARK: - Failure words (no page is drawn for any of these)

    /// Locked, over the cap, a range outside the document, and not really a PDF: each fails with
    /// the engine's word, writes nothing, and the batch goes on.
    func testPDFFailureWords() async throws {
        let locked = try makePDF("raw-locked.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: locked))
        let lockedURL = tmp.appendingPathComponent("locked.pdf")
        XCTAssertTrue(doc.write(to: lockedURL, withOptions: [.userPasswordOption: "user-pw", .ownerPasswordOption: "owner-pw"]))
        try fm.removeItem(at: locked)
        let big = try makePDF("big.pdf", pages: 3)
        let junk = tmp.appendingPathComponent("junk.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: junk)
        let out = tmp.appendingPathComponent("out")

        let r = await run(["redact", "--json", "--out-dir", out.path, "--max-pages", "2", lockedURL.path, big.path, junk.path])
        XCTAssertEqual(r.code, 1, r.err)
        let j = try json(r)
        func status(_ u: URL) throws -> [String] { let x = try row(j, u); return [x["status"] as? String ?? "", x["reason"] as? String ?? ""] }
        XCTAssertEqual(try status(lockedURL), ["failed", "locked_pdf"])
        XCTAssertEqual(try status(big), ["failed", "over_page_cap"])
        XCTAssertEqual(try status(junk), ["failed", "unreadable"])
        XCTAssertTrue((try row(j, big)["error"] as? String)?.contains("3 pages is over the 2-page limit") == true)
        XCTAssertNil(listing(out), "nothing written, so no folder is left behind")
        XCTAssertFalse(r.err.contains(" page 1 of "), "no page was drawn: \(r.err)")

        let r2 = await run(["redact", "--json", "--out-dir", out.path, "--pages", "4-5", big.path])
        XCTAssertEqual(r2.code, 1, r2.err)
        let row2 = try row(try json(r2), big)
        XCTAssertEqual(row2["status"] as? String, "failed")
        XCTAssertTrue((row2["error"] as? String)?.contains("pages 4-5 are not in this 3-page PDF") == true, "\(row2)")
    }

    // MARK: - Help

    /// The help names the subcommand and its PDF flags, and says plainly that the output PDF has no
    /// text for search, copy or screen readers (parity plan 4.2, CS-65).
    func testHelpSaysThePDFCopyHasNoText() {
        let help = Output.usage()
        XCTAssertTrue(help.contains("cheapshot redact"), help)
        for flag in ["--pages", "--max-pages", "--dpi", "--out-dir", "--beside"] {
            XCTAssertTrue(help.contains(flag), flag)
        }
        XCTAssertTrue(help.contains("The output PDF is pictures of pages. Search, copy and screen readers find no text in it."), help)
    }
}
