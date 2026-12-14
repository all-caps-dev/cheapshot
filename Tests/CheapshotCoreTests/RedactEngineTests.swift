// Swift. CHE-68 (redact engine plan, P8): the decision and gate logic of `Redact.image`, with the
// OCR stubbed through `RedactOCR` and the raw encoder watched or swapped through
// `ImageEncoder.rawEncoder`. No Vision runs here, so these tests may run outside the Vision lock.
//
// What these pin (fail-closed rules 1 to 9 and 19 to 21, trap T4, mutations M4 to M6):
//   - every outcome, written or refused, goes through encode, the pixel proof and re-read, and the
//     metadata check; the only early return is `RedactOutcome.preflight` (or a thin read), and it
//     only refuses;
//   - the bytes in a written result are the bytes Verify approved, not a second encode;
//   - new risky text after 3 rounds is `unstable_mask`, whatever a 4th re-read would say;
//   - bad input throws and returns no bytes; the confidence floor can only go up.
//
// Fixtures are synthetic canvases drawn here. The fake token is built from parts and is not a
// real credential.
import XCTest
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import CheapshotCore
@testable import CheapshotPortable

final class RedactEngineTests: XCTestCase {

    // MARK: - Fixtures

    static let width = 320, height = 240

    /// A box inside the canvas, where the stub OCR "found" a risky line.
    static let tokenBox = MaskBox(rect: CGRect(x: 40, y: 50, width: 200, height: 20), reason: .redacted)

    static let fakeToken = "ghp_" + "Fake1234Test5678" + "Demo9012Abcd"

