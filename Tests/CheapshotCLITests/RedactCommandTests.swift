// Swift. Tests for `cheapshot redact` (CHE-75; redact engine plan P11, sections 3.11 and 4,
// fail-closed rules 22 to 31; parity plan 4.1). Every test here runs the real engine, so it calls
// Vision: run this file under the Vision lock.
//
// What these pin:
//   - the card's done-when: two files into out/, metadata gone, the secret's ink black, the
//     originals byte-identical;
//   - per-file status and reason words, and exit precedence 2 > 3 > 1 > 0 (a batch still writes
//     its good files);
//   - never overwrite: clash policies, a clash that appears at publish time, an output that would
//     be an input, repeated inputs, no temp file left behind;
//   - output never holds recognized text or a metadata value; no allow entry; one ledger line.
//
// Fixtures are drawn here with CoreText, so each line's ink rectangle is known. The fake token is
// built from parts and is not a real credential. Canary strings are made up.
import XCTest
import ImageIO
import CoreGraphics
import CoreText
import UniformTypeIdentifiers
import CryptoKit
@testable import CheapshotCLI
@testable import CheapshotCore

final class RedactCommandTests: XCTestCase {
    var tmp: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-redact-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Seams a test swapped must never leak into the next one.
        Redact.publishOps = .live
        CLI.readBack = { try Data(contentsOf: $0) }
        try? fm.removeItem(at: tmp)
    }

    // MARK: - Running the command

    struct Run { var code: Int32; var out: String; var err: String }

    /// Runs `cheapshot <args>` with the ledger and the allow file kept inside `tmp`. `stdoutWorks`
    /// false gives the run a stdout whose every write fails (a closed descriptor, a gone reader).
    /// `stderr`, when given, replaces the stderr writer (a failing one returns false); lines it
    /// takes do not reach `Run.err`.
    func run(_ args: [String], stdoutWorks: Bool = true, stderr: ((String) -> Bool)? = nil) async -> Run {
        final class Box { var out = "", err = "" }
        let box = Box()
        let env = ["CHEAPSHOT_HOME": tmp.path, "TMPDIR": tmp.path]
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: env, home: tmp.path, isInteractive: false,
                       tryOut: stdoutWorks ? nil : { _ in false }, tryErr: stderr)
        let code = await CLI.run(arguments: args, io: io)
        return Run(code: code, out: box.out, err: box.err)
    }

    /// The --json object of a run.
    func json(_ r: Run, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
                      "stdout is not one JSON object: \(r.out)", file: file, line: line)
    }

    func results(_ j: [String: Any]) throws -> [[String: Any]] {
        try XCTUnwrap(j["results"] as? [[String: Any]], "\(j)")
    }

    /// The row for `path` (compared as an absolute, standardized path).
    func row(_ j: [String: Any], _ path: URL) throws -> [String: Any] {
        let want = path.standardizedFileURL.path
        return try XCTUnwrap(try results(j).first { ($0["file"] as? String) == want }, "no row for \(want) in \(j)")
    }

    // MARK: - Fixtures

    static let fakeToken = "ghp_" + "Fake1234Test5678" + "Demo9012Abcd"
    static let normal = "Settings General Appearance"
    static let token = "token " + fakeToken
    static let lines = [normal, token, "build 42 finished"]

    static let canaries = ["FakeCamMake", "FakeCamModel", "FakeSoftwareX", "2026:11:24 01:03:00", "FakeTownIPTC",
                           "FakeUserComment"]

    /// Camera, GPS, date, IPTC and comment canaries, plus an embedded thumbnail.
    static var canaryProps: [CFString: Any] {
        [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.7557, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 73.8831, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: canaries[0], kCGImagePropertyTIFFModel: canaries[1],
                                             kCGImagePropertyTIFFSoftware: canaries[2]],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: canaries[3],
                                             kCGImagePropertyExifUserComment: canaries[5]],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: canaries[4]],
            kCGImageDestinationEmbedThumbnail: true,
            kCGImageDestinationLossyCompressionQuality: 0.95,
        ]
    }

    /// A drawn screenshot of `lines` and where each line's ink landed (top-left pixels).
    struct Fixture { var url: URL; var ink: [String: CGRect] }

    static func context(_ w: Int, _ h: Int) throws -> CGContext {
        try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    /// Writes `image` to `url` as `type` with ImageIO (fixture sources only: the command never
    /// writes this way).
    func save(_ image: CGImage, to url: URL, type: UTType, props: [CFString: Any] = [:]) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest), "fixture \(url.lastPathComponent)")
    }

    /// Menlo near-black on white, 2 pixels per point like a Retina capture, saved with canaries.
    func textFixture(_ name: String, type: UTType = .png, in folder: URL? = nil) throws -> Fixture {
        let scale: CGFloat = 2, wPt: CGFloat = 900, rowPt: CGFloat = 60
        let w = Int(wPt * scale), h = Int((CGFloat(Self.lines.count) * rowPt + 40) * scale)
        let ctx = try Self.context(w, h)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Menlo" as CFString, 22 * scale, nil)
        var ink: [String: CGRect] = [:]
        for (i, s) in Self.lines.enumerated() {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                  kCTForegroundColorAttributeName as NSAttributedString.Key:
                                                                    CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)])
            let line = CTLineCreateWithAttributedString(attr)
            ctx.textPosition = CGPoint(x: 40 * scale, y: CGFloat(h) - (CGFloat(i) * rowPt + 50) * scale)
            // The ink box, read before drawing (CTLineDraw moves the text position), flipped to top-left.
            let b = CTLineGetImageBounds(line, ctx)
            CTLineDraw(line, ctx)
            ink[s] = CGRect(x: b.minX, y: CGFloat(h) - b.maxY, width: b.width, height: b.height)
        }
        let url = (folder ?? tmp).appendingPathComponent(name)
        try save(try XCTUnwrap(ctx.makeImage()), to: url, type: type, props: Self.canaryProps)
        return Fixture(url: url, ink: ink)
    }

    /// A small colour gradient with no text: not screenshot-like (under 200 px), so the engine
    /// writes it as `no_text` (Q1). The cheap "good file" of a batch.
    @discardableResult
    func photo(_ name: String, in folder: URL? = nil, type: UTType = .png) throws -> URL {
        let w = 160, h = 120
        let ctx = try Self.context(w, h)
        for y in 0..<h {
            ctx.setFillColor(CGColor(red: CGFloat(y) / CGFloat(h), green: 0.5, blue: 1 - CGFloat(y) / CGFloat(h), alpha: 1))
            ctx.fill(CGRect(x: 0, y: y, width: w, height: 1))
        }
        let url = (folder ?? tmp).appendingPathComponent(name)
        try save(try XCTUnwrap(ctx.makeImage()), to: url, type: type, props: Self.canaryProps)
        return url
    }

    /// A screenshot-sized white picture with grey shapes and no text: screenshot-like, not uniform,
    /// and OCR finds nothing, so the engine refuses it as `unread`.
    @discardableResult
    func unreadShot(_ name: String, in folder: URL? = nil) throws -> URL {
        let w = 480, h = 360
        let ctx = try Self.context(w, h)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 0.85, green: 0.85, blue: 0.88, alpha: 1))
        ctx.fill(CGRect(x: 0, y: h - 40, width: w, height: 40))        // a title bar
        ctx.fill(CGRect(x: 30, y: 60, width: 180, height: 200))        // a panel
        ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 260, y: 100, width: 180, height: 56))       // a button with no label
        let url = (folder ?? tmp).appendingPathComponent(name)
        try save(try XCTUnwrap(ctx.makeImage()), to: url, type: .png)
        return url
    }

    /// A 64x48 lossless WebP, white with one blue bar (the same bytes as RedactEngineTests.webP).
    static let webP = Data(base64Encoded: "UklGRjAAAABXRUJQVlA4TCQAAAAvP8ALAA/ws//T/F/zf/7jAYYCmKF/6AuA7RvR/wlQPoAnvBU=")!

    func sha(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    /// The folder's names, sorted, or nil when there is no such folder (so "gone" and "empty"
    /// read differently).
    func listing(_ dir: URL) -> [String]? {
        (try? fm.contentsOfDirectory(atPath: dir.path))?.sorted()
    }

    var ledger: Ledger { Ledger(at: Ledger.resolveURL(environment: ["CHEAPSHOT_HOME": tmp.path])) }

    /// RGBA pixels of an image file, drawn the way Verify draws them (ImageEncoder's premultiplied
    /// sRGB bytes, top row first).
    struct Pixels {
        let width: Int, height: Int, rgba: [UInt8]

        /// Inside `rect` (top-left pixel coordinates): the brightest R, G or B (a pixel that is not
        /// opaque counts as 255, as Verify counts it), and the share of pixels whose brightest
        /// channel is at or under 64.
        func worst(in rect: CGRect) -> (brightest: UInt8, darkShare: Double) {
            let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
            guard !r.isEmpty else { return (0, 1) }
            var brightest: UInt8 = 0, dark = 0, count = 0
            for y in Int(r.minY)..<Int(r.maxY) {
                for x in Int(r.minX)..<Int(r.maxX) {
                    let i = (y * width + x) * 4
                    let top = rgba[i + 3] != 255 ? 255 : max(rgba[i], rgba[i + 1], rgba[i + 2])
                    brightest = max(brightest, top)
                    if top <= 64 { dark += 1 }
                    count += 1
                }
            }
            return (brightest, Double(dark) / Double(count))
        }
    }

    func pixels(_ url: URL) throws -> Pixels {
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        return Pixels(width: image.width, height: image.height,
                      rgba: try XCTUnwrap(ImageEncoder.premultipliedBytes(image)))
    }

    /// Each canary in ASCII and UTF-16 (both byte orders).
    static func encodings(_ s: String) -> [Data] {
        [Data(s.utf8), s.data(using: .utf16LittleEndian)!, s.data(using: .utf16BigEndian)!]
    }

    func assertNoCanary(_ url: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let bytes = try Data(contentsOf: url)
        for c in Self.canaries + [Self.fakeToken] {
            for e in Self.encodings(c) { XCTAssertNil(bytes.range(of: e), "\(url.lastPathComponent): \(c) survived", file: file, line: line) }
        }
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        XCTAssertNil(props[kCGImagePropertyGPSDictionary], "GPS survived", file: file, line: line)
        XCTAssertNil(props[kCGImagePropertyIPTCDictionary], "IPTC survived", file: file, line: line)
        XCTAssertNil((props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake], "camera make survived", file: file, line: line)
        XCTAssertEqual(CGImageSourceGetCount(src), 1, file: file, line: line)
    }

    // MARK: - Card done-when

    /// CHE-75 done-when: a PNG and a JPEG, both with a fake key and metadata canaries, into out/.
    /// Two outputs, the key's ink black, no canary in the bytes, the originals byte-identical.
    func testTwoFilesIntoOutDirCardDoneWhen() async throws {
        let png = try textFixture("Shot 1.png")
        let jpg = try textFixture("Shot 2.JPG", type: .jpeg)
        let before = (try sha(png.url), try sha(jpg.url))
        let out = tmp.appendingPathComponent("out")

        let r = await run(["redact", "--out-dir", out.path, png.url.path, jpg.url.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(listing(out), ["Shot 1-redacted.png", "Shot 2-redacted.jpg"])
        let outPNG = out.appendingPathComponent("Shot 1-redacted.png"), outJPG = out.appendingPathComponent("Shot 2-redacted.jpg")
        XCTAssertEqual(r.out, "wrote: \(outPNG.path)\nwrote: \(outJPG.path)\n")
        XCTAssertTrue(r.err.contains("cheapshot: 2 written, 0 refused, 0 failed"), r.err)

        for (fx, output, format) in [(png, outPNG, ImageFormat.png), (jpg, outJPG, ImageFormat.jpeg)] {
            try assertNoCanary(output)
            let p = try pixels(output)
            let key = try XCTUnwrap(fx.ink[Self.token])
            let ceiling = Verify.blackCeiling(for: format)
            XCTAssertLessThanOrEqual(p.worst(in: key).brightest, ceiling, "\(format): key ink not black")
            XCTAssertLessThan(p.worst(in: try XCTUnwrap(fx.ink[Self.normal])).darkShare, 0.5, "\(format): normal line painted")
        }
        XCTAssertEqual(try sha(png.url), before.0, "the PNG original changed")
        XCTAssertEqual(try sha(jpg.url), before.1, "the JPEG original changed")
    }

    /// `cheapshot redaction off` turns reads off, not this command: the secret is still painted.
    func testStillHidesWithRedactionSwitchedOff() async throws {
        _ = try RedactionSwitch.turnOff(environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let fx = try textFixture("k.png")
        let r = await run(["redact", "--beside", fx.url.path])
        XCTAssertEqual(r.code, 0, r.err)
        let p = try pixels(tmp.appendingPathComponent("k-redacted.png"))
        XCTAssertLessThanOrEqual(p.worst(in: try XCTUnwrap(fx.ink[Self.token])).brightest, Verify.blackCeiling(for: .png))
    }

    func testBesideWritesNextToEachOriginal() async throws {
        let a = try photo("a.png", in: tmp.appendingPathComponent("one"))
        let b = try photo("b.jpeg", in: tmp.appendingPathComponent("two"), type: .jpeg)
        let r = await run(["redact", "--beside", a.path, b.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(listing(tmp.appendingPathComponent("one")), ["a-redacted.png", "a.png"])
        // The extension keeps the source's spelling ("jpeg" stays "jpeg").
        XCTAssertEqual(listing(tmp.appendingPathComponent("two")), ["b-redacted.jpeg", "b.jpeg"])
        XCTAssertTrue(r.out.contains("wrote: \(tmp.appendingPathComponent("one/a-redacted.png").path)\n"), r.out)
    }

    // MARK: - Refusals, failures, exit codes

    /// M6, M13: a screenshot-like picture OCR cannot read writes nothing, says so on stderr, exit 3.
    func testUnreadWritesNothingAndExits3() async throws {
        let shot = try unreadShot("blank-ish.png")
        let out = tmp.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: out.appendingPathComponent("existing.txt"))
        let r = await run(["redact", "--out-dir", out.path, shot.path])
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertEqual(listing(out), ["existing.txt"], "nothing may be written for a refused input")
        XCTAssertEqual(r.out, "", "no wrote: line for a refusal")
        XCTAssertTrue(r.err.contains("refused \(shot.path): unread"), r.err)
        XCTAssertTrue(r.err.contains("nothing was written"), r.err)
        XCTAssertTrue(r.err.contains("0 written, 1 refused, 0 failed"), r.err)
    }

    /// Good, missing, unreadable and refused in one batch: every status word, the totals, the good
    /// file still written, and 3 over 1 over 0.
    func testMixedBatchStatusesAndExitPrecedence() async throws {
        let good = try photo("good.png")
        let missing = tmp.appendingPathComponent("missing.png")
        let junk = tmp.appendingPathComponent("junk.png")
        try Data("not an image at all".utf8).write(to: junk)
        let refused = try unreadShot("refused.png")
        let pdf = tmp.appendingPathComponent("doc.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdf)
        let out = tmp.appendingPathComponent("out")

        let r = await run(["redact", "--json", "--out-dir", out.path, good.path, missing.path, junk.path, refused.path, pdf.path])
        XCTAssertEqual(r.code, 3, "refused wins over failed: \(r.err)")
        let j = try json(r)
        XCTAssertEqual(j["command"] as? String, "redact")
        XCTAssertEqual(j["written"] as? Int, 1); XCTAssertEqual(j["refused"] as? Int, 1)
        XCTAssertEqual(j["failed"] as? Int, 3); XCTAssertEqual(j["skipped"] as? Int, 0)
        XCTAssertEqual(try results(j).count, 5)
        func status(_ u: URL) throws -> [String] { let x = try row(j, u); return [x["status"] as? String ?? "", x["reason"] as? String ?? ""] }
        XCTAssertEqual(try status(good), ["written", "no_text"])
        XCTAssertEqual(try status(missing), ["failed", "missing"])
        XCTAssertEqual(try status(junk), ["failed", "unreadable"])
        XCTAssertEqual(try status(refused), ["refused", "unread"])
        XCTAssertEqual(try status(pdf), ["failed", "unreadable"])
        // A file named .pdf that is not a readable PDF fails with the PDF engine's words (CHE-13).
        XCTAssertTrue((try row(j, pdf)["error"] as? String)?.contains("not a PDF this engine can read") == true)
        XCTAssertEqual(listing(out), ["good-redacted.png"], "the good file of a batch is still written")

        // Without the refusal: failed gives 1.
        let r1 = await run(["redact", "--out-dir", out.path, good.path, missing.path])
        XCTAssertEqual(r1.code, 1, r1.err)
        XCTAssertTrue(r1.err.contains("failed \(missing.path): missing"), r1.err)
        // Only good files: 0.
        let r0 = await run(["redact", "--out-dir", out.path, good.path])
        XCTAssertEqual(r0.code, 0, r0.err)
        // A usage error beats everything: 2, and nothing runs.
        let r2 = await run(["redact", good.path, refused.path])
        XCTAssertEqual(r2.code, 2, r2.err)
        XCTAssertTrue(r2.err.contains("--out-dir"), r2.err)
    }

    func testExitCodePrecedenceTable() {
        XCTAssertEqual(CLI.redactExitCode(refused: 0, failed: 0), 0)
        XCTAssertEqual(CLI.redactExitCode(refused: 0, failed: 2), 1)
        XCTAssertEqual(CLI.redactExitCode(refused: 1, failed: 0), 3)
        XCTAssertEqual(CLI.redactExitCode(refused: 1, failed: 5), 3)
    }

    /// Pre-push review (CHE-75): a box wholly outside the canvas clips to CGRect.null, whose edges
    /// are infinite, and `Int(_:)` on them trapped. The row now goes through jsonBBox (all zeros),
    /// and its bytes and hash come from the slim row, which holds no encoded data.
    func testResultJSONZeroesABoxThatClipsToNothing() throws {
        var row = CLI.RedactRow(file: "/x/a.png", status: .wouldWrite, reason: "masked")
        row.image = CLI.RedactRow.ImageResult(format: .png, sourceFormat: "png", width: 100, height: 50, frames: 1,
                                       boxes: [MaskBox(rect: CGRect(x: 500, y: 500, width: 20, height: 10), reason: .redacted),
                                               MaskBox(rect: CGRect(x: 10, y: 10, width: 20, height: 10), reason: .redacted)],
                                       report: RedactionReport(counts: ["token": 2]), ocrStatus: .ok, retried: false,
                                       screenshotLike: true, rounds: 1, metadataFound: [], bytes: 123, sha256: "ab")
        let o = CLI.redactResultJSON(row)
        let boxes = try XCTUnwrap(o["boxes"] as? [[String: Any]])
        XCTAssertEqual(boxes.count, 2)
        XCTAssertEqual(boxes[0]["bbox"] as? [Int], [0, 0, 0, 0])
        XCTAssertEqual((boxes[1]["bbox"] as? [Int])?.count, 4)
        XCTAssertNotEqual(boxes[1]["bbox"] as? [Int], [0, 0, 0, 0])
        XCTAssertEqual(o["bytes"] as? Int, 123)
        XCTAssertEqual(o["sha256"] as? String, "ab")
    }

    // MARK: - Never overwrite

    /// M9, Q2: an existing output name keeps its bytes under all three policies.
    func testClashPoliciesLeaveTheExistingFileAlone() async throws {
        let p = try photo("p.png")
        let out = tmp.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let existing = out.appendingPathComponent("p-redacted.png")
        let keep = Data("someone else's file".utf8)
        try keep.write(to: existing)

        let suffix = await run(["redact", "--json", "--out-dir", out.path, p.path])
        XCTAssertEqual(suffix.code, 0, suffix.err)
        XCTAssertEqual(try row(try json(suffix), p)["output"] as? String, out.appendingPathComponent("p-redacted-2.png").path)
        XCTAssertEqual(try Data(contentsOf: existing), keep)

        let skip = await run(["redact", "--json", "--on-clash", "skip", "--out-dir", out.path, p.path])
        XCTAssertEqual(skip.code, 0, "skipped is a warning, not a failure: \(skip.err)")
        let s = try row(try json(skip), p)
        XCTAssertEqual(s["status"] as? String, "skipped"); XCTAssertEqual(s["reason"] as? String, "clash")
        XCTAssertTrue(skip.err.contains("skipped \(p.path): clash"), skip.err)
        XCTAssertEqual(try Data(contentsOf: existing), keep)

        let error = await run(["redact", "--json", "--on-clash", "error", "--out-dir", out.path, p.path])
        XCTAssertEqual(error.code, 1, error.err)
        let e = try row(try json(error), p)
        XCTAssertEqual(e["status"] as? String, "failed"); XCTAssertEqual(e["reason"] as? String, "clash")
        XCTAssertEqual(try Data(contentsOf: existing), keep)
        XCTAssertEqual(listing(out), ["p-redacted-2.png", "p-redacted.png"])
    }

    /// Q2 is race-free: a name that appears between planning and publish is a clash at link time
    /// (publish's EEXIST), and suffix takes the next candidate. The planted file keeps its bytes.
    func testClashAtPublishTimeTakesTheNextCandidate() async throws {
        let p = try photo("race.png")
        let out = tmp.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let planted = Data("planted during the run".utf8)
        var ops = Redact.PublishOps.live
        var plantedOnce = false
        // Before the first link, another process "creates" the final name.
        ops.link = { dirfd, from, to in
            if !plantedOnce {
                plantedOnce = true
                let fd = openat(dirfd, to, O_WRONLY | O_CREAT | O_EXCL, 0o644)
                _ = planted.withUnsafeBytes { write(fd, $0.baseAddress, planted.count) }
                close(fd)
            }
            return linkat(dirfd, from, dirfd, to, 0)
        }
        Redact.publishOps = ops
        let r = await run(["redact", "--json", "--out-dir", out.path, p.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(try row(try json(r), p)["output"] as? String, out.appendingPathComponent("race-redacted-2.png").path)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("race-redacted.png")), planted)

        // Under skip the same race is skipped/clash, and nothing else is written.
        plantedOnce = false
        let out2 = tmp.appendingPathComponent("out2")
        try fm.createDirectory(at: out2, withIntermediateDirectories: true)
        let s = await run(["redact", "--json", "--on-clash", "skip", "--out-dir", out2.path, p.path])
        XCTAssertEqual(s.code, 0, s.err)
        XCTAssertEqual(try row(try json(s), p)["status"] as? String, "skipped")
        XCTAssertEqual(listing(out2), ["race-redacted.png"])
        XCTAssertEqual(try Data(contentsOf: out2.appendingPathComponent("race-redacted.png")), planted)
    }

    /// M10: an output name that is one of the inputs is never written over. `a.png` beside would be
    /// `a-redacted.png`, which is also an input here.
    func testOutputEqualToAnInputIsRefused() async throws {
        let a = try photo("a.png")
        let ar = try photo("a-redacted.png")
        let before = (try sha(a), try sha(ar))

        let e = await run(["redact", "--json", "--on-clash", "error", "--beside", a.path, ar.path])
        XCTAssertEqual(e.code, 1, e.err)
        let j = try json(e)
        XCTAssertEqual(try row(j, a)["status"] as? String, "failed")
        XCTAssertEqual(try row(j, a)["reason"] as? String, "collides_with_input")
        XCTAssertEqual(try row(j, ar)["output"] as? String, tmp.appendingPathComponent("a-redacted-redacted.png").path)

        // Suffix steps past the input's name.
        let s = await run(["redact", "--json", "--beside", a.path, ar.path])
        XCTAssertEqual(s.code, 0, s.err)
        XCTAssertEqual(try row(try json(s), a)["output"] as? String, tmp.appendingPathComponent("a-redacted-2.png").path)
        XCTAssertEqual(try sha(a), before.0); XCTAssertEqual(try sha(ar), before.1)
    }

    /// Follow-up from the P5 review: the same file listed twice (also by another spelling or a
    /// symlink) is redacted once and the repeat is reported once.
    func testRepeatedInputIsRedactedOnceAndReportedOnce() async throws {
        let p = try photo("dup.png")
        let link = tmp.appendingPathComponent("dup-link.png")
        try fm.createSymbolicLink(at: link, withDestinationURL: p)
        let out = tmp.appendingPathComponent("out")
        let spelled = tmp.path + "/./dup.png"

        let r = await run(["redact", "--json", "--out-dir", out.path, p.path, spelled, link.path, p.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(listing(out), ["dup-redacted.png"], "one input, one output")
        let j = try json(r)
        XCTAssertEqual(try results(j).count, 1)
        // Each repeated file is named once, by its first spelling, however often it was repeated.
        XCTAssertEqual(j["duplicates"] as? [String], [p.path], "\(j)")
        XCTAssertEqual(r.err.components(separatedBy: "given more than once").count - 1, 1, r.err)
    }

    /// M13: refused, failed and unpublishable inputs leave no temp file in the out dir.
    func testOutDirListingHoldsOnlyOutputsAfterFailures() async throws {
        let good = try photo("good.png")
        let refused = try unreadShot("refused.png")
        let missing = tmp.appendingPathComponent("gone.png")
        let out = tmp.appendingPathComponent("out")
        let r = await run(["redact", "--out-dir", out.path, refused.path, missing.path, good.path])
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertEqual(listing(out), ["good-redacted.png"])

        // A write that fails inside publish is failed/write, its temp file is gone, and the
        // folders this run made for it are removed again (review of 8fbc50f, item 4).
        var ops = Redact.PublishOps.live
        ops.write = { _, _, _ in errno = ENOSPC; return -1 }
        Redact.publishOps = ops
        let out2 = tmp.appendingPathComponent("out2")
        let w = await run(["redact", "--json", "--out-dir", out2.appendingPathComponent("deeper").path, good.path])
        XCTAssertEqual(w.code, 1, w.err)
        let row = try row(try json(w), good)
        XCTAssertEqual(row["status"] as? String, "failed"); XCTAssertEqual(row["reason"] as? String, "write")
        XCTAssertNil(listing(out2), "the folders made for a copy that never landed are gone")
        // A folder that was there before the run stays, even when it is left empty.
        let existing = tmp.appendingPathComponent("existing")
        try fm.createDirectory(at: existing, withIntermediateDirectories: true)
        let e = await run(["redact", "--out-dir", existing.path, good.path])
        XCTAssertEqual(e.code, 1, e.err)
        XCTAssertEqual(listing(existing), [])
        Redact.publishOps = .live
    }

    // MARK: - What the output holds

    /// Rule 30: JSON and stderr hold no recognized text and no metadata value; metadata_found lists
    /// kinds. Rule 31: nothing is called clean or safe.
    /// A run with built-in rules switched off (here the default rules.json next to the ledger)
    /// is marked the way every other mode marks it: a "rules" key in --json and rules_off on the
    /// ledger line. A default run carries neither (the JSON shape test pins its key set).
    func testWeakenedRulesRunIsMarkedInJSONAndLedger() async throws {
        try #"{"version": 2, "preset": "secrets-only"}"#.write(to: tmp.appendingPathComponent("rules.json"),
                                                                atomically: true, encoding: .utf8)
        let off = RuleCatalog.names.filter { RuleCatalog.entry(named: $0)?.group != .credentials }.count
        XCTAssertGreaterThan(off, 0)
        let fx = try textFixture("secret.png")
        let out = tmp.appendingPathComponent("out")
        let r = await run(["redact", "--json", "--out-dir", out.path, fx.url.path])
        XCTAssertEqual(r.code, 0, r.err)
        let mark = try XCTUnwrap(try json(r)["rules"] as? [String: Any], "weakened run lost its rules mark: \(r.out)")
        XCTAssertEqual(mark["preset"] as? String, "secrets-only")
        let entries = try ledger.entries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.mode, "redact")
        XCTAssertEqual(entries.first?.rulesOff, off, "the ledger line must say built-in rules were off")
    }

    func testJSONShapeAndThatItNeverHoldsTextOrMetadataValues() async throws {
        let fx = try textFixture("secret.png")
        let refused = try unreadShot("refused.png")
        let out = tmp.appendingPathComponent("out")
        let r = await run(["redact", "--json", "--out-dir", out.path, fx.url.path, refused.path])
        XCTAssertEqual(r.code, 3, r.err)
        let j = try json(r)
        XCTAssertEqual(Set(j.keys), ["version", "command", "results", "written", "skipped", "failed", "refused", "duplicates"])

        let w = try row(j, fx.url)
        XCTAssertEqual(Set(w.keys), ["file", "status", "reason", "output", "format", "source_format", "converted",
                                     "width", "height", "frames", "boxes", "box_count", "redactions", "ocr_status",
                                     "retried", "screenshot_like", "rounds", "metadata_found", "bytes", "sha256"])
        XCTAssertEqual(w["status"] as? String, "written"); XCTAssertEqual(w["reason"] as? String, "masked")
        XCTAssertEqual(w["format"] as? String, "png"); XCTAssertEqual(w["converted"] as? Bool, false)
        let kinds = try XCTUnwrap(w["metadata_found"] as? [String])
        XCTAssertTrue(kinds.contains("gps"), "\(kinds)")
        let boxes = try XCTUnwrap(w["boxes"] as? [[String: Any]])
        XCTAssertEqual(boxes.count, w["box_count"] as? Int)
        XCTAssertGreaterThanOrEqual(boxes.count, 1)
        let output = URL(fileURLWithPath: try XCTUnwrap(w["output"] as? String))
        XCTAssertEqual(w["sha256"] as? String, try sha(output))
        XCTAssertEqual(w["bytes"] as? Int, try Data(contentsOf: output).count)

        let f = try row(j, refused)
        XCTAssertEqual(Set(f.keys), ["file", "status", "reason", "error", "retried", "screenshot_like", "rounds"])

        // No line text (the key, the normal line, the third line), no canary, no GPS number.
        let everything = r.out + r.err
        for s in Self.lines + [Self.fakeToken, "Fake1234Test5678"] + Self.canaries + ["40.7557", "73.8831"] {
            XCTAssertFalse(everything.contains(s), "output holds \(s)")
        }
        for word in ["clean", "safe"] {
            XCTAssertFalse(everything.lowercased().contains(word), "output calls something \(word)")
        }
    }

    /// --dry-run writes nothing (not even the out dir), reports would_write targets, and keeps the
    /// exit codes. Two inputs that would take one name get two names.
    func testDryRunWritesNothingAndReportsTargets() async throws {
        let a = try photo("a.png", in: tmp.appendingPathComponent("x"))
        let a2 = try photo("a.png", in: tmp.appendingPathComponent("y"))
        let refused = try unreadShot("refused.png")
        let out = tmp.appendingPathComponent("out")

        let r = await run(["redact", "--json", "--dry-run", "--out-dir", out.path, a.path, a2.path, refused.path])
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertFalse(fm.fileExists(atPath: out.path), "a dry run creates nothing")
        let j = try json(r)
        XCTAssertEqual(j["dry_run"] as? Bool, true)
        XCTAssertEqual(j["written"] as? Int, 0)
        XCTAssertEqual(j["would_write"] as? Int, 2)
        XCTAssertEqual(try row(j, a)["status"] as? String, "would_write")
        XCTAssertEqual(try row(j, a)["output"] as? String, out.appendingPathComponent("a-redacted.png").path)
        XCTAssertEqual(try row(j, a2)["output"] as? String, out.appendingPathComponent("a-redacted-2.png").path)
        XCTAssertEqual(try row(j, refused)["status"] as? String, "refused")

        let t = await run(["redact", "--dry-run", "--out-dir", out.path, a.path])
        XCTAssertEqual(t.code, 0, t.err)
        XCTAssertEqual(t.out, "would_write: \(out.appendingPathComponent("a-redacted.png").path)\n")
        XCTAssertFalse(fm.fileExists(atPath: out.path))
        XCTAssertFalse(fm.fileExists(atPath: Ledger.resolveURL(environment: ["CHEAPSHOT_HOME": tmp.path]).path),
                       "a dry run writes no ledger line")
    }

    func testOneLedgerLineModeRedactAndNoLedgerIsHonoured() async throws {
        let fx = try textFixture("k.png")
        let good = try photo("g.png")
        let refused = try unreadShot("r.png")
        let out = tmp.appendingPathComponent("out")
        let ledger = Ledger(at: Ledger.resolveURL(environment: ["CHEAPSHOT_HOME": tmp.path]))

        let r = await run(["redact", "--json", "--out-dir", out.path, fx.url.path, good.path, refused.path])
        XCTAssertEqual(r.code, 3, r.err)
        let redactions = try results(try json(r)).compactMap { $0["redactions"] as? [String: Int] }.flatMap { $0.values }.reduce(0, +)
        var entries = try ledger.entries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.mode, "redact")
        XCTAssertEqual(entries.first?.inputs, 2, "inputs = files written")
        XCTAssertEqual(entries.first?.imageTokens, 0); XCTAssertEqual(entries.first?.textTokens, 0)
        XCTAssertEqual(entries.first?.redactions, redactions)
        XCTAssertGreaterThanOrEqual(redactions, 1)
        XCTAssertNil(entries.first?.raw)
        let text = try String(contentsOf: ledger.url, encoding: .utf8)
        XCTAssertFalse(text.contains("k.png") || text.contains("g.png") || text.contains(tmp.path), "no file names in the ledger")

        _ = await run(["redact", "--no-ledger", "--out-dir", out.path, good.path])
        entries = try ledger.entries()
        XCTAssertEqual(entries.count, 1, "--no-ledger is honoured")
        _ = await run(["redact", "--out-dir", out.path, refused.path])
        XCTAssertEqual(try ledger.entries().count, 1, "nothing written, no ledger line")
    }

    /// Parity plan 5.3: the output is a new file written from bytes, so a where-from attribute on
    /// the source does not follow it.
    func testNoWhereFromAttributeOnTheOutput() async throws {
        let p = try photo("downloaded.png")
        let name = "com.apple.metadata:kMDItemWhereFroms"
        let value = Data("https://example.invalid/fake".utf8)
        XCTAssertEqual(value.withUnsafeBytes { setxattr(p.path, name, $0.baseAddress, value.count, 0, 0) }, 0)
        let out = tmp.appendingPathComponent("out")
        let r = await run(["redact", "--out-dir", out.path, p.path])
        XCTAssertEqual(r.code, 0, r.err)
        let output = out.appendingPathComponent("downloaded-redacted.png")
        XCTAssertEqual(getxattr(output.path, name, nil, 0, 0, 0), -1, "the where-from attribute followed the copy")
        // Nothing from the source follows the copy. macOS stamps com.apple.provenance on every file
        // this process creates (any new file has it), so that one name is not from the source.
        XCTAssertEqual(try xattrNames(output).subtracting(["com.apple.provenance"]), [], "the copy carries extended attributes")
    }

    /// The extended attribute names on a file (not following a symlink).
    func xattrNames(_ url: URL) throws -> Set<String> {
        let size = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return [] }
        var buf = [CChar](repeating: 0, count: size)
        XCTAssertEqual(listxattr(url.path, &buf, size, XATTR_NOFOLLOW), size)
        // NUL-separated names.
        return Set(buf.split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) })
    }

    /// Q4: a WebP source is written as a PNG named .png, and both outputs say `converted`.
    func testWebPInputWritesPNGAndSaysSo() async throws {
        let w = tmp.appendingPathComponent("pic.webp")
        try Self.webP.write(to: w)
        let out = tmp.appendingPathComponent("out")

        let j = await run(["redact", "--json", "--out-dir", out.path, w.path])
        XCTAssertEqual(j.code, 0, j.err)
        let row = try row(try json(j), w)
        XCTAssertEqual(row["output"] as? String, out.appendingPathComponent("pic-redacted.png").path)
        XCTAssertEqual(row["converted"] as? Bool, true)
        XCTAssertEqual(row["format"] as? String, "png")
        XCTAssertEqual(row["source_format"] as? String, "webp")
        let written = out.appendingPathComponent("pic-redacted.png")
        let type = CGImageSourceCreateWithURL(written as CFURL, nil).flatMap(CGImageSourceGetType) as String?
        XCTAssertEqual(type, UTType.png.identifier)

        let t = await run(["redact", "--out-dir", out.path, w.path])
        XCTAssertEqual(t.code, 0, t.err)
        XCTAssertTrue(t.out.contains("wrote: \(out.appendingPathComponent("pic-redacted-2.png").path)"), t.out)
        XCTAssertTrue(t.err.contains("converted"), "the text output names the conversion: \(t.err)")
        XCTAssertTrue(t.err.contains("webp"), t.err)
    }

    /// Rule 31: redact never writes an allow entry, for a written copy or a refusal.
    func testRedactNeverWritesAnAllowEntry() async throws {
        let fx = try textFixture("k.png")
        let refused = try unreadShot("r.png")
        let r = await run(["redact", "--beside", fx.url.path, refused.path])
        XCTAssertEqual(r.code, 3, r.err)
        XCTAssertTrue(fm.fileExists(atPath: tmp.appendingPathComponent("k-redacted.png").path))
        XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent("grants/allow").path))
    }

    func testOutDirIsCreatedAndASymlinkedOutDirWorks() async throws {
        let p = try photo("p.png")
        let made = tmp.appendingPathComponent("new/deeper")
        let r = await run(["redact", "--out-dir", made.path, p.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(listing(made), ["p-redacted.png"])

        let real = tmp.appendingPathComponent("real")
        try fm.createDirectory(at: real, withIntermediateDirectories: true)
        let link = tmp.appendingPathComponent("linked")
        try fm.createSymbolicLink(at: link, withDestinationURL: real)
        let s = await run(["redact", "--out-dir", link.path, p.path])
        XCTAssertEqual(s.code, 0, s.err)
        XCTAssertEqual(listing(real), ["p-redacted.png"])
        XCTAssertTrue(s.out.contains("wrote: \(link.appendingPathComponent("p-redacted.png").path)"), s.out)
    }

    // MARK: - Review of 8fbc50f

    /// Item 1: a newline in a parent folder must not forge a `wrote:` line. A path given on the
    /// command line with a control character is a usage error (exit 2, the parser's CHE-138 check)
    /// before anything is read: no stdout, nothing written, no folder made, and the path is not
    /// echoed. The loop's own unsafe_path wall covers the paths the parser never sees (below).
    func testControlCharacterInAParentFolderIsRefusedAndForgesNothing() async throws {
        let folder = tmp.appendingPathComponent("x\nwrote: /etc/passwd")
        let p = try photo("photo.png", in: folder)
        let r = await run(["redact", "--beside", p.path])
        XCTAssertEqual(r.code, 2, r.err)
        XCTAssertEqual(r.out, "", "no wrote: line, forged or not")
        XCTAssertEqual(listing(folder), ["photo.png"], "nothing written")
        XCTAssertFalse(r.err.contains("wrote:"), r.err)
        XCTAssertTrue(r.err.contains("must not contain control characters"), r.err)
        let j = await run(["redact", "--json", "--beside", p.path])
        XCTAssertEqual(j.code, 2, j.err)
        XCTAssertEqual(j.out, "", "a usage error prints no JSON")
        XCTAssertEqual(listing(folder), ["photo.png"])
        // The input itself is refused even when its copy would go to a folder with a plain name.
        let out = tmp.appendingPathComponent("out")
        let o = await run(["redact", "--json", "--out-dir", out.path, p.path])
        XCTAssertEqual(o.code, 2, o.err)
        XCTAssertEqual(o.out, "")
        XCTAssertNil(listing(out), "nothing read, nothing written, no folder made")
    }

    /// Item 1, the other way in: a relative --out-dir joined to a working directory whose name holds
    /// a newline. The planned output is refused, no folder is made, nothing is forged.
    func testRelativeOutDirUnderAWorkingDirectoryWithANewlineIsRefused() async throws {
        let p = try photo("photo.png")
        let cwd = tmp.appendingPathComponent("y\nwrote: /forged/by/cwd")
        try fm.createDirectory(at: cwd, withIntermediateDirectories: true)
        let saved = fm.currentDirectoryPath
        XCTAssertTrue(fm.changeCurrentDirectoryPath(cwd.path))
        defer { fm.changeCurrentDirectoryPath(saved) }
        let r = await run(["redact", "--out-dir", "out", p.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.out, "")
        XCTAssertFalse(r.err.contains("\nwrote:"), r.err)
        XCTAssertTrue(r.err.contains("unsafe_path"), r.err)
        XCTAssertEqual(listing(cwd), [], "no out folder made")
    }

    /// Item 1, second wall: every printed path is escaped, so an escape sequence never reaches the
    /// terminal raw. The ESC comes from the working directory a relative path is joined to, which
    /// the parser never sees, so the loop's unsafe_path row and the duplicate warning print it.
    func testEscapeCharacterInAFolderNameIsPrintedEscaped() async throws {
        XCTAssertEqual(CLI.printable("a\nb\u{1b}c\u{2028}d\u{85}e\u{7f}"), "a\\x0ab\\x1bc\\u{2028}d\\x85e\\x7f")
        XCTAssertEqual(CLI.printable("Shot 1 \u{202f}é.png"), "Shot 1 \u{202f}é.png", "ordinary text is untouched")
        let cwd = tmp.appendingPathComponent("z\u{1b}[2Kq")
        _ = try photo("photo.png", in: cwd)
        let saved = fm.currentDirectoryPath
        XCTAssertTrue(fm.changeCurrentDirectoryPath(cwd.path))
        defer { fm.changeCurrentDirectoryPath(saved) }
        let r = await run(["redact", "--beside", "photo.png", "photo.png"])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.out, "")
        XCTAssertFalse((r.out + r.err).unicodeScalars.contains("\u{1b}"), "a raw ESC reached the output")
        XCTAssertTrue(r.err.contains("z\\x1b[2Kq"), r.err)
        XCTAssertTrue(r.err.contains("unsafe_path"), r.err)
        XCTAssertEqual(listing(cwd), ["photo.png"], "nothing written")
    }

    /// Item 2: a stdout that fails does not stop the batch. Every copy is written, the ledger line
    /// is there, and the exit is 1 with a note on stderr, in text and in JSON mode.
    func testFailingStdoutFinishesTheBatchKeepsTheLedgerAndExits1() async throws {
        let a = try photo("a.png"), b = try photo("b.png")
        let out = tmp.appendingPathComponent("out")
        let t = await run(["redact", "--out-dir", out.path, a.path, b.path], stdoutWorks: false)
        XCTAssertEqual(t.code, 1, t.err)
        XCTAssertEqual(listing(out), ["a-redacted.png", "b-redacted.png"], "the batch went on past the first failed line")
        XCTAssertTrue(t.err.contains("could not write to stdout"), t.err)
        XCTAssertEqual(try ledger.entries().count, 1)

        let out2 = tmp.appendingPathComponent("out2")
        let j = await run(["redact", "--json", "--out-dir", out2.path, a.path, b.path], stdoutWorks: false)
        XCTAssertEqual(j.code, 1, j.err)
        XCTAssertEqual(listing(out2), ["a-redacted.png", "b-redacted.png"])
        XCTAssertEqual(try ledger.entries().count, 2, "the ledger line is written before the JSON")

        // A refusal still wins over the stdout failure.
        let refused = try unreadShot("r.png")
        let x = await run(["redact", "--out-dir", out.path, a.path, refused.path], stdoutWorks: false)
        XCTAssertEqual(x.code, 3, x.err)
    }

    /// Item 2, the writer itself: a closed descriptor and a pipe with no reader both fail without
    /// raising (SIGPIPE ignored, as runRedact does for its run).
    func testDescriptorWriterFailsInsteadOfRaising() {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&fds), 0)
        close(fds[0])                               // no reader
        let old = signal(SIGPIPE, SIG_IGN)
        defer { signal(SIGPIPE, old) }
        XCTAssertFalse(CLIIO.descriptorWriter(fds[1])("wrote: x\n"))
        close(fds[1])
        XCTAssertFalse(CLIIO.descriptorWriter(fds[1])("wrote: x\n"), "closed descriptor")
        var ok: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&ok), 0)
        XCTAssertTrue(CLIIO.descriptorWriter(ok[1])("hello\n"))
        var buf = [UInt8](repeating: 0, count: 6)
        XCTAssertEqual(read(ok[0], &buf, 6), 6)
        XCTAssertEqual(String(decoding: buf, as: UTF8.self), "hello\n")
        close(ok[0]); close(ok[1])
    }

    /// Item 3: a dry run checks the destination the way the real run does, without making it.
    func testDryRunChecksTheOutDirLikeTheRealRun() async throws {
        let p = try photo("p.png")
        let file = tmp.appendingPathComponent("outfile")
        try Data("keep".utf8).write(to: file)
        for target in [file, file.appendingPathComponent("sub")] {
            let dry = await run(["redact", "--json", "--dry-run", "--out-dir", target.path, p.path])
            let real = await run(["redact", "--json", "--out-dir", target.path, p.path])
            XCTAssertEqual(dry.code, 1, dry.err); XCTAssertEqual(real.code, 1, real.err)
            let d = try row(try json(dry), p), r = try row(try json(real), p)
            XCTAssertEqual(d["status"] as? String, "failed"); XCTAssertEqual(d["reason"] as? String, "write")
            XCTAssertEqual(d["status"] as? String, r["status"] as? String)
            XCTAssertEqual(d["reason"] as? String, r["reason"] as? String)
            XCTAssertEqual(d["error"] as? String, r["error"] as? String, "the same words both ways")
        }
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
        // A folder that can be made is fine, and the dry run still makes nothing.
        let fresh = tmp.appendingPathComponent("fresh/deeper")
        let ok = await run(["redact", "--dry-run", "--out-dir", fresh.path, p.path])
        XCTAssertEqual(ok.code, 0, ok.err)
        XCTAssertNil(listing(tmp.appendingPathComponent("fresh")))
    }

    /// Item 5: converted means the written container differs from the sniffed source container,
    /// whatever the extension says. A dry run words the note as a plan.
    func testConvertedMeansTheContainerChangedNotTheName() async throws {
        let png = try photo("real.png")
        let named = tmp.appendingPathComponent("pic.webp")
        try fm.copyItem(at: png, to: named)        // test fixture only; the command never copies
        let j = await run(["redact", "--json", "--dry-run", "--beside", named.path])
        XCTAssertEqual(j.code, 0, j.err)
        let r = try row(try json(j), named)
        XCTAssertEqual(r["converted"] as? Bool, false, "a PNG named .webp is not converted: \(r)")
        XCTAssertEqual(r["source_format"] as? String, "png")
        XCTAssertFalse(j.err.contains("converted"), j.err)

        let w = tmp.appendingPathComponent("w.webp")
        try Self.webP.write(to: w)
        let d = await run(["redact", "--dry-run", "--beside", w.path])
        XCTAssertEqual(d.code, 0, d.err)
        XCTAssertTrue(d.err.contains("webp source, copy would be written as png (converted)"), d.err)
    }

    /// Item 6: the out dir is spelled once, so every row of a run agrees, even when it is given
    /// under /private and does not exist until the first copy lands.
    func testOutDirSpellingIsTheSameForEveryRow() async throws {
        let a = try photo("a.png", in: tmp.appendingPathComponent("x"))
        let b = try photo("a.png", in: tmp.appendingPathComponent("y"))
        XCTAssertTrue(tmp.path.hasPrefix("/var/"), "fixture assumes the temp folder is under /var: \(tmp.path)")
        let spelled = "/private" + tmp.path + "/out"
        let r = await run(["redact", "--json", "--out-dir", spelled, a.path, b.path])
        XCTAssertEqual(r.code, 0, r.err)
        let j = try json(r)
        XCTAssertEqual(try row(j, a)["output"] as? String, tmp.path + "/out/a-redacted.png")
        XCTAssertEqual(try row(j, b)["output"] as? String, tmp.path + "/out/a-redacted-2.png")
    }

    /// Item 7: publish's check refuses temp bytes that differ from the ones the engine approved.
    func testTempBytesThatDifferFromTheApprovedOnesAreNotPublished() async throws {
        let p = try photo("p.png")
        let out = tmp.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        CLI.readBack = { _ in Data("not the approved bytes".utf8) }
        let r = await run(["redact", "--json", "--out-dir", out.path, p.path])
        XCTAssertEqual(r.code, 1, r.err)
        let row = try row(try json(r), p)
        XCTAssertEqual(row["status"] as? String, "failed"); XCTAssertEqual(row["reason"] as? String, "write")
        XCTAssertTrue((row["error"] as? String)?.contains("approved bytes") == true, "\(row)")
        XCTAssertEqual(listing(out), [], "nothing published and no temp file left")
    }

    /// Item 7: a hard link to an input at the output name is invisible to naming (another name),
    /// so publish's device and inode check is what refuses it: collides_with_input under skip and
    /// error, the next name under suffix. The input keeps its bytes either way.
    func testHardLinkToAnInputAtTheOutputNameReachesPublishsInputCheck() async throws {
        let p = try photo("p.png")
        let before = try sha(p)
        let out = tmp.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        XCTAssertEqual(link(p.path, out.appendingPathComponent("p-redacted.png").path), 0)
        for policy in ["error", "skip"] {
            let r = await run(["redact", "--json", "--on-clash", policy, "--out-dir", out.path, p.path])
            XCTAssertEqual(r.code, 1, r.err)
            let row = try row(try json(r), p)
            XCTAssertEqual(row["status"] as? String, "failed", policy)
            XCTAssertEqual(row["reason"] as? String, "collides_with_input", policy)
        }
        let s = await run(["redact", "--json", "--out-dir", out.path, p.path])
        XCTAssertEqual(s.code, 0, s.err)
        XCTAssertEqual(try row(try json(s), p)["output"] as? String, out.appendingPathComponent("p-redacted-2.png").path)
        XCTAssertEqual(try sha(p), before)
    }

    /// Item 7: a JSON payload that cannot be serialized is exit 1, but the copies and the ledger
    /// line stay.
    func testUnprintableJSONIsExit1AndTheCopiesAndLedgerStay() async throws {
        let p = try photo("p.png")
        let out = tmp.appendingPathComponent("out")
        let saved = Output.serialize
        Output.serialize = { _ in throw OutputError(message: "forced serialization failure") }
        defer { Output.serialize = saved }
        let r = await run(["redact", "--json", "--out-dir", out.path, p.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertTrue(r.err.contains("forced serialization failure"), r.err)
        XCTAssertEqual(listing(out), ["p-redacted.png"])
        XCTAssertEqual(try ledger.entries().count, 1)
    }

    // MARK: - Pre-push review of 178fe94

    /// Item 1: "kim.png" and "kım.png" (dotless i, U+0131) are two files on APFS, though the
    /// naming key folds both to "kim". Both are redacted; repeats are judged by device and inode.
    /// (The review's "straße"/"strasse" pair is one file on this volume: APFS joins those, found
    /// by probing every single-code-point pair the key joins; only i/ı and I/ı stay apart.)
    func testDistinctFilesWhoseNamesFoldTogetherAreBothRedacted() async throws {
        let a = try photo("kim.png"), b = try photo("k\u{131}m.png")
        XCTAssertEqual(OutputNaming.key(a), OutputNaming.key(b), "the naming key must join the two names")
        var sa = stat(), sb = stat()
        XCTAssertEqual(stat(a.path, &sa), 0); XCTAssertEqual(stat(b.path, &sb), 0)
        XCTAssertNotEqual(sa.st_ino, sb.st_ino, "the volume joined the two names; this test proves nothing here")
        let out = tmp.appendingPathComponent("out")
        let r = await run(["redact", "--json", "--out-dir", out.path, a.path, b.path])
        XCTAssertEqual(r.code, 0, r.err)
        let j = try json(r)
        XCTAssertEqual(try results(j).count, 2, "\(j)")
        XCTAssertEqual(j["duplicates"] as? [String], [])
        XCTAssertEqual(try row(j, a)["status"] as? String, "written")
        XCTAssertEqual(try row(j, b)["status"] as? String, "written")
        XCTAssertEqual(listing(out)?.count, 2)
    }

    /// Item 2: a stderr that fails (a gone `2>&1 | head` reader) does not stop the batch. Every
    /// line goes through the non-raising writer, the ledger line is on disk before the summary
    /// line is written, and the exit is 1 (3 still wins).
    func testFailingStderrFinishesTheBatchKeepsTheLedgerAndExits1() async throws {
        let a = try photo("a.png"), missing = tmp.appendingPathComponent("gone.png"), b = try photo("b.png")
        let out = tmp.appendingPathComponent("out")
        final class Seen { var lines: [String] = []; var ledgerAtSummary: Bool? = nil }
        let seen = Seen()
        let ledgerURL = ledger.url
        let failing: (String) -> Bool = { line in
            seen.lines.append(line)
            // Whether the ledger file existed when the first summary line was written.
            if line.contains(" written,"), seen.ledgerAtSummary == nil {
                seen.ledgerAtSummary = FileManager.default.fileExists(atPath: ledgerURL.path)
            }
            return false
        }
        let r = await run(["redact", "--out-dir", out.path, a.path, missing.path, b.path], stderr: failing)
        XCTAssertEqual(r.code, 1, r.out)
        XCTAssertEqual(listing(out), ["a-redacted.png", "b-redacted.png"], "the batch went on")
        XCTAssertEqual(try ledger.entries().count, 1)
        XCTAssertEqual(seen.ledgerAtSummary, true, "the ledger line must be written before the summary line")
        XCTAssertEqual(r.err, "", "every stderr line goes through the non-raising writer")
        XCTAssertTrue(seen.lines.contains { $0.contains("failed \(missing.path): missing") }, "\(seen.lines)")

        // A refusal still wins; a clean batch with a failing stderr is still exit 1.
        let refused = try unreadShot("r.png")
        let x = await run(["redact", "--out-dir", out.path, a.path, refused.path], stderr: { _ in false })
        XCTAssertEqual(x.code, 3)
        let y = await run(["redact", "--out-dir", out.path, a.path], stderr: { _ in false })
        XCTAssertEqual(y.code, 1)
    }

    /// Item 3: an existing destination folder this user cannot write into fails the same way in a
    /// dry run as in the real run, beside or --out-dir.
    func testDryRunChecksThatAnExistingFolderIsWritable() async throws {
        let ro = tmp.appendingPathComponent("ro")
        let p = try photo("p.png", in: ro)
        let out = tmp.appendingPathComponent("rout")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(ro.path, 0o555), 0); XCTAssertEqual(chmod(out.path, 0o555), 0)
        defer { chmod(ro.path, 0o755); chmod(out.path, 0o755) }
        for dest in [["--beside"], ["--out-dir", out.path]] {
            let dry = await run(["redact", "--json", "--dry-run"] + dest + [p.path])
            let real = await run(["redact", "--json"] + dest + [p.path])
            XCTAssertEqual(dry.code, 1, "\(dest) \(dry.err)"); XCTAssertEqual(real.code, 1, "\(dest) \(real.err)")
            let d = try row(try json(dry), p), r = try row(try json(real), p)
            XCTAssertEqual(d["status"] as? String, "failed", "\(dest)"); XCTAssertEqual(d["reason"] as? String, "write", "\(dest)")
            XCTAssertEqual(d["reason"] as? String, r["reason"] as? String, "\(dest)")
            XCTAssertEqual(d["error"] as? String, r["error"] as? String, "\(dest)")
        }
        XCTAssertEqual(listing(ro), ["p.png"]); XCTAssertEqual(listing(out), [])
    }

    /// Item 4: a dry run sees what publish sees: a hard link to an input at the output name is
    /// collides_with_input under skip and error, and the next name under suffix.
    func testDryRunSeesAHardLinkToAnInputLikePublishDoes() async throws {
        let p = try photo("p.png")
        let out = tmp.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        XCTAssertEqual(link(p.path, out.appendingPathComponent("p-redacted.png").path), 0)
        for policy in ["error", "skip"] {
            let dry = await run(["redact", "--json", "--dry-run", "--on-clash", policy, "--out-dir", out.path, p.path])
            let real = await run(["redact", "--json", "--on-clash", policy, "--out-dir", out.path, p.path])
            XCTAssertEqual(dry.code, real.code, policy)
            let d = try row(try json(dry), p), r = try row(try json(real), p)
            XCTAssertEqual(d["status"] as? String, "failed", policy)
            XCTAssertEqual(d["reason"] as? String, "collides_with_input", policy)
            XCTAssertEqual(d["reason"] as? String, r["reason"] as? String, policy)
        }
        let s = await run(["redact", "--json", "--dry-run", "--out-dir", out.path, p.path])
        XCTAssertEqual(s.code, 0, s.err)
        XCTAssertEqual(try row(try json(s), p)["output"] as? String, out.appendingPathComponent("p-redacted-2.png").path)
        XCTAssertEqual(listing(out), ["p-redacted.png"])
    }
}
