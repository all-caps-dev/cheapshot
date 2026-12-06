// Swift. CHE-67 (CS-43; redact engine plan, P7 and fail-closed rules 19 to 21): Verify reads the
// bytes that will be written, not the in-memory canvas. It decodes them, proves every painted
// rectangle is black in those bytes before any OCR, then re-reads them with the three passes.
//
// Most tests use a scripted `RedactOCR` and synthetic canvases, so they need no Vision. Two tests
// at the end call Vision (marked "live") and belong under the Vision lock.
import XCTest
import ImageIO
import CoreGraphics
import CoreText
import UniformTypeIdentifiers
@testable import CheapshotCore
@testable import CheapshotPortable

final class VerifyTests: XCTestCase {

    // MARK: - Helpers

    static let w = 240, h = 120

    /// White, with a red band across the lower half, so a box can sit on white and on red.
    static func background(width w: Int = VerifyTests.w, height h: Int = VerifyTests.h) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h / 2))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// Three boxes, top-left origin: two on white, one on the red band.
    static let boxes = [MaskBox(rect: CGRect(x: 20, y: 12, width: 80, height: 16), reason: .redacted),
                        MaskBox(rect: CGRect(x: 130, y: 12, width: 60, height: 16), reason: .lowConfidence),
                        MaskBox(rect: CGRect(x: 40, y: 80, width: 120, height: 18), reason: .redacted)]

    /// A scripted OCR. `scan` answers with `boxes` and `lines`, and counts its calls.
    final class Script {
        var calls = 0
        var boxes: [MaskBox] = []
        var lines = 0
        var ocr: RedactOCR {
            RedactOCR(checked: { _, _ in XCTFail("Verify never runs the checked read"); throw Masker.Failure(message: "stub") },
                      scan: { _, _, _ in
                          self.calls += 1
                          return Masker.Scan(boxes: self.boxes, lineCount: self.lines)
                      })
        }
    }

    /// A stub encoder: paints `boxes` (all of them, or all but the last when `dropLast`), then the
    /// real `ImageEncoder.encode`. Nil with a printed reason when HEIC cannot be written here.
    func encode(_ image: CGImage, boxes: [MaskBox], dropLast: Bool = false, as format: ImageFormat,
                quality: Double = RedactDefaults.quality) throws -> Data? {
        let painted = try Masker.paint(image, boxes: dropLast ? Array(boxes.dropLast()) : boxes)
        do {
            return try ImageEncoder.encode(painted, as: format, quality: quality)
        } catch let error where ImageEncoderTests.isHEICSkip(error, format) {
            print("skip heic: \(error)")
            return nil
        }
    }

    func verify(_ bytes: Data, _ format: ImageFormat, painted: [MaskBox], ocr: RedactOCR,
                width: Int = VerifyTests.w, height: Int = VerifyTests.h) throws -> Verify.Result {
        try Verify.encoded(bytes, format: format, width: width, height: height, painted: painted,
                           redactor: Redactor(), minConfidence: RedactDefaults.minConfidence, ocr: ocr)
    }

    /// The facts a masked image would carry past preflight, with Verify's answer as the only
    /// variable gate: what the engine (CHE-68) hands `RedactOutcome.decide`.
    static func outcome(_ result: Verify.Result) -> RedactOutcome {
        let facts = RedactFacts(checkedLineCount: 3, anyPassLineCount: 3, retried: false, screenshotLike: true, blank: false,
                                boxCount: boxes.count, roundsSettled: true, verifyClean: result.isClean, metadataClean: true)
        return RedactOutcome.decide(facts, policy: .redact)
    }

    // MARK: - The pixel proof (no OCR)

    /// M1, M5, T11: bytes from an unpainted canvas with a claimed box are `.unpainted` at once, and
    /// the re-read never runs, so a hit under that rectangle cannot be waved through as covered.
    func testUnpaintedBoxIsVerifyFailedWithoutAnyOCR() throws {
        let script = Script()
        script.boxes = []   // a re-read that would call the page clean
        for format in ImageEncoderTests.writable() {
            guard let bytes = try encode(try Self.background(), boxes: [], as: format) else { continue }
            let result = try verify(bytes, format, painted: [Self.boxes[0]], ocr: script.ocr)
            XCTAssertEqual(result, .unpainted(count: 1), format.rawValue)
            XCTAssertEqual(Self.outcome(result), .refused(.verifyFailed), format.rawValue)
        }
        XCTAssertEqual(script.calls, 0, "the pixel proof runs before any OCR")
    }

    /// The card's acceptance (M5): a stub encoder that drops one box gives `verify_failed`, in
    /// every format this system writes. The same image with every box painted is clean and written,
    /// so the refusal comes from the dropped box alone.
    func testStubEncoderThatDropsABoxIsVerifyFailed() throws {
        let script = Script()
        for format in ImageEncoderTests.writable() {
            guard let honest = try encode(try Self.background(), boxes: Self.boxes, as: format),
                  let dropped = try encode(try Self.background(), boxes: Self.boxes, dropLast: true, as: format) else { continue }
            let before = script.calls
            let bad = try verify(dropped, format, painted: Self.boxes, ocr: script.ocr)
            XCTAssertEqual(bad, .unpainted(count: 1), format.rawValue)
            XCTAssertEqual(Self.outcome(bad), .refused(.verifyFailed), format.rawValue)
            XCTAssertEqual(script.calls, before, "\(format.rawValue): no OCR on bytes that fail the pixel proof")

            let good = try verify(honest, format, painted: Self.boxes, ocr: script.ocr)
            XCTAssertEqual(good, .clean(lineCount: 0), format.rawValue)
            XCTAssertEqual(Self.outcome(good), .written(.masked), format.rawValue)
        }
    }

    /// Black on white and black on red at the lowest quality a caller may ask for: every painted
    /// rectangle passes in every format. Prints the brightest channel found inside each format's
    /// proof area, which is the evidence for `lossyBlackCeiling`.
    func testPaintSurvivesEveryFormatAtLowestQuality() throws {
        let lowest = RedactDefaults.qualityRange.lowerBound
        for format in ImageEncoderTests.writable() {
            guard let bytes = try encode(try Self.background(), boxes: Self.boxes, as: format, quality: lowest) else { continue }
            let decoded = try XCTUnwrap(Verify.decode(bytes, width: Self.w, height: Self.h).image, format.rawValue)
            let worst = Verify.brightest(in: decoded, painted: Self.boxes, format: format)
            print("verify: \(format.rawValue) at quality \(lowest): brightest channel inside paint \(worst), ceiling \(Verify.blackCeiling(for: format))")
            XCTAssertEqual(Verify.unpaintedCount(in: decoded, painted: Self.boxes, format: format), 0, format.rawValue)
        }
    }

    /// T11: a dark grey box (60 of 255) is not paint, in any format.
    func testGreyBoxIsNotBlack() throws {
        for format in ImageEncoderTests.writable() {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: Self.w, height: Self.h, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(try Self.background(), in: CGRect(x: 0, y: 0, width: Self.w, height: Self.h))
            ctx.setFillColor(CGColor(red: 60 / 255, green: 60 / 255, blue: 60 / 255, alpha: 1))
            for b in Self.boxes {
                let r = Masker.painted(b.rect, width: Self.w, height: Self.h)
                ctx.fill(CGRect(x: r.minX, y: CGFloat(Self.h) - r.maxY, width: r.width, height: r.height))
            }
            let grey = try XCTUnwrap(ctx.makeImage())
            guard let bytes = try encode(grey, boxes: [], as: format) else { continue }
            let result = try verify(bytes, format, painted: Self.boxes, ocr: Script().ocr)
            XCTAssertEqual(result, .unpainted(count: Self.boxes.count), format.rawValue)
        }
    }

    /// A painted rectangle must also be opaque: black at alpha 0 hides nothing from an agent that
    /// composites the file on white.
    func testTransparentRectangleIsNotPaint() throws {
        var bytes = [UInt8](repeating: 255, count: Self.w * Self.h * 4)
        let r = Masker.painted(Self.boxes[0].rect, width: Self.w, height: Self.h)
        for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) {
            let i = (y * Self.w + x) * 4
            bytes[i] = 0; bytes[i + 1] = 0; bytes[i + 2] = 0; bytes[i + 3] = 0
        } }
        let image = try ImageEncoderTests.image(rgba: bytes, width: Self.w, height: Self.h)
        for format in [ImageFormat.png, .tiff] {
            guard let data = try encode(image, boxes: [], as: format) else { continue }
            let result = try verify(data, format, painted: [Self.boxes[0]], ocr: Script().ocr)
            XCTAssertEqual(result, .unpainted(count: 1), format.rawValue)
        }
    }

    // MARK: - The re-read

    /// Section 5.1: new risky text outside every painted rectangle comes back as `.fresh`, so the
    /// engine paints it and goes round again.
    func testFreshTextOutsideThePaintedAreaIsReturned() throws {
        let script = Script()
        let outside = MaskBox(rect: CGRect(x: 200, y: 90, width: 30, height: 14), reason: .redacted)
        script.boxes = [outside]
        script.lines = 4
        let bytes = try XCTUnwrap(try encode(try Self.background(), boxes: Self.boxes, as: .png))
        XCTAssertEqual(try verify(bytes, .png, painted: Self.boxes, ocr: script.ocr), .fresh([outside], lineCount: 4))
        XCTAssertEqual(script.calls, 1)
        XCTAssertEqual(Self.outcome(.fresh([outside], lineCount: 4)), .refused(.verifyFailed))
    }

    /// Rule 20: a hit that lies inside a rectangle that passed the pixel proof is covered; one that
    /// sticks out of every rectangle is fresh.
    func testHitUnderAProvenRectangleIsNotFresh() throws {
        let script = Script()
        script.boxes = Self.boxes
        script.lines = 3
        let bytes = try XCTUnwrap(try encode(try Self.background(), boxes: Self.boxes, as: .png))
        XCTAssertEqual(try verify(bytes, .png, painted: Self.boxes, ocr: script.ocr), .clean(lineCount: 3))

        let wider = MaskBox(rect: Self.boxes[0].rect.insetBy(dx: -20, dy: 0), reason: .redacted)
        script.boxes = [wider]
        XCTAssertEqual(try verify(bytes, .png, painted: Self.boxes, ocr: script.ocr), .fresh([wider], lineCount: 3))
    }

    /// Rule 21: the decoded output must have the canvas size and exactly one frame; bytes that do
    /// not decode are refused. None of these reach OCR.
    func testWrongSizeExtraFrameAndGarbageBytes() throws {
        let script = Script()
        let bytes = try XCTUnwrap(try encode(try Self.background(), boxes: Self.boxes, as: .png))
        XCTAssertEqual(try verify(bytes, .png, painted: Self.boxes, ocr: script.ocr, width: Self.w + 1), .wrongSize)
        XCTAssertEqual(try verify(bytes, .png, painted: Self.boxes, ocr: script.ocr, height: Self.h - 1), .wrongSize)

        let frame = try Masker.paint(try Self.background(), boxes: Self.boxes)
        for format in [ImageFormat.gif, .tiff] {
            let data = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, ImageEncoder.typeIdentifier(for: format) as CFString, 2, nil))
            CGImageDestinationAddImage(dest, frame, nil)
            CGImageDestinationAddImage(dest, frame, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            XCTAssertEqual(try verify(data as Data, format, painted: Self.boxes, ocr: script.ocr), .extraFrames, format.rawValue)
        }

        XCTAssertEqual(try verify(Data("not an image".utf8), .png, painted: Self.boxes, ocr: script.ocr), .undecodable)
        XCTAssertEqual(try verify(Data(), .jpeg, painted: Self.boxes, ocr: script.ocr), .undecodable)
        // ImageIO decodes a half PNG as complete, the missing rows left blank; the missing IEND
        // refuses it before the decode.
        XCTAssertEqual(try verify(bytes.prefix(bytes.count / 2), .png, painted: Self.boxes, ocr: script.ocr), .undecodable)
        XCTAssertEqual(script.calls, 0)
        for r in [Verify.Result.wrongSize, .extraFrames, .undecodable, .unpainted(count: 1)] {
            XCTAssertFalse(r.isClean)
            XCTAssertEqual(Self.outcome(r), .refused(.verifyFailed), "\(r)")
        }
    }

    /// Neon review (CHE-67): ImageIO calls cut PNG, JPEG and BMP bytes complete and fills the
    /// missing rows with blank, so with no painted box (or every box in the intact top) the proof
    /// passes and a blank re-read would say clean. The fixed ending refuses them before any OCR.
    func testCutBytesInAFormatWithAFixedEndingAreUndecodable() throws {
        for format in [ImageFormat.png, .jpeg, .bmp] {
            let bytes = try XCTUnwrap(try encode(try Self.background(), boxes: Self.boxes, as: format))
            XCTAssertTrue(Verify.endsWhole(bytes, format: format), format.rawValue)
            for cut in [bytes.count / 2, bytes.count - 1] {
                let script = Script()
                for painted in [[], [Self.boxes[0]]] {
                    XCTAssertEqual(try verify(bytes.prefix(cut), format, painted: painted, ocr: script.ocr), .undecodable,
                                   "\(format.rawValue) cut at \(cut) of \(bytes.count), \(painted.count) boxes")
                }
                XCTAssertEqual(script.calls, 0)
            }
        }
        // Every writable format's whole output passes the check, so it never refuses an honest copy.
        for format in ImageEncoderTests.writable() {
            guard let bytes = try encode(try Self.background(), boxes: Self.boxes, as: format) else { continue }
            XCTAssertTrue(Verify.endsWhole(bytes, format: format), format.rawValue)
        }
    }

    /// Neon review (CHE-67), rule 20: in a lossy format the proof skips a 2 px rim inside the
    /// painted rectangle, so only the inset proof area covers a re-read hit. A hit that reaches
    /// into the rim is fresh; the same hit on PNG, which proves the whole rectangle, is covered.
    /// A lossy proof area skips the rim only where a neighbour pixel could bleed in: a side clipped
    /// to the image edge keeps its full extent, so an edge-flush re-read box can still be covered.
    func testTheLossyInsetSkipsOnlySidesInsideTheImage() {
        let w = 200, h = 100
        let inside = MaskBox(rect: CGRect(x: 20, y: 20, width: 60, height: 20), reason: .redacted)
        let r = Masker.painted(inside.rect, width: w, height: h)
        XCTAssertEqual(Verify.proofArea(inside, width: w, height: h, format: .jpeg), r.insetBy(dx: 2, dy: 2))
        let corner = MaskBox(rect: CGRect(x: -10, y: -10, width: 60, height: 20), reason: .redacted)
        let c = Masker.painted(corner.rect, width: w, height: h)
        XCTAssertEqual(c.minX, 0); XCTAssertEqual(c.minY, 0)
        XCTAssertEqual(Verify.proofArea(corner, width: w, height: h, format: .jpeg),
                       CGRect(x: 0, y: 0, width: c.width - 2, height: c.height - 2))
        let full = MaskBox(rect: CGRect(x: -5, y: 30, width: 300, height: 20), reason: .redacted)
        let f = Masker.painted(full.rect, width: w, height: h)
        XCTAssertEqual(Verify.proofArea(full, width: w, height: h, format: .heic),
                       CGRect(x: 0, y: f.minY + 2, width: CGFloat(w), height: f.height - 4))
        XCTAssertEqual(Verify.proofArea(corner, width: w, height: h, format: .png), c, "lossless: no inset")
    }

    func testOnlyTheProvedAreaCoversAHitInALossyFormat() throws {
        let box = Self.boxes[0]
        let rim = Masker.painted(box.rect, width: Self.w, height: Self.h)
        let hit = MaskBox(rect: rim, reason: .redacted)
        let script = Script()
        script.lines = 3
        script.boxes = [hit]
        let jpeg = try XCTUnwrap(try encode(try Self.background(), boxes: [box], as: .jpeg))
        XCTAssertEqual(try verify(jpeg, .jpeg, painted: [box], ocr: script.ocr), .fresh([hit], lineCount: 3))
        script.boxes = [box]
        XCTAssertEqual(try verify(jpeg, .jpeg, painted: [box], ocr: script.ocr), .clean(lineCount: 3))
        script.boxes = [hit]
        let png = try XCTUnwrap(try encode(try Self.background(), boxes: [box], as: .png))
        XCTAssertEqual(try verify(png, .png, painted: [box], ocr: script.ocr), .clean(lineCount: 3))
    }

    /// A rectangle the padding clips at the image edge is proved over the part inside the image,
    /// and one wholly outside the image has nothing to prove.
    func testClippedAndOffImageRectangles() throws {
        let edge = MaskBox(rect: CGRect(x: Self.w - 10, y: 2, width: 40, height: 14), reason: .redacted)
        let off = MaskBox(rect: CGRect(x: Self.w + 50, y: Self.h + 50, width: 20, height: 10), reason: .redacted)
        for format in ImageEncoderTests.writable() {
            guard let bytes = try encode(try Self.background(), boxes: [edge, off], as: format) else { continue }
            XCTAssertEqual(try verify(bytes, format, painted: [edge, off], ocr: Script().ocr), .clean(lineCount: 0), format.rawValue)
            guard let bare = try encode(try Self.background(), boxes: [off], as: format) else { continue }
            XCTAssertEqual(try verify(bare, format, painted: [edge, off], ocr: Script().ocr), .unpainted(count: 1), format.rawValue)
        }
    }

    /// CHE-152 in the re-read (review finding): when a pass holds a line under the floor, the
    /// floor page is read and its hits come back; when no line is under the floor it is never
    /// read; and without `floorRead` the scan stays `findBoxes`.
    func testScanWithFloorReadReadsTheFloorPageOnlyWhenALineIsUnderTheFloor() throws {
        let image = try Self.background()
        let floor = RedactDefaults.minConfidence
        let faint = RenderedLine(n: 1, text: "zz zzz", bbox: CGRect(x: 30, y: 14, width: 50, height: 12), confidence: 0.1, fenced: false)
        let clear = RenderedLine(n: 1, text: "hello there", bbox: CGRect(x: 30, y: 14, width: 80, height: 12), confidence: 0.95, fenced: false)
        let hit = RenderedLine(n: 2, text: "contact \(Self.fakeMail)", bbox: CGRect(x: 10, y: 60, width: 200, height: 14),
                               confidence: 0.95, fenced: false)
        var floorCalls = 0
        func source(_ layout: RenderedLine) -> Masker.OCRSource {
            Masker.OCRSource(checked: { _, _ in OCR.CheckedLayout(lines: [], retried: false, screenshotLike: true, thin: false) },
                             layout: { _ in [layout] }, plain: { _, _ in [] },
                             bandedLayout: { _ in [] }, bandedPlain: { img, _ in OCRResult(lines: [], width: img.width, height: img.height) },
                             floor: { _, _ in floorCalls += 1; return [hit] },
                             mainFloor: { _, _ in XCTFail("no bands on this image"); return [] })
        }
        let plain = try Masker.scan(in: image, redactor: Redactor(), minConfidence: floor, ocr: source(faint))
        XCTAssertEqual(plain.boxes, try Masker.findBoxes(in: image, redactor: Redactor(), minConfidence: floor,
                                                          textOutput: [], ocr: source(faint)))
        XCTAssertEqual(floorCalls, 0)

        let read = try Masker.scan(in: image, redactor: Redactor(), minConfidence: floor, ocr: source(faint), floorRead: true)
        XCTAssertEqual(floorCalls, 1)
        XCTAssertTrue(read.boxes.contains { $0.reason == .redacted && $0.rect.intersects(hit.bbox) }, "\(read.boxes)")
        XCTAssertFalse(plain.boxes.contains { $0.rect.intersects(hit.bbox) })

        _ = try Masker.scan(in: image, redactor: Redactor(), minConfidence: floor, ocr: source(clear), floorRead: true)
        XCTAssertEqual(floorCalls, 1, "no line under the floor, no floor read")
    }

    // MARK: - Live (Vision)

    static let fakeMail = "jane.doe" + "@example.com"

    /// Black text on white, 2 pixels per point like a Retina screenshot (PipelineTests.textImage).
    static func textImage(_ rows: [String]) throws -> CGImage {
        let scale: CGFloat = 2, w = 1600, rowPt: CGFloat = 50
        let h = Int((CGFloat(rows.count) * rowPt + 40) * scale)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 22 * scale, nil)
        for (i, s) in rows.enumerated() {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.textPosition = CGPoint(x: 60, y: CGFloat(h) - (CGFloat(i) * rowPt + 45) * scale)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    static let rows = ["Deploy log for staging", "contact \(fakeMail) today", "acct 12345678 billing"]

    /// Live: `scan` is `findBoxes` plus a line count, so `findBoxes` is unchanged by the split.
    func testScanCountsLinesAndFindBoxesIsUnchanged() throws {
        let image = try Self.textImage(Self.rows)
        let floor = RedactDefaults.minConfidence
        let scan = try Masker.scan(in: image, redactor: Redactor(), minConfidence: floor)
        XCTAssertEqual(scan.boxes, try Masker.findBoxes(in: image, redactor: Redactor(), minConfidence: floor))
        XCTAssertGreaterThanOrEqual(scan.lineCount, Self.rows.count)
        XCTAssertGreaterThanOrEqual(scan.boxes.count, 2, "the mail and account rows are flagged")
    }

    /// Live: a painted JPEG of a real page verifies clean through the real three passes.
    func testLiveJPEGOfAPaintedFixtureVerifiesClean() throws {
        let image = try Self.textImage(Self.rows)
        let floor = RedactDefaults.minConfidence
        let boxes = try Masker.findBoxes(in: image, redactor: Redactor(), minConfidence: floor)
        XCTAssertFalse(boxes.isEmpty)
        let bytes = try ImageEncoder.encode(try Masker.paint(image, boxes: boxes), as: .jpeg)
        let result = try Verify.encoded(bytes, format: .jpeg, width: image.width, height: image.height, painted: boxes,
                                        redactor: Redactor(), minConfidence: floor)
        guard case .clean(let lines) = result else { return XCTFail("expected clean, got \(result)") }
        XCTAssertGreaterThanOrEqual(lines, 1, "the clean row is still read")
    }
}
