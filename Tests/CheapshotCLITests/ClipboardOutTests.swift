import XCTest
import ImageIO
import CoreGraphics
import CoreText
@testable import CheapshotCLI
import CheapshotCore

/// `cheapshot --clipboard --clipboard-out` (CHE-86, CHE-87): the result goes back as the
/// clipboard's only item, same type as the input (Q8 A). Mutations C1 to C4 from plan 7.3.
final class ClipboardOutTests: XCTestCase {
    var tmp: URL!
    let fakeKey = "AKIAIOSFODNN7EXAMPLE"
    var secretLines: [String] { ["deploy key below", "aws \(fakeKey) ok"] }

    override func setUpWithError() throws {
        VisionWarmUp.ensure()  // cold macOS 27 Vision outlasts the 25 s read budget (CHE-361)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-clipout-\(UUID().uuidString)")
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

    func png(lines: [String], width: Int = 1400, height: Int = 400) throws -> Data {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Menlo" as CFString, 36, nil)
        for (i, s) in lines.enumerated() {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.textPosition = CGPoint(x: 40, y: CGFloat(height) - CGFloat(80 + i * 70))
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        let img = try XCTUnwrap(ctx.makeImage())
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    func textPDF(_ text: String) throws -> URL {
        let url = tmp.appendingPathComponent("doc.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
            string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    /// The chunk types of a PNG, in order. Fails the test on a malformed file.
    func chunkTypes(_ png: Data) throws -> [String] {
        let b = [UInt8](png)
        XCTAssertTrue(b.count >= 8 && b[0..<8].elementsEqual([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), "not a PNG")
        var types: [String] = [], i = 8
        while i + 12 <= b.count {
            let length = b[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
            types.append(String(decoding: b[i + 4..<i + 8], as: UTF8.self))
            i += 12 + length
        }
        XCTAssertEqual(i, b.count, "trailing or truncated chunk")
        return types
    }

    /// The image chunks a masked copy may carry: header, pixels, end, and colour information.
    let allowedChunks: Set<String> = ["IHDR", "IDAT", "IEND", "sRGB", "iCCP", "gAMA", "cHRM", "pHYs"]

    func assertSafeMaskedPNG(_ payload: ClipboardPayload?, file: StaticString = #filePath, line: UInt = #line) throws {
        guard case .png(let data)? = payload else { return XCTFail("expected one PNG write, got \(String(describing: payload))", file: file, line: line) }
        let types = try chunkTypes(data)
        XCTAssertTrue(Set(types).isSubset(of: allowedChunks), "unexpected chunks \(types)", file: file, line: line)
        // Read the written pixels back with redaction OFF: the key must be gone from the pixels.
        let reread = try Pipeline.readImage(data: data, redaction: .raw, minConfidence: 0)
        XCTAssertFalse(reread.text.contains(fakeKey), "the key is still readable in the masked copy", file: file, line: line)
        XCTAssertFalse(reread.text.contains("AKIA"), file: file, line: line)
    }

    // MARK: - image in, masked image out (CHE-87)

    func testImageBytesGoBackAsOneMaskedPNG() async throws {
        let clip = FakeClipboard(image: try png(lines: secretLines))
        let r = await run(["--clipboard", "--clipboard-out", "--json"], clipboard: clip)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(clip.writes.count, 1)
        try assertSafeMaskedPNG(clip.writes.first)
        XCTAssertNil(clip.text, "the only item is the PNG")
        let c = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])[0]
        XCTAssertEqual(c["clipboard_out"] as? String, "image")
        XCTAssertTrue(r.err.contains("the masked image"), r.err)
        XCTAssertFalse(r.out.contains(fakeKey) || r.err.contains(fakeKey))
    }

    /// `cheapshot redaction off`: the text and the picture come back as they are, and stderr says so.
    func testRedactionSwitchedOffHidesNothing() async throws {
        _ = try RedactionSwitch.turnOff(environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let clip = FakeClipboard(image: try png(lines: secretLines))
        let r = await run(["--clipboard", "--clipboard-out", "--json"], clipboard: clip)
        XCTAssertEqual(r.code, 0, r.err)
        // Vision reads the key's 7 as a Z here, so match the part before it.
        let seen = "AKIAIOSFODNN"
        XCTAssertTrue(r.out.contains(seen), r.out)
        XCTAssertEqual(try json(r.out)["redacted"] as? Bool, false)
        XCTAssertTrue(r.err.contains("the image, nothing hidden") && r.err.contains("redaction is OFF"), r.err)
        guard case .png(let data)? = clip.writes.first else { return XCTFail("expected one PNG write") }
        XCTAssertTrue(Set(try chunkTypes(data)).isSubset(of: allowedChunks))
        XCTAssertTrue(try Pipeline.readImage(data: data, redaction: .raw, minConfidence: 0).text.contains(seen))
    }

    func testCopiedImageFileGoesBackAsOneMaskedPNG() async throws {
        let file = tmp.appendingPathComponent("shot.png")
        try png(lines: secretLines).write(to: file)
        let original = try Data(contentsOf: file)
        let clip = FakeClipboard(fileURLs: [file])
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(clip.writes.count, 1)
        try assertSafeMaskedPNG(clip.writes.first)
        XCTAssertEqual(try Data(contentsOf: file), original, "the copied file itself is never changed")
    }

    // MARK: - PDF in, redacted text out (CHE-86)

    func testCopiedPDFGoesBackAsRedactedTextOnly() async throws {
        let clip = FakeClipboard(fileURLs: [try textPDF("page text with key \(fakeKey) in it")])
        let r = await run(["--clipboard", "--clipboard-out", "--json"], clipboard: clip)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(clip.writes.count, 1)
        guard case .text(let written)? = clip.writes.first else { return XCTFail("expected a text write") }
        XCTAssertTrue(written.contains("page text with key"), written)
        XCTAssertFalse(written.contains(fakeKey), "C1: the raw text must never go back")
        XCTAssertNil(clip.image)
        XCTAssertTrue(clip.fileURLs.isEmpty, "the copied file reference is replaced, not kept beside the text")
        let c = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])[0]
        XCTAssertEqual(c["clipboard_out"] as? String, "text")
        XCTAssertEqual(c["text"] as? String, written, "what goes back is exactly what was printed")
    }

    // MARK: - weakened runs keep their mark (CHE-141)

    /// A weakened run's --json carries the top-level "rules" mark on the --clipboard-out path too,
    /// as it does on every other --json path; a default run carries none.
    func testWeakenedRunKeepsTheRulesKeyInJSON() async throws {
        let weak = FakeClipboard(fileURLs: [try textPDF("page text with plenty of readable words")])
        let r = await run(["--preset", "secrets-only", "--clipboard", "--clipboard-out", "--json"], clipboard: weak)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(weak.writes.count, 1)
        let mark = try XCTUnwrap(try json(r.out)["rules"] as? [String: Any], "weakened run lost its rules mark: \(r.out)")
        XCTAssertEqual(mark["preset"] as? String, "secrets-only")

        let plain = FakeClipboard(fileURLs: [try textPDF("page text with plenty of readable words")])
        let d = await run(["--clipboard", "--clipboard-out", "--json"], clipboard: plain)
        XCTAssertEqual(d.code, 0, d.err)
        XCTAssertNil(try json(d.out)["rules"], "a default run carries no rules mark")
    }

    // MARK: - nothing written

    func testClipboardChangedDuringTheReadWritesNothing() async throws {
        // C3: the user copies something else while OCR runs. For image bytes, onRead fires on
        // the image read, which comes after #34's bracket, so only the write guard catches it.
        let clip = FakeClipboard(image: try png(lines: secretLines))
        clip.onRead = { [unowned clip] in clip.bump() }
        let r = await run(["--clipboard", "--clipboard-out", "--json"], clipboard: clip)
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("clipboard changed during the read; left untouched"), r.err)
        XCTAssertTrue(clip.writes.isEmpty)
        XCTAssertNotNil(try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])[0]["error"])
    }

    func testClipboardChangedDuringAPDFReadWritesNothing() async throws {
        // C3 for a copied PDF: the copy lands after #34's bracket closed (during the PDF read),
        // so the run gets as far as the write and the write guard must refuse it. The message
        // proves which guard fired: #34's says "while it was being read; try again".
        let clip = FakeClipboard(fileURLs: [try textPDF("plenty of readable text on this page")])
        clip.copyAfterTheBracket = true
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("clipboard changed during the read; left untouched"), r.err)
        XCTAssertTrue(clip.writes.isEmpty)
        XCTAssertEqual(r.out, "", "no success output when nothing was written")
    }

