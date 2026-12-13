// Swift. CHE-765: branches of `Redact.image` (Sources/CheapshotCore/Redact/Redact.swift) that no
// other test reached at main 53c6b83. The gap list and the reasoning per branch are in
// docs/analysis/test-gaps-redact-engine.md. OCR is stubbed through `RedactOCR` (the helpers in
// RedactEngineTests), so no Vision runs here and these tests may run outside the Vision lock.
//
// What these pin:
//   - every `Redact.Failure` sentence the CLI prints (`RedactCommand.swift` passes `description`);
//   - `readFile` refuses a non-file URL and a FIFO as unreadable, without blocking on the FIFO;
//   - the container table, `hasTransparency`, `flat(like:)`, and the clip-and-skip edges of
//     `fastBoxes` and `rereadLostLines` (an off-image line fails closed);
//   - a `.fresh` verdict whose re-read lost the preflight lines is refused as unread;
//   - the facts handed to `decide` carry all three gates set and the final box count.
//
// The fake token is built from parts and is not a real credential.
import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import CheapshotCore
import CheapshotPortable

final class RedactEngineGapTests: XCTestCase {
    typealias T = RedactEngineTests

    // MARK: - Failure sentences (Redact.swift:94-104)

    /// The words the CLI prints after "failed <file>:" for each failure. Counts and type names
    /// only, never content. A wording change here is a user-facing change.
    func testEveryFailureDescriptionIsPinned() {
        let cases: [(Redact.Failure, String)] = [
            (.missing, "no such file"),
            (.unreadable, "not an image this engine can read"),
            (.tooLarge, "the image is over the size limit (256 MB, 120 megapixels)"),
            (.unsupportedType("webp"), "webp images cannot be redacted"),
            (.encode("disk on fire"), "could not encode the copy: disk on fire"),
            (.ocr("vision: cold"), "OCR failed: vision: cold"),
            (.unusableRules, "the rules redact nothing (none given, or one did not compile), so no copy is made"),
        ]
        for (failure, words) in cases { XCTAssertEqual(failure.description, words, "\(failure)") }
        // `reason` for the one case testFailureReasons leaves to testRedactorWithoutWorkingRulesIsRefused.
        XCTAssertEqual(Redact.Failure.unusableRules.reason, "usage")
    }

    // MARK: - readFile (Redact.swift:610-633)

    /// A URL that is not a file URL is unreadable before anything is opened or read, and no OCR runs.
    func testNonFileURLIsUnreadable() throws {
        let calls = T.Calls()
        let web = try XCTUnwrap(URL(string: "https://example.invalid/shot.png"))
        XCTAssertThrowsError(try Redact.image(url: web, redactor: Redactor(), options: Redact.Options(),
                                              ocr: T.stub(screenshotLike: false, scans: [T.none], calls: calls), limits: .standard)) {
            XCTAssertEqual($0 as? Redact.Failure, .unreadable)
        }
        XCTAssertEqual(calls.checked + calls.scan + calls.fast, 0)
    }

    /// A FIFO opens without a writer (O_NONBLOCK) and is refused as not a regular file: the call
    /// returns `.unreadable` instead of hanging on the open or the read.
    func testFIFOIsUnreadableAndDoesNotBlock() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("redact-gap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fifo = dir.appendingPathComponent("pipe.png")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0, "fixture: mkfifo failed")
        XCTAssertThrowsError(try Redact.readFile(fifo, limit: Redact.maxInputBytes)) {
            XCTAssertEqual($0 as? Redact.Failure, .unreadable)
        }
    }

    // MARK: - The container table (Redact.swift:592-606)

    /// Every type identifier the engine accepts and the extension it reports; anything else is nil,
    /// which `load` turns into `unsupportedType` (testFailuresThrowAndNeverReturnData, TGA).
    func testSourceExtensionTable() {
        let table: [(String, String)] = [
            ("public.png", "png"), ("public.jpeg", "jpeg"), ("public.heic", "heic"), ("public.tiff", "tiff"),
            ("com.compuserve.gif", "gif"), ("com.microsoft.bmp", "bmp"), ("org.webmproject.webp", "webp"),
            ("public.heif", "heif"), ("public.avif", "avif"), ("public.jpeg-xl", "jxl"),
        ]
        for (uti, ext) in table { XCTAssertEqual(Redact.sourceExtension(forType: uti), ext, uti) }
        for other in ["com.truevision.tga-image", "com.adobe.pdf", "public.image", "", "PUBLIC.PNG"] {
            XCTAssertNil(Redact.sourceExtension(forType: other), other)
        }
    }