    /// A white canvas with grey bars where "text" would be, so it is not uniform (BlankCheck says
    /// no) and the pixels under a box are never black on their own.
    static func canvas(width w: Int = width, height h: Int = height) throws -> CGImage {
        let ctx = try context(w, h)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 1))
        for y in stride(from: 20, to: h - 20, by: 30) {   // CoreGraphics is bottom-left; bars are symmetric enough
            ctx.fill(CGRect(x: 44, y: y, width: w - 88, height: 12))
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// One flat colour everywhere: what BlankCheck calls blank.
    static func uniform(width w: Int = width, height h: Int = height, grey: CGFloat = 1) throws -> CGImage {
        let ctx = try context(w, h)
        ctx.setFillColor(CGColor(red: grey, green: grey, blue: grey, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return try XCTUnwrap(ctx.makeImage())
    }

    static func context(_ w: Int, _ h: Int) throws -> CGContext {
        try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    /// Plain ImageIO bytes of `image` in the container `type`, with optional per-image properties
    /// and extra frames. Fixture sources only: the engine never writes through this.
    static func file(_ images: [CGImage], type: String, _ props: [CFString: Any] = [:]) throws -> Data {
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, images.count, nil))
        for image in images { CGImageDestinationAddImage(dest, image, props as CFDictionary) }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    static func png(_ image: CGImage) throws -> Data { try file([image], type: UTType.png.identifier) }

    /// A 64x48 lossless WebP, white with one blue bar (made with `cwebp -lossless -exact`). ImageIO
    /// reads WebP and cannot write it, so the fixture is these bytes. Vision refuses images 2 px or
    /// smaller on a side, so a 1x1 file would only test the OCR failure path.
    static let webP = Data(base64Encoded: "UklGRjAAAABXRUJQVlA4TCQAAAAvP8ALAA/ws//T/F/zf/7jAYYCmKF/6AuA7RvR/wlQPoAnvBU=")!

    /// One image's pixels as 8-bit sRGB RGBA, top row first, for the pixel assertions here and in
    /// RedactImageTests. Boxes are top-left origin, like the buffer.
    struct Pixels {
        let rgba: [UInt8]
        let width: Int, height: Int

        init(_ image: CGImage) throws {
            rgba = try ImageEncoderTests.rgba(image)
            width = image.width; height = image.height
        }

        /// The worst pixels in `rect` (clipped to the image): the brightest channel, the lowest
        /// alpha, and the share of pixels whose brightest channel is at or under `dark`.
        struct Worst { var brightest: UInt8 = 0, minAlpha: UInt8 = 255, darkShare: Double = 0 }

        func worst(in rect: CGRect, dark: UInt8 = 48) -> Worst {
            let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
            guard !r.isNull, r.width > 0, r.height > 0 else { return Worst() }
            var w = Worst()
            var darkCount = 0, total = 0
            for y in Int(r.minY)..<Int(r.maxY) {
                for x in Int(r.minX)..<Int(r.maxX) {
                    let i = (y * width + x) * 4
                    let top = max(rgba[i], rgba[i + 1], rgba[i + 2])
                    w.brightest = max(w.brightest, top)
                    w.minAlpha = min(w.minAlpha, rgba[i + 3])
                    if top <= dark { darkCount += 1 }
                    total += 1
                }
            }
            w.darkShare = Double(darkCount) / Double(total)
            return w
        }
    }

    /// Calls into each seam, so a test can prove which gates ran and how often.
    final class Calls {
        var checked = 0, scan = 0, raw = 0, fast = 0
        /// Every floor any OCR call was handed, and the checked read's and the fast read's alone.
        var floors: [Float] = [], checkedFloors: [Float] = [], fastFloors: [Float] = []
        /// The image the checked read was handed: what the engine decoded, after flattening.
        var firstImage: CGImage?
        /// The decoded image each re-read (scan after the first) was handed.
        var reread: [CGImage] = []
        var verifyScans: Int { max(0, scan - 1) }
    }

    /// Stub OCR. `checked` lines, `screenshotLike`, `retried` and `thin` describe the first checked
    /// read; `scans[0]` is the first scan, `scans[1...]` the re-reads of the encoded bytes, and the
    /// last entry repeats when there are more calls than entries. `fast` is how many lines the fast
    /// recognizer returns (`.some(nil)`: the probe failed): the first ones sit exactly on the
    /// checked lines (accounted for), any more on the right of the canvas where no checked line
    /// is (unaccounted). By default it returns exactly the checked lines, so the unaccounted-line
    /// paint does not fire. `fastLines` replaces all of that with given lines.
    static func stub(checkedLines: [RenderedLine] = [], screenshotLike: Bool, retried: Bool = false, thin: Bool = false,
                     scans: [Masker.Scan], fast: Int?? = .none, fastLines: [OCRLine]? = nil, calls: Calls) -> RedactOCR {
        RedactOCR(checked: { image, floor in
                      calls.checked += 1; calls.floors.append(floor); calls.checkedFloors.append(floor); calls.firstImage = image
                      return OCR.CheckedLayout(lines: checkedLines, retried: retried, screenshotLike: screenshotLike, thin: thin)
                  },
                  scan: { image, _, floor in
                      defer { calls.scan += 1 }
                      calls.floors.append(floor)
                      if calls.scan > 0 { calls.reread.append(image) }
                      return scans[min(calls.scan, scans.count - 1)]
                  },
                  fast: { _, floor in
                      calls.fast += 1; calls.floors.append(floor); calls.fastFloors.append(floor)
                      if let fastLines { return fastLines }
                      guard let n = fast ?? checkedLines.count else { return nil }
                      return (0..<n).map { i in
                          i < checkedLines.count
                              ? OCRLine(text: checkedLines[i].text, bbox: checkedLines[i].bbox, confidence: 1)
                              : OCRLine(text: "fast \(i)", bbox: CGRect(x: 250, y: 10 + 11 * i, width: 60, height: 8), confidence: 1)
                      }
                  })
    }

    /// One recognized line at `rect`, for the checked read.
    static func line(_ text: String, _ rect: CGRect, confidence: Float = 0.9) -> RenderedLine {
        RenderedLine(n: 1, text: text, bbox: rect, confidence: confidence, fenced: false)
    }

    static let none = Masker.Scan(boxes: [], lineCount: 0)

    /// Runs the engine with the raw encoder counted (and optionally replaced), always restoring it.
    func run(_ data: Data, options: Redact.Options = Redact.Options(), ocr: RedactOCR, calls: Calls,
             limits: Redact.Limits = .standard,
             raw: ((CGImage, ImageFormat, Double) throws -> Data)? = nil) throws -> Redact.Result {
        let saved = ImageEncoder.rawEncoder
        defer { ImageEncoder.rawEncoder = saved }
        let inner = raw ?? ImageEncoder.rawEncode
        ImageEncoder.rawEncoder = { image, format, quality in calls.raw += 1; return try inner(image, format, quality) }
        return try Redact.image(data: data, redactor: Redactor(), options: options, ocr: ocr, limits: limits)
    }

    func written(_ r: Redact.Result, file: StaticString = #filePath, line: UInt = #line) throws -> Redact.Image {
        guard case .written(let image) = r else {
            XCTFail("expected written, got \(r)", file: file, line: line)
            throw XCTSkip("not written")
        }
        return image
    }

    func refusal(_ r: Redact.Result, file: StaticString = #filePath, line: UInt = #line) -> Redact.Refusal? {
        guard case .refused(let refusal) = r else { XCTFail("expected refused, got \(r)", file: file, line: line); return nil }
        return refusal
    }

    static func rgba(_ image: CGImage) throws -> [UInt8] { try ImageEncoderTests.rgba(image) }

    static func decode(_ data: Data) throws -> CGImage {
        try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil)), 0, nil))
    }

    static func type(_ data: Data) -> String? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType).map { $0 as String }
    }

    // MARK: - Unread (M6) and preflight (rule 2)

    /// Screenshot-like, the checked read empty after its retry, the scan empty, and not uniform:
    /// `unread`, with no encode at all and no bytes in the result.
    func testEmptyThenEmptyOnScreenshotLikeIsUnreadAndReturnsNoBytes() throws {
        let calls = Calls()
        let r = try run(try Self.png(try Self.canvas()),
                        ocr: Self.stub(screenshotLike: true, retried: true, scans: [Self.none], calls: calls), calls: calls)
        let refused = try XCTUnwrap(refusal(r))
        XCTAssertEqual(refused.reason, .unread)
        XCTAssertTrue(refused.retried)
        XCTAssertTrue(refused.screenshotLike)
        XCTAssertEqual(refused.rounds, 0)
        XCTAssertEqual(calls.raw, 0, "nothing may be encoded for an unread screenshot")
        XCTAssertEqual(calls.verifyScans, 0)
    }

    /// Q1 through the engine: a photo where no pass saw text is refused before any encode under
    /// `.refuse`, and written (after every gate) under `.write`.
    func testNoTextFollowsThePolicy() throws {
        let data = try Self.png(try Self.canvas())
        var refuse = Redact.Options()
        refuse.policy = RedactPolicy(noText: .refuse, blankScreenshot: .write)
        let calls = Calls()
        let r = try run(data, options: refuse, ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls), calls: calls)
        XCTAssertEqual(refusal(r)?.reason, .noText)
        XCTAssertEqual(calls.raw, 0)

        let calls2 = Calls()
        let image = try written(try run(data, ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls2), calls: calls2))
        XCTAssertEqual(image.reason, .noText)
        XCTAssertEqual(calls2.raw, 1)
        XCTAssertEqual(calls2.verifyScans, 1)
    }

    // MARK: - Every outcome goes through every gate (T4, rules 1 and 5)

    /// TIFF output: a container with no scrubber, where a GPS block a raw encoder adds stays in
    /// the bytes, so only the allowlist check can refuse it (PNG and JPEG would scrub it away).
    static var tiffOutput: Redact.Options {
        var o = Redact.Options()
        o.output = .fixed(.tiff)
        return o
    }

    /// A raw encoder that adds GPS to what it writes (mutation M7's shape).
    static let gpsEncoder: (CGImage, ImageFormat, Double) throws -> Data = { image, format, _ in
        try file([image], type: ImageEncoder.typeIdentifier(for: format),
                 [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.75, kCGImagePropertyGPSLatitudeRef: "N"]])
    }

    /// A photo with no text, and an encoder whose bytes carry GPS: the metadata check refuses it.
    /// The no-text path must not skip that check (trap T4).
    func testNoTextPhotoWithDirtyMetadataIsRefused() throws {
        let calls = Calls()
        let r = try run(try Self.png(try Self.canvas()), options: Self.tiffOutput,
                        ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls),
                        calls: calls, raw: Self.gpsEncoder)
        XCTAssertEqual(refusal(r)?.reason, .metadataCheckFailed)
        XCTAssertEqual(calls.raw, 1)
    }

    /// A blank screenshot is written only after one encode and one re-read of those bytes, like
    /// every other outcome. Counters on both seams.
    func testBlankImageStillRunsVerifyAndMetadataCheck() throws {
        let calls = Calls()
        let image = try written(try run(try Self.png(try Self.uniform()),
                                        ocr: Self.stub(screenshotLike: true, retried: true, scans: [Self.none], calls: calls), calls: calls))
        XCTAssertEqual(image.reason, .blank)
        XCTAssertEqual(calls.raw, 1, "encoder (and its metadata check) ran once")
        XCTAssertEqual(calls.verifyScans, 1, "Verify re-read the encoded bytes once")
        XCTAssertEqual(image.rounds, 1)
    }

    /// The same for all four written reasons, and the dirty-metadata refusal for all four: no
    /// reason has a way around the gates.
    func testEveryWrittenReasonRunsEveryGate() throws {
        let canvas = try Self.png(try Self.canvas())
        let clean = Self.line("Settings General", CGRect(x: 44, y: 20, width: 200, height: 12))
        let cases: [(WrittenReason, Data, () -> (lines: [RenderedLine], shot: Bool, scans: [Masker.Scan]))] = [
            (.masked, canvas, { ([clean], true, [Masker.Scan(boxes: [Self.tokenBox], lineCount: 2), Masker.Scan(boxes: [], lineCount: 1)]) }),
            (.noMatches, canvas, { ([clean], true, [Masker.Scan(boxes: [], lineCount: 1)]) }),
            (.noText, canvas, { ([], false, [Self.none]) }),
            (.blank, try Self.png(try Self.uniform()), { ([], true, [Self.none]) }),
        ]
        for (reason, data, setup) in cases {
            let s = setup()
            let calls = Calls()
            let image = try written(try run(data, ocr: Self.stub(checkedLines: s.lines, screenshotLike: s.shot, scans: s.scans, calls: calls), calls: calls))
            XCTAssertEqual(image.reason, reason)
            XCTAssertEqual(calls.raw, 1, "\(reason)")
            XCTAssertEqual(calls.verifyScans, 1, "\(reason)")

            let dirty = Calls()
            let r = try run(data, options: Self.tiffOutput,
                            ocr: Self.stub(checkedLines: s.lines, screenshotLike: s.shot, scans: s.scans, calls: dirty), calls: dirty,
                            raw: Self.gpsEncoder)
            XCTAssertEqual(refusal(r)?.reason, .metadataCheckFailed, "\(reason)")
        }
    }

    /// A photo whose first scan came back empty (a cold Vision start) but whose re-read of the
    /// encoded bytes sees a risky line: the engine paints it and goes round again, so the result
    /// is `masked` with that box black in the output, never `no_text` (the Q1 guard).
    func testColdFirstRoundIsCaughtByTheReRead() throws {
        let calls = Calls()
        let scans = [Self.none, Masker.Scan(boxes: [Self.tokenBox], lineCount: 1), Masker.Scan(boxes: [], lineCount: 1)]
        let image = try written(try run(try Self.png(try Self.canvas()), ocr: Self.stub(screenshotLike: false, scans: scans, calls: calls), calls: calls))
        XCTAssertEqual(image.reason, .masked)
        XCTAssertEqual(image.boxes, [Self.tokenBox])
        XCTAssertEqual(image.rounds, 2)
        let decoded = try Self.decode(image.data)
        XCTAssertEqual(Verify.unpaintedCount(in: decoded, painted: [Self.tokenBox], format: .png), 0, "the box is black in the bytes")
    }

    /// The re-read keeps finding new risky text: after 3 rounds, `unstable_mask`, no bytes.
    func testMaskThatNeverSettlesIsUnstable() throws {
        let calls = Calls()
        // Every re-read returns a new, separate box lower down the canvas.
        var scans = [Masker.Scan(boxes: [Self.tokenBox], lineCount: 3)]
        for i in 1...6 { scans.append(Masker.Scan(boxes: [MaskBox(rect: CGRect(x: 40, y: 50 + 30 * i, width: 200, height: 12), reason: .redacted)], lineCount: 3)) }
        let r = try run(try Self.png(try Self.canvas()), ocr: Self.stub(screenshotLike: true, scans: scans, calls: calls), calls: calls)
        let refused = try XCTUnwrap(refusal(r))
        XCTAssertEqual(refused.reason, .unstableMask)
        XCTAssertEqual(refused.rounds, Redact.maxRounds)
        XCTAssertEqual(calls.raw, 3)
        XCTAssertEqual(calls.verifyScans, 3)
    }

    /// New text on re-reads 1 to 3 and a clean 4th re-read: still `unstable_mask`. A 4th round
    /// never runs, so it can never be the round that writes.
    func testCleanOnlyOnAFourthReReadIsStillUnstable() throws {
        let calls = Calls()
        var scans = [Masker.Scan(boxes: [Self.tokenBox], lineCount: 3)]
        for i in 1...3 { scans.append(Masker.Scan(boxes: [MaskBox(rect: CGRect(x: 40, y: 50 + 30 * i, width: 200, height: 12), reason: .redacted)], lineCount: 3)) }
        scans.append(Masker.Scan(boxes: [], lineCount: 3))
        let r = try run(try Self.png(try Self.canvas()), ocr: Self.stub(screenshotLike: true, scans: scans, calls: calls), calls: calls)
        XCTAssertEqual(refusal(r)?.reason, .unstableMask)
        XCTAssertEqual(calls.raw, Redact.maxRounds)
        XCTAssertEqual(calls.verifyScans, Redact.maxRounds)
    }

    /// An encoder that writes the unpainted picture while the engine believes the box was
    /// painted (M5): Verify's pixel proof refuses it, before any re-read. The engine's own
    /// encoder call is swapped for a clean, sealed encode of the source, so the encoder's exits
    /// (which would catch a raw encoder doing this) pass and only Verify stands in the way.
    func testEngineRefusesWhenEncodedBytesShowAnUnpaintedBox() throws {
        let source = try Self.canvas()
        let savedEncoder = Redact.encoder
        defer { Redact.encoder = savedEncoder }
        Redact.encoder = { _, f, q in try ImageEncoder.encode(source, as: f, quality: q) }
        for format in [ImageFormat.png, .jpeg] {
            let calls = Calls()
            var options = Redact.Options()
            options.output = .fixed(format)
            let r = try run(try Self.png(source), options: options,
                            ocr: Self.stub(screenshotLike: true, scans: [Masker.Scan(boxes: [Self.tokenBox], lineCount: 3)], calls: calls),
                            calls: calls)
            XCTAssertEqual(refusal(r)?.reason, .verifyFailed, "\(format)")
            XCTAssertEqual(calls.verifyScans, 0, "\(format): no re-read of bytes whose paint was not proven")
        }
    }

    // MARK: - The written bytes (rule 3)

    /// The bytes handed back are the bytes Verify re-read: one encode per round, and the result
    /// decodes to exactly the picture the re-read saw. The raw encoder here changes its JPEG
    /// quality on every call, so a second encode after Verify would give other pixels. (The
    /// engine's encoder call is the seam: a raw encoder that changes quality fails the JPEG exit.)
    func testWrittenBytesAreTheBytesVerifyRead() throws {
        let calls = Calls()
        var n = 0.0
        var options = Redact.Options()
        options.output = .fixed(.jpeg)
        let scans = [Masker.Scan(boxes: [Self.tokenBox], lineCount: 3), Masker.Scan(boxes: [], lineCount: 2)]
        let clean = [Self.line("Settings", CGRect(x: 44, y: 140, width: 100, height: 12))]
        let savedEncoder = Redact.encoder
        defer { Redact.encoder = savedEncoder }
        Redact.encoder = { canvas, format, _ in n += 1; return try ImageEncoder.encode(canvas, as: format, quality: min(1.0, 0.9 + 0.05 * n)) }
        let image = try written(try run(try Self.png(try Self.canvas()), options: options,
                                        ocr: Self.stub(checkedLines: clean, screenshotLike: true, scans: scans, calls: calls), calls: calls))
        XCTAssertEqual(Int(n), image.rounds, "one encode per round, none after Verify")
        XCTAssertEqual(calls.raw, image.rounds, "one raw encode per round")
        XCTAssertEqual(image.rounds, 1)
        let seen = try XCTUnwrap(calls.reread.first)
        XCTAssertEqual(try Self.rgba(try Self.decode(image.data)), try Self.rgba(seen), "written bytes are the verified bytes")
        XCTAssertEqual(Self.type(image.data), UTType.jpeg.identifier)
    }

    // MARK: - One quality, one floor, every box

    /// Runs `body` with `Redact.verifier` wrapped so every Verify call is recorded.
    func recordingVerify(_ body: () throws -> Void) rethrows -> [Redact.VerifyCall] {
        var seen: [Redact.VerifyCall] = []
        let saved = Redact.verifier
        defer { Redact.verifier = saved }
        Redact.verifier = { call, redactor, ocr in seen.append(call); return try saved(call, redactor, ocr) }
        try body()
        return seen
    }

    /// The requested quality is clamped once, and that exact value reaches the encoder.
    /// Out-of-range, NaN and in-range asks.
    func testOneClampedQualityReachesTheEncoder() throws {
        let data = try Self.png(try Self.canvas())
        let scans = [Masker.Scan(boxes: [Self.tokenBox], lineCount: 3), Masker.Scan(boxes: [], lineCount: 2)]
        for asked in [0.1, 0.69, 0.75, 0.85, 1.5, .nan] {
            var options = Redact.Options()
            options.output = .fixed(.jpeg)
            options.quality = asked
            let calls = Calls()
            var encoded: [Double] = [], asked2: [Double] = []
            // The engine's own encoder call, recorded: ImageEncoder.encode clamps again inside, so
            // the raw encoder alone could not tell an unclamped argument from a clamped one.
            let savedEncoder = Redact.encoder
            defer { Redact.encoder = savedEncoder }
            Redact.encoder = { canvas, format, q in asked2.append(q); return try savedEncoder(canvas, format, q) }
            _ = try run(data, options: options, ocr: Self.stub(screenshotLike: true, scans: scans, calls: calls), calls: calls,
                        raw: { canvas, format, q in encoded.append(q); return try ImageEncoder.rawEncode(canvas, as: format, quality: q) })
            let expected = ImageEncoder.clamped(asked)
            XCTAssertTrue(RedactDefaults.qualityRange.contains(expected))
            XCTAssertEqual(asked2, [expected], "asked \(asked): the engine handed the encoder another value")
            XCTAssertEqual(encoded, [expected], "asked \(asked)")
        }
    }

    /// Every Verify call is handed every box painted so far (boxes from later rounds added, none
    /// dropped) and the paint floor, the next Float above the checked floor.
    func testVerifyIsHandedEveryPaintedBoxAndThePaintFloor() throws {
        let data = try Self.png(try Self.canvas())
        let second = MaskBox(rect: CGRect(x: 40, y: 140, width: 200, height: 12), reason: .redacted)
        let scans = [Masker.Scan(boxes: [Self.tokenBox], lineCount: 5),
                     Masker.Scan(boxes: [second], lineCount: 5), Masker.Scan(boxes: [], lineCount: 5)]
        let calls = Calls()
        let verified = try recordingVerify {
            _ = try written(try run(data, ocr: Self.stub(screenshotLike: true, scans: scans, calls: calls), calls: calls))
        }
        XCTAssertEqual(verified.map(\.painted), [[Self.tokenBox], [Self.tokenBox, second]])
        let paintFloor = RedactDefaults.minConfidence.nextUp
        XCTAssertEqual(verified.map(\.minConfidence), [paintFloor, paintFloor])
    }

    /// Every case of `Verify.Result` maps to one loop step: `.clean` writes, `.fresh` goes round
    /// again, and everything else refuses as verify_failed. The switch in `caseName` has no
    /// default, so a case added to Verify later stops this test compiling until it is listed here,
    /// and the count below fails until it has a sample.
    func testEveryVerifyResultIsMapped() {
        func caseName(_ r: Verify.Result) -> String {
            switch r {
            case .clean: return "clean"
            case .fresh: return "fresh"
            case .unpainted: return "unpainted"
            case .undecodable: return "undecodable"
            case .wrongSize: return "wrongSize"
            case .extraFrames: return "extraFrames"
            }
        }
        let samples: [(Verify.Result, Redact.RoundStep)] = [
            (.clean(lineCount: 4), .approve(lineCount: 4)),
            (.fresh([Self.tokenBox], lineCount: 2), .again([Self.tokenBox], lineCount: 2)),
            (.unpainted(count: 1), .verifyFailed),
            (.undecodable, .verifyFailed),
            (.wrongSize, .verifyFailed),
            (.extraFrames, .verifyFailed),
        ]
        XCTAssertEqual(Set(samples.map { caseName($0.0) }).count, 6, "one sample per Verify.Result case")
        for (verdict, expected) in samples {
            XCTAssertEqual(Redact.step(for: verdict), expected, caseName(verdict))
        }
    }

    /// The refusing cases reach the result through the whole engine: Verify swapped for one that
    /// answers each case, on a canvas with one box. All are verify_failed, after one round.
    func testEveryVerifyRefusalReachesTheResult() throws {
        let data = try Self.png(try Self.canvas())
        let cases: [Verify.Result] = [.unpainted(count: 1), .undecodable, .wrongSize, .extraFrames]
        let saved = Redact.verifier
        defer { Redact.verifier = saved }
        for verdict in cases {
            Redact.verifier = { _, _, _ in verdict }
            let calls = Calls()
            let r = try run(data, ocr: Self.stub(screenshotLike: true, scans: [Masker.Scan(boxes: [Self.tokenBox], lineCount: 3)], calls: calls), calls: calls)
            let refused = try XCTUnwrap(refusal(r), "\(verdict)")
            XCTAssertEqual(refused.reason, .verifyFailed, "\(verdict)")
            XCTAssertEqual(refused.rounds, 1, "\(verdict)")
        }
    }

    // MARK: - Thin reads and the fast recognizer's second look

    /// A checked read that leaves the fast probe's text unread (`checked.thin`, OCR's own
    /// place-based measure) is `unread` before anything is encoded, and so is a fast recognizer
    /// that failed (nil): it cannot vouch for the read. The same reads, not thin, are written.
    func testThinCheckedReadOrFailedFastProbeIsUnread() throws {
        let data = try Self.png(try Self.canvas())
        let lines = [Self.line("Settings General", CGRect(x: 44, y: 20, width: 200, height: 12))]
        let scans = [Masker.Scan(boxes: [], lineCount: 1)]

        let thin = Calls()
        let r = try run(data, ocr: Self.stub(checkedLines: lines, screenshotLike: true, thin: true, scans: scans, calls: thin), calls: thin)
        let refused = try XCTUnwrap(refusal(r))
        XCTAssertEqual(refused.reason, .unread)
        XCTAssertEqual(refused.rounds, 0)
        XCTAssertEqual(thin.raw, 0, "nothing encoded for a thin read")

        for shot in [true, false] {
            let failed = Calls()
            let r2 = try run(data, ocr: Self.stub(checkedLines: lines, screenshotLike: shot, scans: scans, fast: .some(nil), calls: failed), calls: failed)
            XCTAssertEqual(refusal(r2)?.reason, .unread, "screenshot-like \(shot)")
            XCTAssertEqual(failed.raw, 0)
            XCTAssertEqual(failed.fast, 1)
        }

        let ok = Calls()
        XCTAssertEqual(try written(try run(data, ocr: Self.stub(checkedLines: lines, screenshotLike: true, scans: scans, calls: ok), calls: ok)).reason,
                       .noMatches)
    }

    /// A fast-recognizer line whose box no checked line reads is a line the accurate read missed.
    /// It is painted as low confidence, so it goes through the same encode, pixel proof and
    /// re-read as any box (the sparse-screen leak: two of three lines read, the token row missing).
    func testUnaccountedFastLineIsPainted() throws {
        let top = Self.line("index deploy gateway", CGRect(x: 40, y: 20, width: 200, height: 12))
        let bottom = Self.line("release queue", CGRect(x: 40, y: 90, width: 200, height: 12))
        let missed = OCRLine(text: "export GITHUB TOKEN", bbox: Self.tokenBox.rect, confidence: 1)
        let fast = [OCRLine(text: top.text, bbox: top.bbox, confidence: 1), missed, OCRLine(text: bottom.text, bbox: bottom.bbox, confidence: 1)]
        let calls = Calls()
        let image = try written(try run(try Self.png(try Self.canvas()),
                                        ocr: Self.stub(checkedLines: [top, bottom], screenshotLike: true,
                                                       scans: [Masker.Scan(boxes: [], lineCount: 2)], fastLines: fast, calls: calls), calls: calls))
        XCTAssertEqual(image.reason, .masked)
        XCTAssertEqual(image.boxes, [MaskBox(rect: Self.tokenBox.rect, reason: .lowConfidence)])
        let out = try Pixels(try Self.decode(image.data))
        XCTAssertEqual(out.worst(in: Self.tokenBox.rect).brightest, 0, "the missed line is black in the copy")
    }

    /// Fast fragments that lie inside a checked line are accounted for (the fast pass splits one
    /// line in two), and a fast line with no letter or digit (a photo the probe reads as "*")
    /// holds nothing a rule could match: neither is painted.
    func testAccountedAndSymbolOnlyFastLinesAreNotPainted() throws {
        let whole = Self.line("let total = price * 42", CGRect(x: 40, y: 50, width: 240, height: 14))
        let fragments = [OCRLine(text: "let total", bbox: CGRect(x: 41, y: 51, width: 90, height: 12), confidence: 1),
                         OCRLine(text: "price * 42", bbox: CGRect(x: 150, y: 51, width: 120, height: 12), confidence: 1)]
        let calls = Calls()
        let image = try written(try run(try Self.png(try Self.canvas()),
                                        ocr: Self.stub(checkedLines: [whole], screenshotLike: true,
                                                       scans: [Masker.Scan(boxes: [], lineCount: 1)], fastLines: fragments, calls: calls), calls: calls))
        XCTAssertEqual(image.reason, .noMatches)
        XCTAssertEqual(image.boxes, [])

        let calls2 = Calls()
        let star = [OCRLine(text: "*", bbox: CGRect(x: 100, y: 100, width: 10, height: 10), confidence: 1)]
        let photo = try written(try run(try Self.png(try Self.canvas()),
                                        ocr: Self.stub(screenshotLike: false, scans: [Self.none], fastLines: star, calls: calls2), calls: calls2))
        XCTAssertEqual(photo.reason, .noText)
        XCTAssertEqual(photo.boxes, [])
    }

    /// The fast lines never open #29's gate: a screenshot whose checked read is empty is still
    /// `unread`, even when the fast probe saw lines (and one of them matches a rule).
    func testFastLinesDoNotOpenTheEmptyReadGate() throws {
        let fast = [OCRLine(text: "index deploy", bbox: CGRect(x: 40, y: 20, width: 200, height: 12), confidence: 1),
                    OCRLine(text: "token " + Self.fakeToken, bbox: Self.tokenBox.rect, confidence: 1)]
        let calls = Calls()
        let r = try run(try Self.png(try Self.canvas()),
                        ocr: Self.stub(screenshotLike: true, retried: true, scans: [Self.none], fastLines: fast, calls: calls), calls: calls)
        XCTAssertEqual(refusal(r)?.reason, .unread)
        XCTAssertEqual(calls.raw, 0)
    }

    /// Same gate for a retried read that is not screenshot-like (row 1 keys on `retried` too,
    /// CHE-214): a photo the accurate read left empty twice, where the fast probe saw a few lines
    /// (too few to be thin), is unread. Boxes from the fast read alone must not make it a copy.
    func testFastLinesDoNotOpenTheEmptyReadGateOnARetriedPhoto() throws {
        let fast = [OCRLine(text: "index deploy", bbox: CGRect(x: 40, y: 20, width: 200, height: 12), confidence: 1),
                    OCRLine(text: "token " + Self.fakeToken, bbox: Self.tokenBox.rect, confidence: 1)]
        let calls = Calls()
        let r = try run(try Self.png(try Self.canvas()),
                        ocr: Self.stub(screenshotLike: false, retried: true, scans: [Self.none], fastLines: fast, calls: calls), calls: calls)
        XCTAssertEqual(refusal(r)?.reason, .unread)
        XCTAssertEqual(calls.raw, 0)
    }

    /// Once a scan box has opened the gate, the fast lines are merged even when the checked read
    /// is empty: a retried screenshot whose first scan painted one unsure line is written, so a
    /// token only the fast read saw must be painted too, not dropped with the skipped merge.
    func testFastLinesAreMergedOnceAScanBoxOpensTheEmptyReadGate() throws {
        let unsure = MaskBox(rect: CGRect(x: 40, y: 20, width: 200, height: 12), reason: .lowConfidence)
        let tokenRect = CGRect(x: 40, y: 150, width: 200, height: 14)
        let fast = [OCRLine(text: "token " + Self.fakeToken, bbox: tokenRect, confidence: 1)]
        let calls = Calls()
        let image = try written(try run(try Self.png(try Self.canvas()),
                                        ocr: Self.stub(screenshotLike: true, retried: true,
                                                       scans: [Masker.Scan(boxes: [unsure], lineCount: 2), Masker.Scan(boxes: [], lineCount: 2)],
                                                       fastLines: fast, calls: calls), calls: calls))
        XCTAssertEqual(image.reason, .masked)
        XCTAssertTrue(image.boxes.contains(unsure))
        XCTAssertTrue(image.boxes.contains { $0.rect == tokenRect }, "the fast-read token is painted")
        let out = try Pixels(try Self.decode(image.data))
        XCTAssertEqual(out.worst(in: tokenRect).brightest, 0, "the token row is black in the copy")
    }

    /// The fast recognizer's own text goes through the rules too. A token the accurate read
    /// garbled (here, into plain words) but the fast read kept is painted.
    func testRuleMatchInTheFastReadIsPainted() throws {
        let garbled = Self.line("export GITHUB TOKEN dhp Fake12341est", Self.tokenBox.rect)
        let fast = [OCRLine(text: "token " + Self.fakeToken, bbox: Self.tokenBox.rect, confidence: 1)]
        let calls = Calls()
        let image = try written(try run(try Self.png(try Self.canvas()),
                                        ocr: Self.stub(checkedLines: [garbled], screenshotLike: true,
                                                       scans: [Masker.Scan(boxes: [], lineCount: 1)], fastLines: fast, calls: calls), calls: calls))
        XCTAssertEqual(image.reason, .masked)
        XCTAssertEqual(image.boxes, [MaskBox(rect: Self.tokenBox.rect, reason: .redacted)])
    }

    // MARK: - Transparency and blank copies

    /// A transparent RGBA source: three bars of opaque near-black on alpha 0.
    static func transparent(width w: Int = width, height h: Int = height) throws -> CGImage {
        let ctx = try context(w, h)   // starts fully transparent
        ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1))
        for y in stride(from: 30, to: h - 30, by: 40) { ctx.fill(CGRect(x: 40, y: y, width: w - 80, height: 14)) }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// Alpha is flattened onto opaque white before OCR, BlankCheck, paint and encode. The checked
    /// read sees white where the source was transparent, and every output, HEIC included (no
    /// auxiliary alpha item), is opaque everywhere.
    func testTransparencyIsFlattenedOntoWhite() throws {
        let source = try Self.png(try Self.transparent())
        for format in ImageFormat.allCases where ImageEncoder.canWrite(format) {
            var options = Redact.Options()
            options.output = .fixed(format)
            let calls = Calls()
            let image = try written(try run(source, options: options, ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls), calls: calls))
            let seen = try Pixels(try XCTUnwrap(calls.firstImage))
            XCTAssertEqual(Array(seen.rgba[0..<4]), [255, 255, 255, 255], "\(format): OCR saw the transparent corner as white")
            XCTAssertEqual(seen.worst(in: CGRect(x: 0, y: 0, width: seen.width, height: seen.height)).minAlpha, 255)
            let out = try Pixels(try Self.decode(image.data))
            XCTAssertEqual(out.worst(in: CGRect(x: 0, y: 0, width: out.width, height: out.height)).minAlpha, 255, "\(format): output not opaque")
            XCTAssertGreaterThan(Int(out.rgba[0]), 240, "\(format): transparent corner is not white in the output")
        }
    }

    /// A blank copy is written as one flat colour (the first pixel's), so a pattern under
    /// BlankCheck's tolerance (text one level off white) is not carried into the copy.
    func testBlankCopyIsOneFlatColour() throws {
        var rgba = [UInt8](repeating: 255, count: 480 * 360 * 4)
        for y in 100..<120 { for x in 50..<400 { let i = (y * 480 + x) * 4; rgba[i] = 254; rgba[i + 1] = 254; rgba[i + 2] = 253 } }
        let faint = try ImageEncoderTests.image(rgba: rgba, width: 480, height: 360)
        let calls = Calls()
        let image = try written(try run(try Self.png(faint), ocr: Self.stub(screenshotLike: true, retried: true, scans: [Self.none], calls: calls), calls: calls))
        XCTAssertEqual(image.reason, .blank)
        let out = try Self.rgba(try Self.decode(image.data))
        XCTAssertEqual(Set(stride(from: 0, to: out.count, by: 4).map { Array(out[$0..<($0 + 4)]) }).count, 1, "one flat colour")
    }

    // MARK: - The floor (M4, rule 6)

    /// A line whose confidence equals the floor (Vision reports 0.3, 0.5 and 1.0, and 0.3 is the
    /// floor) is painted as low confidence at the engine's paint floor; just above it is not.
    func testLineAtTheFloorIsPaintedAsLowConfidence() {
        let rect = CGRect(x: 10, y: 10, width: 100, height: 12)
        let floor = Redact.clampedFloor(RedactDefaults.minConfidence)
        let paintFloor = floor.nextUp
        XCTAssertEqual(Masker.flag([("Settings", rect, 0.30)], redactor: Redactor(), minConfidence: paintFloor),
                       [MaskBox(rect: rect, reason: .lowConfidence)])
        XCTAssertEqual(Masker.flag([("Settings", rect, floor)], redactor: Redactor(), minConfidence: paintFloor),
                       [MaskBox(rect: rect, reason: .lowConfidence)])
        XCTAssertEqual(Masker.flag([("Settings", rect, paintFloor)], redactor: Redactor(), minConfidence: paintFloor), [])
    }

    /// The floor has an upper bound too: at `--min-conf 1` every line would be "under" it,
    /// confident 1.0 reads included. The engine clamps it to `Redact.maxFloor` (0.99), so at its
    /// paint floor a 1.0 line is never painted for its confidence; a 0.99 line still is.
    func testFloorAtOneNeverPaintsAConfidentLine() {
        let rect = CGRect(x: 10, y: 10, width: 100, height: 12)
        XCTAssertEqual(Redact.maxFloor, 0.99)
        XCTAssertEqual(Redact.clampedFloor(1), 0.99)
        XCTAssertEqual(Redact.clampedFloor(0.5), 0.5)
        let paintFloor = Redact.clampedFloor(1).nextUp
        XCTAssertEqual(Masker.flag([("Settings", rect, 1.0)], redactor: Redactor(), minConfidence: paintFloor), [])
        XCTAssertEqual(Masker.flag([("Settings", rect, 0.99)], redactor: Redactor(), minConfidence: paintFloor),
                       [MaskBox(rect: rect, reason: .lowConfidence)])
    }

    /// Infinity is "over `maxFloor`" too (CHE-818): `+infinity` gives `maxFloor`, the strictest
    /// floor, never the default, which would paint less than the caller asked for. NaN has no
    /// order, so it still gives the default, and `-infinity` is under the default like any negative.
    func testInfiniteFloorIsClampedLikeAnyOtherNumber() {
        XCTAssertEqual(Redact.clampedFloor(.infinity), Redact.maxFloor)
        XCTAssertEqual(Redact.clampedFloor(-.infinity), RedactDefaults.minConfidence)
        // Every NaN gives the default, signaling ones included.
        XCTAssertEqual(Redact.clampedFloor(.signalingNaN), RedactDefaults.minConfidence)
        XCTAssertEqual(Redact.clampedFloor(.nan), RedactDefaults.minConfidence)
        XCTAssertEqual(Redact.clampedFloor(-Float.nan), RedactDefaults.minConfidence)
        XCTAssertEqual(Redact.clampedFloor(Redact.maxFloor.nextUp), Redact.maxFloor)
        XCTAssertEqual(Redact.clampedFloor(.greatestFiniteMagnitude), Redact.maxFloor)
    }

    /// The confidence floor can only be raised: 0, NaN and negatives reach the checked read as the
    /// default, 0.6 as 0.6, and anything over `maxFloor` as `maxFloor`. Every painting call (the
    /// scans, the fast lines, Verify's re-read) gets the next Float up.
    func testFloorIsClampedUpToTheDefault() throws {
        let data = try Self.png(try Self.canvas())
        for (asked, expected) in [(Float(0), RedactDefaults.minConfidence), (.nan, RedactDefaults.minConfidence),
                                  (-1, RedactDefaults.minConfidence), (0.6, 0.6), (1, Redact.maxFloor), (7, Redact.maxFloor),
                                  (.infinity, Redact.maxFloor), (-.infinity, RedactDefaults.minConfidence)] {
            let calls = Calls()
            var options = Redact.Options()
            options.minConfidence = asked
            _ = try run(data, options: options, ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls), calls: calls)
            XCTAssertEqual(calls.checkedFloors, [expected], "asked \(asked)")
            // The fast read's floor is a keep filter, so it is asked at the floor itself: a fast
            // line read at exactly the floor must reach the engine to be painted.
            XCTAssertEqual(calls.fastFloors, [expected], "asked \(asked)")
            XCTAssertEqual(Set(calls.floors), [expected, expected.nextUp], "asked \(asked)")
            XCTAssertEqual(calls.floors.count, 4, "checked, fast, first scan, re-read")
        }
    }

    /// A transparent source whose secret only shows over black: near-white bars on alpha 0. The
    /// stub scan reports a box only on a picture whose transparent corner is dark (the black
    /// composite), so a written result with that box painted proves the black composite was
    /// scanned and its boxes painted onto the white canvas that was encoded.
    func testTransparentSourceIsAlsoScannedOverBlackAndOverItsCoverage() throws {
        let ctx = try Self.context(Self.width, Self.height)   // transparent
        ctx.setFillColor(CGColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 40, y: Self.height - 70, width: 200, height: 20))   // CG is bottom-left: top-left y 50..70
        let source = try Self.png(try XCTUnwrap(ctx.makeImage()))
        var seen: [String] = []
        let ocr = RedactOCR(checked: { _, _ in OCR.CheckedLayout(lines: [], retried: false, screenshotLike: false, thin: false) },
                            scan: { image, _, _ in
                                let corner = try Pixels(image).rgba
                                // White composite: corner 255. Black composite: corner 0 and the bar bright.
                                // Coverage: corner white and the bar black.
                                let tag = corner[0] == 0 ? "black" : "white"
                                seen.append(tag)
                                return tag == "black" && seen.count <= 3 ? Masker.Scan(boxes: [Self.tokenBox], lineCount: 1) : Self.none
                            },
                            fast: { _, _ in [] })
        let calls = Calls()
        let image = try written(try run(source, ocr: ocr, calls: calls))
        XCTAssertEqual(image.reason, .masked)
        XCTAssertEqual(image.boxes, [Self.tokenBox])
        XCTAssertEqual(Array(seen.prefix(3)).sorted(), ["black", "white", "white"], "white composite, black composite, coverage")
        let out = try Pixels(try Self.decode(image.data))
        XCTAssertEqual(Array(out.rgba[0..<4]), [255, 255, 255, 255], "the copy is the white composite")
        XCTAssertEqual(out.worst(in: Masker.painted(Self.tokenBox.rect, width: out.width, height: out.height)).brightest, 0, "the box is painted")
    }

    /// Coverage: a mark at alpha 3/255 is invisible over black and three levels off white, but
    /// every pixel with alpha above 0 is black in the coverage picture. The stub reports a box
    /// only on a picture with a black bar on a white corner.
    func testFaintAlphaMarkIsFoundInTheCoveragePicture() throws {
        let ctx = try Self.context(Self.width, Self.height)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 3.0 / 255))
        ctx.fill(CGRect(x: 40, y: Self.height - 70, width: 200, height: 20))
        let source = try Self.png(try XCTUnwrap(ctx.makeImage()))
        var scans = 0
        let ocr = RedactOCR(checked: { _, _ in OCR.CheckedLayout(lines: [], retried: false, screenshotLike: false, thin: false) },
                            scan: { image, _, _ in
                                scans += 1
                                let p = try Pixels(image)
                                let bar = p.worst(in: CGRect(x: 60, y: 55, width: 100, height: 10))
                                let isCoverage = p.rgba[0] == 255 && bar.brightest == 0
                                return isCoverage && scans <= 3 ? Masker.Scan(boxes: [Self.tokenBox], lineCount: 1) : Self.none
                            },
                            fast: { _, _ in [] })
        let image = try written(try run(source, ocr: ocr, calls: Calls()))
        XCTAssertEqual(image.reason, .masked)
        XCTAssertEqual(image.boxes, [Self.tokenBox])
    }

    /// An opaque source runs one first scan, not three: the extra composites are only for
    /// pictures with transparency.
    func testOpaqueSourceRunsOneFirstScan() throws {
        let calls = Calls()
        let image = try written(try run(try Self.png(try Self.canvas()), ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls), calls: calls))
        XCTAssertEqual(image.rounds, 1)
        XCTAssertEqual(calls.scan, 2, "one first scan and one re-read")
        let calls2 = Calls()
        _ = try written(try run(try Self.png(try Self.transparent()), ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls2), calls: calls2))
        XCTAssertEqual(calls2.scan, 4, "three first scans (white, black, coverage) and one re-read")
    }

    /// Lines the re-read of the encoded bytes saw count as lines some pass saw. A uniform
    /// screenshot whose first reads were empty and whose re-read sees 3 clean lines is not blank
    /// (unread); a photo with the same reads is not no_text (no_matches).
    func testReReadLinesBlockBlankAndNoText() throws {
        let data = try Self.png(try Self.uniform(width: 480, height: 360))
        let scans = [Self.none, Masker.Scan(boxes: [], lineCount: 3)]
        let calls = Calls()
        let shot = try run(data, ocr: Self.stub(screenshotLike: true, retried: true, scans: scans, calls: calls), calls: calls)
        XCTAssertEqual(refusal(shot)?.reason, .unread)
        let calls2 = Calls()
        let photo = try written(try run(data, ocr: Self.stub(screenshotLike: false, scans: scans, calls: calls2), calls: calls2))
        XCTAssertEqual(photo.reason, .noMatches)
    }

    /// A loop that did not approve bytes maps straight to its refusal; only the approved end
    /// reaches `decide`. The switch in `name` has no default, so a new end fails to compile here
    /// until it is listed.
    func testEveryLoopEndMapsToItsRefusal() {
        func name(_ e: Redact.LoopEnd) -> String {
            switch e {
            case .approved: return "approved"
            case .ranOutOfRounds: return "ranOutOfRounds"
            case .verifyFailed: return "verifyFailed"
            case .metadataFailed: return "metadataFailed"
            case .reReadUnread: return "reReadUnread"
            }
        }
        let cases: [(Redact.LoopEnd, RefusedReason?)] = [
            (.approved(Data([1])), nil), (.ranOutOfRounds, .unstableMask), (.verifyFailed, .verifyFailed),
            (.metadataFailed, .metadataCheckFailed), (.reReadUnread, .unread),
        ]
        XCTAssertEqual(Set(cases.map { name($0.0) }).count, 5)
        for (end, reason) in cases { XCTAssertEqual(Redact.refusal(for: end), reason, name(end)) }
    }

    /// A redactor with no rules, or with a rule that did not compile, would make a raw copy
    /// through the public API. Refused as a usage failure before any OCR or encode.
    func testRedactorWithoutWorkingRulesIsRefused() throws {
        let data = try Self.png(try Self.canvas())
        let broken = Redactor(rules: Rule.builtin + [Rule(name: "broken", pattern: "([unclosed")])
        XCTAssertFalse(broken.compileFailures.isEmpty)
        for (name, redactor) in [("no rules", Redactor(rules: [])), ("a rule that does not compile", broken)] {
            let calls = Calls()
            let saved = ImageEncoder.rawEncoder
            defer { ImageEncoder.rawEncoder = saved }
            ImageEncoder.rawEncoder = { i, f, q in calls.raw += 1; return try ImageEncoder.rawEncode(i, as: f, quality: q) }
            XCTAssertThrowsError(try Redact.image(data: data, redactor: redactor, options: Redact.Options(),
                                                  ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls)), name) {
                XCTAssertEqual($0 as? Redact.Failure, .unusableRules, name)
            }
            XCTAssertEqual(calls.checked + calls.scan + calls.fast + calls.raw, 0, name)
        }
        XCTAssertEqual(Redact.Failure.unusableRules.reason, "usage")
    }

    // MARK: - Input (rules 7 to 9)

    /// Garbage, empty, oversize, too many pixels and unknown or refused types all throw. No OCR
    /// runs and nothing is encoded, so no bytes can come back.
    func testFailuresThrowAndNeverReturnData() throws {
        let png = try Self.png(try Self.canvas())
        var refuseWebP = Redact.Options()
        refuseWebP.unwritable = .refuse
        var cases: [(String, Data, Redact.Options, Redact.Limits, Redact.Failure)] = [
            ("garbage", Data(repeating: 0x42, count: 4096), Redact.Options(), .standard, .unreadable),
            ("empty", Data(), Redact.Options(), .standard, .unreadable),
            ("truncated", png.prefix(40), Redact.Options(), .standard, .unreadable),
            ("oversize", png, Redact.Options(), Redact.Limits(maxInputBytes: png.count - 1, maxPixels: Redact.maxPixels), .tooLarge),
            ("too many pixels", png, Redact.Options(), Redact.Limits(maxInputBytes: Redact.maxInputBytes, maxPixels: Self.width * Self.height - 1), .tooLarge),
            ("webp under refuse", Self.webP, refuseWebP, .standard, .unsupportedType("webp")),
        ]
        // A type ImageIO writes and the engine does not know: TGA where this system can write it.
        let tga = "com.truevision.tga-image"
        if (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(tga) {
            cases.append(("tga", try Self.file([try Self.canvas()], type: tga), Redact.Options(), .standard, .unsupportedType(tga)))
        } else {
            print("RedactEngineTests: skipping the TGA case: this system cannot write TGA")
        }
        for (name, data, options, limits, expected) in cases {
            let calls = Calls()
            XCTAssertThrowsError(try run(data, options: options, ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls),
                                         calls: calls, limits: limits), name) { error in
                XCTAssertEqual(error as? Redact.Failure, expected, name)
            }
            XCTAssertEqual(calls.checked + calls.scan + calls.fast, 0, "\(name): OCR ran on input that should have been refused")
            XCTAssertEqual(calls.raw, 0, "\(name)")
        }
        // The public limits are the plan's numbers.
        XCTAssertEqual(Redact.maxInputBytes, 256 * 1024 * 1024)
        XCTAssertEqual(Redact.maxPixels, 120_000_000)
        XCTAssertEqual(Redact.maxRounds, 3)
        XCTAssertEqual(Redact.Limits.standard, Redact.Limits(maxInputBytes: Redact.maxInputBytes, maxPixels: Redact.maxPixels))
    }

    /// The failure reasons the CLI prints, per plan section 3.10.
    func testFailureReasons() {
        XCTAssertEqual(Redact.Failure.missing.reason, "missing")
        XCTAssertEqual(Redact.Failure.unreadable.reason, "unreadable")
        XCTAssertEqual(Redact.Failure.tooLarge.reason, "too_large")
        XCTAssertEqual(Redact.Failure.unsupportedType("x").reason, "unreadable")
        XCTAssertEqual(Redact.Failure.encode("x").reason, "encode")
        XCTAssertEqual(Redact.Failure.ocr("x").reason, "unreadable")
    }

    /// An encoder error that is not a metadata check is a failure (nothing decided), not a refusal.
    func testEncoderErrorThrowsEncode() throws {
        let calls = Calls()
        XCTAssertThrowsError(try run(try Self.png(try Self.canvas()), ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls),
                                     calls: calls, raw: { _, _, _ in throw ImageEncoder.Failure.encode("disk on fire") })) { error in
            XCTAssertEqual(error as? Redact.Failure, .encode("disk on fire"))
        }
    }

    /// An OCR error throws `.ocr`, from the first read or from a re-read.
    func testOCRErrorThrows() throws {
        struct Boom: Error {}
        let data = try Self.png(try Self.canvas())
        let failing = RedactOCR(checked: { _, _ in throw OCR.Failure(message: "vision: cold") },
                                scan: { _, _, _ in Self.none })
        XCTAssertThrowsError(try run(data, ocr: failing, calls: Calls())) { XCTAssertEqual($0 as? Redact.Failure, .ocr("vision: cold")) }
        var n = 0
        let rereadFails = RedactOCR(checked: { _, _ in OCR.CheckedLayout(lines: [], retried: false, screenshotLike: false, thin: false) },
                                    scan: { _, _, _ in n += 1; if n > 1 { throw Boom() }; return Self.none },
                                    fast: { _, _ in [] })
        XCTAssertThrowsError(try run(data, ocr: rereadFails, calls: Calls())) { XCTAssertEqual($0 as? Redact.Failure, .ocr("OCR failed")) }
    }

    /// `.sameAsSource` keeps the source's container for every writable format, and a WebP becomes
    /// a PNG that says `converted` (Q4). `.fixed` writes what it is told.
    func testOutputContainerFollowsTheSourceAndQ4() throws {
        let canvas = try Self.canvas()
        for format in ImageFormat.allCases where ImageEncoder.canWrite(format) {
            let calls = Calls()
            let source = try Self.file([canvas], type: ImageEncoder.typeIdentifier(for: format))
            let image = try written(try run(source, ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls), calls: calls))
            XCTAssertEqual(image.format, format)
            XCTAssertFalse(image.converted, "\(format)")
            XCTAssertEqual(Self.type(image.data), ImageEncoder.typeIdentifier(for: format))
        }
        let calls = Calls()
        let webp = try written(try run(Self.webP, ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls), calls: calls))
        XCTAssertEqual(webp.sourceFormat, "webp")
        XCTAssertEqual(webp.format, .png)
        XCTAssertTrue(webp.converted)
        XCTAssertEqual(Self.type(webp.data), UTType.png.identifier)

        var fixed = Redact.Options()
        fixed.output = .fixed(.tiff)
        let calls2 = Calls()
        let tiff = try written(try run(try Self.png(canvas), options: fixed, ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls2), calls: calls2))
        XCTAssertEqual(tiff.format, .tiff)
        XCTAssertEqual(tiff.sourceFormat, "png")
        XCTAssertTrue(tiff.converted)
        XCTAssertEqual(Self.type(tiff.data), UTType.tiff.identifier)
    }

    /// Only the first frame is written; the result says how many the source had.
    func testFirstFrameOnlyAndFrameCount() throws {
        let calls = Calls()
        let gif = try Self.file([try Self.canvas(), try Self.uniform(grey: 0.5), try Self.uniform(grey: 0.2)], type: UTType.gif.identifier)
        let image = try written(try run(gif, ocr: Self.stub(screenshotLike: false, scans: [Self.none], calls: calls), calls: calls))
        XCTAssertEqual(image.frames, 3)
        let src = try XCTUnwrap(CGImageSourceCreateWithData(image.data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(src), 1)
        XCTAssertTrue(image.metadataFound.contains("frames"))
    }

    // MARK: - Policy (#29)

    /// One uniform screenshot-like canvas: `mask` refuses it as unread (what #29 does), `redact`
    /// writes it as blank after every gate.
    func testMaskPolicyRefusesBlankRedactPolicyWritesIt() throws {
        let data = try Self.png(try Self.uniform(width: 480, height: 360))
        var mask = Redact.Options()
        mask.policy = .mask
        let calls = Calls()
        let r = try run(data, options: mask, ocr: Self.stub(screenshotLike: true, retried: true, scans: [Self.none], calls: calls), calls: calls)
        XCTAssertEqual(refusal(r)?.reason, .unread)
        XCTAssertEqual(calls.raw, 0)

        let calls2 = Calls()
        let image = try written(try run(data, ocr: Self.stub(screenshotLike: true, retried: true, scans: [Self.none], calls: calls2), calls: calls2))
        XCTAssertEqual(image.reason, .blank)
        XCTAssertEqual(calls2.raw, 1)
        XCTAssertEqual(calls2.verifyScans, 1)
    }

    /// Blank needs a truly uniform picture: one grey bar on white is `unread` under `redact` too.
    func testNearlyBlankScreenshotIsUnread() throws {
        let ctx = try Self.context(480, 360)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 480, height: 360))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1)); ctx.fill(CGRect(x: 40, y: 40, width: 60, height: 6))
        let calls = Calls()
        let r = try run(try Self.png(try XCTUnwrap(ctx.makeImage())),
                        ocr: Self.stub(screenshotLike: true, retried: true, scans: [Self.none], calls: calls), calls: calls)
        XCTAssertEqual(refusal(r)?.reason, .unread)
    }

    // MARK: - What a result may say (rule 30)

    /// A result and a refusal carry counts, boxes and kind names, never recognized text or a
    /// metadata value from the source.
    func testResultsNeverHoldRecognizedTextOrMetadataValues() throws {
        let tokenLine = Self.line("token " + Self.fakeToken, Self.tokenBox.rect)
        let city = "FakeTown" + "Canary"
        let source = try Self.file([try Self.canvas()], type: UTType.jpeg.identifier, [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.75, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: city],
        ])
        let calls = Calls()
        let scans = [Masker.Scan(boxes: [Self.tokenBox], lineCount: 1), Masker.Scan(boxes: [], lineCount: 1)]
        let image = try written(try run(source, ocr: Self.stub(checkedLines: [tokenLine], screenshotLike: true, scans: scans, calls: calls), calls: calls))
        XCTAssertEqual(image.reason, .masked)
        XCTAssertTrue(image.metadataFound.contains("gps"), "\(image.metadataFound)")
        XCTAssertTrue(image.metadataFound.contains("iptc"), "\(image.metadataFound)")
        XCTAssertGreaterThan(image.report.total, 0, "the token counts like cheapshot --json would count it")
        var dumped = ""
        dump(image, to: &dumped)
        for secret in [Self.fakeToken, city, "40.75"] {
            XCTAssertFalse(dumped.contains(secret), "result holds \(secret)")
        }
        XCTAssertEqual(image.sha256.count, 64)

        let calls2 = Calls()
        let r = try run(try Self.png(try Self.canvas()),
                        ocr: Self.stub(checkedLines: [tokenLine], screenshotLike: true, scans: [scans[0], Self.none], calls: calls2), calls: calls2)
        var refusedDump = ""
        dump(r, to: &refusedDump)
        XCTAssertFalse(refusedDump.contains(Self.fakeToken))
    }

    // MARK: - A re-read that reads less than preflight (CHE-68 commit b)

    /// Preflight saw lines (the checked read 2, the first scan 3) and every re-read of the encoded
    /// bytes reads nothing: a cold or failed Vision request, not a clean copy. `Verify` calls that
    /// `.clean(lineCount: 0)`; the engine refuses it as `unread`, after one round, with no bytes.
    func testBlankReReadAfterPreflightSawLinesIsUnreadAndReturnsNoBytes() throws {
        let lines = [Self.line("Settings General", CGRect(x: 44, y: 140, width: 200, height: 12)),
                     Self.line("Display Brightness", CGRect(x: 44, y: 170, width: 200, height: 12))]
        let scans = [Masker.Scan(boxes: [Self.tokenBox], lineCount: 3), Self.none]
        let calls = Calls()
        let r = try run(try Self.png(try Self.canvas()),
                        ocr: Self.stub(checkedLines: lines, screenshotLike: true, scans: scans, calls: calls), calls: calls)
        let refused = try XCTUnwrap(refusal(r))
        XCTAssertEqual(refused.reason, .unread)
        XCTAssertEqual(refused.rounds, 1)
        XCTAssertEqual(calls.raw, 1)
        XCTAssertEqual(calls.verifyScans, 1)
        // The same with only the first scan seeing lines (an empty checked read of a photo).
        let photo = Calls()
        let r2 = try run(try Self.png(try Self.canvas()),
                         ocr: Self.stub(screenshotLike: false, scans: [Masker.Scan(boxes: [], lineCount: 2), Self.none], calls: photo),
                         calls: photo)
        XCTAssertEqual(refusal(r2)?.reason, .unread)
    }

    /// Four distinct checked lines outside every painted box, and a re-read that reads one line:
    /// fewer than half of the lines that still show came back, so the read proves nothing
    /// (mask's CHE-209 rule, refused here instead of re-run). Two of four (exactly half) is
    /// trusted, since real Vision drops a whole line on good pictures.
    func testReReadThatReadsFewerThanHalfTheVisibleLinesIsUnread() throws {
        let lines = (0..<4).map { Self.line("Line \($0)", CGRect(x: 44, y: 110 + 30 * $0, width: 200, height: 12)) }
        for (reread, expected) in [(1, RefusedReason?.some(.unread)), (2, nil)] {
            let calls = Calls()
            let scans = [Masker.Scan(boxes: [Self.tokenBox], lineCount: 5), Masker.Scan(boxes: [], lineCount: reread)]
            let r = try run(try Self.png(try Self.canvas()),
                            ocr: Self.stub(checkedLines: lines, screenshotLike: true, scans: scans, calls: calls), calls: calls)
            if let expected {
                XCTAssertEqual(refusal(r)?.reason, expected, "re-read \(reread) of 4")
            } else {
                XCTAssertEqual(try written(r).reason, .masked, "re-read \(reread) of 4")
            }
        }
    }

    /// The rule itself, pure: zero after a preflight that saw lines, and under half of the lines
    /// that still show. Lines covered by paint are not expected back.
    func testReReadLostLinesRule() {
        let w = 320, h = 240
        let a = CGRect(x: 44, y: 20, width: 200, height: 12), b = CGRect(x: 44, y: 60, width: 200, height: 12)
        let painted = [MaskBox(rect: a, reason: .redacted)]
        XCTAssertTrue(Redact.rereadLostLines(lineCount: 0, preflight: 1, seen: [], painted: [], width: w, height: h))
        XCTAssertFalse(Redact.rereadLostLines(lineCount: 0, preflight: 0, seen: [], painted: [], width: w, height: h))
        XCTAssertTrue(Redact.rereadLostLines(lineCount: 0, preflight: 2, seen: [a], painted: painted, width: w, height: h),
                      "zero is refused even when every seen line is painted (the minimum, fail closed)")
        XCTAssertFalse(Redact.rereadLostLines(lineCount: 1, preflight: 2, seen: [a, b], painted: [], width: w, height: h), "half is trusted")
        XCTAssertTrue(Redact.rereadLostLines(lineCount: 1, preflight: 3, seen: [a, b, CGRect(x: 44, y: 100, width: 200, height: 12)],
                                              painted: [], width: w, height: h))
        XCTAssertFalse(Redact.rereadLostLines(lineCount: 1, preflight: 3, seen: [a, b, CGRect(x: 44, y: 100, width: 200, height: 12)],
                                               painted: painted, width: w, height: h), "a painted line is not expected back")
        XCTAssertFalse(Redact.rereadLostLines(lineCount: 1, preflight: 2, seen: [b, b.offsetBy(dx: 2, dy: 0)], painted: [], width: w, height: h),
                       "the same line read twice counts once")
    }

    // MARK: - CHE-817: every line the text output redacted is painted (Fable review 2, finding 1)

    static let rowNumber = "1234567" + "8901", rowToken = "abcdef" + "123456"
    static let rowAPI = "Zq7mW2" + "xK9pLt", rowPassword = "hunter" + "2xyz"

    static func ocrLine(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat = 16, c: Float = 1) -> OCRLine {
        OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: h), confidence: c)
    }

    /// `Redact.image` on a blank canvas three bands tall, OCR scripted end to end: the checked read
    /// is `lines` at the floor with `alts` set aside; the scans are `Masker.scan` over the same
    /// lines (as `.live` wires it), its banded passes setting aside `scanAlts`; the fast read
    /// returns the checked lines. Returns the lines the text output changed that the written
    /// copy's paint leaves showing, after checking the report counts what the text output counts.
    /// `cover` are extra boxes (an alternate's own) that must be painted too; one left showing is
    /// returned as `"cover:<index>"`.
    func leftShowing(_ lines: [OCRLine], alts: [OCRLine], scanAlts: [OCRLine], cover: [CGRect] = [],
                     file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        let w = 800, h = 3 * Bands.height
        let shown = Layout.render(lines.filter { $0.confidence >= 0.3 })
        var checked = OCR.CheckedLayout(lines: shown, retried: false, screenshotLike: true, thin: false)
        checked.alternates = alts
        let source = Masker.OCRSource(
            checked: { _, _ in checked }, layout: { _ in Layout.render(lines) }, plain: { _, _ in lines },
            bandedLayout: { _ in Layout.render(lines) },
            bandedPlain: { img, _ in OCRResult(lines: lines, width: img.width, height: img.height, alternates: scanAlts) },
            floor: { _, f in Layout.render(lines.filter { $0.confidence >= f }) },
            mainFloor: { _, f in Layout.render(lines.filter { $0.confidence >= f }) })
        let ocr = RedactOCR(checked: { img, f in try source.checked(img, f) },
                            scan: { img, r, f in try Masker.scan(in: img, redactor: r, minConfidence: f, ocr: source, floorRead: true) },
                            fast: { _, f in lines.filter { $0.confidence >= f } })
        let out = try written(try Redact.image(data: try Self.png(try Self.uniform(width: w, height: h)), redactor: Redactor(),
                                               options: Redact.Options(), ocr: ocr, limits: .standard), file: file, line: line)
        let text = Pipeline.redactRows(shown, alternates: alts, with: .redact(Redactor()))
        XCTAssertEqual(out.report.counts, text.report.counts, "redact counts what the text output counts", file: file, line: line)
        let parts = Layout.textParts(shown)
        let after = text.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(after.count, parts.count, "fixture: the text output keeps its line count", file: file, line: line)
        XCTAssertNotEqual(text.text, Layout.text(shown), "fixture: the text output redacts something", file: file, line: line)
        let paint = out.boxes.map { Masker.painted($0.rect, width: w, height: h) }
        // The written bytes too, not only the box list: the centre of each changed line is black.
        let pixels = try Pixels(try Self.decode(out.data))
        let pageLeft: [String] = parts.indices.compactMap { k in
            guard let i = parts[k].line, k < after.count, after[k] != parts[k].text else { return nil }
            let b = shown[i].bbox
            let dark = pixels.worst(in: CGRect(x: b.midX - 1, y: b.midY - 1, width: 2, height: 2)).brightest < 48
            return Masker.coveredByPaint(b, painted: paint) && dark ? nil : shown[i].text
        }
        // An extra box is checked at both ends as well as its centre: a narrower page box painted
        // at the same origin darkens the left end and the centre but not the right end.
        let coverLeft: [String] = cover.indices.compactMap { k in
            let b = cover[k]
            let dark = [b.minX + 2, b.midX, b.maxX - 2].allSatisfy { x in
                pixels.worst(in: CGRect(x: x - 1, y: b.midY - 1, width: 2, height: 2)).brightest < 48
            }
            return Masker.coveredByPaint(b, painted: paint) && dark ? nil : "cover:\(k)"
        }
        return pageLeft + coverLeft
    }

    /// "order": the alternates pass joins an alternate with its `besideBoxes` left to right; mask's
    /// own row pages group that row another way (a few px of y jitter), so the scans miss the
    /// number the text output hid.
    func testAnAlternateJoinedInAnotherOrderIsPaintedByRedact() throws {
        let alt = Self.ocrLine(Self.rowToken, 288, 181, 45, c: 0.9)
        XCTAssertEqual(try leftShowing([Self.ocrLine("Authorization:", 40, 181, 126), Self.ocrLine(Self.rowNumber, 180, 184, 99),
                                        Self.ocrLine("acct", 374, 175, 36), Self.ocrLine("password: " + Self.rowPassword, 40, 700, 200)],
                                       alts: [alt], scanAlts: [alt]), [])
    }

    /// "under": the text output writes an alternate's hit into the page box under it, which is
    /// wider than the alternate; that page box is painted whole.
    func testThePageBoxUnderAnAlternatesHitIsPaintedByRedact() throws {
        let alt = Self.ocrLine(Self.rowNumber, 146, 99, 99, c: 0.5)
        XCTAssertEqual(try leftShowing([Self.ocrLine("acct", 40, 106, 36), Self.ocrLine("bob:" + Self.rowPassword, 133, 101, 126),
                                        Self.ocrLine("password: " + Self.rowPassword, 40, 700, 200)],
                                       alts: [alt], scanAlts: [alt]), [])
    }

    /// "checked-alt-only": the checked read set aside a reading the scans' own banded passes did
    /// not return; the text output hides the value with it, so redact paints it too.
    func testACheckedAlternateTheScansMissedIsPaintedByRedact() throws {
        let alt = Self.ocrLine("API_KEY=" + Self.rowAPI, 170, 100, 220, c: 0.9)
        XCTAssertEqual(try leftShowing([Self.ocrLine("export", 40, 100, 60), Self.ocrLine(Self.rowAPI, 270, 100, 120),
                                        Self.ocrLine("password: " + Self.rowPassword, 40, 700, 200)],
                                       alts: [alt], scanAlts: []), [])
    }

    /// Astra review of #328: the page misread the value as a short noise box; a checked-only
    /// alternate reads it whole over a wider box at the same origin. The text output hides it
    /// through the alternate, so the alternate's own box is painted, not only the page box.
    func testACheckedAlternateWiderThanItsPageBoxIsPaintedWholeByRedact() throws {
        let alt = Self.ocrLine(Self.rowNumber, 120, 100, 99, c: 0.9)
        XCTAssertEqual(try leftShowing([Self.ocrLine("account", 40, 100, 70), Self.ocrLine("~-~", 120, 100, 54),
                                        Self.ocrLine("password: " + Self.rowPassword, 40, 700, 200)],
                                       alts: [alt], scanAlts: [], cover: [alt.bbox]), [])
    }

    // MARK: - URL input

    /// The file is read once: missing is `.missing`, a folder is `.unreadable`, a file over the
    /// size limit is `.tooLarge` before decoding, and a good file gives the same result as its bytes.
    func testURLInput() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("redact-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = try Self.png(try Self.canvas())
        let file = dir.appendingPathComponent("shot.png")
        try data.write(to: file)   // test fixture only; the engine itself never writes files
        let ocr = Self.stub(screenshotLike: false, scans: [Self.none], calls: Calls())

        XCTAssertThrowsError(try Redact.image(url: dir.appendingPathComponent("nope.png"), redactor: Redactor(), options: Redact.Options(), ocr: ocr, limits: .standard)) {
            XCTAssertEqual($0 as? Redact.Failure, .missing)
        }
        XCTAssertThrowsError(try Redact.image(url: dir, redactor: Redactor(), options: Redact.Options(), ocr: ocr, limits: .standard)) {
            XCTAssertEqual($0 as? Redact.Failure, .unreadable)
        }
        XCTAssertThrowsError(try Redact.image(url: file, redactor: Redactor(), options: Redact.Options(), ocr: ocr,
                                              limits: Redact.Limits(maxInputBytes: data.count - 1, maxPixels: Redact.maxPixels))) {
            XCTAssertEqual($0 as? Redact.Failure, .tooLarge)
        }
        let fromURL = try written(try Redact.image(url: file, redactor: Redactor(), options: Redact.Options(), ocr: ocr, limits: .standard))
        let fromData = try written(try Redact.image(data: data, redactor: Redactor(), options: Redact.Options(), ocr: ocr, limits: .standard))
        XCTAssertEqual(fromURL.data, fromData.data)
        XCTAssertEqual(fromURL.reason, .noText)
    }
}