    func testClipboardChangedDuringACopiedImageFileReadWritesNothing() async throws {
        // C3 for a copied image file: the copy lands during OCR and masking.
        let file = tmp.appendingPathComponent("shot.png")
        try png(lines: secretLines).write(to: file)
        let clip = FakeClipboard(fileURLs: [file])
        clip.copyAfterTheBracket = true
        let r = await run(["--clipboard", "--clipboard-out", "--json"], clipboard: clip)
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("clipboard changed during the read; left untouched"), r.err)
        XCTAssertTrue(clip.writes.isEmpty)
        XCTAssertNotNil(try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])[0]["error"])
    }

    func testFakeCopyAfterTheBracketMovesTheCountOnlyAfterTheBracket() {
        // The hook's own contract: start, bracket open and bracket close all read the same
        // count; the read after that (the write guard) sees it moved, and only once.
        let clip = FakeClipboard(fileURLs: [URL(fileURLWithPath: "/tmp/a.pdf")])
        clip.copyAfterTheBracket = true
        let start = clip.changeCount, open = clip.changeCount
        _ = clip.readFileURLs(); _ = clip.fileItemCount
        XCTAssertEqual(clip.changeCount, open, "the bracket must pass")
        XCTAssertEqual(start, open)
        let atWrite = clip.changeCount
        XCTAssertNotEqual(atWrite, start, "the write guard must see the copy")
        XCTAssertEqual(clip.changeCount, atWrite, "one copy, not one per read")
    }

    func testBlankReadLeavesTheClipboardIdentical() async throws {
        // C4: never an empty string or a blank image on empty OCR.
        let blank = try png(lines: [], width: 120, height: 120)
        let clip = FakeClipboard(image: blank)
        let before = clip.changeCount
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(clip.writes.isEmpty)
        XCTAssertEqual(clip.image, blank)
        XCTAssertEqual(clip.changeCount, before)
    }

    func testBlankScreenshotLikeReadExits3AndWritesNothing() async throws {
        let clip = FakeClipboard(image: try png(lines: [], width: 800, height: 600))
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(r.code, 3)
        XCTAssertTrue(clip.writes.isEmpty)
    }

    func testTextOnlyClipboardIsNeverReplaced() async throws {
        let clip = FakeClipboard(text: "hunter2")
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(clip.writes.isEmpty)
        XCTAssertEqual(clip.text, "hunter2")
    }

    func testTwoCopiedFilesAreRefusedAndNothingIsWritten() async throws {
        let a = tmp.appendingPathComponent("a.png"), b = tmp.appendingPathComponent("b.png")
        try png(lines: secretLines).write(to: a)
        try png(lines: secretLines).write(to: b)
        let clip = FakeClipboard(image: try png(lines: secretLines), fileURLs: [a, b])
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("more than one file"), r.err)
        XCTAssertTrue(clip.writes.isEmpty)
        XCTAssertEqual(clip.imageReads, 0, "the Finder icon is never read")
    }

    func testOneGoneAndOneLiveFileAreRefusedAndNothingIsWritten() async throws {
        let a = tmp.appendingPathComponent("a.png")
        try png(lines: secretLines).write(to: a)
        let clip = FakeClipboard(fileURLs: [a])
        clip.unresolvableFileItems = 1
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(clip.writes.isEmpty)
    }

    func testOneGoneFileIsReportedAndNothingIsWritten() async throws {
        let clip = FakeClipboard(image: try png(lines: secretLines))
        clip.unresolvableFileItems = 1
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("can no longer be found"), r.err)
        XCTAssertTrue(clip.writes.isEmpty)
        XCTAssertEqual(clip.imageReads, 0)
    }

    func testFailedWriteExits1() async throws {
        let clip = FakeClipboard(fileURLs: [try textPDF("plenty of readable text on this page")])
        clip.failWrites = true
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("could not write the clipboard"), r.err)
        XCTAssertEqual(r.out, "", "no success output after a failed write")
    }

    func testJSONThatCannotBeBuiltWritesNothingAndExits1() async throws {
        // The --json result is built before the write, so a serialization failure stops the run
        // with the clipboard untouched (exit 1 is honest). After a successful write the run only
        // prints an already-built string, so it cannot exit 1 with the clipboard replaced.
        let saved = Output.serialize
        defer { Output.serialize = saved }
        Output.serialize = { _ in throw OutputError(message: "injected") }
        let clip = FakeClipboard(fileURLs: [try textPDF("plenty of readable text on this page")])
        let r = await run(["--clipboard", "--clipboard-out", "--json"], clipboard: clip)
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertTrue(clip.writes.isEmpty, "exit 1 must mean nothing was written")
        XCTAssertTrue(r.err.contains("could not build the --json result"), r.err)
        XCTAssertTrue(r.err.contains("clipboard left untouched"), r.err)
    }

    /// The ledger lines a run wrote under `tmp`.
    func ledgerLines() -> [String] {
        let body = (try? String(contentsOf: tmp.appendingPathComponent("ledger.jsonl"), encoding: .utf8)) ?? ""
        return body.split(separator: "\n").map(String.init)
    }

    func testFailuresAfterTheReadStillRecordTheReadButAnUnemittedEnvelopeDoesNot() async throws {
        // CHE-733 moved the clipboard ledger write after the output. A failure after the read
        // (here a failed write) still records the read, as before; only a --json error envelope
        // that cannot be emitted leaves no line, since no caller saw the read. The injected
        // serializer fails the result and its error envelope alike.
        let clip = FakeClipboard(fileURLs: [try textPDF("plenty of readable text on this page")])
        clip.failWrites = true
        let failed = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        XCTAssertEqual(failed.code, 1, failed.err)
        XCTAssertEqual(ledgerLines().count, 1, "a failed write still records the read")

        try? FileManager.default.removeItem(at: tmp.appendingPathComponent("ledger.jsonl"))
        let saved = Output.serialize
        defer { Output.serialize = saved }
        Output.serialize = { _ in throw OutputError(message: "injected") }
        let unbuilt = await run(["--clipboard", "--clipboard-out", "--json"],
                                clipboard: FakeClipboard(fileURLs: [try textPDF("plenty of readable text on this page")]))
        XCTAssertEqual(unbuilt.code, 1, unbuilt.err)
        XCTAssertEqual(unbuilt.out, "")
        XCTAssertTrue(ledgerLines().isEmpty, "a --json error envelope that cannot be emitted leaves no ledger line")
    }

    func testAJSONBuildFailureWhoseEnvelopeIsEmittedStillRecordsTheRead() async throws {
        // Only the success payload fails to serialize; the error envelope after it goes out, so
        // the caller saw the read and it is recorded (failAfterRead, not fail).
        let saved = Output.serialize
        defer { Output.serialize = saved }
        var calls = 0
        Output.serialize = { value in
            calls += 1
            if calls == 1 { throw OutputError(message: "injected") }
            return try saved(value)
        }
        let r = await run(["--clipboard", "--clipboard-out", "--json"],
                          clipboard: FakeClipboard(fileURLs: [try textPDF("plenty of readable text on this page")]))
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertTrue(r.out.contains("could not build the --json result"), r.out)
        XCTAssertEqual(ledgerLines().count, 1, "an emitted error envelope records the read")
    }

    func testClipboardOutJSONSuccessAndFailedWriteEachRecordTheRead() async throws {
        // --clipboard-out --json: a written copy records one line after the output, and a failed
        // write (its error envelope emitted) still records the read.
        let ok = await run(["--clipboard", "--clipboard-out", "--json"],
                           clipboard: FakeClipboard(fileURLs: [try textPDF("plenty of readable text on this page")]))
        XCTAssertEqual(ok.code, 0, ok.err)
        XCTAssertFalse(ok.out.isEmpty)
        XCTAssertEqual(ledgerLines().count, 1, "a written copy records the read")

        try? FileManager.default.removeItem(at: tmp.appendingPathComponent("ledger.jsonl"))
        let clip = FakeClipboard(fileURLs: [try textPDF("plenty of readable text on this page")])
        clip.failWrites = true
        let failed = await run(["--clipboard", "--clipboard-out", "--json"], clipboard: clip)
        XCTAssertEqual(failed.code, 1, failed.err)
        XCTAssertNotNil(try XCTUnwrap(try json(failed.out)["results"] as? [[String: Any]])[0]["error"])
        XCTAssertEqual(ledgerLines().count, 1, "a failed write with its envelope out still records the read")
    }

    /// Runs a copied image through --clipboard-out with the masker swapped for one that throws.
    func runWithFailingMasker(_ failure: Error) async throws -> (code: Int32, out: String, err: String, clip: FakeClipboard) {
        let saved = CLI.maskForClipboard
        defer { CLI.maskForClipboard = saved }
        CLI.maskForClipboard = { _, _, _ in throw failure }
        let clip = FakeClipboard(image: try png(lines: secretLines))
        let r = await run(["--clipboard", "--clipboard-out"], clipboard: clip)
        return (r.code, r.out, r.err, clip)
    }

    func testUnconfirmedMaskExits3() async throws {
        // The blank-screenshot gate and the max-rounds refusal: unproven, a retry may work.
        let r = try await runWithFailingMasker(Masker.Failure(message: "OCR could not confirm a complete read", kind: .unconfirmed))
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertTrue(r.err.contains("could not confirm a safe masked copy"), r.err)
        XCTAssertTrue(r.clip.writes.isEmpty)
    }

    /// CHE-837: Vision misread mask's check page. Exit 3, clipboard untouched, and the message
    /// names the degraded Vision and its fix instead of a cold start.
    func testDegradedVisionMaskExits3AndSaysSo() async throws {
        let r = try await runWithFailingMasker(Masker.Failure(message: "Vision degraded on this Mac: a built-in check page read short",
                                                              kind: .unconfirmed, visionDegraded: true))
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertTrue(r.err.contains("Vision is degraded on this Mac"), r.err)
        XCTAssertFalse(r.err.contains("cold start"), r.err)
        XCTAssertTrue(r.clip.writes.isEmpty)
    }

    /// CHE-837: a check page that did not answer in time is named as a timeout, not as a blank
    /// read or a degraded Vision.
    func testCheckTimeoutMaskExits3AndSaysSo() async throws {
        let r = try await runWithFailingMasker(Masker.Failure(message: "Vision did not answer a built-in check in time (x)",
                                                              kind: .unconfirmed, checkTimedOut: true))
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertTrue(r.err.contains("Vision did not answer a built-in check in time"), r.err)
        XCTAssertFalse(r.err.contains("cold start"), r.err)
        XCTAssertFalse(r.err.contains("degraded"), r.err)
        XCTAssertTrue(r.clip.writes.isEmpty)
    }

    /// Stands in for any error the masker passes up that is not a Masker.Failure (OCR's own).
    struct OtherError: Error, CustomStringConvertible { let description: String }

    func testMaskErrorThatIsNotAColdStartExits1() async throws {
        // A canvas or render failure (or an OCR error) is not a cold start: exit 1, and the
        // message says what failed instead of promising that a retry will work.
        for failure: Error in [Masker.Failure(message: "cannot create a 10x10 canvas"),
                               Masker.Failure(message: "cannot render the masked image"),
                               OtherError(description: "vision: injected")] {
            let r = try await runWithFailingMasker(failure)
            XCTAssertEqual(r.code, 1, "\(failure): \(r.err)")
            XCTAssertTrue(r.err.contains("could not make the masked copy (\(failure))"), r.err)
            XCTAssertFalse(r.err.contains("cold start"), r.err)
            XCTAssertTrue(r.clip.writes.isEmpty)
        }
    }

    func testWithoutTheFlagNothingIsWritten() async throws {
        let clip = FakeClipboard(image: try png(lines: secretLines))
        let r = await run(["--clipboard"], clipboard: clip)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(clip.writes.isEmpty)
    }

    // MARK: - usage

    func testUsageErrors() async throws {
        for args in [["--clipboard-out"], ["--clipboard-out", "a.png"], ["--clipboard", "--clipboard-out", "--min-conf", "0.1"],
                     ["--clipboard", "--clipboard-out", "--raw"]] {
            let clip = FakeClipboard(image: try png(lines: secretLines))
            let r = await run(args, clipboard: clip)
            XCTAssertEqual(r.code, 2, "\(args): \(r.err)")
            XCTAssertEqual(clip.reads, 0)
            XCTAssertTrue(clip.writes.isEmpty)
        }
    }

    func testMinConfCanBeRaised() throws {
        let o = try Options.parse(["--clipboard", "--clipboard-out", "--min-conf", "0.6"])
        XCTAssertTrue(o.clipboardOut)
        XCTAssertEqual(o.minConfidence, 0.6)
        // Without --clipboard-out the read-only mode keeps the file-read floor rules.
        XCTAssertNoThrow(try Options.parse(["--clipboard", "--min-conf", "0.1"]))
    }

    func testHelpMentionsClipboardOut() {
        XCTAssertTrue(Output.usage().contains("--clipboard-out"))
    }
}
