// Swift. Pipeline is the one place that turns an image, a PDF or a piece of text into redacted
// text, redaction counts, token counts and ledger lines. The CLI calls it, and the native app
// will call it, so both give the same answer for the same input (native app plan, step 2).
//
// These tests run on macOS and on the iOS Simulator. Fixtures are synthetic, drawn here with
// CoreText; the fake secrets are built from parts and none is a real credential.
import XCTest
import ImageIO
import CoreGraphics
import CoreText
import UniformTypeIdentifiers
@testable import CheapshotCore

final class PipelineTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-pipeline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    static let fakeMail = "jane.doe" + "@example.com"
    static let rows = ["Deploy log for staging", "contact \(fakeMail) today", "acct 12345678 billing"]

    /// Black text on white, one string per row, 2 pixels per point like a Retina screenshot.
    func textImage(_ rows: [String] = PipelineTests.rows) throws -> CGImage {
        let scale: CGFloat = 2, w = 1600, rowPt: CGFloat = 50
        let h = Int((CGFloat(rows.count) * rowPt + 40) * scale)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 22 * scale, nil)
        for (i, s) in rows.enumerated() {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.textPosition = CGPoint(x: 60, y: CGFloat(h) - (CGFloat(i) * rowPt + 45) * scale)   // CG is bottom-left
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    func pngFile(_ image: CGImage, _ name: String = "shot.png") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    func line(_ n: Int, _ text: String) -> RenderedLine {
        RenderedLine(n: n, text: text, bbox: CGRect(x: 1.4, y: 2.5, width: 10, height: 4), confidence: 0.9, fenced: false)
    }

    // MARK: - text

    func testReadTextDropsOneTrailingNewlineAndRedacts() {
        let r = Pipeline.readText("acct 12345678\n\n", redaction: .redact(Redactor()))
        XCTAssertEqual(r.text, "acct [BANK_ACCT]\n")
        XCTAssertTrue(r.redacted)
        XCTAssertEqual(r.report.counts, ["BANK_ACCT": 1])
        XCTAssertEqual(r.textTokens, Tokens.text(r.text))
    }

    func testRawIsExplicitAndEveryResultSaysSo() throws {
        // Redaction off has to be asked for by name (.raw); there is no nil that means raw.
        let r = Pipeline.readText("mail \(Self.fakeMail)", redaction: .raw)
        XCTAssertEqual(r.text, "mail \(Self.fakeMail)")
        XCTAssertEqual(r.report, RedactionReport())
        XCTAssertFalse(r.redacted)
        XCTAssertEqual(Pipeline.redact("x \(Self.fakeMail)", with: .raw).text, "x \(Self.fakeMail)")
        XCTAssertEqual(Pipeline.redactLines([line(1, Self.fakeMail)], with: .raw).map(\.text), [Self.fakeMail])
        XCTAssertFalse(Pipeline.Redaction.raw.isRedacting)
        XCTAssertTrue(Pipeline.Redaction.redact(Redactor()).isRedacting)

        let image = try Pipeline.readImage(try textImage(), redaction: .raw, minConfidence: 0.3)
        XCTAssertFalse(image.redacted)
        XCTAssertTrue(image.text.contains(Self.fakeMail), "raw means the text as read: \(image.text)")
        XCTAssertEqual(image.report, RedactionReport())
    }

    func testReadPDFRawSaysSo() throws {
        let url = tmp.appendingPathComponent("raw.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let attr = NSAttributedString(string: "acct 12345678 on page one", attributes: [kCTFontAttributeName as NSAttributedString.Key:
                                                                                    CTFontCreateWithName("Helvetica" as CFString, 12, nil)])
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        let r = try Pipeline.readPDF(url: url, pages: nil, minConfidence: 0.3, forceOCR: false, redaction: .raw)
        XCTAssertFalse(r.redacted)
        XCTAssertTrue(r.text.contains("12345678"), r.text)
    }

    /// readPDF keeps each page's checked-OCR status through redaction (CHE-41).
    func testReadPDFPagesCarryOCRStatusThroughRedaction() throws {
        let url = tmp.appendingPathComponent("status.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let attr = NSAttributedString(string: "acct 12345678 on page one", attributes: [kCTFontAttributeName as NSAttributedString.Key:
                                                                                    CTFontCreateWithName("Helvetica" as CFString, 12, nil)])
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        ctx.endPDFPage()
        ctx.beginPDFPage(nil)
        ctx.endPDFPage()
        ctx.closePDF()
        let r = try Pipeline.readPDF(url: url, pages: nil, minConfidence: 0.3, forceOCR: false, redaction: .redact(Redactor()))
        XCTAssertTrue(r.text.contains("[BANK_ACCT]"), r.text)
        XCTAssertEqual(r.document.pages.map(\.ocrStatus), [.ok, .empty])
        XCTAssertTrue(r.document.pages[1].retried)
    }

    // MARK: - per-line redaction

    func testRedactLinesMatchesTheDocumentRedactionAndKeepsGeometry() {
        let lines = [line(1, "mail \(Self.fakeMail)"), line(2, "plain")]
        let out = Pipeline.redactLines(lines, with: .redact(Redactor()))
        XCTAssertEqual(out.map(\.text), ["mail [EMAIL]", "plain"])
        XCTAssertEqual(out.map(\.n), [1, 2])
        XCTAssertEqual(out.map(\.bbox), lines.map(\.bbox))
        XCTAssertEqual(out.map(\.confidence), lines.map(\.confidence))
    }

    func testRedactLinesCatchesARuleThatNeedsTheLineAbove() {
        // Fires only with the line above in view, so per-line redaction would miss it.
        let redactor = Redactor(rules: [Rule(name: "bearer", pattern: #"(?<=Authorization: Bearer\n)\S+"#)])
        let out = Pipeline.redactLines([line(1, "Authorization: Bearer"), line(2, "abc123")], with: .redact(redactor))
        XCTAssertEqual(out.map(\.text), ["Authorization: Bearer", "[BEARER]"])
    }

    // CHE-132: when a rule eats a newline the page no longer splits into its lines, so every line
    // keeps its number and box and its text is withheld. Redacting each line alone was the old
    // fallback and could leave a multi-line rule's secret in the array.
    func testRedactLinesWithholdsEveryLineWhenARuleEatsANewline() throws {
        let redactor = Redactor(customRules: try RuleFile.parse(Data(#"[{"name":"nl","pattern":"\\n"}]"#.utf8)))
        let lines = [line(1, "a \(Self.fakeMail)"), line(2, "b")]
        let out = Pipeline.redactLines(lines, with: .redact(redactor))
        XCTAssertEqual(out.map(\.text), [Pipeline.withheldLineText, Pipeline.withheldLineText])
        XCTAssertEqual(out.map(\.n), [1, 2])
        XCTAssertEqual(out.map(\.bbox), lines.map(\.bbox))
        XCTAssertFalse(out.contains { $0.text.contains(Self.fakeMail) })
    }

    // CS-05 gap 4, third review fix: a custom rule that matches across an OCR'd fence line keeps
    // the line count, so the joined redaction still splits back into the lines and AFTER, which
    // needs the line above, keeps its hit. Before the fix the fence-crossing span became one
    // token, the split failed, the per-line fallback ran and the last line came out in clear.
    func testRedactLinesKeepsNeighbourHitsWhenACustomRuleCrossesAFence() throws {
        let hex = "b1946ac924" + "92d2347f2a"
        let other = "0123456789" + "abcdef0123"
        let redactor = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#],
            ["name": "AFTER", "pattern": #"(?<=after-marker\n)[0-9a-f]{20}"#],
        ])))
        let lines = ["creds-begin", "```", hex, "after-marker", other].enumerated().map { line($0.offset + 1, $0.element) }
        let out = Pipeline.redactLines(lines, with: .redact(redactor))
        XCTAssertEqual(out.map(\.text), ["[MYCREDS]", "```", "[MYCREDS]", "after-marker", "[AFTER]"])
        XCTAssertFalse(out.contains { $0.text.contains(hex) || $0.text.contains(other) })
        XCTAssertEqual(out.map(\.n), [1, 2, 3, 4, 5])
    }

    // MARK: - images

    func testReadImageRedactsAndCountsTokens() throws {
        let image = try textImage()
        let r = try Pipeline.readImage(image, redaction: .redact(Redactor()), minConfidence: 0.3)
        XCTAssertTrue(r.redacted)
        XCTAssertTrue(r.text.contains("[EMAIL]"), r.text)
        XCTAssertTrue(r.text.contains("[BANK_ACCT]"), r.text)
        XCTAssertEqual(r.report.counts["EMAIL"], 1)
        // The raw secret is nowhere in the result: not the text, not any line.
        XCTAssertFalse(r.text.contains(Self.fakeMail))
        XCTAssertFalse(r.lines.contains { $0.text.contains(Self.fakeMail) })
        XCTAssertFalse(r.lines.isEmpty)
        for l in r.lines { XCTAssertTrue(r.text.contains(l.text), "line \(l.n) is not in the text: \(l.text)") }
        XCTAssertEqual(r.width, image.width)
        XCTAssertEqual(r.height, image.height)
        XCTAssertEqual(r.imageTokens, Tokens.image(width: image.width, height: image.height))
        XCTAssertEqual(r.textTokens, Tokens.text(r.text))
    }

    /// A line of symbols that Vision (accurate, language correction on) scores 0.5, under a
    /// clean line it scores 1.0. Measured on macOS 27.2: Vision's scores come in steps (1.0,
    /// 0.5, 0.3), and nothing tried scored under the default floor of 0.3, so the floor here is
    /// raised to 0.6 to put the symbols line under it.
    static let lowRow = "% $ # @ ! & * ( ) _ + ="
    static let floor: Float = 0.6

    func testLinesUnderTheConfidenceFloorAreDropped() throws {
        let image = try textImage(["normal reference line here", Self.lowRow])
        // Premise: with no floor, Vision does see the symbols line, and scores it under 0.6.
        // If a future Vision scores it differently this fails here instead of passing for nothing.
        let all = try Pipeline.readImage(image, redaction: .raw, minConfidence: 0)
        let low = all.lines.filter { $0.text.contains("#") }
        XCTAssertEqual(low.count, 1, "fixture: Vision should read the symbols line: \(all.lines.map(\.text))")
        XCTAssertLessThan(low.first?.confidence ?? 1, Self.floor, "fixture: the symbols line must score under the floor")
        XCTAssertTrue(all.lines.contains { $0.text.contains("normal reference") && $0.confidence >= Self.floor })

        // With the floor, the low line is gone from the lines and from the text; the clean one stays.
        let r = try Pipeline.readImage(image, redaction: .redact(Redactor()), minConfidence: Self.floor)
        XCTAssertFalse(r.lines.contains { $0.text.contains("#") }, "under-floor line kept: \(r.lines.map(\.text))")
        XCTAssertFalse(r.text.contains("#"), r.text)
        XCTAssertTrue(r.text.contains("normal reference line here"), r.text)
        XCTAssertTrue(r.lines.allSatisfy { $0.confidence >= Self.floor })
    }

    func testReadImageFromPathDataAndPixelsAgree() throws {
        let image = try textImage()
        let url = try pngFile(image)
        let a = try Pipeline.readImage(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3)
        let b = try Pipeline.readImage(data: try Data(contentsOf: url), redaction: .redact(Redactor()), minConfidence: 0.3)
        let c = try Pipeline.readImage(image, redaction: .redact(Redactor()), minConfidence: 0.3)
        for other in [b, c] {
            XCTAssertEqual(a.text, other.text)
            XCTAssertEqual(a.report, other.report)
            XCTAssertEqual(a.lines, other.lines)
            XCTAssertEqual(a.imageTokens, other.imageTokens)
        }
    }

    func testPixelSizeOverridesTheImageSizeForTokens() throws {
        let image = try textImage()
        let r = try Pipeline.readImage(image, pixelSize: (100, 50), redaction: .raw, minConfidence: 0.3)
        XCTAssertEqual(r.imageTokens, Tokens.image(width: 100, height: 50))
    }

    func testUnreadableImageThrowsCannotReadImage() throws {
        let junk = tmp.appendingPathComponent("junk.png")
        try Data("not an image".utf8).write(to: junk)
        XCTAssertThrowsError(try Pipeline.readImage(path: junk.path, redaction: .raw, minConfidence: 0.3)) { e in
            XCTAssertEqual(e as? Pipeline.ReadError, .unreadableImage)
            XCTAssertEqual("\(e)", "cannot read image")
        }
        XCTAssertThrowsError(try Pipeline.readImage(data: Data(), redaction: .raw, minConfidence: 0.3))
    }

    // MARK: - PDFs

    func testReadPDFRedactsTextAndLinesAndSumsPageTokens() throws {
        let url = tmp.appendingPathComponent("doc.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for text in ["acct 12345678 on page one", "page two mails \(Self.fakeMail) now"] {
            ctx.beginPDFPage(nil)
            let attr = NSAttributedString(string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key:
                                                                        CTFontCreateWithName("Helvetica" as CFString, 12, nil)])
            ctx.textPosition = CGPoint(x: 72, y: 700)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let r = try Pipeline.readPDF(url: url, pages: nil, minConfidence: 0.3, forceOCR: false, redaction: .redact(Redactor()))
        XCTAssertTrue(r.redacted)
        XCTAssertEqual(r.document.pageCount, 2)
        XCTAssertEqual(r.document.sha256.count, 64)
        XCTAssertTrue(r.text.contains("acct [BANK_ACCT]"), r.text)
        XCTAssertTrue(r.text.contains("[EMAIL]"), r.text)
        XCTAssertEqual(r.report.counts, ["BANK_ACCT": 1, "EMAIL": 1])
        XCTAssertEqual(r.document.pages.first?.lines.first?.text, "acct [BANK_ACCT] on page one", "page lines are redacted")
        XCTAssertFalse(r.document.pages.flatMap(\.lines).contains { $0.text.contains(Self.fakeMail) })
        XCTAssertEqual(r.imageTokens, Tokens.pdfPage(width: 1224, height: 1584, text: "acct 12345678 on page one")
                                      + Tokens.pdfPage(width: 1224, height: 1584, text: "page two mails \(Self.fakeMail) now"))
        XCTAssertEqual(r.textTokens, Tokens.text(r.text))
    }

    // MARK: - totals and ledger lines

    func testTotalsAndLedgerEntriesOneLinePerKindPresent() {
        var pdfs = Pipeline.Totals(), images = Pipeline.Totals()
        images.add(imageTokens: 100, textTokens: 10, redactions: 2)
        images.add(imageTokens: 50, textTokens: 5, redactions: 0)
        XCTAssertEqual(images, Pipeline.Totals(inputs: 2, imageTokens: 150, textTokens: 15, redactions: 2))

        let onlyImages = Pipeline.ledgerEntries(pdfs: pdfs, images: images, redacted: true)
        XCTAssertEqual(onlyImages.map(\.mode), ["image"])
        XCTAssertEqual(onlyImages.first?.saved, 135)
        XCTAssertNil(onlyImages.first?.raw)

        pdfs.add(imageTokens: 2533, textTokens: 20, redactions: 1)
        let both = Pipeline.ledgerEntries(pdfs: pdfs, images: images, redacted: false)
        XCTAssertEqual(both.map(\.mode), ["pdf", "image"], "pdf first, as the CLI has always written them")
        XCTAssertEqual(both.map(\.raw), [true, true], "a run with redaction off is marked raw")
        XCTAssertTrue(Pipeline.ledgerEntries(pdfs: .init(), images: .init(), redacted: true).isEmpty)
    }

    func testLedgerEntryMarksRawOnlyWhenRedactionIsOff() {
        let e = LedgerEntry(mode: "video", inputs: 3, imageTokens: 9, textTokens: 1, redactions: 0)
        XCTAssertEqual(Pipeline.ledgerEntry(e, redacted: false).raw, true)
        XCTAssertNil(Pipeline.ledgerEntry(e, redacted: true).raw)
    }

    func testSavings() {
        XCTAssertEqual(Pipeline.savings(imageTokens: 0, textTokens: 5).saved, 0)
        XCTAssertEqual(Pipeline.savings(imageTokens: 0, textTokens: 5).pct, 0)
        XCTAssertEqual(Pipeline.savings(imageTokens: 1000, textTokens: 333).saved, 667)
        XCTAssertEqual(Pipeline.savings(imageTokens: 1000, textTokens: 333).pct, 66)
    }

    // MARK: - which rules apply

    func testRulesSourcePrecedence() throws {
        let home = tmp.path
        // Nothing named and no default file: built-in rules only.
        XCTAssertNil(Pipeline.rulesSource(explicitPath: nil, environment: ["CHEAPSHOT_HOME": home], home: home))
        // The default file next to the ledger, not named on purpose.
        let def = tmp.appendingPathComponent("rules.json")
        try "[]".write(to: def, atomically: true, encoding: .utf8)
        XCTAssertEqual(Pipeline.rulesSource(explicitPath: nil, environment: ["CHEAPSHOT_HOME": home], home: home),
                       Pipeline.RulesSource(url: def, named: false))
        // $CHEAPSHOT_RULES beats the default, and an empty one is ignored.
        XCTAssertEqual(Pipeline.rulesSource(explicitPath: nil, environment: ["CHEAPSHOT_HOME": home, "CHEAPSHOT_RULES": "/e.json"], home: home),
                       Pipeline.RulesSource(url: URL(fileURLWithPath: "/e.json"), named: true))
        XCTAssertEqual(Pipeline.rulesSource(explicitPath: nil, environment: ["CHEAPSHOT_HOME": home, "CHEAPSHOT_RULES": ""], home: home)?.named, false)
        // An explicit path beats both.
        XCTAssertEqual(Pipeline.rulesSource(explicitPath: "/x.json", environment: ["CHEAPSHOT_RULES": "/e.json"], home: home),
                       Pipeline.RulesSource(url: URL(fileURLWithPath: "/x.json"), named: true))
    }

    func testRedactorFromRules() throws {
        var warnings: [String] = []
        let custom = tmp.appendingPathComponent("custom.json")
        try #"[{"name":"ticket","pattern":"\\bINT-\\d{6}\\b"}]"#.write(to: custom, atomically: true, encoding: .utf8)

        let r = try Pipeline.redactor(rules: .init(url: custom, named: true)) { warnings.append($0) }
        XCTAssertEqual(r.redact("INT-123456 \(Self.fakeMail)").text, "[TICKET] [EMAIL]", "custom rules plus built-ins")
        XCTAssertEqual(try Pipeline.redactor(rules: nil) { warnings.append($0) }.rules.count, Rule.builtin.count)

        // A file named on purpose that is missing or broken is an error.
        let missing = tmp.appendingPathComponent("missing.json")
        XCTAssertThrowsError(try Pipeline.redactor(rules: .init(url: missing, named: true)) { warnings.append($0) })
        XCTAssertTrue(warnings.isEmpty)

        // The default file broken: an error as well, one that names the file and the reason.
        // It used to warn and hand back the built-in rules alone, which dropped every custom
        // rule in the file with nothing shown where an agent reads.
        let broken = tmp.appendingPathComponent("rules.json")
        try "not json".write(to: broken, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try Pipeline.redactor(rules: .init(url: broken, named: false)) { warnings.append($0) }) {
            let message = ($0 as? RuleFile.LoadError)?.message ?? "not a LoadError: \($0)"
            XCTAssertTrue(message.hasPrefix("rules file \(broken.path) must be a JSON array of "), message)
        }
        XCTAssertTrue(warnings.isEmpty, "\(warnings)")

        // Bot review on #41: this entry point ignores a v2 file's switches, so it never hands
        // back a weakened redactor without a mark.
        let v2 = tmp.appendingPathComponent("v2.json")
        try #"{"version": 2, "preset": "secrets-only", "disabled": ["SECRET"]}"#.write(to: v2, atomically: true, encoding: .utf8)
        XCTAssertEqual(try Pipeline.redactor(rules: .init(url: v2, named: true)) { warnings.append($0) }.rules.count, Rule.builtin.count)
    }

    // MARK: - one entry point (CS-13)

    /// A one-page PDF with a real text layer, so the PDF lane reads it rather than OCR.
    func pdfFile(_ rows: [String], _ name: String = "doc.pdf") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        for (i, s) in rows.enumerated() {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key:
                                                                     CTFontCreateWithName("Helvetica" as CFString, 12, nil)])
            ctx.textPosition = CGPoint(x: 72, y: 700 - CGFloat(i) * 20)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    func textFile(_ body: String, _ name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The rule the CLI uses for PDFs is the file's own type, so the same name decides it here:
    /// .pdf is a PDF, an image type is an image, a text type is text, and nothing else is known.
    func testKindOfPathFollowsTheContentType() throws {
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("shot.png").path), .image)
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("shot.PNG").path), .image)
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("photo.jpeg").path), .image)
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("doc.pdf").path), .pdf)
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("DOC.PDF").path), .pdf)
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("notes.txt").path), .text)
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("README.md").path), .text)
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("blob.bin").path), nil)
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("no-extension").path), nil)
    }

    func testReadDispatchesAnImageToTheImageReader() throws {
        let url = try pngFile(try textImage())
        guard case .image(let r) = try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3) else {
            return XCTFail("a .png must dispatch to the image reader")
        }
        XCTAssertTrue(r.redacted)
        XCTAssertTrue(r.text.contains("[EMAIL]"), r.text)
        XCTAssertFalse(r.text.contains(Self.fakeMail))
        XCTAssertFalse(r.lines.isEmpty)
        XCTAssertEqual(r.imageTokens, Tokens.image(width: r.width, height: r.height))
    }

    func testReadDispatchesAPDFToThePDFReader() throws {
        let url = try pdfFile(["acct 12345678 on page one"])
        guard case .pdf(let r) = try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3) else {
            return XCTFail("a .pdf must dispatch to the PDF reader")
        }
        XCTAssertTrue(r.redacted)
        XCTAssertTrue(r.text.contains("[BANK_ACCT]"), r.text)
        XCTAssertEqual(r.document.pageCount, 1)
    }

    func testReadDispatchesTextToTheTextReader() throws {
        let url = try textFile("mail \(Self.fakeMail)\n", "notes.txt")
        guard case .text(let r) = try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3) else {
            return XCTFail("a .txt must dispatch to the text reader")
        }
        XCTAssertEqual(r.text, "mail [EMAIL]", "one trailing newline is dropped, the rest redacted")
        XCTAssertTrue(r.redacted)
        XCTAssertEqual(r.textTokens, Tokens.text(r.text))
        XCTAssertEqual(r.report.counts["EMAIL"], 1)
    }

    func testRawIsAskedForByNameThroughTheDispatcher() throws {
        let url = try pngFile(try textImage())
        guard case .image(let r) = try Pipeline.read(path: url.path, redaction: .raw, minConfidence: 0.3) else {
            return XCTFail("a .png must dispatch to the image reader")
        }
        XCTAssertFalse(r.redacted)
        XCTAssertTrue(r.text.contains(Self.fakeMail), "raw means the text as read: \(r.text)")
    }

    /// An unknown type is an error. It is never read as raw text just because nothing else fit.
    func testUnknownTypeIsAnErrorAndIsNeverReadAsText() throws {
        let url = try textFile("acct 12345678\n", "blob.bin")
        XCTAssertThrowsError(try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unknownType)
        }
        let bare = try textFile("acct 12345678\n", "no-extension")
        XCTAssertThrowsError(try Pipeline.read(path: bare.path, redaction: .redact(Redactor()), minConfidence: 0.3)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unknownType)
        }
    }

    /// The CLI hands any name that is not a PDF to the image decoder, which reads the bytes. So
    /// an image saved with no extension, or one the system has no type for, is still an image.
    func testAnImageWithAnUnknownNameIsReadByItsBytes() throws {
        let png = try pngFile(try textImage())
        for name in ["capture", "capture.jfif"] {
            let dest = tmp.appendingPathComponent(name)
            try FileManager.default.copyItem(at: png, to: dest)
            guard case .image(let r) = try Pipeline.read(path: dest.path, redaction: .redact(Redactor()), minConfidence: 0.3) else {
                return XCTFail("\(name) holds a PNG and must be read as an image")
            }
            XCTAssertTrue(r.text.contains("[EMAIL]"), r.text)
        }
    }

    /// An image saved under a text name (shot.txt, export.log) still reads by its bytes, as the
    /// CLI's file lane always read it; only bytes that are neither UTF-8 nor an image fail.
    func testAnImageNamedLikeTextIsStillReadByItsBytes() throws {
        let png = try pngFile(try textImage())
        for name in ["shot.txt", "export.log"] {
            let dest = tmp.appendingPathComponent(name)
            try FileManager.default.copyItem(at: png, to: dest)
            guard case .image(let r) = try Pipeline.read(path: dest.path, redaction: .redact(Redactor()), minConfidence: 0.3) else {
                return XCTFail("\(name) holds a PNG and must be read as an image")
            }
            XCTAssertTrue(r.text.contains("[EMAIL]"), r.text)
        }
    }

    /// textFiles: false (the MCP's --no-text-files) takes the text reader out: a text name is
    /// handed to the image decoder like a name with no type, and real text fails as unknown.
    func testTextFilesOffSendsTextNamesToTheDecoder() throws {
        let txt = try textFile("mail \(Self.fakeMail)\n", "notes.txt")
        XCTAssertThrowsError(try Pipeline.read(path: txt.path, redaction: .redact(Redactor()), minConfidence: 0.3,
                                               textFiles: false)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unknownType)
        }
        let dest = tmp.appendingPathComponent("shot.txt")
        try FileManager.default.copyItem(at: try pngFile(try textImage()), to: dest)
        guard case .image = try Pipeline.read(path: dest.path, redaction: .redact(Redactor()), minConfidence: 0.3,
                                              textFiles: false) else {
            return XCTFail("a PNG under a text name still reads as an image")
        }
    }

    /// A file whose type says image stays an image read even when it is really text: today's CLI
    /// calls junk.png unreadable, and it must not turn into text here.
    func testABrokenImageStaysAnErrorAndNeverFallsBackToText() throws {
        let url = try textFile("not an image\n", "junk.png")
        XCTAssertThrowsError(try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unreadableImage)
        }
    }

    /// A text type that is not UTF-8 is an error too, not a lossy decode.
    func testTextThatIsNotUTF8IsAnError() throws {
        let url = tmp.appendingPathComponent("bad.txt")
        try Data([0xff, 0xfe, 0x41]).write(to: url)
        XCTAssertThrowsError(try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)
        }
    }

    // MARK: - symlinks are typed by their target (CHE-253)

    func symlink(_ name: String, to target: URL) throws -> URL {
        let link = tmp.appendingPathComponent(name)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        return link
    }

    /// A link's own name says nothing about what it points at, so the type comes from the target,
    /// through any chain of links.
    func testKindOfASymlinkIsItsTargetsKind() throws {
        let txt = try textFile("acct 12345678\n", "notes.txt")
        let png = try pngFile(try textImage())
        let pdf = try pdfFile(["acct 12345678"])
        XCTAssertEqual(Pipeline.kind(ofPath: try symlink("fake.png", to: txt).path), .text)
        XCTAssertEqual(Pipeline.kind(ofPath: try symlink("link.txt", to: png).path), .image)
        XCTAssertEqual(Pipeline.kind(ofPath: try symlink("link-to-pdf", to: pdf).path), .pdf)
        let hop = try symlink("hop.png", to: txt)
        XCTAssertEqual(Pipeline.kind(ofPath: try symlink("chain.jpeg", to: hop).path), .text, "a chain resolves to the end")
        // A path that is not a link still goes by its own name, existing or not.
        XCTAssertEqual(Pipeline.kind(ofPath: tmp.appendingPathComponent("missing.png").path), .image)
    }

    /// shot.png -> notes.txt reads as text, not as an image that fails to decode.
    func testReadOfALinkUsesTheTargetsReader() throws {
        let txt = try textFile("mail \(Self.fakeMail)\n", "notes.txt")
        guard case .text(let r) = try Pipeline.read(path: try symlink("shot.png", to: txt).path,
                                                    redaction: .redact(Redactor()), minConfidence: 0.3) else {
            return XCTFail("a link to a text file must dispatch to the text reader")
        }
        XCTAssertEqual(r.text, "mail [EMAIL]")
        let pdf = try pdfFile(["acct 12345678 on page one"])
        guard case .pdf = try Pipeline.read(path: try symlink("notes.md", to: pdf).path,
                                            redaction: .redact(Redactor()), minConfidence: 0.3) else {
            return XCTFail("a link to a PDF must dispatch to the PDF reader")
        }
    }

    /// textFiles: false still keeps text out when the link's own name says image: the target is
    /// text, so it goes to the image decoder and fails as unknown.
    func testTextFilesOffStillRefusesTextBehindALink() throws {
        let txt = try textFile("mail \(Self.fakeMail)\n", "secret.txt")
        XCTAssertThrowsError(try Pipeline.read(path: try symlink("shot.png", to: txt).path, redaction: .redact(Redactor()),
                                               minConfidence: 0.3, textFiles: false)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unknownType)
        }
    }

    /// Only a real link is resolved. A path that is not one keeps its own name, so a dot path
    /// never borrows the extension of the directory it names (a folder called docs.md).
    func testOnlyALinkIsResolved() throws {
        let dir = tmp.appendingPathComponent("docs.md")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertNil(Pipeline.kind(ofPath: dir.path + "/."))
        XCTAssertNil(Pipeline.kind(ofPath: dir.path + "/sub/.."))
        XCTAssertNil(Pipeline.kind(ofPath: ""))
    }

    /// A relative link resolves against its own folder, and an image behind a .txt name goes to
    /// the image reader, with text files on or off.
    func testRelativeLinkAndAnImageBehindATextName() throws {
        let txt = try textFile("acct 12345678\n", "rel-target.txt")
        let rel = tmp.appendingPathComponent("rel.png")
        try FileManager.default.createSymbolicLink(atPath: rel.path, withDestinationPath: txt.lastPathComponent)
        XCTAssertEqual(Pipeline.kind(ofPath: rel.path), .text)
        let png = try pngFile(try textImage())
        let link = try symlink("photo-link.txt", to: png)
        for textFiles in [true, false] {
            guard case .image = try Pipeline.read(path: link.path, redaction: .redact(Redactor()),
                                                  minConfidence: 0.3, textFiles: textFiles) else {
                return XCTFail("a link to a PNG must dispatch to the image reader (textFiles: \(textFiles))")
            }
        }
    }

    // MARK: - text size cap (CHE-252)

    /// A sparse file of `bytes` bytes: as big as the size check sees, nothing written to disk.
    private func sparseFile(_ name: String, bytes: Int) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let h = try FileHandle(forWritingTo: url)
        try h.truncate(atOffset: UInt64(bytes))
        try h.close()
        return url
    }

    /// A text file over the cap is refused before it is read, and is not handed to the image
    /// decoder either.
    func testTextFileOverTheCapIsRefused() throws {
        let url = try sparseFile("big.log", bytes: Pipeline.textFileLimit + 1)
        XCTAssertThrowsError(try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .textTooLarge(bytes: Pipeline.textFileLimit + 1))
            XCTAssertTrue("\(error)".hasPrefix("text file too large"), "\(error)")
            XCTAssertTrue("\(error)".contains("--text"), "\(error)")
        }
        XCTAssertThrowsError(try Pipeline.readTextFile(path: url.path, redaction: .raw)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .textTooLarge(bytes: Pipeline.textFileLimit + 1))
        }
    }

    /// A link to a file over the cap is held to the cap too: the size is the target's, not the
    /// link's own few bytes (CHE-252 review).
    func testALinkToATextFileOverTheCapIsRefused() throws {
        let big = try sparseFile("big.log", bytes: Pipeline.textFileLimit + 1)
        let link = tmp.appendingPathComponent("notes.log")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: big)
        XCTAssertThrowsError(try Pipeline.readTextFile(path: link.path, redaction: .raw)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .textTooLarge(bytes: Pipeline.textFileLimit + 1))
        }
    }

    /// A file exactly at the cap is read. Its bytes are text, not a sparse file's NULs, which
    /// unmarked text input refuses (CHE-480).
    func testATextFileAtTheCapIsRead() throws {
        let url = tmp.appendingPathComponent("edge.log")
        try Data(repeating: UInt8(ascii: "a"), count: Pipeline.textFileLimit).write(to: url)
        XCTAssertNoThrow(try Pipeline.readTextFile(path: url.path, redaction: .raw))
    }

    /// CHE-480: unmarked text with a NUL byte is refused, so NUL-interleaved UTF-16 with no byte
    /// order mark is never redacted as UTF-8 that no rule can match.
    func testUnmarkedTextWithANULIsRefused() throws {
        let url = tmp.appendingPathComponent("wide.log")
        try XCTUnwrap("sample text".data(using: .utf16LittleEndian)).write(to: url)
        XCTAssertThrowsError(try Pipeline.readTextFile(path: url.path, redaction: .raw)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)
        }
        XCTAssertNil(Pipeline.decodeText(Data("a\u{0}b".utf8)))
        XCTAssertNil(Pipeline.decodeText(Data("ab\u{0}".utf8)))
    }

    func testMarkedUTF16LittleEndianWithTrailingNULIsRefused() {
        XCTAssertNil(Pipeline.decodeText(Data([0xff, 0xfe, 0x61, 0x00, 0x00, 0x00])))
    }

    func testMarkedUTF16BigEndianWithTrailingNULIsRefused() {
        XCTAssertNil(Pipeline.decodeText(Data([0xfe, 0xff, 0x00, 0x61, 0x00, 0x00])))
    }

    func testMarkedUTF16WithInterleavedNULsIsRefused() throws {
        let body = try XCTUnwrap("c\u{0}a\u{0}t\u{0}".data(using: .utf16LittleEndian))
        XCTAssertNil(Pipeline.decodeText(Data([0xff, 0xfe]) + body))
    }

    func testMarkedUTF16WithoutNULDecodesInBothByteOrders() throws {
        let sample = "a🌱"
        let le = try XCTUnwrap(sample.data(using: .utf16LittleEndian))
        let be = try XCTUnwrap(sample.data(using: .utf16BigEndian))
        XCTAssertEqual(Pipeline.decodeText(Data([0xff, 0xfe]) + le), sample)
        XCTAssertEqual(Pipeline.decodeText(Data([0xfe, 0xff]) + be), sample)
    }

    #if !os(Windows)
    /// The read is bounded, not only the size check: a link to a device reports size 0 and never
    /// ends, and is stopped one byte past the cap (CHE-252 Neon review).
    func testAnEndlessSourceStopsAtTheCap() throws {
        let link = tmp.appendingPathComponent("dump.txt")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/dev/zero")
        XCTAssertThrowsError(try Pipeline.readTextFile(path: link.path, redaction: .raw)) { error in
            // The size is unknown here, so the case carries nil and the message gives none (CHE-354).
            XCTAssertEqual(error as? Pipeline.ReadError, .textTooLarge(bytes: nil))
            XCTAssertEqual("\(error)", "text file too large (over the 50 MB limit); use cheapshot --text")
        }
    }

    /// A FIFO under a text name, or a link to one, is refused before it is opened: opening it would
    /// wait for a writer forever. The file lane does not hand it to the image decoder either, which
    /// would open it again and hang there (CHE-252 bot review).
    func testAFIFOUnderATextNameIsRefusedWithoutOpeningIt() throws {
        let fifo = tmp.appendingPathComponent("out.log")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let link = tmp.appendingPathComponent("pipe.txt")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: fifo.path)
        for path in [fifo.path, link.path] {
            XCTAssertThrowsError(try Pipeline.readTextFile(path: path, redaction: .raw)) { error in
                XCTAssertEqual(error as? Pipeline.ReadError, .notAFile, path)
            }
            XCTAssertThrowsError(try Pipeline.read(path: path, redaction: .raw, minConfidence: 0)) { error in
                XCTAssertEqual(error as? Pipeline.ReadError, .notAFile, path)
            }
        }
    }
    #endif

    /// The MB figure cannot overflow, even for the largest size.
    func testTheOverCapMessageDoesNotOverflow() {
        XCTAssertTrue(Pipeline.ReadError.textTooLarge(bytes: Int.max).description.hasPrefix("text file too large ("))
    }

    /// A file one byte over the cap does not read as the cap's own size in the message.
    func testTheOverCapMessageRoundsUp() {
        let d = Pipeline.ReadError.textTooLarge(bytes: Pipeline.textFileLimit + 1).description
        XCTAssertTrue(d.hasPrefix("text file too large (51 MB, limit 50 MB)"), d)
    }

    /// The cap is 50 MB.
    func testTextFileLimitIs50MB() {
        XCTAssertEqual(Pipeline.textFileLimit, 50 * 1024 * 1024)
    }

    // MARK: - UTF-16 text (CHE-255)

    /// A UTF-16 file with a byte order mark (Windows exports, .reg files) is decoded, little- or
    /// big-endian, and redacted like any other text file. The mark is not part of the text.
    func testUTF16TextWithABOMIsDecoded() throws {
        let body = "mail \(Self.fakeMail)\n"
        let cases: [(String, [UInt8], String.Encoding)] = [
            ("le.txt", [0xff, 0xfe], .utf16LittleEndian),
            ("be.txt", [0xfe, 0xff], .utf16BigEndian),
        ]
        for (name, bom, enc) in cases {
            let url = tmp.appendingPathComponent(name)
            try (Data(bom) + XCTUnwrap(body.data(using: enc))).write(to: url)
            guard case .text(let r) = try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3) else {
                return XCTFail("\(name) is UTF-16 text and must dispatch to the text reader")
            }
            XCTAssertEqual(r.text, "mail [EMAIL]", name)
            XCTAssertEqual(r.report.counts["EMAIL"], 1, name)
            XCTAssertEqual(r.textTokens, Tokens.text(r.text), name)
        }
    }

    /// Raw keeps the decoded text as written, minus the mark.
    func testUTF16TextRawIsTheDecodedText() throws {
        let url = tmp.appendingPathComponent("raw.log")
        try (Data([0xff, 0xfe]) + XCTUnwrap("caf\u{e9} \(Self.fakeMail)".data(using: .utf16LittleEndian))).write(to: url)
        guard case .text(let r) = try Pipeline.read(path: url.path, redaction: .raw, minConfidence: 0.3) else {
            return XCTFail("UTF-16 text must dispatch to the text reader")
        }
        XCTAssertEqual(r.text, "caf\u{e9} \(Self.fakeMail)")
    }

    /// A UTF-16 mark followed by an odd number of bytes is not UTF-16: it still fails as text.
    func testUTF16MarkWithAnOddTailIsAnError() throws {
        let url = tmp.appendingPathComponent("odd.txt")
        try Data([0xfe, 0xff, 0x00, 0x41, 0x00]).write(to: url)
        XCTAssertThrowsError(try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)
        }
    }

    /// A UTF-32LE mark (FF FE 00 00) starts with the UTF-16LE mark. It must not be read as
    /// NUL-interleaved UTF-16, where the NULs would keep redaction patterns from matching.
    func testUTF32LEWithAMarkIsAnError() throws {
        let url = tmp.appendingPathComponent("u32.txt")
        try (Data([0xff, 0xfe, 0x00, 0x00]) + XCTUnwrap(Self.fakeMail.data(using: .utf32LittleEndian))).write(to: url)
        XCTAssertThrowsError(try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3)) { error in
            XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText)
        }
    }

    /// A lone surrogate is not well-formed UTF-16: it fails as text instead of becoming U+FFFD.
    func testUTF16WithALoneSurrogateIsAnError() throws {
        for (name, bytes) in [("hi.txt", [0xff, 0xfe, 0x41, 0x00, 0x3d, 0xd8] as [UInt8]),
                              ("lo.txt", [0xfe, 0xff, 0x00, 0x41, 0xde, 0x00])] {
            let url = tmp.appendingPathComponent(name)
            try Data(bytes).write(to: url)
            XCTAssertThrowsError(try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3), name) { error in
                XCTAssertEqual(error as? Pipeline.ReadError, .unreadableText, name)
            }
        }
    }

    /// A UTF-16 file with no mark is not guessed at: it fails as text, as before. (The "é" makes
    /// the bytes invalid UTF-8; plain ASCII in UTF-16 is also valid UTF-8, NULs and all.)
    func testUTF16WithoutAMarkIsNotGuessed() throws {
        let url = tmp.appendingPathComponent("nobom.txt")
        try XCTUnwrap("caf\u{e9} acct 12345678".data(using: .utf16LittleEndian)).write(to: url)
        XCTAssertThrowsError(try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3))
    }

    /// The name decides, as it does in the CLI: a text file named .pdf is a PDF and fails as one,
    /// it is not quietly read as text.
    func testATextFileNamedPDFIsStillAPDF() throws {
        let url = try textFile("acct 12345678\n", "fake.pdf")
        XCTAssertThrowsError(try Pipeline.read(path: url.path, redaction: .redact(Redactor()), minConfidence: 0.3)) { error in
            XCTAssertNotEqual(error as? Pipeline.ReadError, .unknownType)
            XCTAssertNotEqual(error as? Pipeline.ReadError, .unreadableText)
        }
    }
}
