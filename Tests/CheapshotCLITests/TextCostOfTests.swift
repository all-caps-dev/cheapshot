// Swift. `cheapshot --text --cost-of <image|pdf>`: a --text run that names the file its text came
// from writes one ledger line pricing that file from its sizes alone (no render, no OCR), and
// `--via auto_ocr` counts as a real saving. Every fixture is generated here; no user files.
import XCTest
import CoreGraphics
import CoreText
import ImageIO
@testable import CheapshotCLI
@testable import CheapshotCore

final class TextCostOfTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("text-cost-of-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// Text with one email, so the redaction count is not zero.
    let stdinText = "page one says hello\ncontact someone@example.com for the report\n"

    func run(_ args: [String], stdin: String? = nil) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let text = stdin ?? stdinText
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { text },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    var ledgerURL: URL { tmp.appendingPathComponent("ledger.jsonl") }

    func ledgerEntries() throws -> [[String: Any]] {
        guard let body = try? String(contentsOf: ledgerURL, encoding: .utf8) else { return [] }
        return try body.split(separator: "\n").map { line in
            try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
    }

    func json(_ s: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
    }

    /// The printed text without the one newline --text adds after it.
    func printed(_ out: String) -> String { out.hasSuffix("\n") ? String(out.dropLast()) : out }

    /// A PDF with one page per media box, each with a line of text drawn on it.
    func makePDF(name: String, boxes: [CGRect]) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var first = boxes[0]
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &first, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        for var box in boxes {
            let info = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
            ctx.beginPDFPage(info)
            let attr = NSAttributedString(string: "a page with plenty of readable text on it",
                                          attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.textPosition = CGPoint(x: 20, y: 20)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    /// A blank white PNG of the given size.
    func makePNG(name: String, width: Int, height: Int) throws -> URL {
        let png = tmp.appendingPathComponent(name)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))
        return png
    }

    /// Letter portrait, A4 landscape, and a small square: three different page costs.
    let threeBoxes = [CGRect(x: 0, y: 0, width: 612, height: 792),
                      CGRect(x: 0, y: 0, width: 842, height: 595),
                      CGRect(x: 0, y: 0, width: 300, height: 300)]

    /// The per-page sum from the same helper the binary uses.
    func expectedPDFTokens(_ url: URL, range: ClosedRange<Int>? = nil) throws -> Int {
        try PDFSource.renderedPageSizes(of: url, range: range).reduce(0) { $0 + Tokens.image(width: $1.width, height: $1.height) }
    }

    // MARK: - Options

    func testCostOfParsesWithText() throws {
        let o = try Options.parse(["--text", "-", "--cost-of", "doc.pdf"])
        XCTAssertEqual(o.command, .text(path: "-"))
        XCTAssertEqual(o.costOf, "doc.pdf")
        XCTAssertNil(try Options.parse(["--text", "-"]).costOf)
    }

    func testCostOfOutsideTextModeIsAUsageError() {
        let cases: [([String], String)] = [
            (["--cost-of", "doc.pdf", "shot.png"], "--cost-of needs --text"),
            (["--video", "v.mp4", "--cost-of", "doc.pdf"], "--cost-of needs --text"),
            (["--newest", "--cost-of", "doc.pdf"], "--cost-of needs --text"),
            (["--cleanshot", "--cost-of", "doc.pdf"], "--cost-of needs --text"),
            (["--clipboard", "--cost-of", "doc.pdf"], "--cost-of needs --text"),
            (["--list-rules", "--cost-of", "doc.pdf"], "--cost-of needs --text"),
            (["--ledger", "--cost-of", "doc.pdf"], "--cost-of cannot be combined with --ledger"),
            (["--text", "-", "--ledger", "--cost-of", "doc.pdf"], "--cost-of cannot be combined with --ledger"),
        ]
        for (args, message) in cases {
            XCTAssertThrowsError(try Options.parse(args), "\(args)") { e in
                XCTAssertEqual(e as? UsageError, UsageError(message: message), "\(args)")
            }
        }
        XCTAssertThrowsError(try Options.parse(["--text", "-", "--cost-of"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--cost-of needs a value"))
        }
    }

    func testCostOfOutsideTextModeExitsTwo() async throws {
        let png = try makePNG(name: "shot.png", width: 200, height: 100)
        let r = await run([png.path, "--cost-of", png.path])
        XCTAssertEqual(r.code, 2)
        XCTAssertTrue(r.err.contains("--cost-of needs --text"), r.err)
        XCTAssertTrue(try ledgerEntries().isEmpty)
    }

    /// --pages prices PDF pages only, as for a file read: a usage error before anything is read.
    func testPagesWithAnImageCostFileExitsTwo() async throws {
        let png = try makePNG(name: "shot.png", width: 200, height: 100)
        let r = await run(["--text", "-", "--cost-of", png.path, "--pages", "1"])
        XCTAssertEqual(r.code, 2)
        XCTAssertEqual(r.out, "")
        XCTAssertTrue(r.err.contains("--pages applies to PDF input only"), r.err)
        XCTAssertTrue(try ledgerEntries().isEmpty)
    }

    // MARK: - The line

    func testPDFCostWritesOnePDFLine() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        let r = await run(["--text", "-", "--cost-of", pdf.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("[EMAIL]"), r.out)
        let entries = try ledgerEntries()
        XCTAssertEqual(entries.count, 1)
        let e = try XCTUnwrap(entries.first)
        XCTAssertEqual(e["mode"] as? String, "pdf")
        XCTAssertEqual(e["inputs"] as? Int, 1)
        let expected = try expectedPDFTokens(pdf)
        // Letter at 2x is 1224 x 1584, A4 landscape 1684 x 1190, the square 600 x 600.
        XCTAssertEqual(expected, Tokens.image(width: 1224, height: 1584) + Tokens.image(width: 1684, height: 1190)
                                 + Tokens.image(width: 600, height: 600))
        XCTAssertEqual(e["image_tokens"] as? Int, expected)
        XCTAssertEqual(e["text_tokens"] as? Int, Tokens.text(printed(r.out)))
        XCTAssertEqual(e["redactions"] as? Int, 1)
        XCTAssertEqual(e["saved"] as? Int, expected - Tokens.text(printed(r.out)))
        XCTAssertNil(e["raw"])
        XCTAssertNil(e["via"])
    }

    func testPagesPricesOnlyThosePages() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        let r = await run(["--text", "-", "--cost-of", pdf.path, "--pages", "2-3"])
        XCTAssertEqual(r.code, 0, r.err)
        let e = try XCTUnwrap(try ledgerEntries().first)
        XCTAssertEqual(e["image_tokens"] as? Int, try expectedPDFTokens(pdf, range: 2...3))
        XCTAssertEqual(e["image_tokens"] as? Int, Tokens.image(width: 1684, height: 1190) + Tokens.image(width: 600, height: 600))
    }

    func testImageCostWritesOneImageLine() async throws {
        let png = try makePNG(name: "shot.png", width: 1600, height: 900)
        let r = await run(["--text", "-", "--cost-of", png.path])
        XCTAssertEqual(r.code, 0, r.err)
        let entries = try ledgerEntries()
        XCTAssertEqual(entries.count, 1)
        let e = try XCTUnwrap(entries.first)
        XCTAssertEqual(e["mode"] as? String, "image")
        XCTAssertEqual(e["inputs"] as? Int, 1)
        XCTAssertEqual(e["image_tokens"] as? Int, Tokens.image(width: 1600, height: 900))
        XCTAssertEqual(e["text_tokens"] as? Int, Tokens.text(printed(r.out)))
    }

    /// The cost is the same number a real read of the PDF bills, not a second formula.
    func testPDFCostMatchesWhatAPDFReadRecords() async throws {
        VisionWarmUp.ensure()  // the real read below OCRs the page (CHE-361)
        let pdf = try makePDF(name: "doc.pdf", boxes: [threeBoxes[0]])
        let read = await run([pdf.path])
        XCTAssertEqual(read.code, 0, read.err)
        let cost = await run(["--text", "-", "--cost-of", pdf.path])
        XCTAssertEqual(cost.code, 0, cost.err)
        let entries = try ledgerEntries()
        // A short ledger (a read Vision refused) fails here; indexing it would crash the run.
        guard entries.count == 2 else { return XCTFail("expected 2 ledger lines, got \(entries.count)") }
        XCTAssertEqual(entries[0]["mode"] as? String, "pdf")
        XCTAssertEqual(entries[1]["mode"] as? String, "pdf")
        XCTAssertEqual(entries[1]["image_tokens"] as? Int, entries[0]["image_tokens"] as? Int)
    }

    func testWithoutCostOfNoLineIsWritten() async throws {
        let r = await run(["--text", "-"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("[EMAIL]"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))
    }

    func testNoLedgerWritesNoLine() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        let r = await run(["--text", "-", "--cost-of", pdf.path, "--no-ledger"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("[EMAIL]"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))
    }

    func testViaAndSessionAreRecorded() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        _ = await run(["--text", "-", "--cost-of", pdf.path, "--via", "prompt_hook", "--session", "s1"])
        _ = await run(["--text", "-", "--cost-of", pdf.path, "--via", "auto_ocr"])
        let entries = try ledgerEntries()
        // A short ledger (a read Vision refused) fails here; indexing it would crash the run.
        guard entries.count == 2 else { return XCTFail("expected 2 ledger lines, got \(entries.count)") }
        XCTAssertEqual(entries[0]["via"] as? String, "prompt_hook")
        XCTAssertEqual(entries[0]["session"] as? String, "s1")
        XCTAssertEqual(entries[1]["via"] as? String, "auto_ocr")
        XCTAssertNil(entries[1]["session"])
    }

    func testRawRunIsMarkedRaw() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        let r = await run(["--text", "-", "--cost-of", pdf.path, "--raw"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("someone@example.com"))
        let e = try XCTUnwrap(try ledgerEntries().first)
        XCTAssertEqual(e["raw"] as? Bool, true)
        XCTAssertEqual(e["redactions"] as? Int, 0)
    }

    // MARK: - --stats and --json

    /// The savings line a file read prints, from the numbers on the ledger line, after the
    /// existing --text line.
    func testStatsPrintsTheSavingsLineFromTheLedgerNumbers() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        let r = await run(["--text", "-", "--cost-of", pdf.path, "--stats"])
        XCTAssertEqual(r.code, 0, r.err)
        let e = try XCTUnwrap(try ledgerEntries().first)
        let it = try XCTUnwrap(e["image_tokens"] as? Int), tt = try XCTUnwrap(e["text_tokens"] as? Int)
        let saved = try XCTUnwrap(e["saved"] as? Int)
        let lines = r.err.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines, ["cheapshot: 1 redaction(s), \(tt) text tokens",
                               "cheapshot: 1 pdf(s)  \(it) image tokens -> \(tt) text tokens  (saved \(saved), \(Int(Double(saved) / Double(it) * 100))%)"])
        // A caller's parse of that line gets the same three numbers.
        let regex = try NSRegularExpression(pattern: #"(\d+) image tokens -> (\d+) text tokens\s+\(saved (-?\d+)"#)
        let m = try XCTUnwrap(regex.firstMatch(in: r.err, range: NSRange(r.err.startIndex..., in: r.err)))
        let group = { (i: Int) in Int(r.err[Range(m.range(at: i), in: r.err)!])! }
        XCTAssertEqual([group(1), group(2), group(3)], [it, tt, saved])
    }

    func testStatsOnAnImageCostSaysImage() async throws {
        let png = try makePNG(name: "shot.png", width: 1600, height: 900)
        let r = await run(["--text", "-", "--cost-of", png.path, "--stats"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.err.contains("cheapshot: 1 image(s)  \(Tokens.image(width: 1600, height: 900)) image tokens -> "), r.err)
    }

    /// Without --cost-of, --stats prints only the line it always has.
    func testStatsWithoutCostOfIsUnchanged() async throws {
        let r = await run(["--text", "-", "--stats"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.err, "cheapshot: 1 redaction(s), \(Tokens.text(printed(r.out))) text tokens\n")
    }

    func testJSONCarriesTheCost() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        let r = await run(["--text", "-", "--cost-of", pdf.path, "--json"])
        XCTAssertEqual(r.code, 0, r.err)
        let j = try json(r.out)
        let expected = try expectedPDFTokens(pdf)
        XCTAssertEqual(j["image_tokens"] as? Int, expected)
        let entry = try XCTUnwrap((j["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["image_tokens"] as? Int, expected)
        XCTAssertNil(entry["cost_error"])
        XCTAssertEqual(try ledgerEntries().first?["image_tokens"] as? Int, expected)
    }

    // MARK: - A cost file that cannot be priced

    /// Each bad cost file: the redacted text is still printed, no line, one warning, exit 3.
    func testBadCostFileStillPrintsTheTextAndWritesNoLine() async throws {
        let md = tmp.appendingPathComponent("notes.md")
        try "# notes\n".write(to: md, atomically: true, encoding: .utf8)
        let docx = tmp.appendingPathComponent("letter.docx")
        try Data([0x50, 0x4b, 0x03, 0x04, 0, 0, 0, 0]).write(to: docx)
        let noType = tmp.appendingPathComponent("blob")
        try Data("not an image".utf8).write(to: noType)
        let junkPNG = tmp.appendingPathComponent("junk.png")
        try Data("not a png".utf8).write(to: junkPNG)
        let junkPDF = tmp.appendingPathComponent("junk.pdf")
        try Data("not a pdf".utf8).write(to: junkPDF)
        // 20,000 pt is 40,000 px at 2x, over the render side cap: no usable page size.
        let huge = try makePDF(name: "huge.pdf", boxes: [threeBoxes[0], CGRect(x: 0, y: 0, width: 20_000, height: 100)])
        let good = try makePDF(name: "good.pdf", boxes: threeBoxes)
        let cases: [(path: String, extra: [String], reason: String)] = [
            (tmp.appendingPathComponent("missing.pdf").path, [], "no such file"),
            (tmp.path, [], "not a regular file"),
            (md.path, [], "not an image or PDF"),
            (docx.path, [], "not an image or PDF"),
            (noType.path, [], "not an image or PDF"),
            (junkPNG.path, [], "cannot read image size"),
            (junkPDF.path, [], "cannot open PDF"),
            (huge.path, [], "page 2 has a media box too large or invalid to render"),
            (good.path, ["--pages", "2-9"], "--pages 2-9 is outside 1-3"),
        ]
        for c in cases {
            let r = await run(["--text", "-", "--cost-of", c.path] + c.extra)
            XCTAssertEqual(r.code, 3, "\(c.path): \(r.err)")
            XCTAssertTrue(r.out.contains("contact [EMAIL] for the report"), "\(c.path): \(r.out)")
            XCTAssertFalse(r.out.contains("someone@example.com"), c.path)
            let lines = r.err.split(separator: "\n")
            XCTAssertEqual(lines.count, 1, "\(c.path): \(r.err)")
            XCTAssertTrue(r.err.hasPrefix("cheapshot: warning: --cost-of \(c.path): "), r.err)
            XCTAssertTrue(r.err.contains(c.reason), "\(c.path): \(r.err)")
            XCTAssertTrue(r.err.hasSuffix("; no ledger line written\n"), r.err)
            XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path), "\(c.path) wrote a line")
        }
    }

    func testBadCostFileInJSONCarriesCostError() async throws {
        let md = tmp.appendingPathComponent("notes.md")
        try "# notes\n".write(to: md, atomically: true, encoding: .utf8)
        let r = await run(["--text", "-", "--cost-of", md.path, "--json", "--stats"])
        XCTAssertEqual(r.code, 3, r.err)
        let j = try json(r.out)
        XCTAssertEqual(j["image_tokens"] as? Int, 0)
        let entry = try XCTUnwrap((j["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["cost_error"] as? String, "not an image or PDF")
        XCTAssertTrue((entry["text"] as? String)?.contains("[EMAIL]") ?? false)
        XCTAssertNil(entry["error"], "the text was read; only the cost failed")
        XCTAssertFalse(r.err.contains("image tokens ->"), "no savings line without a cost: \(r.err)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))
    }

    /// Empty text is no saving: no line, one warning, exit 3, and no saving shown in --stats or
    /// --json. With --no-ledger it is a plain size query (the prompt hook's #pixels count): the
    /// --stats savings line, exit 0.
    func testEmptyTextWritesNoLine() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        let r = await run(["--text", "-", "--cost-of", pdf.path, "--via", "auto_ocr"], stdin: " \n\u{0C}\n\u{0C}")
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertEqual(r.err, "cheapshot: warning: --cost-of \(pdf.path): no text to set against it; no ledger line written\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))
        let j = try json(await run(["--text", "-", "--cost-of", pdf.path, "--json"], stdin: "").out)
        let entry = try XCTUnwrap((j["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["cost_error"] as? String, "no text to set against it")
        XCTAssertEqual(entry["image_tokens"] as? Int, 0, "no saving shown beside cost_error")
        let s = await run(["--text", "-", "--cost-of", pdf.path, "--stats"], stdin: "")
        XCTAssertEqual(s.code, 3, s.err)
        XCTAssertFalse(s.err.contains("image tokens ->"), "no savings line for empty text: \(s.err)")
        let q = await run(["--text", "-", "--cost-of", pdf.path, "--no-ledger", "--stats"], stdin: "")
        XCTAssertEqual(q.code, 0, q.err)
        XCTAssertTrue(q.err.contains("cheapshot: 1 pdf(s)  \(try expectedPDFTokens(pdf)) image tokens -> \(Tokens.text("")) text tokens"), q.err)
        XCTAssertFalse(q.err.contains("warning"), q.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))
    }

    /// A name with no type holding an image is priced as that image, as a file read decodes it.
    func testImageWithNoExtensionIsPriced() async throws {
        let png = try makePNG(name: "shot.png", width: 640, height: 480)
        let bare = tmp.appendingPathComponent("shot")
        try FileManager.default.copyItem(at: png, to: bare)
        let r = await run(["--text", "-", "--cost-of", bare.path])
        XCTAssertEqual(r.code, 0, r.err)
        let e = try XCTUnwrap(try ledgerEntries().first)
        XCTAssertEqual(e["mode"] as? String, "image")
        XCTAssertEqual(e["image_tokens"] as? Int, Tokens.image(width: 640, height: 480))
    }

    /// A FIFO is refused before anything opens it, so the run cannot hang on it.
    func testFIFOIsRefusedWithoutOpeningIt() async throws {
        let fifo = tmp.appendingPathComponent("pipe.pdf")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let r = await run(["--text", "-", "--cost-of", fifo.path])
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertTrue(r.err.contains("not a regular file"), r.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))
    }

    /// --text <file> records the same way as --text - (stdin).
    func testTextFromAFileRecords() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        let txt = tmp.appendingPathComponent("doc.txt")
        try stdinText.write(to: txt, atomically: true, encoding: .utf8)
        let r = await run(["--text", txt.path, "--cost-of", pdf.path, "--via", "auto_ocr"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("[EMAIL]"), r.out)
        let e = try XCTUnwrap(try ledgerEntries().first)
        XCTAssertEqual(e["image_tokens"] as? Int, try expectedPDFTokens(pdf))
        XCTAssertEqual(e["text_tokens"] as? Int, Tokens.text(printed(r.out)))
        XCTAssertEqual(e["via"] as? String, "auto_ocr")
    }

    // MARK: - The ledger report

    /// --ledger counts these lines; auto_ocr is a real saving, prompt_hook the alongside share.
    func testLedgerCountsCostLinesAndAutoOCRIsReal() async throws {
        let pdf = try makePDF(name: "doc.pdf", boxes: threeBoxes)
        let png = try makePNG(name: "shot.png", width: 1600, height: 900)
        _ = await run(["--text", "-", "--cost-of", pdf.path, "--via", "auto_ocr"])
        _ = await run(["--text", "-", "--cost-of", png.path, "--via", "prompt_hook"])
        let lines = try ledgerEntries()
        guard lines.count == 2 else { return XCTFail("expected 2 ledger lines, got \(lines.count)") }
        let autoSaved = try XCTUnwrap(lines[0]["saved"] as? Int), hookSaved = try XCTUnwrap(lines[1]["saved"] as? Int)
        let r = await run(["--ledger", "--json"])
        XCTAssertEqual(r.code, 0, r.err)
        let j = try json(r.out)
        XCTAssertEqual(j["runs"] as? Int, 2)
        XCTAssertEqual(j["saved"] as? Int, autoSaved + hookSaved)
        XCTAssertEqual(j["saved_real"] as? Int, autoSaved)
        XCTAssertEqual(j["saved_alongside"] as? Int, hookSaved)
        let plain = await run(["--ledger", "--by-mode"])
        XCTAssertEqual(plain.code, 0, plain.err)
        XCTAssertTrue(plain.out.contains("  pdf "), plain.out)
        XCTAssertTrue(plain.out.contains("  image "), plain.out)
    }

    /// An auto_ocr line alone: every saving is real.
    func testAutoOCROnlyLedgerIsAllReal() async throws {
        let png = try makePNG(name: "shot.png", width: 1600, height: 900)
        let w = await run(["--text", "-", "--cost-of", png.path, "--via", "auto_ocr"])
        XCTAssertEqual(w.code, 0, w.err)
        let r = await run(["--ledger", "--json"])
        let j = try json(r.out)
        XCTAssertEqual(j["saved_alongside"] as? Int, 0)
        XCTAssertEqual(j["saved_real"] as? Int, j["saved"] as? Int)
        XCTAssertEqual(j["percent_real"] as? Int, j["percent"] as? Int)
    }
}
