// Swift. Checks of what CLI.run prints for real image and PDF reads: redaction, --raw, --min-conf,
// a rotated photo, a rule that spans two lines, and a run where some files fail.
//
// Fixtures are synthetic, drawn here with CoreText. The fake secrets are built from parts so no
// whole token sits in one literal; none is a real credential.
import XCTest
import ImageIO
import CoreGraphics
import CoreText
import UniformTypeIdentifiers
@testable import CheapshotCLI
@testable import CheapshotCore

final class ReadOutputTests: XCTestCase {
    var tmp: URL!
    var home: URL!

    override func setUpWithError() throws {
        VisionWarmUp.ensure()  // cold macOS 27 Vision outlasts the 25 s read budget (CHE-361)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-read-\(UUID().uuidString)")
        home = tmp.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    static let fakeMail = "jane.doe" + "@example.com"
    static let lines = ["Deploy log for the staging host", "contact \(fakeMail) for access", "acct 12345678 billing"]

    // MARK: - fixtures

    /// Text drawn black on white at 2x, one string per row.
    func textImage(_ rows: [String]) throws -> CGImage {
        let scale: CGFloat = 2, rowPt: CGFloat = 50
        let w = Int(900 * scale), h = Int((CGFloat(rows.count) * rowPt + 40) * scale)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for (i, s) in rows.enumerated() {
            draw(s, in: ctx, size: 22 * scale, at: CGPoint(x: 30 * scale, y: CGFloat(h) - (CGFloat(i) * rowPt + 45) * scale))
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// A one-page PDF with a real text layer, so it takes the text lane.
    func textPDF(_ rows: [String]) throws -> String {
        let url = tmp.appendingPathComponent("doc.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        for (i, s) in rows.enumerated() { draw(s, in: ctx, size: 12, at: CGPoint(x: 72, y: 700 - CGFloat(i) * 20)) }
        ctx.endPDFPage()
        ctx.closePDF()
        return url.path
    }

    func draw(_ s: String, in ctx: CGContext, size: CGFloat, at point: CGPoint) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        ctx.textPosition = point
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
            string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])), ctx)
    }

    func write(_ image: CGImage, _ name: String, _ type: UTType = .png, _ props: [CFString: Any] = [:]) throws -> String {
        let url = tmp.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url.path
    }

    func file(_ name: String, _ body: String) throws -> String {
        let url = tmp.appendingPathComponent(name)
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    func run(_ args: [String]) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": home.path], home: home.path, isInteractive: false)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    func results(_ out: String) throws -> [[String: Any]] {
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
        return try XCTUnwrap(root["results"] as? [[String: Any]])
    }

    /// The payload's `redacted` flag, which must be a real JSON true or false: `as? Bool` also accepts
    /// 0 and 1. Image and PDF reads build their payload apart from the --text lane that RunnerTests checks.
    func redactedFlag(_ out: String) throws -> Bool {
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
        let flag = try XCTUnwrap(root["redacted"], "no redacted flag: \(out)")
        XCTAssertEqual(CFGetTypeID(flag as CFTypeRef), CFBooleanGetTypeID(), "redacted is not a Boolean: \(flag)")
        return try XCTUnwrap(flag as? Bool)
    }

    /// The line texts of one result: `lines` for an image, `pages[].lines` for a PDF.
    func lineTexts(_ result: [String: Any]) -> [String] {
        let pages = result["pages"] as? [[String: Any]] ?? [result]
        return pages.flatMap { $0["lines"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String }
    }

    func ledgerLines() -> [String] {
        let body = try? String(contentsOf: home.appendingPathComponent("ledger.jsonl"), encoding: .utf8)
        return (body ?? "").split(separator: "\n").map(String.init)
    }

    // MARK: - cases

    func testImageReadIsRedactedAndRawIsNotAndIsMarkedInTheLedger() async throws {
        let shot = try write(try textImage(Self.lines), "shot.png")
        let r = await run([shot])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("[EMAIL]"), r.out)
        XCTAssertFalse(r.out.contains(Self.fakeMail), r.out)
        let raw = await run(["--raw", "--json", shot])
        XCTAssertEqual(raw.code, 0, raw.err)
        XCTAssertTrue(raw.out.contains(Self.fakeMail), raw.out)
        XCTAssertFalse(try redactedFlag(raw.out), "raw text must not be labelled redacted")
        let ledger = ledgerLines()
        XCTAssertEqual(ledger.map { $0.contains(#""raw":true"#) }, [false, true], "\(ledger)")
    }

    /// Vision scores the symbols line 0.5 (see PipelineTests.lowRow), so --min-conf 0.6 drops it
    /// and --min-conf 0 keeps it.
    func testMinConfFloorReachesTheRead() async throws {
        let path = try write(try textImage(["normal reference line here", "% $ # @ ! & * ( ) _ + ="]), "low.png")
        let kept = await run(["--min-conf", "0", path])
        XCTAssertTrue(kept.out.contains("#"), "fixture: the symbols line should be read with no floor: \(kept.out)")
        let dropped = await run(["--min-conf", "0.6", "--json", path])
        XCTAssertFalse(dropped.out.contains("#"), "under-floor line kept: \(dropped.out)")
        XCTAssertTrue(dropped.out.contains("normal reference line here"), dropped.out)
    }

    /// A phone-style JPEG: the pixels are stored turned a quarter, with EXIF orientation 6 to
    /// turn them back. Orientation 8's drawing is the inverse of 6's, so it makes the stored copy.
    func testRotatedPhotoIsReadUpright() async throws {
        let upright = try textImage(Self.lines)
        let stored = try XCTUnwrap(ImageLoader.upright(upright, orientation: 8))
        let photo = try write(stored, "photo.jpg", .jpeg, [kCGImagePropertyOrientation: 6])
        XCTAssertEqual(ImageLoader.pixelSize(path: photo)?.width, upright.width, "fixture is not stored rotated")
        let r = await run(["--json", photo])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("[EMAIL]"), "the upright text was not read: \(r.out)")
    }

    /// A rule that needs the line above to fire. Redacting the lines joined catches it; redacting
    /// each line alone would leave the token in the clear in the per-line JSON.
    func testARuleThatSpansTwoLinesRedactsImageAndPDFLines() async throws {
        let rows = ["Authorization: Bearer", "tok" + "en0123456789abcdef"]
        let rules = try file("bearer.json", #"[{"name":"bearer","pattern":"(?<=Authorization: Bearer\\n)\\S+"}]"#)
        let r = await run(["--json", "--rules", rules, try textPDF(rows), try write(try textImage(rows), "auth.png")])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertFalse(r.out.contains(rows[1]), "the token must be redacted in the text and in every line: \(r.out)")
        let both = try results(r.out)
        XCTAssertEqual(both.count, 2)
        for result in both { XCTAssertEqual(lineTexts(result), [rows[0], "[BEARER]"]) }
    }

    /// A rule that eats every newline leaves no way to split the page back into lines, so every
    /// line's text is withheld, for an image and for a PDF (CHE-132).
    func testARuleThatEatsNewlinesWithholdsImageAndPDFLines() async throws {
        let rules = try file("newline.json", #"[{"name":"nl","pattern":"\\n"}]"#)
        let r = await run(["--json", "--rules", rules, try write(try textImage(Self.lines), "shot.png"), try textPDF(Self.lines)])
        XCTAssertEqual(r.code, 0, r.err)
        let both = try results(r.out)
        XCTAssertEqual(both.count, 2)
        for result in both {
            XCTAssertEqual(lineTexts(result), Array(repeating: Pipeline.withheldLineText, count: Self.lines.count))
        }
    }

    func testMixedRunWithFailuresExits1AndRecordsOnlyWhatWasRead() async throws {
        let shot = try write(try textImage(Self.lines), "shot.png")
        let missing = tmp.appendingPathComponent("missing.png").path
        let r = await run(["--json", shot, try textPDF(Self.lines), missing, try file("junk.png", "not an image")])
        XCTAssertEqual(r.code, 1, r.err)
        let all = try results(r.out)
        XCTAssertEqual(all.map { $0["error"] != nil }, [false, false, true, true])
        XCTAssertTrue(try redactedFlag(r.out), "a redacted run must say so")
        XCTAssertTrue((all[1]["text"] as? String ?? "").contains("[BANK_ACCT]"), r.out)
        XCTAssertEqual(ledgerLines().count, 2, "one pdf line and one image line")
    }
}
