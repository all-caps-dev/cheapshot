import XCTest
import CoreGraphics
import CoreText
@testable import CheapshotCLI
import CheapshotCore

/// `cheapshot --clipboard` on a blank image file copied in Finder (CHE-691; test-gaps rows 13
/// and 16): the small and large blank variants keep their exit codes, and `--stats` names a
/// copied PDF as `pdf(s)`. Tests only; no source file changes.
final class ClipboardBlankFileTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        VisionWarmUp.ensure()  // cold macOS 27 Vision outlasts the 25 s read budget (CHE-361)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-clip-blank-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func run(_ args: [String], clipboard: ClipboardSource?) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path, clipboard: clipboard)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    func json(_ s: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
    }

    /// PNG bytes of a blank white image. No text is drawn, so OCR reads it as empty.
    func blankPNG(width: Int, height: Int) throws -> Data {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = try XCTUnwrap(ctx.makeImage())
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    /// CHE-733: a blank read is still recorded, but not when its --json error envelope cannot
    /// be emitted, since no caller saw the read.
    func testBlankJSONReadIsRecordedUnlessTheErrorEnvelopeFailsToEmit() async throws {
        let file = tmp.appendingPathComponent("small-blank.png")
        try blankPNG(width: 120, height: 120).write(to: file)
        let ledger = tmp.appendingPathComponent("ledger.jsonl")
        func lineCount() -> Int {
            ((try? String(contentsOf: ledger, encoding: .utf8)) ?? "").split(separator: "\n").count
        }

        let shown = await run(["--clipboard", "--json"], clipboard: FakeClipboard(fileURLs: [file]))
        XCTAssertEqual(shown.code, 1, shown.err)
        XCTAssertEqual(lineCount(), 1, "a blank read is recorded")

        try? FileManager.default.removeItem(at: ledger)
        let saved = Output.serialize
        defer { Output.serialize = saved }
        Output.serialize = { _ in throw OutputError(message: "injected") }
        let unseen = await run(["--clipboard", "--json"], clipboard: FakeClipboard(fileURLs: [file]))
        XCTAssertEqual(unseen.code, 1, unseen.err)
        XCTAssertEqual(unseen.out, "")
        XCTAssertEqual(lineCount(), 0, "an error envelope that cannot be emitted leaves no ledger line")
    }

    // MARK: - row 13: a blank image file copied in Finder

    func testSmallBlankCopiedImageFileExits1() async throws {
        // Under 200 px is never screenshot-like, so a warm empty read is not retried (a read slower
        // than OCR.coldSeconds still would be): a plain blank, exit 1.
        let file = tmp.appendingPathComponent("small-blank.png")
        try blankPNG(width: 120, height: 120).write(to: file)
        let clip = FakeClipboard(fileURLs: [file])
        let r = await run(["--clipboard", "--json"], clipboard: clip)
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertTrue(r.err.contains("no text found in the file copied to the clipboard"), r.err)
        XCTAssertFalse(r.err.contains("after a retry"), r.err)
        let results = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1)
        let c = try XCTUnwrap(results.first)
        XCTAssertEqual(c["source"] as? String, "file_url")
        XCTAssertEqual(c["ocr_status"] as? String, "empty")
        XCTAssertEqual(c["retried"] as? Bool, false)
        XCTAssertFalse(try XCTUnwrap(c["error"] as? String).isEmpty)
        XCTAssertFalse(r.out.contains("small-blank"), "the copied file's path is never printed")
        XCTAssertFalse(r.err.contains("small-blank") || r.err.contains(tmp.path), "nor on stderr: \(r.err)")
        XCTAssertTrue(clip.writes.isEmpty, "a blank read never writes the clipboard")
    }

    func testLargeFlatCopiedImageFileExits3AfterARetry() async throws {
        // A big flat image is screenshot-like; blank after the retry is the cold-start case.
        let file = tmp.appendingPathComponent("large-blank.png")
        try blankPNG(width: 800, height: 600).write(to: file)
        let clip = FakeClipboard(fileURLs: [file])
        let r = await run(["--clipboard", "--json"], clipboard: clip)
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertTrue(r.err.contains("no text found in the file copied to the clipboard after a retry"), r.err)
        let results = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1)
        let c = try XCTUnwrap(results.first)
        XCTAssertEqual(c["source"] as? String, "file_url")
        XCTAssertEqual(c["ocr_status"] as? String, "empty")
        XCTAssertEqual(c["retried"] as? Bool, true)
        XCTAssertFalse(try XCTUnwrap(c["error"] as? String).isEmpty)
        XCTAssertFalse(r.out.contains("large-blank"), "the copied file's path is never printed")
        XCTAssertFalse(r.err.contains("large-blank") || r.err.contains(tmp.path), "nor on stderr: \(r.err)")
        XCTAssertTrue(clip.writes.isEmpty, "a blank read never writes the clipboard")
    }

    // MARK: - row 16: the --stats noun for a copied PDF

    func testStatsOnACopiedPDFSaysPDF() async throws {
        let url = tmp.appendingPathComponent("stats-noun.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
            string: "page text for the stats noun",
            attributes: [kCTFontAttributeName as NSAttributedString.Key: font])), ctx)
        ctx.endPDFPage()
        ctx.closePDF()

        let r = await run(["--clipboard", "--stats", "--no-ledger"], clipboard: FakeClipboard(fileURLs: [url]))
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.err.contains("1 pdf(s)"), r.err)
        XCTAssertFalse(r.err.contains("image(s)"), r.err)
        XCTAssertTrue(r.out.contains("page text for the stats noun"), r.out)
        XCTAssertFalse(r.out.contains("stats-noun"), "the copied file's path is never printed")
        XCTAssertFalse(r.err.contains("stats-noun") || r.err.contains(tmp.path), "nor on stderr: \(r.err)")
    }
}