    // MARK: - Transparency and the flat canvas (Redact.swift:431-443, :560-567)

    /// No alpha channel is opaque without reading pixels; an alpha channel that is 255 everywhere is
    /// opaque too; one pixel under 255 is transparency, and the extra scans would run.
    func testHasTransparency() throws {
        // Swift: an 8-bit RGB canvas with no alpha (noneSkipLast).
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let opaqueCtx = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        opaqueCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); opaqueCtx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        XCTAssertFalse(Redact.hasTransparency(try XCTUnwrap(opaqueCtx.makeImage())), "no alpha channel")

        XCTAssertFalse(Redact.hasTransparency(try T.uniform(width: 16, height: 16)), "alpha channel, every pixel 255")

        let ctx = try T.context(16, 16)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        ctx.clear(CGRect(x: 7, y: 7, width: 1, height: 1))   // one pixel at alpha 0
        XCTAssertTrue(Redact.hasTransparency(try XCTUnwrap(ctx.makeImage())), "one transparent pixel")
    }

    /// The blank copy's canvas: the source's size, every pixel the first pixel's colour, opaque.
    func testFlatLikeIsTheFirstPixelColourEverywhere() throws {
        let ctx = try T.context(40, 30)
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let source = try XCTUnwrap(ctx.makeImage())
        let flat = try Redact.flat(like: source)
        XCTAssertEqual(flat.width, 40); XCTAssertEqual(flat.height, 30)
        let px = try T.rgba(flat), first = try T.rgba(source)
        for i in stride(from: 0, to: px.count, by: 4) {
            XCTAssertEqual(Array(px[i..<(i + 3)]), Array(first[0..<3]), "pixel \(i / 4)")
            XCTAssertEqual(px[i + 3], 255, "pixel \(i / 4) is not opaque")
        }
    }

    // MARK: - fastBoxes edges (Redact.swift:413-428)

    /// A fast line with letters that lies wholly off the image has nothing that shows: no
    /// low-confidence box. One that straddles the edge is boxed with its whole rect (the painter
    /// clips it), not the clipped probe.
    func testFastLineOffTheImageIsSkippedAndOneOnTheEdgeIsBoxedWhole() {
        let w = 320, h = 240
        let off = OCRLine(text: "release queue", bbox: CGRect(x: 400, y: 20, width: 100, height: 12), confidence: 1)
        XCTAssertEqual(Redact.fastBoxes([off], checked: [], redactor: Redactor(), floor: 0.31, width: w, height: h), [])
        let edge = OCRLine(text: "release queue", bbox: CGRect(x: 280, y: 20, width: 100, height: 12), confidence: 1)
        XCTAssertEqual(Redact.fastBoxes([edge], checked: [], redactor: Redactor(), floor: 0.31, width: w, height: h),
                       [MaskBox(rect: edge.bbox, reason: .lowConfidence)])
    }

    // MARK: - rereadLostLines clipping (Redact.swift:394-407)

    /// CHE-220: a seen line that overhangs the edge is clipped, so paint over its visible part
    /// covers it and it is not expected back. A seen line with no area inside the image is kept as
    /// it is (a coordinate bug fails closed): it still counts as showing.
    func testReReadLostLinesClipsTheOverhangAndKeepsAnOffImageLine() {
        let w = 320, h = 240
        let overhang = CGRect(x: 300, y: 20, width: 100, height: 12)
        let paintVisible = [MaskBox(rect: CGRect(x: 300, y: 20, width: 20, height: 12), reason: .redacted)]
        XCTAssertFalse(Redact.rereadLostLines(lineCount: 0, preflight: 0, seen: [overhang], painted: paintVisible, width: w, height: h),
                       "the visible part is painted: nothing is expected back")
        XCTAssertTrue(Redact.rereadLostLines(lineCount: 0, preflight: 0, seen: [overhang], painted: [], width: w, height: h),
                      "unpainted, the clipped line still shows")

        let offImage = (0..<3).map { CGRect(x: 400, y: 20 + 40 * $0, width: 100, height: 12) }
        XCTAssertTrue(Redact.rereadLostLines(lineCount: 1, preflight: 0, seen: offImage, painted: [], width: w, height: h),
                      "three off-image lines still count, so one line back is under half")
        XCTAssertFalse(Redact.rereadLostLines(lineCount: 2, preflight: 0, seen: offImage, painted: [], width: w, height: h))
    }

    // MARK: - The loop's `.again` arm into rereadLostLines (Redact.swift:313-321)

    /// Verify answers `.fresh` (new boxes) with a re-read of 0 lines after preflight saw 3: the
    /// re-read proves nothing, so the loop refuses as `unread` in round 1 instead of painting the
    /// new boxes and going again.
    func testFreshVerdictThatLostThePreflightLinesIsUnread() throws {
        let data = try T.png(try T.canvas())
        let saved = Redact.verifier
        defer { Redact.verifier = saved }
        var verifies = 0
        let fresh = MaskBox(rect: CGRect(x: 40, y: 120, width: 120, height: 14), reason: .redacted)
        Redact.verifier = { _, _, _ in verifies += 1; return .fresh([fresh], lineCount: 0) }
        let calls = T.Calls()
        let r = try Redact.image(data: data, redactor: Redactor(), options: Redact.Options(),
                                 ocr: T.stub(screenshotLike: true, scans: [Masker.Scan(boxes: [T.tokenBox], lineCount: 3)], calls: calls))
        guard case .refused(let refusal) = r else { return XCTFail("expected refused, got \(r)") }
        XCTAssertEqual(refusal.reason, .unread)
        XCTAssertEqual(refusal.rounds, 1)
        XCTAssertEqual(verifies, 1, "no second round after a re-read that read nothing")
    }

    // MARK: - The facts handed to decide (Redact.swift:349-350)

    /// Approved bytes reach `decide` with all three gates set, and the box count is the final one,
    /// after a `.fresh` round added a box. The observer is put back to nil.
    func testDecideSeesAllThreeGatesAndTheFinalBoxCount() throws {
        let data = try T.png(try T.canvas())
        let fresh = MaskBox(rect: CGRect(x: 40, y: 120, width: 120, height: 14), reason: .redacted)
        let scans = [Masker.Scan(boxes: [T.tokenBox], lineCount: 3), Masker.Scan(boxes: [fresh], lineCount: 3),
                     Masker.Scan(boxes: [], lineCount: 3)]
        var seen: [RedactFacts] = []
        Redact.decideObserver = { seen.append($0) }
        defer { Redact.decideObserver = nil }
        let calls = T.Calls()
        let r = try Redact.image(data: data, redactor: Redactor(), options: Redact.Options(),
                                 ocr: T.stub(screenshotLike: false, scans: scans, calls: calls))
        guard case .written(let image) = r else { return XCTFail("expected written, got \(r)") }
        XCTAssertEqual(image.reason, .masked)
        XCTAssertEqual(image.rounds, 2)
        XCTAssertEqual(seen.count, 1, "decide is asked once")
        let f = try XCTUnwrap(seen.first)
        XCTAssertTrue(f.roundsSettled && f.verifyClean && f.metadataClean)
        XCTAssertEqual(f.boxCount, 2, "the box Verify found in round 1 is counted")
        XCTAssertEqual(f.boxCount, image.boxes.count)
        XCTAssertEqual(f.anyPassLineCount, 3)
    }

    /// A refusal before the loop (preflight) and one from the loop never reach `decide`.
    func testRefusalsBeforeDecideNeverReachIt() throws {
        var asked = 0
        Redact.decideObserver = { _ in asked += 1 }
        defer { Redact.decideObserver = nil }
        // Preflight: screenshot-like, empty after the retry, not uniform. Refused unread before any
        // round, so the loop never ran.
        let early = try Redact.image(data: try T.png(try T.canvas()), redactor: Redactor(), options: Redact.Options(),
                                     ocr: T.stub(screenshotLike: true, retried: true, scans: [T.none], calls: T.Calls()))
        guard case .refused(let preflight) = early else { return XCTFail("expected refused, got \(early)") }
        XCTAssertEqual(preflight.reason, .unread)
        XCTAssertEqual(preflight.rounds, 0, "refused before the loop")
        // The loop: Verify refuses in round 1. The stub's verifier must actually run, so a refusal
        // that came from preflight instead cannot pass this half.
        let saved = Redact.verifier
        defer { Redact.verifier = saved }
        var verifies = 0
        Redact.verifier = { _, _, _ in verifies += 1; return .undecodable }
        let late = try Redact.image(data: try T.png(try T.canvas()), redactor: Redactor(), options: Redact.Options(),
                                    ocr: T.stub(screenshotLike: false, scans: [T.none], calls: T.Calls()))
        guard case .refused(let loop) = late else { return XCTFail("expected refused, got \(late)") }
        XCTAssertEqual(loop.reason, .verifyFailed)
        XCTAssertEqual(loop.rounds, 1)
        XCTAssertEqual(verifies, 1)
        XCTAssertEqual(asked, 0)
    }
}
