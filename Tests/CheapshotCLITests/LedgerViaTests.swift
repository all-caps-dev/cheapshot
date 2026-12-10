import XCTest
import CoreGraphics
import CoreText
import ImageIO
@testable import CheapshotCLI
@testable import CheapshotCore

/// CS-89: the --via flag, and the ledger split between real savings and text added beside a
/// pasted image (prompt_hook).
final class LedgerViaTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        VisionWarmUp.ensure()  // cold macOS 27 Vision outlasts the 25 s read budget (CHE-361)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-via-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func run(_ args: [String]) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    var ledgerURL: URL { tmp.appendingPathComponent("ledger.jsonl") }

    func json(_ s: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
    }

    func ledgerEntries() throws -> [[String: Any]] {
        guard let body = try? String(contentsOf: ledgerURL, encoding: .utf8) else { return [] }
        return try body.split(separator: "\n").map { line in
            try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
    }

    /// A one-page PDF with a real text layer, so it takes the text lane and never calls Vision.
    func makeTextPDF(name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let attr = NSAttributedString(string: "a page with plenty of readable text on it",
                                      attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    /// A blank white PNG: a real image input that still writes a ledger line, with no OCR flake.
    func makeBlankPNG(name: String) throws -> URL {
        let png = tmp.appendingPathComponent(name)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let img = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))
        return png
    }

    // MARK: - Options

    func testViaParsesEachAllowedValue() throws {
        for v in ["read_hook", "prompt_hook", "mcp", "cli", "auto_ocr"] {
            XCTAssertEqual(try Options.parse(["--via", v, "a.png"]).via, v, v)
        }
    }

    func testViaRejectsAnyOtherValue() {
        for bad in ["read-hook", "hook", "", "CLI", "mcp ", "read"] {
            XCTAssertThrowsError(try Options.parse(["--via", bad, "a.png"]), bad) { e in
                let u = e as? UsageError
                XCTAssertNotNil(u, "\(bad): \(e)")
                XCTAssertTrue(u?.message.contains("--via") ?? false, u?.message ?? "")
            }
        }
    }

    func testViaNeedsAValue() {
        XCTAssertThrowsError(try Options.parse(["--via"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--via needs a value"))
        }
        XCTAssertThrowsError(try Options.parse(["--via", "--json", "a.png"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--via needs a value"))
        }
    }

    /// --via records how a run was asked for, so it is refused where no ledger line is written.
    func testViaIsRefusedWhereNoLedgerLineIsWritten() {
        XCTAssertThrowsError(try Options.parse(["--ledger", "--via", "cli"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--via cannot be combined with --ledger"))
        }
        XCTAssertThrowsError(try Options.parse(["--via", "cli", "--ledger"]))
        XCTAssertThrowsError(try Options.parse(["--list-rules", "--via", "cli"])) { e in
            XCTAssertTrue((e as? UsageError)?.message.contains("--via") ?? false, "\(e)")
        }
        XCTAssertThrowsError(try Options.parse(["--via", "cli", "--list-rules"]))
    }

    /// A bad or missing --via value is exit 2 before any input is opened.
    func testViaUsageErrorExitsTwo() async {
        let bad = await run(["--via", "bogus", "a.png"])
        XCTAssertEqual(bad.code, 2)
        XCTAssertTrue(bad.err.contains("--via"), bad.err)
        let missing = await run(["--via"])
        XCTAssertEqual(missing.code, 2)
        XCTAssertTrue(missing.err.contains("--via needs a value"), missing.err)
    }

    // MARK: - The recorded line

    /// Reads a text-layer PDF, not an image: --via is stamped in the same mode-independent
    /// record() as --session, and the text lane cannot lose its ledger line to a cold Vision start
    /// (CHE-326).
    func testViaFlagIsRecordedOnTheLedgerLine() async throws {
        let pdf = try makeTextPDF(name: "doc.pdf")
        let r = await run([pdf.path, "--via", "prompt_hook"])
        XCTAssertEqual(r.code, 0, r.err)
        let entries = try ledgerEntries()
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first, "no ledger line: \(r.err)")
        XCTAssertEqual(entry["mode"] as? String, "pdf", "the text lane, so no Vision read")
        XCTAssertEqual(entry["via"] as? String, "prompt_hook")
    }

    /// A run with no --via writes no key, so its line is byte-identical to today's encoding.
    func testRunWithoutViaWritesNoViaKey() async throws {
        let png = try makeBlankPNG(name: "shot.png")
        _ = await run([png.path])
        let body = try String(contentsOf: ledgerURL, encoding: .utf8)
        XCTAssertFalse(body.contains("\"via\""), body)
        let entry = try XCTUnwrap(try ledgerEntries().first)
        XCTAssertEqual(Set(entry.keys),
                       Set(["image_tokens", "inputs", "mode", "redactions", "saved", "text_tokens", "ts"]), body)
    }

    // MARK: - The ledger report

    /// The JSON keeps every key and value it had, and adds the split: prompt_hook apart, an
    /// unknown via (and no via) counted as real savings.
    func testLedgerJSONSplitsRealSavingsFromAlongsideText() async throws {
        let ledger = Ledger(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, via: "prompt_hook"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 2000, textTokens: 100, redactions: 0, via: "read_hook"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 500, textTokens: 100, redactions: 0))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0, via: "mcp"))

        let r = await run(["--ledger", "--json"])
        XCTAssertEqual(r.code, 0, r.err)
        let o = try json(r.out)

        // Every key main writes today is still there, with the same values.
        XCTAssertEqual(o["runs"] as? Int, 4)
        XCTAssertEqual(o["inputs"] as? Int, 4)
        XCTAssertEqual(o["image_tokens"] as? Int, 3800)
        XCTAssertEqual(o["text_tokens"] as? Int, 400)
        XCTAssertEqual(o["saved"] as? Int, 3400)
        XCTAssertEqual(o["redactions"] as? Int, 0)
        XCTAssertEqual(o["percent"] as? Int, 89)
        XCTAssertEqual(o["raw_runs"] as? Int, 0)
        XCTAssertEqual(o["passthroughs"] as? Int, 0)
        XCTAssertEqual(o["path"] as? String, ledgerURL.path)
        XCTAssertEqual(o["days"] as? Int, 1)
        XCTAssertNil(o["window_days"])

        // The split: prompt_hook apart, everything else (including no via) real.
        XCTAssertEqual(o["saved_alongside"] as? Int, 900)
        XCTAssertEqual(o["saved_real"] as? Int, 2500)
        XCTAssertEqual((o["saved_real"] as? Int ?? 0) + (o["saved_alongside"] as? Int ?? 0), o["saved"] as? Int)
    }

    /// CHE-271: `percent_real` is the real savings rate, computed over the lines not marked
    /// prompt_hook only, so text added beside a pasted image neither lifts nor drags it.
    /// `percent` keeps its meaning (every line).
    func testLedgerJSONPercentRealLeavesPromptHookLinesOut() async throws {
        let ledger = Ledger(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 900, redactions: 0, via: "prompt_hook"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, via: "read_hook"))
        let r = await run(["--ledger", "--json"])
        XCTAssertEqual(r.code, 0, r.err)
        let o = try json(r.out)
        XCTAssertEqual(o["percent"] as? Int, 50)
        XCTAssertEqual(o["saved_real"] as? Int, 900)
        XCTAssertEqual(o["percent_real"] as? Int, 90)
    }

    /// With no prompt_hook line, percent_real equals percent; with nothing but prompt_hook lines it is 0.
    func testLedgerJSONPercentRealEdges() async throws {
        let ledger = Ledger(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 300, redactions: 0, via: "prompt_hook"))
        var o = try json(await run(["--ledger", "--json"]).out)
        XCTAssertEqual(o["percent_real"] as? Int, 0)
        XCTAssertEqual(o["saved_real"] as? Int, 0)

        try FileManager.default.removeItem(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 300, redactions: 0))
        o = try json(await run(["--ledger", "--json"]).out)
        XCTAssertEqual(o["percent_real"] as? Int, 70)
        XCTAssertEqual(o["percent_real"] as? Int, o["percent"] as? Int)
    }

    func testLedgerTextNamesThePromptHookShareWhenPresent() async throws {
        let ledger = Ledger(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, via: "prompt_hook"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 2000, textTokens: 100, redactions: 0, via: "read_hook"))
        let r = await run(["--ledger"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.out, """
        cheapshot ledger  (1 day)
          runs           2
          inputs         2
          image tokens   3000
          text tokens    200
          saved          2800  (93%)
          redactions     0
          prompt_hook    900  (of saved: text added beside a pasted image)

        """)
    }

    /// With no prompt_hook line the plain text is exactly what main prints today.
    func testLedgerTextIsUnchangedWithoutPromptHookLines() async throws {
        let ledger = Ledger(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0))
        let r = await run(["--ledger"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.out, """
        cheapshot ledger  (1 day)
          runs           1
          inputs         1
          image tokens   1000
          text tokens    100
          saved          900  (90%)
          redactions     0

        """)
        XCTAssertFalse(r.out.contains("prompt_hook"))
    }

    /// CHE-271: each --by-mode and --by-session row carries saved_real and percent_real too,
    /// with the same rule as the flat totals: prompt_hook lines are left out of both.
    func testLedgerJSONModeAndSessionRowsCarryRealSavings() async throws {
        let ledger = Ledger(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 900, redactions: 0,
                                      session: "a", via: "prompt_hook"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0,
                                      session: "a", via: "read_hook"))
        try ledger.append(LedgerEntry(mode: "pdf", inputs: 1, imageTokens: 1000, textTokens: 300, redactions: 0))
        let r = await run(["--ledger", "--json", "--by-mode", "--by-session"])
        XCTAssertEqual(r.code, 0, r.err)
        let o = try json(r.out)
        let modes = try XCTUnwrap(o["modes"] as? [[String: Any]])
        let image = try XCTUnwrap(modes.first { $0["mode"] as? String == "image" })
        XCTAssertEqual(image["saved"] as? Int, 1000)
        XCTAssertEqual(image["percent"] as? Int, 50)
        XCTAssertEqual(image["saved_real"] as? Int, 900)
        XCTAssertEqual(image["percent_real"] as? Int, 90)
        let pdf = try XCTUnwrap(modes.first { $0["mode"] as? String == "pdf" })
        XCTAssertEqual(pdf["saved_real"] as? Int, 700)
        XCTAssertEqual(pdf["percent_real"] as? Int, 70)

        let sessions = try XCTUnwrap(o["sessions"] as? [[String: Any]])
        let a = try XCTUnwrap(sessions.first { $0["session"] as? String == "a" })
        XCTAssertEqual(a["saved"] as? Int, 1000)
        XCTAssertEqual(a["percent"] as? Int, 50)
        XCTAssertEqual(a["saved_real"] as? Int, 900)
        XCTAssertEqual(a["percent_real"] as? Int, 90)
        let untagged = try XCTUnwrap(sessions.first { $0["session"] is NSNull })
        XCTAssertEqual(untagged["saved_real"] as? Int, 700)
        XCTAssertEqual(untagged["percent_real"] as? Int, 70)
    }

    // MARK: - Help

    func testHelpListsVia() async {
        let r = await run([])
        XCTAssertEqual(r.code, 0)
        XCTAssertTrue(r.out.contains("--via"), r.out)
        XCTAssertTrue(r.out.contains("read_hook"), r.out)
        XCTAssertTrue(r.out.contains("prompt_hook"), r.out)
    }
}
